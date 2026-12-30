import Foundation
import os

final class GrokAccounts: AgentClient, @unchecked Sendable {
  static let cursor = AgentAccount.ID(rawValue: "cursor")
  static let xai = AgentAccount.ID(rawValue: "xai")
  static let storageKey = "boltty.grokAccount"
  static let updateInterval: TimeInterval = 24 * 60 * 60

  let provider = AgentId.grok

  private let clients: [AgentAccount.ID: AgentClient]
  private let defaults: UserDefaults
  private let sessionsRoot: URL
  private let cursorIsSignedIn: @Sendable () -> Bool
  private let commandIsUnified: @Sendable () async -> Bool
  private let update: @Sendable () async -> Void
  private let lock = NSLock()
  private var owners: [String: AgentAccount.ID] = [:]
  private var ownersAreRead = false
  private var updatedAt: Date?

  init(
    cursor: AgentClient = ACPClient(agent: .grok),
    xai: AgentClient = ACPClient(agent: .grokXAI),
    defaults: UserDefaults = .standard,
    sessionsRoot: URL = GrokXAI.root.appendingPathComponent("sessions"),
    cursorIsSignedIn: @escaping @Sendable () -> Bool = { GrokAccounts.isSignedIntoCursor() },
    commandIsUnified: @escaping @Sendable () async -> Bool = GrokXAI.commandIsUnified,
    update: @escaping @Sendable () async -> Void = GrokXAI.update
  ) {
    clients = [Self.cursor: cursor, Self.xai: xai]
    self.defaults = defaults
    self.sessionsRoot = sessionsRoot
    self.cursorIsSignedIn = cursorIsSignedIn
    self.commandIsUnified = commandIsUnified
    self.update = update
  }

  static func chosen(in defaults: UserDefaults) -> AgentAccount.ID {
    defaults.string(forKey: storageKey) == xai.rawValue ? xai : cursor
  }

  var account: AgentAccount.ID? { Self.chosen(in: defaults) }

  private var chosen: AgentClient { client(Self.chosen(in: defaults)) }

  private func client(_ account: AgentAccount.ID) -> AgentClient { clients[account] ?? clients[Self.cursor]! }

  private func owner(of sessionID: String) -> AgentClient { client(account(of: sessionID) ?? Self.cursor) }

  func serving(_ sessionID: String) -> AgentClient { owner(of: sessionID) }

  var signInCommand: String? { chosen.signInCommand }

  func account(of sessionID: String) -> AgentAccount.ID? {
    let (known, areRead) = lock.withLock { (owners[sessionID], ownersAreRead) }
    if let known { return known }
    let recorded = !areRead && GrokChatHistoryTranscript.locate(sessionID: sessionID, in: sessionsRoot) != nil
    let owner = recorded ? Self.xai : Self.cursor
    lock.withLock { owners[sessionID] = owner }
    return owner
  }

  /// Read once, off the main actor, so that asking whose a chat is reads no disk there.
  private func readOwners() {
    guard !lock.withLock({ ownersAreRead }) else { return }
    let recorded = GrokChatHistoryTranscript.sessionIDs(in: sessionsRoot)
    lock.withLock {
      for id in recorded where owners[id] == nil { owners[id] = Self.xai }
      ownersAreRead = true
    }
  }

  func choose(account: AgentAccount.ID) {
    if account == Self.xai {
      defaults.set(account.rawValue, forKey: Self.storageKey)
    } else {
      defaults.removeObject(forKey: Self.storageKey)
    }
  }

  func accounts() async -> [AgentAccount] {
    let chosen = Self.chosen(in: defaults)
    let isUnified = await commandIsUnified()
    guard isUnified || chosen == Self.xai else { return [] }
    async let cursorUsage = isUnified ? limits(of: Self.cursor) : nil
    async let xaiState = state(ofXAI: client(Self.xai).probe())
    let state = await xaiState
    let cursorLimits = await cursorUsage
    let xaiUsage = state == .ready ? await limits(of: Self.xai) : nil
    return [
      AgentAccount(
        id: Self.xai, name: "xAI", serves: "SuperGrok, X Premium", state: state, usage: xaiUsage,
        isChosen: chosen == Self.xai),
      AgentAccount(
        id: Self.cursor, name: "Cursor", state: stateOfCursor(isUnified: isUnified, answers: cursorLimits != nil), usage: cursorLimits,
        isChosen: chosen == Self.cursor),
    ]
  }

