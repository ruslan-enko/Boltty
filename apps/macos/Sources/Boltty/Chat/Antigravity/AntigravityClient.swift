import Foundation

enum AntigravityClient {
  static let skipMode = "skip"

  static let capabilities: AgentCapabilities = [
    .modelSelection, .modelSwitching, .reasoningEffort, .resumeSession, .workingDirectory, .attachments,
    .images, .interrupt, .rereadableTranscript, .permissions,
    .usageLimits, .folderMoving, .commands, .planMode, .computerUse, .contextUsage,
  ]

  static func make(
    executable: String? = nil, transcriptRoot: URL = AntigravityTranscript.defaultRoot
  ) -> ModeSplitClient {
    let skills = SkillLists()
    return ModeSplitClient(
      main: ACPClient(
        agent: .antigravity(transcriptRoot: transcriptRoot, skipsPermissions: false, skills: skills),
        executable: executable),
      second: ACPClient(
        agent: .antigravity(transcriptRoot: transcriptRoot, skipsPermissions: true, skills: skills),
        executable: executable),
      runsInSecond: { $0 == skipMode }
    )
  }

  static func availability(_ executable: String) async -> AgentAvailability {
    guard let answer = await OneShotCommand.run(
      executable, ["--version"], deadline: OneShotCommand.versionDeadline
    ), answer.exitCode == 0,
      let version = answer.output.trimmingCharacters(in: .whitespacesAndNewlines)
        .components(separatedBy: .newlines).first, !version.isEmpty
    else {
      return .unavailable("`agy` is installed but did not answer `--version`.")
    }
    return .available(version: version)
  }

  static func models(_ executable: String) async throws -> [AgentModelOption] {
    guard let answer = await OneShotCommand.run(
      executable, ["models"], deadline: OneShotCommand.versionDeadline * 2
    ), answer.exitCode == 0 else {
      throw AgentClientError.transport("`agy models` did not answer.")
    }
    let models = Self.models(fromListing: answer.output, provider: AgentId.antigravity.rawValue)
    guard !models.isEmpty else { throw AgentClientError.transport("`agy models` listed nothing.") }
    return models
  }

  static func models(fromListing output: String, provider: String) -> [AgentModelOption] {
    var order: [String] = []
    var efforts: [String: [String]] = [:]
    for line in output.components(separatedBy: .newlines) {
      let columns = line.components(separatedBy: "\t")
      guard columns.count >= 2 else { continue }
      let id = columns[0].trimmingCharacters(in: .whitespaces)
      guard !id.isEmpty else { continue }
      let (base, effort) = splitEffort(id)
      if !order.contains(base) { order.append(base) }
      if let effort, !(efforts[base] ?? []).contains(effort) {
        efforts[base, default: []].append(effort)
      }
    }
    return order.enumerated().map { index, base in
      AgentModelOption(
        selection: ModelSelection(providerID: provider, modelID: base),
        isDefault: index == 0,
        effortOptions: (efforts[base] ?? []).map { AgentEffortOption(value: $0) }
      )
    }
  }

  static func splitEffort(_ id: String) -> (base: String, effort: String?) {
    for effort in ["xhigh", "high", "medium", "low", "max"] where id.hasSuffix("-\(effort)") {
      return (String(id.dropLast(effort.count + 1)), effort)
    }
    return (id, nil)
  }

  static func limits(_ executable: String) async -> AgentUsage? {
    guard let answer = await OneShotCommand.run(
      executable, ["-p=/usage", "--output-format", "json"], deadline: Self.usageDeadline
    ), answer.exitCode == 0
    else { return nil }
    let result = answer.output.split(whereSeparator: \.isNewline).lazy
      .compactMap { JSONObject(line: String($0)) }.first
    return result.flatMap(AgentUsage.antigravity)
  }

  static let usageDeadline: TimeInterval = 20

  static let skillListLifetime: TimeInterval = 300

  final class SkillLists: @unchecked Sendable {
    private let lock = NSLock()
    private var byFolder: [String: (read: Date, skills: [AgentCommand])] = [:]

    func commands(_ executable: String, folder: String) async -> [AgentCommand] {
      if let cached = lock.withLock({ byFolder[folder] }),
         Date().timeIntervalSince(cached.read) < AntigravityClient.skillListLifetime {
        return cached.skills
      }
      guard let answer = await OneShotCommand.run(
        executable, ["-p=/skills", "--output-format", "json"], deadline: AntigravityClient.usageDeadline,
        directory: URL(fileURLWithPath: folder, isDirectory: true)
      ), answer.exitCode == 0
      else { return [] }
      let found = answer.output.split(whereSeparator: \.isNewline).lazy
        .compactMap { JSONObject(line: String($0)) }.first.map(AntigravityClient.skills(in:)) ?? []
      lock.withLock { byFolder[folder] = (Date(), found) }
      return found
    }
  }

