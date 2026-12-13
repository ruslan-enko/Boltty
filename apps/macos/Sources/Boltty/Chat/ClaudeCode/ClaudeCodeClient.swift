import Foundation
import os

final class ClaudeCodeClient: AgentClient, @unchecked Sendable {
  let provider = AgentId.claude

  let capabilities: AgentCapabilities = [
    .modelSelection, .modelSwitching, .effortReset, .permissions, .questions, .attachments, .images, .interrupt,
    .resumeSession, .workingDirectory, .reasoningEffort,
    .usageReporting, .rereadableTranscript, .usageLimits, .contextUsage, .compaction,
    .permissionMessage, .steering, .folderMoving, .commands, .planMode, .forking, .fileUndo, .computerUse,
    .backgroundStop,
  ]

  private let log = Logger(subsystem: "com.boltty", category: "claude-code-client")
  private let lock = NSLock()
  private var sessions: [String: LiveSession] = [:]
  private var wantedOptions: [String: AgentSessionOptions] = [:]
  private var eventContinuation: AsyncStream<AgentEventEnvelope>.Continuation?
  private var conversationResolver: (@Sendable (String) -> UUID?)?
  private var cachedHandshake: JSONObject?
  private var cachedCommands: [String: (read: Date, commands: [AgentCommand])] = [:]

  private let executableOverride: String?
  private let throwawayDeadline: TimeInterval
  var idleReleaseDelay: TimeInterval = 600

  init(executable: String? = nil, throwawayDeadline: TimeInterval = 25) {
    self.executableOverride = executable
    self.throwawayDeadline = throwawayDeadline
  }

  func setConversationResolver(_ resolve: @escaping @Sendable (String) -> UUID?) {
    lock.withLock { conversationResolver = resolve }
  }

  func probe() async -> AgentAvailability {
    guard locate() != nil else { return .notInstalled }
    lock.withLock {
      cachedHandshake = nil
      cachedCommands = [:]
    }
    guard let handshake = await handshake() else {
      return .unavailable(String(localized: "Claude Code didn't answer. Try running `claude` once in a terminal."))
    }
    guard Self.isSignedIn(handshake.object("account")) else {
      return .needsLogin(String(localized: "Signed out — run `claude auth login` in a terminal."))
    }
    return .available(version: await version())
  }

  static func isSignedIn(_ account: JSONObject?) -> Bool {
    guard let account else { return false }
    if account.string("email") != nil { return true }
    if let source = account.string("tokenSource"), source != "none" { return true }
    if let provider = account.string("apiProvider"), provider != "firstParty" { return true }
    return false
  }

  func availableModels() async throws -> [AgentModelOption] {
    guard let handshake = await handshake() else { return [] }
    let models = handshake.array("models")
    return models.compactMap { model in
      guard let value = model.string("value") else { return nil }
      let selection = ModelSelection(
        providerID: provider.rawValue,
        modelID: value,
        displayName: model.string("displayName") ?? value
      )
      let levels = (model.bool("supportsEffort") ?? false)
        ? model.strings("supportedEffortLevels")
        : []
      return AgentModelOption(
        selection: selection,
        isDefault: value == "default",
        effortOptions: levels.map { AgentEffortOption(value: $0) }
      )
    }
  }

  static func effortArguments(_ effort: String?) -> [String] {
    guard let effort, !effort.isEmpty else { return [] }
    return ["--effort", effort]
  }

  func makeSessionID() -> String { AgentSessionID.uuid() }

  func createSession(
    id: String,
    options: AgentSessionOptions
  ) async throws -> RemoteSessionInfo {
    let session = try await startSession(id: id, options: options, resuming: false)
    return RemoteSessionInfo(
      id: session.id,
      title: "Claude Code",
      directory: options.directory,
      model: options.model
    )
  }

  func prepareSession(_ id: String, options: AgentSessionOptions) async throws {
    let live = lock.withLock { () -> LiveSession? in
      wantedOptions[id] = options
      return sessions[id]
    }
    guard let live, live.process.isRunning else { return }
    guard live.options.effort == options.effort, live.options.readOnly == options.readOnly,
          live.options.directory == options.directory, live.options.computerUseSocket == options.computerUseSocket,
          !Self.needsBypassLaunch(options, launchedWith: live.options) else {
      endProcess(of: id)
      return
    }
    _ = try await live.sendControl(
      ["subtype": "set_permission_mode", "mode": Self.permissionMode(for: options)],
      timeout: 5
    )
    if let model = options.model, model.modelID != live.model?.modelID {
      _ = try await live.sendControl(["subtype": "set_model", "model": model.modelID], timeout: 5)
      live.model = model
    }
  }

  func setPermissionMode(_ mode: String?, sessionID: String) async throws {
    guard let (session, options) = lock.withLock({ () -> (LiveSession, AgentSessionOptions?)? in
      wantedOptions[sessionID]?.permissionMode = mode
      return sessions[sessionID].map { ($0, wantedOptions[sessionID]) }
    }) else { return }
    guard let options, !options.planMode, !Self.needsBypassLaunch(options, launchedWith: session.options) else { return }
    _ = try await session.sendControl(
      ["subtype": "set_permission_mode", "mode": Self.cliMode(mode)],
      timeout: 5
    )
  }

  static let bypassMode = "bypassPermissions"

  static func needsBypassLaunch(_ options: AgentSessionOptions, launchedWith launch: AgentSessionOptions) -> Bool {
    options.permissionMode == bypassMode && launch.permissionMode != bypassMode
  }