  private func limits(of account: AgentAccount.ID) async -> AgentUsage? {
    await ConversationEngine.usageLimits(from: client(account), within: ConversationEngine.usageReadDeadline)
  }

  private func state(ofXAI availability: AgentAvailability) -> AgentAccount.State {
    switch availability {
    case .available: .ready
    case .notInstalled: .notInstalled(GrokXAI.recipe)
    case .needsLogin: .signedOut(command: GrokXAI.signInCommand)
    case .unavailable(let why): .unavailable(why)
    }
  }

  private func stateOfCursor(isUnified: Bool, answers: Bool) -> AgentAccount.State {
    guard isUnified else {
      return .unavailable(String(
        localized: "account.grok.needsNewer", defaultValue: "Needs Grok 2 or later",
        comment: "Under the Cursor account in Settings while the installed Grok is an earlier one"))
    }
    return answers || cursorIsSignedIn() ? .ready : .signedOut(command: AgentId.grok.signInCommand ?? "")
  }

  static func isSignedIntoCursor(
    login: URL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".grok/auth.json")
  ) -> Bool {
    guard let data = try? Data(contentsOf: login),
          let logins = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return false }
    return logins.keys.contains { $0.hasPrefix("cursor") }
  }

  var capabilities: AgentCapabilities { chosen.capabilities }

  func probe() async -> AgentAvailability {
    readOwners()
    if account == Self.xai { updateIfDue() }
    return await chosen.probe()
  }

  private func updateIfDue(now: Date = Date()) {
    let isDue = lock.withLock {
      guard updatedAt.map({ now.timeIntervalSince($0) >= Self.updateInterval }) ?? true else { return false }
      updatedAt = now
      return true
    }
    if isDue { Task.detached(priority: .utility) { [update] in await update() } }
  }

  func availableModels() async throws -> [AgentModelOption] {
    try await chosen.availableModels()
  }

  func createSession(id: String, options: AgentSessionOptions) async throws -> RemoteSessionInfo {
    let account = Self.chosen(in: defaults)
    let info = try await client(account).createSession(id: id, options: options)
    lock.withLock { owners[info.id] = account }
    return info
  }

  func prepareSession(_ id: String, options: AgentSessionOptions) async throws {
    try await owner(of: id).prepareSession(id, options: options)
  }

  func loadSession(id: String) async throws -> RemoteSessionSnapshot { try await owner(of: id).loadSession(id: id) }

  func send(
    messageID: String, text: String, attachments: [OutgoingAttachment], to sessionID: String
  ) async throws {
    try await owner(of: sessionID).send(messageID: messageID, text: text, attachments: attachments, to: sessionID)
  }

  func messageExists(id: String, in sessionID: String) async throws -> Bool {
    try await owner(of: sessionID).messageExists(id: id, in: sessionID)
  }

  func stop(sessionID: String) async throws { try await owner(of: sessionID).stop(sessionID: sessionID) }

  func answerQuestion(requestID: String, sessionID: String, answers: [[String]]) async throws {
    try await owner(of: sessionID).answerQuestion(requestID: requestID, sessionID: sessionID, answers: answers)
  }

  func rejectQuestion(requestID: String, sessionID: String) async throws {
    try await owner(of: sessionID).rejectQuestion(requestID: requestID, sessionID: sessionID)
  }

  func answerPermission(
    requestID: String, sessionID: String, decision: PermissionDecision, message: String?
  ) async throws {
    try await owner(of: sessionID).answerPermission(
      requestID: requestID, sessionID: sessionID, decision: decision, message: message)
  }

  func answerPlan(requestID: String, sessionID: String, decision: PlanDecision, feedback: String?) async throws {
    try await owner(of: sessionID).answerPlan(
      requestID: requestID, sessionID: sessionID, decision: decision, feedback: feedback)
  }

  func setPermissionMode(_ mode: String?, sessionID: String) async throws {
    try await owner(of: sessionID).setPermissionMode(mode, sessionID: sessionID)
  }

  func usageLimits() async -> AgentUsage? { await chosen.usageLimits() }

  func contextUsage(sessionID: String) async -> AgentContextUsage? {
    await owner(of: sessionID).contextUsage(sessionID: sessionID)
  }

  func commands(folder: String) async -> [AgentCommand] { await chosen.commands(folder: folder) }

  func chatTitle(sessionID: String, material: ChatNaming.Material) async -> String? {
    await owner(of: sessionID).chatTitle(sessionID: sessionID, material: material)
  }

  func setConversationResolver(_ resolve: @escaping @Sendable (String) -> UUID?) {
    for client in clients.values { client.setConversationResolver(resolve) }
  }

  func release(sessionID: String) async { await owner(of: sessionID).release(sessionID: sessionID) }

  func restartIdleProcess() async {
    for client in clients.values { await client.restartIdleProcess() }
  }

  func shutdown() async {
    for client in clients.values { await client.shutdown() }
  }

  func events() -> AsyncStream<AgentEventEnvelope> {
    let streams = clients.map { ($0.key, $0.value.events()) }
    return AsyncStream { continuation in
      let readers = streams.map { account, stream in
        Task { [weak self] in
          for await envelope in stream {
            if case .connection(.offline) = envelope.event, self?.account != account { continue }
            continuation.yield(envelope)
          }
        }
      }
      continuation.onTermination = { _ in readers.forEach { $0.cancel() } }
    }
  }
}