  static func skills(in result: JSONObject) -> [AgentCommand] {
    guard result.object("command")?.string("name") == "skills" else { return [] }
    var seen = Set<String>()
    return (result.object("command")?.object("data")?.array("skills") ?? []).compactMap { skill in
      guard let name = skill.string("name"), !name.isEmpty, !name.contains(where: \.isWhitespace),
            seen.insert(name).inserted
      else { return nil }
      return AgentCommand(name: name, summary: skill.string("description") ?? "", argumentHint: nil)
    }
  }

  static var brain: String {
    (NSHomeDirectory() as NSString).appendingPathComponent(".gemini/antigravity-cli/brain")
  }

  static func isPlanFile(_ path: String) -> Bool {
    (path as NSString).pathExtension.lowercased() == "md"
      && (path as NSString).standardizingPath.hasPrefix(brain + "/")
  }

  static func chatTitle(_ executable: String, material: ChatNaming.Material) async -> String? {
    guard let models = try? await models(executable),
          let model = models.first(where: { $0.selection.modelID.contains("flash") })
            ?? models.first(where: \.isDefault)
    else { return nil }
    var arguments = [
      "--input-format", "stream-json", "--output-format", "stream-json",
      "--disable-slash-commands", "--model", model.selection.modelID,
    ]
    if let effort = AskBolttyConfiguration.fastestEffort(model.effortOptions) {
      arguments += ["--effort", effort]
    }
    arguments.append("--print=")
    let words = ChatNaming.instruction + "\n\n" + ChatNaming.conversation(material)
    let frame: [String: Any] = ["event": "user", "message": ["content": words]]
    guard let line = try? JSONSerialization.data(withJSONObject: frame) else { return nil }
    let answer = await OneShotCommand.run(
      executable, arguments,
      deadline: ChatNaming.askDeadline,
      input: String(decoding: line, as: UTF8.self) + "\n",
      directory: ChatNaming.workingDirectory()
    )
    guard let answer, answer.exitCode == 0 else { return nil }
    return Self.response(inStream: answer.output)
  }

  static func response(inStream output: String) -> String? {
    for line in output.split(whereSeparator: \.isNewline).reversed() {
      guard let frame = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
            frame["event"] as? String == "result",
            let result = frame["result"] as? [String: Any]
      else { continue }
      return result["response"] as? String
    }
    return nil
  }

  static func removeOldGate() {
    let manager = FileManager.default
    let home = URL(fileURLWithPath: NSHomeDirectory())
    let hooks = home.appendingPathComponent(".gemini/config/hooks.json")
    if let data = try? Data(contentsOf: hooks),
       var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
       object.removeValue(forKey: "boltty-permission-gate") != nil,
       let written = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) {
      try? written.write(to: hooks, options: .atomic)
    }
    try? manager.removeItem(at: home.appendingPathComponent(".gemini/config/plugins/boltty"))
    let support = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Boltty")
    try? manager.removeItem(at: support.appendingPathComponent("antigravity-permission-gate.sh"))
    try? manager.removeItem(at: support.appendingPathComponent("computer-use-bridge.sh"))
  }
}

extension ACPAgent {
  static func antigravity(
    transcriptRoot: URL, skipsPermissions: Bool,
    skills: AntigravityClient.SkillLists = AntigravityClient.SkillLists()
  ) -> ACPAgent {
    var agent = ACPAgent(
      provider: .antigravity,
      displayName: "Antigravity",
      arguments: skipsPermissions ? ["acp", "--dangerously-skip-permissions"] : ["acp"],
      capabilities: AntigravityClient.capabilities,
      history: { try AntigravityTranscript.transcript(sessionID: $0, in: transcriptRoot) },
      output: { AntigravityTranscript.output(sessionID: $0, toolID: $1, in: transcriptRoot) }
    )
    agent.reads = ACPAgent.Reads(
      availability: AntigravityClient.availability,
      models: AntigravityClient.models,
      limits: { .answered(await AntigravityClient.limits($0)) },
      commands: { await skills.commands($0, folder: $1) },
      title: AntigravityClient.chatTitle)
    agent.effortConfigID = "thought_level"
    agent.modelConfigID = "model"
    agent.modeID = { options in
      if options.planMode, !options.readOnly { return "plan" }
      guard !options.readOnly, let mode = options.permissionMode, mode != AntigravityClient.skipMode else { return "default" }
      return mode
    }
    agent.turnLimit = { AntigravityTranscript.lastTurnLimit(sessionID: $0, in: transcriptRoot) }
    agent.planFile = { input in
      guard let path = input.string("Path"), AntigravityClient.isPlanFile(path) else { return nil }
      return path
    }
    return agent
  }
}