  static let readOnlyTools = "Read,Glob,Grep,WebSearch,WebFetch"
  static let readOnlyAllowedTools = "WebSearch,WebFetch"

  static func sessionArguments(id: String, options: AgentSessionOptions, resuming: Bool) -> [String] {
    var arguments = [
      "--print",
      "--output-format", "stream-json",
      "--input-format", "stream-json",
      "--verbose",
      "--include-partial-messages",
      "--permission-prompt-tool", "stdio",
      "--permission-mode", permissionMode(for: options)
    ]
    if options.permissionMode == bypassMode, !options.readOnly {
      arguments.append("--allow-dangerously-skip-permissions")
    }
    if options.readOnly {
      arguments += ["--tools", readOnlyTools, "--allowedTools", readOnlyAllowedTools]
    } else if let socket = options.computerUseSocket {
      arguments += [
        "--mcp-config", ComputerUseServer.claudeConfig(socket),
        "--allowedTools", "mcp__\(ComputerUseServer.serverName)",
      ]
    }
    arguments += resuming ? ["--resume", id] : ["--session-id", id]
    if let model = options.model { arguments += ["--model", model.modelID] }
    arguments += effortArguments(options.effort)
    return arguments
  }

  static func cliMode(_ mode: String?) -> String {
    mode ?? "default"
  }

  static func forkArguments(_ arguments: [String], id: String, from source: String, at anchor: String?) -> [String] {
    var kept = arguments
    if let index = kept.firstIndex(of: "--session-id"), index + 1 < kept.count {
      kept.removeSubrange(index...(index + 1))
    }
    var fork = ["--resume", source]
    if let anchor { fork += ["--resume-session-at", anchor] }
    return kept + fork + ["--fork-session", "--session-id", id]
  }

  static func permissionMode(for options: AgentSessionOptions) -> String {
    options.planMode ? "plan" : cliMode(options.readOnly ? nil : options.permissionMode)
  }

  func loadSession(id: String) async throws -> RemoteSessionSnapshot {
    let live = lock.withLock { sessions[id] }
    let record = ClaudeCodeTranscript.locate(sessionID: id).map { found in
      let parsed = ClaudeCodeTranscript.read(at: found.url)
      return RemoteSessionSnapshot.Record(title: parsed.title, directory: found.directory, messages: parsed.messages)
    }
    return try RemoteSessionSnapshot.assemble(
      id: id, name: "Claude Code", record: record,
      live: live.map { .init(directory: $0.directory, model: $0.model, state: $0.executionState) },
      open: live?.openInteractions ?? [])
  }

  func send(
    messageID: String,
    text: String,
    attachments: [OutgoingAttachment],
    to sessionID: String
  ) async throws {
    let session = try await requireSession(sessionID)
    var content: [[String: Any]] = []
    var prompt = text

    for attachment in attachments {
      if let image = Self.imageBlock(for: attachment) {
        content.append(image)
        continue
      }
      prompt += prompt.isEmpty ? "" : "\n"
      prompt += "Attached file: \(attachment.url.path)"
    }
    if !prompt.isEmpty {
      content.insert(["type": "text", "text": prompt], at: 0)
    }
    guard !content.isEmpty else { return }

    let frame: [String: Any] = [
      "type": "user",
      "message": ["role": "user", "content": content],
      "parent_tool_use_id": NSNull(),
      "session_id": sessionID
    ]
    guard let line = JSONObject.encode(frame) else {
      throw AgentClientError.transport(String(localized: "That message couldn't be encoded."))
    }
    session.rememberOutgoing(messageID: messageID, text: text)
    try session.process.writeLine(line)
    session.executionState = .working
    emit(.executionStateChanged(sessionID: sessionID, state: .working))
  }

  func steer(messageID: String, text: String, to sessionID: String) async throws {
    let session = try await requireSession(sessionID)
    guard session.executionState == .working else {
      throw AgentClientError.transport(String(localized: "No turn is running to add to."))
    }
    let frame: [String: Any] = [
      "type": "user",
      "message": ["role": "user", "content": [["type": "text", "text": text]]],
      "parent_tool_use_id": NSNull(),
      "session_id": sessionID
    ]
    guard let line = JSONObject.encode(frame) else {
      throw AgentClientError.transport(String(localized: "That message couldn't be encoded."))
    }
    session.rememberOutgoing(messageID: messageID, text: text)
    try session.process.writeLine(line)
  }

  func compact(sessionID: String) async throws {
    let session = try await requireSession(sessionID)
    guard let line = JSONObject.encode([
      "type": "user",
      "message": ["role": "user", "content": [["type": "text", "text": "/compact"]]],
      "parent_tool_use_id": NSNull(),
      "session_id": sessionID
    ]) else { throw AgentClientError.transport(String(localized: "That request couldn't be encoded.")) }
    try session.process.writeLine(line)
    session.executionState = .working
    emit(.executionStateChanged(sessionID: sessionID, state: .working))
  }

  func contextUsage(sessionID: String) async -> AgentContextUsage? {
    guard let session = lock.withLock({ sessions[sessionID] }), session.process.isRunning,
          let response = try? await session.sendControl(["subtype": "get_context_usage"], timeout: 5)
    else { return nil }
    return AgentContextUsage.claudeCode(response)
  }

  func messageExists(id: String, in sessionID: String) async throws -> Bool {
    lock.withLock { sessions[sessionID]?.sentMessageIDs.contains(id) ?? false }
  }