enum GrokXAI {
  static let log = Logger(subsystem: "com.boltty", category: "grok-xai")

  static var root: URL { URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".grok-classic") }

  static var environment: [String: String] { ["GROK_HOME": root.path] }

  static var signInCommand: String {
    let program = executable() ?? root.appendingPathComponent("bin/grok").path
    let home = NSHomeDirectory()
    let short = program.hasPrefix(home) ? "~" + program.dropFirst(home.count) : program
    return "GROK_HOME=~/.grok-classic \(short) login --oauth"
  }

  /// A home of its own, and a PATH the script finds no folder to link `grok` into.
  static var recipe: AgentInstaller.Recipe {
    var recipe = AgentInstaller.grok
    recipe.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
    return recipe
  }

  /// Its own updater writes to `bin`, the installer to `.grok/bin`: the first is the newer.
  static func executable(in root: URL = root) -> String? {
    ["bin/grok", ".grok/bin/grok"].map { root.appendingPathComponent($0).path }
      .first { FileManager.default.isExecutableFile(atPath: $0) }
  }

  static func isSignedIn(in root: URL = root) -> Bool {
    guard let data = try? Data(contentsOf: root.appendingPathComponent("auth.json")),
          let logins = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return false }
    return !logins.isEmpty
  }

  static func availability(_ executable: String) async -> AgentAvailability {
    guard isSignedIn() else {
      return .needsLogin(String(localized: "Signed out"))
    }
    let version = await version(of: executable)
    return version.map { .available(version: $0) } ?? .unavailable(AgentAvailability.silent("Grok"))
  }

  static func version(of executable: String) async -> String? {
    guard let answer = await OneShotCommand.run(
      executable, ["--version"], deadline: OneShotCommand.versionDeadline), answer.exitCode == 0
    else { return nil }
    return answer.output.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines).first
  }

  static func isUnified(version: String?) -> Bool {
    guard let number = version?.split(separator: " ").first(where: { $0.first?.isNumber == true }),
          let major = number.split(separator: ".").first.flatMap({ Int($0) })
    else { return false }
    return major >= 2
  }

  static func commandIsUnified() async -> Bool {
    guard let executable = await JSONLineProcess.locate(AgentId.grok.program) else { return false }
    return isUnified(version: await version(of: executable))
  }

  static func update() async {
    guard let executable = executable(),
          let answer = await OneShotCommand.run(
            executable, ["update", "--check", "--json"], deadline: 30, environment: environment),
          let state = JSONObject(line: answer.output),
          state.bool("updateAvailable") == true, state.bool("autoUpdate") != false
    else { return }
    let done = await OneShotCommand.run(
      executable, ["update"], deadline: AgentInstaller.deadline, environment: environment)
    log.notice("grok for xAI updated: exit \(done?.exitCode ?? -1, privacy: .public)")
  }
}

extension ACPAgent {
  static let grokXAI: ACPAgent = {
    var agent = ACPAgent.grok
    let sessions = GrokXAI.root.appendingPathComponent("sessions")
    let host = GrokXAI.root.appendingPathComponent("agent-host/sessions")
    agent.capabilities.insert(.reasoningEffort)
    agent.effortConfigID = "reasoning_effort"
    agent.executable = { GrokXAI.executable() }
    agent.environment = GrokXAI.environment
    agent.signInCommand = { GrokXAI.signInCommand }
    agent.history = { try GrokChatHistoryTranscript.transcript(sessionID: $0, in: sessions, host: host) }
    agent.recordedName = { GrokChatHistoryTranscript.recordedName(sessionID: $0, in: sessions, host: host) }
    agent.reads = Reads(availability: GrokXAI.availability)
    return agent
  }()
}