  func stop(sessionID: String) async throws {
    guard let session = lock.withLock({ sessions[sessionID] }) else { return }
    _ = try? await session.sendControl(["subtype": "interrupt"], timeout: 5)
    for requestID in session.takeAllPermissions() {
      emit(.interactionResolved(sessionID: sessionID, requestID: requestID, resolution: .expired))
    }
    session.executionState = .idle
    emit(.executionStateChanged(sessionID: sessionID, state: .idle))
  }

  static let questionTool = "AskUserQuestion"

  static func questionPrompt(_ input: [String: Any], toolCallID: String?) -> QuestionPrompt {
    let items = JSONObject(input).array("questions").map { question in
      QuestionItem(
        header: question.string("header") ?? "",
        question: question.string("question") ?? "",
        choices: question.array("options").compactMap { option in
          guard let label = option.string("label") else { return nil }
          return AgentChoice(value: label, label: label, detail: option.string("description"))
        },
        allowsMultiple: question.bool("multiSelect") ?? false,
        allowsCustom: true
      )
    }
    return QuestionPrompt(items: items, toolCallID: toolCallID)
  }

  static func questionAnswers(_ input: [String: Any], answers: [[String]]) -> [String: Any] {
    var said: [String: String] = [:]
    for (question, values) in zip(JSONObject(input).array("questions"), answers) {
      guard let text = question.string("question") else { continue }
      said[text] = values.joined(separator: ", ")
    }
    var updated = input
    updated["answers"] = said
    return updated
  }

  func answerQuestion(requestID: String, sessionID: String, answers: [[String]]) async throws {
    guard let session = lock.withLock({ sessions[sessionID] }),
          let pending = session.takePermission(requestID)
    else { throw AgentClientError.requestGone }
    try reply(to: pending, in: session, with: [
      "behavior": "allow", "updatedInput": Self.questionAnswers(pending.input, answers: answers),
    ])
  }

  func rejectQuestion(requestID: String, sessionID: String) async throws {
    guard let session = lock.withLock({ sessions[sessionID] }),
          let pending = session.takePermission(requestID)
    else { throw AgentClientError.requestGone }
    try reply(to: pending, in: session, with: [
      "behavior": "deny", "message": "The user declined to answer these questions.",
    ])
  }

  private func reply(
    to pending: LiveSession.PendingPermission, in session: LiveSession, with response: [String: Any]
  ) throws {
    let frame: [String: Any] = [
      "type": "control_response",
      "response": ["subtype": "success", "request_id": pending.controlRequestID, "response": response],
    ]
    guard let line = JSONObject.encode(frame) else {
      throw AgentClientError.transport(String(localized: "That reply couldn't be encoded."))
    }
    try session.process.writeLine(line)
  }

  func answerPermission(
    requestID: String,
    sessionID: String,
    decision: PermissionDecision,
    message: String?
  ) async throws {
    guard let session = lock.withLock({ sessions[sessionID] }),
          let pending = session.takePermission(requestID)
    else { throw AgentClientError.requestGone }

    var response: [String: Any]
    switch decision {
    case _ where pending.elicitation != nil:
      response = decision == .reject ? ["action": "decline"] : ["action": "accept", "content": [String: Any]()]
    case .once:
      response = ["behavior": "allow", "updatedInput": pending.input]
    case .always:
      response = [
        "behavior": "allow",
        "updatedInput": pending.input,
        "updatedPermissions": pending.sessionRules
      ]
    case .reject, .rejectAlways:
      response = ["behavior": "deny", "message": Self.denialMessage(saying: message)]
    }

    let frame: [String: Any] = [
      "type": "control_response",
      "response": [
        "subtype": "success",
        "request_id": pending.controlRequestID,
        "response": response
      ]
    ]
    guard let line = JSONObject.encode(frame) else {
      throw AgentClientError.transport(String(localized: "That reply couldn't be encoded."))
    }
    try session.process.writeLine(line)
  }

  static let planTool = "ExitPlanMode"

  static func planAnswers(launchedWith launch: AgentSessionOptions) -> [PlanAnswer] {
    let first: PlanAnswer = launch.permissionMode == bypassMode && !launch.readOnly ? .bypass : .useAuto
    return [first, .approveEdits, .keepPlanning]
  }

  func answerPlan(
    requestID: String,
    sessionID: String,
    decision: PlanDecision,
    feedback: String?
  ) async throws {
    guard let session = lock.withLock({ sessions[sessionID] }),
          let pending = session.takePermission(requestID)
    else { throw AgentClientError.requestGone }
    let mode = lock.withLock { wantedOptions[sessionID]?.permissionMode }
    lock.withLock { wantedOptions[sessionID]?.planMode = false }
    let response: [String: Any]
    switch decision {
    case .approved:
      response = [
        "behavior": "allow",
        "updatedInput": pending.input,
        "updatedPermissions": [[
          "type": "setMode", "mode": Self.cliMode(mode), "destination": "session",
        ]],
      ]
    case .cancelled:
      let words = feedback?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      response = [
        "behavior": "deny",
        "message": words.isEmpty
          ? "The user wants changes to this plan. Ask what to change."
          : "The user wants changes to this plan. In their words:\n\(words)",
      ]
      lock.withLock { wantedOptions[sessionID]?.planMode = true }
    case .abandoned:
      response = ["behavior": "deny", "message": "The user does not want this plan. Stop."]
    }
    let frame: [String: Any] = [
      "type": "control_response",
      "response": ["subtype": "success", "request_id": pending.controlRequestID, "response": response],
    ]
    guard let line = JSONObject.encode(frame) else {
      throw AgentClientError.transport(String(localized: "That reply couldn't be encoded."))
    }
    try session.process.writeLine(line)
    if decision == .abandoned { try await stop(sessionID: sessionID) }
  }

  static func sessionRules(
    suggestions: [[String: Any]],
    tool: String,
    input: [String: Any]
  ) -> [[String: Any]] {
    suggestions.filter { ($0["behavior"] as? String ?? "allow") == "allow" }
  }

  static func reach(of rules: [[String: Any]]) -> String? {
    let places = Set(rules.compactMap { $0["destination"] as? String })
    let rules = savePatterns(of: rules)
    guard !rules.isEmpty else { return nil }
    let what = rules.joined(separator: ", ")
    if places.contains("userSettings") { return String(localized: "to \(what) in every project") }
    if places.contains("projectSettings") || places.contains("localSettings") {
      return String(localized: "to \(what) in this project")
    }
    return String(localized: "to \(what) in this session")
  }

  static func savePatterns(of rules: [[String: Any]]) -> [String] {
    rules.flatMap { update -> [String] in
      switch update["type"] as? String {
      case "addRules":
        return ((update["rules"] as? [[String: Any]]) ?? []).compactMap { rule in
          guard let tool = rule["toolName"] as? String else { return nil }
          guard let content = rule["ruleContent"] as? String, !content.isEmpty else { return tool }
          return "\(tool)(\(content))"
        }
      case "addDirectories":
        return (update["directories"] as? [String]) ?? []
      case "setMode":
        return ["every edit"]
      default:
        return []
      }
    }
  }

  static func prompt(for pending: LiveSession.PendingPermission, toolCallID: String?) -> PermissionPrompt {
    if let elicitation = pending.elicitation { return elicitation }
    return PermissionPrompt(
      action: pending.toolName,
      resources: resources(forTool: pending.toolName, input: JSONObject(pending.input)),
      savePatterns: savePatterns(of: pending.sessionRules),
      toolCallID: toolCallID,
      offersAlways: !pending.sessionRules.isEmpty,
      alwaysReach: reach(of: pending.sessionRules)
    )
  }

  static func denialMessage(saying words: String?) -> String {
    guard let words = words?.trimmingCharacters(in: .whitespacesAndNewlines),
          !words.isEmpty
    else { return "The user did not allow this." }
    return "The user did not allow this. To tell you how to proceed, the user said:\n\(words)"
  }

  func events() -> AsyncStream<AgentEventEnvelope> {
    AsyncStream { continuation in
      lock.withLock { self.eventContinuation = continuation }
    }
  }

  func shutdown() async {
    let live = lock.withLock { Array(sessions.values) }
    for session in live {
      session.replaceIdleRelease(with: nil)
      session.readerTask?.cancel()
      session.process.closeInput()
      session.process.terminate()
    }
    lock.withLock { sessions.removeAll() }
  }

  func release(sessionID: String) async {
    lock.withLock { _ = wantedOptions.removeValue(forKey: sessionID) }
    endProcess(of: sessionID)
  }

  private func endProcess(of sessionID: String) {
    guard let session = lock.withLock({ sessions.removeValue(forKey: sessionID) }) else { return }
    session.replaceIdleRelease(with: nil)
    session.readerTask?.cancel()
    session.process.closeInput()
    session.process.terminate()
  }

  func chatTitle(sessionID: String, material: ChatNaming.Material) async -> String? {
    guard let executable = locate() else { return nil }
    let models = (try? await availableModels()) ?? []
    var arguments = [
      "--print", "--no-session-persistence", "--strict-mcp-config",
      "--setting-sources", "", "--settings", #"{"disableAllHooks":true}"#,
      "--tools", "", "--system-prompt", ChatNaming.instruction, "--output-format", "text",
    ]
    if let small = models.first(where: { $0.selection.modelID.contains("haiku") }) {
      arguments += ["--model", small.selection.modelID]
    } else if let usual = models.first(where: \.isDefault) {
      arguments += Self.effortArguments(AskBolttyConfiguration.fastestEffort(usual.effortOptions))
    }
    let answer = await OneShotCommand.run(
      executable, arguments,
      deadline: ChatNaming.askDeadline,
      input: ChatNaming.conversation(material),
      directory: ChatNaming.workingDirectory()
    )
    guard let answer, answer.exitCode == 0 else { return nil }
    return answer.output
  }

  private func locate() -> String? {
    executableOverride ?? JSONLineProcess.locate(provider.program)
  }

  private func version() async -> String? {
    guard let executable = locate(),
          let answer = await OneShotCommand.run(
            executable, ["--version"], deadline: OneShotCommand.versionDeadline
          )
    else { return nil }
    return answer.output
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .components(separatedBy: .newlines).first
  }

  private func requireSession(_ sessionID: String) async throws -> LiveSession {
    if let session = lock.withLock({ sessions[sessionID] }), session.process.isRunning {
      return session
    }
    guard let directory = ClaudeCodeTranscript.locate(sessionID: sessionID)?.directory else {
      throw AgentClientError.sessionNotFound
    }
    let options = lock.withLock { wantedOptions[sessionID] } ?? AgentSessionOptions(directory: directory)
    return try await startSession(id: sessionID, options: options, resuming: true)
  }

  @discardableResult
  private func startSession(
    id: String,
    options: AgentSessionOptions,
    resuming: Bool
  ) async throws -> LiveSession {
    guard let executable = locate() else { throw AgentClientError.notInstalled }
    let directory = options.directory
    lock.withLock { wantedOptions[id] = options }

    var arguments = Self.sessionArguments(id: id, options: options, resuming: resuming)
    if !resuming, let fork = options.forkFrom {
      arguments = Self.forkArguments(
        arguments, id: id, from: fork.sessionID,
        at: fork.messageID.flatMap { ClaudeCodeTranscript.forkAnchor(sessionID: fork.sessionID, through: $0) })
    }

    let process = JSONLineProcess(
      executable: executable,
      arguments: arguments,
      directory: directory,
      category: "claude-code"
    )
    let session = LiveSession(id: id, options: options, process: process)
    process.onExit = { [weak self, weak session] status, stderr in
      guard let self, let session else { return }
      session.failPending(AgentClientError.processExited(status))
      if session.executionState.blocksSending {
        emit(.sessionFailed(
          sessionID: id,
          failure: MessageFailure(
            name: "ProcessExited",
            message: stderr.isEmpty ? String(localized: "Claude Code stopped (status \(status)).") : stderr
          )
        ))
      }
      session.executionState = .idle
      if session.backgroundTaskCount > 0 {
        session.backgroundTaskCount = 0
        emit(.backgroundWork(sessionID: id, tasks: []))
      }
      self.forget(session)
    }

    try process.start()
    lock.withLock { sessions[id] = session }
    releaseWhenIdle(session)
    session.readerTask = Task { [weak self] in
      for await line in process.lines {
        guard let self else { return }
        handle(line: line, in: session)
      }
    }
    do {
      _ = try await session.sendControl(["subtype": "initialize", "hooks": NSNull()], timeout: 30)
    } catch {
      guard process.isRunning else {
        forget(session)
        throw AgentClientError.serverStartFailed(process.exitDetail)
      }
      log.debug("claude handshake unanswered: \(String(describing: error), privacy: .public)")
    }
    return session
  }

  private func forget(_ session: LiveSession) {
    lock.withLock {
      if sessions[session.id] === session { sessions.removeValue(forKey: session.id) }
    }
  }

  func usageLimits() async -> AgentUsage? {
    guard let response = await throwawayControl(subtype: "get_usage") else { return nil }
    return AgentUsage.claudeCode(response)
  }

  static let throwawayArguments = [
    "--print", "--output-format", "stream-json", "--input-format", "stream-json", "--verbose",
    "--strict-mcp-config", "--settings", #"{"disableAllHooks":true}"#,
  ]

  private func handshake() async -> JSONObject? {
    if let cached = lock.withLock({ cachedHandshake }) { return cached }
    guard let response = await throwawayControl(subtype: nil) else { return nil }
    lock.withLock { cachedHandshake = response }
    return response
  }

  static let commandListLifetime: TimeInterval = 300

  func commands(folder: String) async -> [AgentCommand] {
    if folder == NSHomeDirectory() { return Self.commands(in: await handshake()) }
    if let cached = lock.withLock({ cachedCommands[folder] }),
       Date().timeIntervalSince(cached.read) < Self.commandListLifetime {
      return cached.commands
    }
    guard let response = await throwawayControl(subtype: nil, directory: folder) else {
      return Self.commands(in: await handshake())
    }
    let found = Self.commands(in: response)
    lock.withLock { cachedCommands[folder] = (Date(), found) }
    return found
  }

  static func commands(in handshake: JSONObject?) -> [AgentCommand] {
    guard let handshake else { return [] }
    var seen = Set<String>()
    return handshake.array("commands").compactMap { command in
      guard command.bool("builtin") != true, let name = command.string("name"),
            !name.isEmpty, !name.hasPrefix("_"), seen.insert(name).inserted
      else { return nil }
      let hint = command.string("argumentHint")?.trimmingCharacters(in: .whitespaces)
      return AgentCommand(
        name: name,
        summary: summary(command.string("description") ?? ""),
        argumentHint: hint?.isEmpty == false ? hint : nil)
    }
  }

  static func summary(_ description: String) -> String {
    var text = description.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.hasPrefix("("), let close = text.firstIndex(of: ")") {
      text = String(text[text.index(after: close)...]).trimmingCharacters(in: .whitespaces)
    }
    for source in [" (user)", " (project)", " (plugin)", " (bundled)"] where text.hasSuffix(source) {
      text = String(text.dropLast(source.count))
    }
    return text
  }

  private func throwawayControl(
    subtype: String?, directory: String = NSHomeDirectory(),
    arguments extra: [String] = [], parameters: [String: Any] = [:]
  ) async -> JSONObject? {
    guard let executable = locate() else { return nil }
    let process = JSONLineProcess(
      executable: executable,
      arguments: Self.throwawayArguments + extra,
      directory: directory,
      category: "claude-code-probe"
    )
    guard (try? process.start()) != nil else { return nil }
    let deadline = throwawayDeadline
    let watchdog = Task {
      try? await Task.sleep(nanoseconds: UInt64(deadline * 1_000_000_000))
      guard !Task.isCancelled else { return }
      process.terminate()
    }
    defer {
      watchdog.cancel()
      process.closeInput()
      process.terminate()
    }
    guard let line = JSONObject.encode([
      "type": "control_request",
      "request_id": "boltty_probe",
      "request": ["subtype": "initialize", "hooks": NSNull()]
    ]), (try? process.writeLine(line)) != nil else { return nil }
    let wanted = subtype.map { _ in "boltty_follow_up" } ?? "boltty_probe"
    if let subtype {
      guard let follow = JSONObject.encode([
        "type": "control_request",
        "request_id": wanted,
        "request": parameters.merging(["subtype": subtype]) { _, new in new }
      ]), (try? process.writeLine(follow)) != nil else { return nil }
    }

    for await raw in process.lines {
      guard let frame = JSONObject(line: raw), frame.string("type") == "control_response",
            let envelope = frame.object("response"),
            envelope.string("request_id") == wanted
      else { continue }
      guard let response = envelope.object("response") else { return nil }
      return response
    }
    return nil
  }

  func previewUndo(sessionID: String, question: Int, directory: String) async throws -> FileUndo {
    try await rewind(sessionID: sessionID, question: question, directory: directory, dryRun: true)
  }

  func undo(sessionID: String, question: Int, directory: String) async throws -> FileUndo {
    try await rewind(sessionID: sessionID, question: question, directory: directory, dryRun: false)
  }

  func stopBackgroundWork(_ taskIDs: [String], sessionID: String) async throws {
    guard let live = lock.withLock({ sessions[sessionID] }), live.process.isRunning else { return }
    for task in taskIDs {
      _ = try await live.sendControl(["subtype": "stop_task", "task_id": task], timeout: 10)
    }
  }

  static func backgroundTask(_ task: JSONObject) -> BackgroundTask? {
    guard let id = task.string("task_id") else { return nil }
    let kind: BackgroundTask.Kind = switch task.string("task_type") {
    case "local_bash": .command
    case "local_agent", "remote_agent": .agent
    default: .other
    }
    return BackgroundTask(id: id, kind: kind, summary: task.string("description") ?? "")
  }

  private func rewind(sessionID: String, question: Int, directory: String, dryRun: Bool) async throws -> FileUndo {
    guard let record = ClaudeCodeTranscript.questionRecord(sessionID: sessionID, index: question) else {
      throw AgentClientError.transport(String(localized: "Claude Code has no record of that request."))
    }
    let parameters: [String: Any] = ["user_message_id": record, "dry_run": dryRun]
    let response: JSONObject?
    if let live = lock.withLock({ sessions[sessionID] }), live.process.isRunning {
      response = try? await live.sendControl(parameters.merging(["subtype": "rewind_files"]) { _, new in new }, timeout: 30)
    } else {
      response = await throwawayControl(
        subtype: "rewind_files", directory: directory, arguments: ["--resume", sessionID], parameters: parameters)
    }
    guard let response, response.bool("canRewind") != false else {
      throw AgentClientError.transport(response?.string("error") ?? String(localized: "Claude Code can't undo that."))
    }
    return FileUndo(
      files: response.raw["filesChanged"] as? [String] ?? [],
      insertions: response.int("insertions"),
      deletions: response.int("deletions"))
  }

  private func handle(line: String, in session: LiveSession) {
    guard let frame = JSONObject(line: line) else { return }
    switch frame.string("type") {
    case "control_response":
      session.resolveControl(frame)

    case "control_request":
      handleControlRequest(frame, in: session)

    case "control_cancel_request":
      guard let requestID = frame.string("request_id"),
            session.takePermission(requestID) != nil
      else { return }
      emit(.interactionResolved(sessionID: session.id, requestID: requestID, resolution: .expired))

    case "stream_event":
      guard frame.string("parent_tool_use_id") == nil else { return }
      handleStreamEvent(frame, in: session)

    case "assistant":
      handleAssistant(frame, in: session)

    case "user":
      handleToolResult(frame, in: session)

    case "result":
      handleResult(frame, in: session)

    case "rate_limit_event":
      if let info = frame.object("rate_limit_info"), let hit = RateLimitHit.claudeCode(info) {
        session.rateLimitHit = hit
      }

    case "system":
      switch frame.string("subtype") {
      case "compact_boundary":
        emitCompaction(frame.object("compact_metadata"), in: session)
      case "init" where session.executionState != .working:
        session.executionState = .working
        emit(.executionStateChanged(sessionID: session.id, state: .working))
      case "task_progress", "task_notification":
        handleTask(frame, in: session)
      case "task_summary":
        guard let detail = frame.string("detail"), !detail.isEmpty, session.executionState.blocksSending else { return }
        emit(.note(sessionID: session.id, note: AgentNote(kind: .status, text: detail)))
      case "background_tasks_changed":
        let tasks = frame.array("tasks").compactMap(Self.backgroundTask)
        session.backgroundTaskCount = frame.array("tasks").count
        emit(.backgroundWork(sessionID: session.id, tasks: tasks))
        releaseWhenIdle(session)
      default:
        break
      }

    default:
      break
    }
  }

  private func handleControlRequest(_ frame: JSONObject, in session: LiveSession) {
    guard let requestID = frame.string("request_id"),
          let request = frame.object("request")
    else { return }

    let elicitation = request.string("subtype") == "elicitation"
      ? PermissionPrompt.elicitation(
        server: request.string("display_name") ?? request.string("mcp_server_name") ?? "MCP",
        mode: request.string("mode"), message: request.string("message"),
        schema: request.object("requested_schema"), toolCallID: nil)
      : nil
    let asksForTool = request.string("subtype") == "can_use_tool"
    guard let toolName = asksForTool ? request.string("tool_name") : elicitation?.action
    else {
      let refusal: [String: Any] = [
        "type": "control_response",
        "response": [
          "subtype": "error",
          "request_id": requestID,
          "error": "Boltty does not implement this request."
        ]
      ]
      if let line = JSONObject.encode(refusal) { try? session.process.writeLine(line) }
      return
    }

    let pending = LiveSession.PendingPermission(
      controlRequestID: requestID,
      toolName: toolName,
      input: (request["input"] as? [String: Any]) ?? [:],
      suggestions: (request["permission_suggestions"] as? [[String: Any]]) ?? [],
      elicitation: elicitation
    )
    session.rememberPermission(pending)
    let conversationID = lock.withLock { conversationResolver }?(session.id) ?? UUID()
    if asksForTool, toolName == Self.planTool {
      session.executionState = .waiting
      let markdown = pending.input["plan"] as? String ?? ""
      emit(.interactionAsked(PendingInteraction(
        id: requestID,
        conversationID: conversationID,
        remoteSessionID: session.id,
        kind: .plan(PlanPrompt(
          markdown: markdown, toolCallID: request.string("tool_use_id"),
          answers: Self.planAnswers(launchedWith: session.options)
        ))
      )))
      return
    }
    if asksForTool, toolName == Self.questionTool {
      session.executionState = .waiting
      emit(.interactionAsked(PendingInteraction(
        id: requestID,
        conversationID: conversationID,
        remoteSessionID: session.id,
        kind: .question(Self.questionPrompt(pending.input, toolCallID: request.string("tool_use_id")))
      )))
      return
    }
    let prompt = Self.prompt(for: pending, toolCallID: request.string("tool_use_id"))
    session.executionState = .waiting
    emit(.interactionAsked(PendingInteraction(
      id: requestID,
      conversationID: conversationID,
      remoteSessionID: session.id,
      kind: .permission(prompt)
    )))
  }

  private func handleStreamEvent(_ frame: JSONObject, in session: LiveSession) {
    guard let event = frame.object("event") else { return }
    switch event.string("type") {
    case "message_start":
      guard let message = event.object("message"), let id = message.string("id") else { return }
      session.currentMessageID = id
      emit(.messageUpdated(
        sessionID: session.id,
        message: ConversationMessage(id: id, role: .agent, createdAt: Date())
      ))

    case "content_block_start":
      guard let messageID = session.currentMessageID,
            let index = event.int("index"),
            let block = event.object("content_block")
      else { return }
      let partID = "\(messageID)#\(index)"
      switch block.string("type") {
      case "text":
        emit(.partUpdated(
          sessionID: session.id,
          messageID: messageID,
          part: .text(TextPart(id: partID, kind: .text, text: block.string("text") ?? ""))
        ))
      case "thinking":
        emit(.partUpdated(
          sessionID: session.id,
          messageID: messageID,
          part: .reasoning(
            TextPart(id: partID, kind: .reasoning, text: block.string("thinking") ?? "")
          )
        ))
      default:
        break
      }

    case "content_block_delta":
      guard let messageID = session.currentMessageID,
            let index = event.int("index"),
            let delta = event.object("delta")
      else { return }
      let partID = "\(messageID)#\(index)"
      if let text = delta.string("text") {
        emit(.partDelta(
          sessionID: session.id, messageID: messageID, partID: partID, kind: .text, delta: text
        ))
      } else if let thinking = delta.string("thinking") {
        emit(.partDelta(
          sessionID: session.id, messageID: messageID, partID: partID,
          kind: .reasoning, delta: thinking
        ))
      }

    default:
      break
    }
  }

  private func handleAssistant(_ frame: JSONObject, in session: LiveSession) {
    guard let message = frame.object("message"), let messageID = message.string("id") else { return }
    if let parent = frame.string("parent_tool_use_id") {
      let steps = message.array("content").filter { $0.string("type") == "tool_use" }.compactMap(ClaudeCodeFrames.step)
      let words = ClaudeCodeFrames.words(of: message)
      guard !steps.isEmpty || words != nil else { return }
      let run = session.subagent(parent) { run in
        run.steps += steps
        if let words { run.result = words }
      }
      emitSubagent(parent, run: run, state: nil, in: session)
      return
    }
    session.currentMessageID = messageID
    for block in message.array("content") where block.string("type") == "tool_use" {
      guard let toolID = block.string("id"),
            let part = ClaudeCodeFrames.toolUse(block, state: .running, at: Date(), planAsText: false)
      else { continue }
      session.rememberTool(toolID, in: messageID)
      emit(.partUpdated(sessionID: session.id, messageID: messageID, part: part))
    }
  }

  private func handleToolResult(_ frame: JSONObject, in session: LiveSession) {
    guard frame.string("parent_tool_use_id") == nil, let message = frame.object("message") else { return }
    let meta = frame.object("tool_use_result")
    for block in message.array("content") where block.string("type") == "tool_result" {
      guard let result = ClaudeCodeFrames.toolResult(block, meta: meta, at: Date()),
            let messageID = session.home(ofTool: result.id) ?? session.currentMessageID
      else { continue }
      emit(.partUpdated(sessionID: session.id, messageID: messageID, part: .activity(result)))
    }
  }

  private func handleTask(_ frame: JSONObject, in session: LiveSession) {
    guard let toolID = frame.string("tool_use_id") else { return }
    switch frame.string("subtype") {
    case "task_progress":
      let doing = frame.string("description")
      emitSubagent(toolID, run: session.subagent(toolID) { $0.doing = doing }, state: .running, in: session)
    case "task_notification":
      let report = frame.bool("summary_is_report") == true ? frame.string("summary") : nil
      let run = session.subagent(toolID) { run in
        run.doing = nil
        if run.result == nil { run.result = report }
      }
      emitSubagent(toolID, run: run, state: ClaudeCodeFrames.taskEnd(frame.string("status")), in: session)
    default:
      break
    }
  }

  private func emitSubagent(_ toolID: String, run: SubagentRun, state: AgentActivity.State?, in session: LiveSession) {
    guard let messageID = session.home(ofTool: toolID) else { return }
    if let state, state != .running { session.endSubagent(toolID, as: state) }
    var activity = AgentActivity(id: toolID, name: "", state: session.subagentState(toolID), subagent: run)
    if let state, state != .running { activity.endedAt = Date() }
    emit(.partUpdated(sessionID: session.id, messageID: messageID, part: .activity(activity)))
  }

  private func handleResult(_ frame: JSONObject, in session: LiveSession) {
    if let messageID = session.currentMessageID {
      emit(.messageUpdated(
        sessionID: session.id,
        message: ConversationMessage(
          id: messageID, role: .agent, createdAt: Date(), completedAt: Date()
        )
      ))
    }
    session.currentMessageID = nil
    if let hit = session.rateLimitHit {
      session.rateLimitHit = nil
      failForRateLimit(hit, detail: frame.string("result"), in: session)
      return
    }
    if frame.bool("is_error") == true {
      emit(.sessionFailed(
        sessionID: session.id,
        failure: MessageFailure(
          name: frame.string("subtype") ?? "Error",
          message: frame.string("result") ?? String(localized: "That turn ended with an error.")
        )
      ))
    }
    session.executionState = .idle
    emit(.executionStateChanged(sessionID: session.id, state: .idle))
  }

  private func failForRateLimit(_ hit: RateLimitHit, detail: String?, in session: LiveSession) {
    let messageID = "rate-limit-\(UUID().uuidString)"
    emit(.messageUpdated(
      sessionID: session.id,
      message: ConversationMessage(
        id: messageID, role: .agent, createdAt: Date(), completedAt: Date())
    ))
    emit(.sessionFailed(
      sessionID: session.id,
      failure: MessageFailure(
        name: "rate_limit_event",
        message: detail ?? String(localized: "The plan's limit refused this turn."),
        rateLimit: hit
      )
    ))
    session.executionState = .rateLimited
    emit(.executionStateChanged(sessionID: session.id, state: .rateLimited))
  }

  private func emitCompaction(_ metadata: JSONObject?, in session: LiveSession) {
    let messageID = "compact-\(UUID().uuidString)"
    emit(.messageUpdated(
      sessionID: session.id,
      message: ConversationMessage(
        id: messageID, role: .agent, createdAt: Date(), completedAt: Date())
    ))
    emit(.partUpdated(
      sessionID: session.id, messageID: messageID,
      part: .activity(AgentCompaction.activity(
        id: "\(messageID)-row",
        before: metadata?.int("pre_tokens"),
        after: metadata?.int("post_tokens")))
    ))
  }

  private func emit(_ event: AgentEvent) {
    let continuation = lock.withLock { eventContinuation }
    continuation?.yield(AgentEventEnvelope(providerID: provider.rawValue, event: event))
    if case let .executionStateChanged(sessionID, _) = event,
       let session = lock.withLock({ sessions[sessionID] }) {
      releaseWhenIdle(session)
    }
  }

  private func releaseWhenIdle(_ session: LiveSession) {
    guard session.isAtRest else {
      session.replaceIdleRelease(with: nil)
      return
    }
    let delay = idleReleaseDelay
    session.replaceIdleRelease(with: Task { [weak self, weak session] in
      try? await Task.sleep(for: .seconds(delay))
      guard !Task.isCancelled, let self, let session, session.isAtRest,
            self.lock.withLock({ self.sessions[session.id] === session })
      else { return }
      self.log.debug("letting the idle process of \(session.id, privacy: .public) go")
      self.endProcess(of: session.id)
    })
  }

  func fullOutput(ofTool toolID: String, sessionID: String) async -> String? {
    await Task.detached {
      ClaudeCodeTranscript.locate(sessionID: sessionID).flatMap { ClaudeCodeFrames.output(ofTool: toolID, in: $0.url) }
    }.value
  }

  static func resources(forTool tool: String, input: JSONObject) -> [String] {
    switch tool {
    case "Bash", "BashOutput":
      return [input.string("command") ?? ""].filter { !$0.isEmpty }
    case "Read", "Write", "Edit", "NotebookEdit":
      return [input.string("file_path") ?? input.string("path") ?? ""].filter { !$0.isEmpty }
    case "WebFetch":
      return [input.string("url") ?? ""].filter { !$0.isEmpty }
    default:
      return [input.rendered("command") ?? input.rendered("file_path") ?? ""]
        .filter { !$0.isEmpty }
    }
  }

  static func summary(forTool tool: String, input: JSONObject) -> String? {
    if let description = input.string("description") { return description }
    if tool == questionTool {
      let asked = input.array("questions").compactMap { $0.string("question") }
      return asked.isEmpty ? nil : asked.joined(separator: " · ")
    }
    let resources = resources(forTool: tool, input: input)
    guard let first = resources.first, !first.isEmpty else { return nil }
    return "\(tool) \((first as NSString).lastPathComponent)"
  }

  static func files(forTool tool: String, input: JSONObject) -> [String] {
    guard let path = input.string("file_path") ?? input.string("path") else { return [] }
    return [path]
  }

  static func imageBlock(for attachment: OutgoingAttachment) -> [String: Any]? {
    let mime = attachment.mimeType ?? MIMEType.guess(for: attachment.url) ?? ""
    guard mime.hasPrefix("image/"), let data = try? Data(contentsOf: attachment.url) else {
      return nil
    }
    return [
      "type": "image",
      "source": [
        "type": "base64",
        "media_type": mime,
        "data": data.base64EncodedString()
      ]
    ]
  }
}
