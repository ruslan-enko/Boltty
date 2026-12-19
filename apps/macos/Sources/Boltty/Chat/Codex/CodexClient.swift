import Foundation
import os

final class CodexClient: AgentClient, @unchecked Sendable {
  let provider = AgentId.codex

  let capabilities: AgentCapabilities = [
    .modelSelection, .modelSwitching, .attachments, .images,
    .interrupt, .workingDirectory, .reasoningEffort,
    .usageLimits,
    .contextUsage, .compaction, .steering, .folderMoving, .commands, .planMode,
    .forking, .backgroundStop,
  ]

  private let log = Logger(subsystem: "com.boltty", category: "codex-client")
  private let lock = NSLock()

  private var process: JSONRPCPeer?
  private var startTask: Task<JSONRPCPeer, Error>?
  private var threads: [String: ThreadState] = [:]
  private var contextByThread: [String: AgentContextUsage] = [:]
  private var limitHits: [String: RateLimitHit] = [:]
  private var liveOutput: [String: (text: String, shownAt: Date)] = [:]
  private static let liveOutputBytes = 32_000
  private static let liveOutputInterval: TimeInterval = 0.25
  private var replySegment: [String: String] = [:]
  private var partHome: [String: String] = [:]
  private var subagents: [String: Subagent] = [:]
  private var backgroundTerminals: [String: [BackgroundTask]] = [:]

  private struct Subagent {
    let parentThreadID: String
    let messageID: String
    let activityID: String
    var run = SubagentRun()
    var state: AgentActivity.State = .running
  }
  private var approvals = AskLedger<PendingApproval>()
  private var unloadTokens: [String: UUID] = [:]
  private var skillsByFolder: [String: (read: Date, skills: [Skill])] = [:]
  var idleUnloadDelay: TimeInterval = 600
  var idleExitDelay: TimeInterval = 600
  private let reaper = IdleReaper()
  private var eventContinuation: AsyncStream<AgentEventEnvelope>.Continuation?
  private var conversationResolver: (@Sendable (String) -> UUID?)?

  private let executableOverride: String?
  private let codexHome: URL

  func fullOutput(ofTool toolID: String, sessionID: String) async -> String? {
    let home = codexHome
    return await Task.detached { CodexRolloutTranscript.output(ofTool: toolID, threadID: sessionID, codexHome: home) }.value
  }

  init(executable: String? = nil, codexHome: URL? = nil) {
    self.executableOverride = executable
    self.codexHome = codexHome
      ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".codex")
  }

  static let codexComputerUsePlugins = ["computer-use@openai-bundled", "unified-computer-use@openai-bundled"]

  static func appServerArguments(config: String?) -> [String] {
    var arguments = ["app-server"]
    if let config, notifiesComputerUse(config) { arguments += ["-c", "notify=[]"] }
    // Quoted, `-c` takes the quotes as part of the key and changes nothing.
    for plugin in codexComputerUsePlugins { arguments += ["-c", "plugins.\(plugin).enabled=false"] }
    // Naming a server the config lacks makes it a server with no command, and app-server exits.
    if let config, config.range(of: #"(?m)^\s*\[mcp_servers\.("computer-use"|computer-use)\]"#, options: .regularExpression) != nil {
      arguments += ["-c", "mcp_servers.computer-use.enabled=false"]
    }
    return arguments
  }

  // Run as Boltty's child, the ChatGPT app's turn-ended hook asks macOS to let Boltty control "Codex Computer Use".
  static func notifiesComputerUse(_ config: String) -> Bool {
    var topLevel = Substring(config)
    if let table = config.range(of: #"(?m)^\s*\["#, options: .regularExpression) {
      topLevel = config[..<table.lowerBound]
    }
    guard let start = topLevel.range(of: #"(?m)^\s*notify\s*="#, options: .regularExpression) else {
      return false
    }
    let value = topLevel[start.upperBound...]
    let end = value.firstIndex(of: "]") ?? value.endIndex
    return value[..<end].contains("SkyComputerUseClient")
  }

  func setConversationResolver(_ resolve: @escaping @Sendable (String) -> UUID?) {
    lock.withLock { conversationResolver = resolve }
  }

  private var wanted: [String: String?] = [:]

  private final class ThreadState {
    let id: String
    var directory: String
    var model: ModelSelection?
    var effort: String?
    var permissionMode: String?
    var readOnly = false
    var planning = false
    var lastMode: String?
    var serverModel: String?
    var currentTurnID: String?
    /// The last turn the server said is over, which can come before the answer to
    /// its `turn/start` is read.
    var endedTurnID: String?
    var executionState: ConversationExecutionState = .idle
    weak var loadedOn: JSONRPCPeer?

    init(
      id: String,
      directory: String,
      model: ModelSelection?,
      effort: String? = nil,
      permissionMode: String? = nil,
      readOnly: Bool = false
    ) {
      self.id = id
      self.directory = directory
      self.model = model
      self.effort = effort
      self.permissionMode = permissionMode
      self.readOnly = readOnly
    }
  }

  /// Answered on the server that asked: a restarted one never knew the rpc id.
  private struct PendingApproval {
    let rpcID: JSONRPCID
    let method: String
    let threadID: String
    let server: JSONRPCPeer
    var persistsForSession = false
    var permissions: [String: Any] = [:]
    var decisions: [PermissionDecision: Any] = [:]
  }

  func probe() async -> AgentAvailability {
    guard let executable = await locate() else { return .notInstalled }
    let status = await Self.run(executable, ["login", "status"], timeout: 8)
    guard status.exitCode == 0 else {
      return .needsLogin(String(localized: "Signed out — run `codex login` in a terminal."))
    }
    let version = await Self.run(executable, ["--version"], timeout: 8).output
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return .available(version: version.isEmpty ? nil : version)
  }

  func availableModels() async throws -> [AgentModelOption] {
    let response = try await request("model/list", params: ["includeHidden": false])
    return response.array("data").compactMap { model in
      guard let id = model.string("id") else { return nil }
      let efforts = model.array("supportedReasoningEfforts").compactMap { option -> AgentEffortOption? in
        guard let value = option.string("reasoningEffort") else { return nil }
        return AgentEffortOption(value: value, detail: option.string("description"))
      }
      return AgentModelOption(
        selection: ModelSelection(
          providerID: provider.rawValue,
          modelID: id,
          displayName: model.string("displayName") ?? id
        ),
        isDefault: model.bool("isDefault") ?? false,
        effortOptions: efforts
      )
    }
  }

  func usageLimits() async -> AgentUsage? {
    guard let result = try? await request("account/rateLimits/read", params: [:]) else {
      return nil
    }
    return AgentUsage.codex(result)
  }

  func createSession(
    id: String,
    options: AgentSessionOptions
  ) async throws -> RemoteSessionInfo {
    let directory = options.directory
    let model = options.model
    var params: [String: Any] = ["cwd": directory]
    params.merge(Self.permissionSettings(mode: options.permissionMode, readOnly: options.readOnly)) { _, new in new }
    if let model { params["model"] = model.modelID }

    let server = try await server()
    let response: JSONObject
    if let fork = options.forkFrom {
      params["threadId"] = fork.sessionID
      params["excludeTurns"] = true
      if let message = fork.messageID,
         let turn = CodexRolloutTranscript.turnID(threadID: fork.sessionID, codexHome: codexHome, holding: message) {
        params["lastTurnId"] = turn
      }
      response = try await request("thread/fork", params: params, on: server)
    } else {
      response = try await request("thread/start", params: params, on: server)
    }
    guard let threadID = response.object("thread")?.string("id") ?? response.string("threadId")
    else { throw AgentClientError.transport(String(localized: "Codex didn't return a thread id.")) }
    lock.withLock { wanted[threadID] = options.directory }

    lock.withLock {
      threads[threadID] = ThreadState(
        id: threadID,
        directory: directory,
        model: model,
        effort: options.effort,
        permissionMode: options.permissionMode,
        readOnly: options.readOnly
      )
      threads[threadID]?.loadedOn = server
      threads[threadID]?.planning = options.planMode
      threads[threadID]?.serverModel = response.string("model")
    }
    return RemoteSessionInfo(
      id: threadID,
      title: "Codex",
      directory: response.string("cwd") ?? directory,
      model: response.string("model").map {
        ModelSelection(providerID: provider.rawValue, modelID: $0)
      } ?? model
    )
  }

  func prepareSession(_ id: String, options: AgentSessionOptions) async throws {
    lock.withLock { wanted[id] = options.directory }
    let server = try await server()
    try await ensureThread(id: id, on: server)
    lock.withLock {
      threads[id]?.directory = options.directory
      let changesModel = options.model.map { $0.modelID != threads[id]?.model?.modelID } ?? false
      if let model = options.model { threads[id]?.model = model }
      if let effort = options.effort {
        threads[id]?.effort = effort
      } else if changesModel {
        threads[id]?.effort = nil
      }
      threads[id]?.permissionMode = options.permissionMode
      threads[id]?.readOnly = options.readOnly
      threads[id]?.planning = options.planMode
    }
  }

  func loadSession(id: String) async throws -> RemoteSessionSnapshot {
    let live = lock.withLock {
      threads[id].map { RemoteSessionSnapshot.Live(directory: $0.directory, model: $0.model, state: $0.executionState) }
    }
    let found: DiskTranscript?
    do {
      found = try CodexRolloutTranscript.transcript(threadID: id, codexHome: codexHome)
    } catch {
      throw AgentClientError.transport(String(describing: error))
    }
    return try RemoteSessionSnapshot.assemble(
      id: id, name: "Codex",
      record: found.map { .init(title: $0.title, directory: $0.directory, messages: $0.messages) },
      live: live, open: openInteractions(in: id))
  }


  func chatTitle(sessionID: String, material: ChatNaming.Material) async -> String? {
    await ChatNaming.fromRecord {
      CodexSessionStore().indexedTitles()[sessionID.lowercased()]
    }
  }

  func contextUsage(sessionID: String) async -> AgentContextUsage? {
    if let live = lock.withLock({ contextByThread[sessionID] }) { return live }
    return CodexRolloutTranscript.contextUsage(threadID: sessionID, codexHome: codexHome)
  }

  func compact(sessionID: String) async throws {
    let server = try await server()
    try await ensureThread(id: sessionID, on: server)
    _ = try await request("thread/compact/start", params: ["threadId": sessionID], on: server)
  }

  func steer(messageID: String, text: String, to sessionID: String) async throws {
    guard let turnID = lock.withLock({ threads[sessionID]?.currentTurnID }) else {
      throw AgentClientError.transport(String(localized: "No turn is running to add to."))
    }
    let server = try await server()
    _ = try await request("turn/steer", params: [
      "threadId": sessionID,
      "expectedTurnId": turnID,
      "input": [["type": "text", "text": text]],
      "clientUserMessageId": messageID,
    ], on: server)
    let segment = "\(turnID)-after-\(messageID)"
    lock.withLock { replySegment[turnID] = segment }
  }

  private func home(forPart partID: String, threadID: String, turnID: String) -> String {
    let (home, isNew): (String, Bool) = lock.withLock {
      if let known = partHome[partID] { return (known, false) }
      let segment = replySegment[turnID] ?? turnID
      let announced = partHome.values.contains(segment) || segment == turnID
      partHome[partID] = segment
      return (segment, !announced)
    }
    if isNew {
      emit(.messageUpdated(
        sessionID: threadID,
        message: ConversationMessage(id: home, role: .agent, createdAt: Date())))
    }
    return home
  }

  private func listBackgroundTerminals(_ threadID: String) {
    guard let server = lock.withLock({ threads[threadID]?.loadedOn }) else { return }
    Task { [weak self] in
      guard let self,
            let answer = try? await self.request(
              "thread/backgroundTerminals/list", params: ["threadId": threadID], on: server)
      else { return }
      let tasks = answer.array("data").compactMap(Self.backgroundTerminal)
      let changed = self.lock.withLock { () -> Bool in
        guard self.threads[threadID]?.currentTurnID == nil else { return false }
        let before = self.backgroundTerminals[threadID] ?? []
        self.backgroundTerminals[threadID] = tasks.isEmpty ? nil : tasks
        return before != tasks
      }
      if changed { self.emit(.backgroundWork(sessionID: threadID, tasks: tasks)) }
    }
  }

  static func backgroundTerminal(_ terminal: JSONObject) -> BackgroundTask? {
    guard let id = terminal.string("processId") else { return nil }
    return BackgroundTask(id: id, kind: .command, summary: terminal.string("command") ?? "")
  }

  private func dropBackgroundTerminal(_ processID: String, of threadID: String) {
    let left = lock.withLock { () -> [BackgroundTask]? in
      guard let tasks = backgroundTerminals[threadID], tasks.contains(where: { $0.id == processID }) else {
        return nil
      }
      let left = tasks.filter { $0.id != processID }
      backgroundTerminals[threadID] = left.isEmpty ? nil : left
      return left
    }
    guard let left else { return }
    emit(.backgroundWork(sessionID: threadID, tasks: left))
    if left.isEmpty { scheduleUnload(threadID) }
  }

  func stopBackgroundWork(_ taskIDs: [String], sessionID: String) async throws {
    guard let server = lock.withLock({ threads[sessionID]?.loadedOn }) else { return }
    for id in taskIDs {
      _ = try await request(
        "thread/backgroundTerminals/terminate", params: ["threadId": sessionID, "processId": id], on: server)
      dropBackgroundTerminal(id, of: sessionID)
    }
  }

  private func scheduleUnload(_ threadID: String) {
    let token = UUID()
    lock.withLock { unloadTokens[threadID] = token }
    let delay = idleUnloadDelay
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(delay))
      await self?.unloadIfIdle(threadID, token: token)
    }
  }

  private func unloadIfIdle(_ threadID: String, token: UUID) async {
    let server: JSONRPCPeer? = lock.withLock {
      guard unloadTokens[threadID] == token,
            let thread = threads[threadID], thread.currentTurnID == nil, backgroundTerminals[threadID] == nil,
            !approvals.isWaiting(in: threadID)
      else { return nil }
      return thread.loadedOn
    }
    guard let server else { return }
    _ = try? await requestUnchecked("thread/unsubscribe", params: ["threadId": threadID], on: server)
    lock.withLock {
      if unloadTokens[threadID] == token { threads[threadID]?.loadedOn = nil }
    }
    scheduleRest()
  }

  private func scheduleRest() {
    reaper.arm(after: idleExitDelay) { [weak self] in self?.restIfUnused() }
  }

  private func restIfUnused() {
    let running = lock.withLock { () -> JSONRPCPeer? in
      guard let running = process, !running.isAwaitingAnswers, approvals.isEmpty,
            !threads.values.contains(where: { $0.loadedOn != nil || $0.currentTurnID != nil })
      else { return nil }
      process = nil
      startTask = nil
      return running
    }
    guard let running else { return }
    log.debug("letting the idle app-server go")
    running.close()
  }

  private func ensureThread(id: String, on server: JSONRPCPeer) async throws {
    guard !lock.withLock({ threads[id]?.loadedOn === server }) else { return }
    _ = try await resumeThread(id: id, on: server)
  }

  @discardableResult
  private func resumeThread(id: String, on server: JSONRPCPeer) async throws -> JSONObject {
    let resumed: JSONObject
    var params: [String: Any] = ["threadId": id, "excludeTurns": true]
    if let directory = lock.withLock({ self.wanted[id] }) ?? nil { params["cwd"] = directory }
    do {
      resumed = try await requestUnchecked("thread/resume", params: params, on: server)
    } catch let error as RPCFailure {
      if error.code == -32600, error.message == "no rollout found for thread id \(id)" {
        throw AgentClientError.sessionNotFound
      }
      throw AgentClientError.transport(error.message)
    }
    lock.withLock {
      if threads[id] == nil {
        threads[id] = ThreadState(
          id: id,
          directory: resumed.string("cwd") ?? NSHomeDirectory(),
          model: resumed.string("model").map { ModelSelection(providerID: provider.rawValue, modelID: $0) },
          effort: resumed.string("reasoningEffort")
        )
      }
      threads[id]?.loadedOn = server
      threads[id]?.serverModel = resumed.string("model")
      threads[id]?.lastMode = resumed.object("collaborationMode")?.string("mode")
    }
    return resumed
  }

  func carry(_ turns: [CarriedHistory.Turn], into sessionID: String) async throws -> Bool {
    guard !turns.isEmpty else { return true }
    let server = try await server()
    try await ensureThread(id: sessionID, on: server)
    _ = try await request(
      "thread/inject_items", params: ["threadId": sessionID, "items": Self.historyItems(turns)], on: server)
    return true
  }

  static func historyItems(_ turns: [CarriedHistory.Turn]) -> [[String: Any]] {
    turns.map { turn in
      let user = turn.role == .user
      return [
        "type": "message", "role": user ? "user" : "assistant",
        "content": [["type": user ? "input_text" : "output_text", "text": turn.text]],
      ]
    }
  }

  static func turnInput(text: String, attachments: [OutgoingAttachment]) -> [[String: Any]] {
    var input: [[String: Any]] = []
    if !text.isEmpty { input.append(["type": "text", "text": text]) }
    for attachment in attachments {
      let mime = attachment.mimeType ?? MIMEType.guess(for: attachment.url) ?? ""
      if mime.hasPrefix("image/") {
        input.append(["type": "localImage", "path": attachment.url.path])
      } else {
        input.append(["type": "text", "text": "Attached file: \(attachment.url.path)"])
      }
    }
    return input
  }

  func send(
    messageID: String,
    text: String,
    attachments: [OutgoingAttachment],
    to sessionID: String
  ) async throws {
    guard !Self.turnInput(text: text, attachments: attachments).isEmpty else { return }

    let server = try await server()
    try await ensureThread(id: sessionID, on: server)
    let input = await turnInput(text: text, attachments: attachments, in: sessionID)

    var params: [String: Any] = [
      "threadId": sessionID,
      "input": input,
      "clientUserMessageId": messageID,
      "summary": "auto"
    ]
    lock.withLock {
      approvals.forgetAnsweredByMessage(in: sessionID)
      let thread = threads[sessionID]
      if let directory = thread?.directory { params["cwd"] = directory }
      if let model = thread?.model { params["model"] = model.modelID }
      if let effort = thread?.effort, !effort.isEmpty { params["effort"] = effort }
      params.merge(Self.permissionSettings(mode: thread?.permissionMode, readOnly: thread?.readOnly ?? false)) { _, new in new }
      if let thread, let mode = Self.collaborationMode(for: thread) {
        params["collaborationMode"] = mode
        thread.lastMode = mode["mode"] as? String
      }
    }
    let response: JSONObject
    do {
      response = try await requestUnchecked("turn/start", params: params, on: server)
    } catch let error as RPCFailure {
      guard error.code == -32600, error.message == "thread not found: \(sessionID)" else {
        throw AgentClientError.transport(error.message)
      }
      lock.withLock { threads[sessionID]?.loadedOn = nil }
      try await ensureThread(id: sessionID, on: server)
      response = try await request("turn/start", params: params, on: server)
    }
    let turnID = response.object("turn")?.string("id")
    let isOver: Bool = lock.withLock {
      if turnID != nil, threads[sessionID]?.endedTurnID == turnID { return true }
      threads[sessionID]?.currentTurnID = turnID
      threads[sessionID]?.executionState = .working
      return false
    }
    guard !isOver else { return }
    emit(.executionStateChanged(sessionID: sessionID, state: .working))
  }

  private func turnInput(
    text: String, attachments: [OutgoingAttachment], in sessionID: String
  ) async -> [[String: Any]] {
    guard let directory = lock.withLock({ threads[sessionID]?.directory }),
          let (name, rest) = AgentCommand.leading(in: text),
          let skill = await skills(in: directory).first(where: { $0.name == name })
    else { return Self.turnInput(text: text, attachments: attachments) }
    return [["type": "skill", "name": skill.name, "path": skill.path]]
      + Self.turnInput(text: rest, attachments: attachments)
  }

  private func askAboutPlan(_ markdown: String, id: String, in threadID: String) {
    guard let conversationID = lock.withLock({ conversationResolver })?(threadID) else { return }
    emit(.interactionAsked(PendingInteraction(
      id: id,
      conversationID: conversationID,
      remoteSessionID: threadID,
      kind: .plan(PlanPrompt(markdown: markdown, toolCallID: id, endedTurn: true, answers: [.implement, .stayInPlan]))
    )))
  }

  private func askWithoutWaiting(_ prompt: QuestionPrompt, id: String, in threadID: String) {
    guard let conversationID = lock.withLock({ conversationResolver })?(threadID) else { return }
    emit(.interactionAsked(PendingInteraction(
      id: id,
      conversationID: conversationID,
      remoteSessionID: threadID,
      kind: .question(prompt),
      resolution: .askGone
    )))
  }

  struct Skill: Equatable, Sendable {
    let name: String
    let path: String
    let summary: String
  }

  static let skillListLifetime: TimeInterval = 300

  func commands(folder: String) async -> [AgentCommand] {
    await skills(in: folder).map { AgentCommand(name: $0.name, summary: $0.summary, argumentHint: nil) }
  }

  private func skills(in folder: String) async -> [Skill] {
    if let cached = lock.withLock({ skillsByFolder[folder] }),
       Date().timeIntervalSince(cached.read) < Self.skillListLifetime {
      return cached.skills
    }
    guard let response = try? await request("skills/list", params: ["cwds": [folder]]) else { return [] }
    let found = Self.skills(in: response)
    lock.withLock { skillsByFolder[folder] = (Date(), found) }
    return found
  }

  static func skills(in response: JSONObject) -> [Skill] {
    var seen = Set<String>()
    return response.array("data").flatMap { $0.array("skills") }.compactMap { skill in
      guard skill.bool("enabled") != false, let name = skill.string("name"),
            let path = skill.string("path"), seen.insert(name).inserted
      else { return nil }
      let summary = skill.string("shortDescription") ?? skill.string("description") ?? ""
      return Skill(name: name, path: path, summary: summary)
    }
  }

  private static func collaborationMode(for thread: ThreadState) -> [String: Any]? {
    let wanted = thread.planning ? "plan" : "default"
    guard thread.planning || thread.lastMode == "plan",
          let model = thread.model?.modelID ?? thread.serverModel
    else { return nil }
    let effort: Any = thread.effort.flatMap { $0.isEmpty ? nil : $0 } ?? NSNull()
    return [
      "mode": wanted,
      "settings": ["model": model, "reasoning_effort": effort, "developer_instructions": NSNull()],
    ]
  }

  func messageExists(id: String, in sessionID: String) async throws -> Bool { false }

  func stop(sessionID: String) async throws {
    guard let turnID = lock.withLock({ threads[sessionID]?.currentTurnID }) else { return }
    _ = try await request("turn/interrupt", params: ["threadId": sessionID, "turnId": turnID])
  }

  func answerQuestion(requestID: String, sessionID: String, answers: [[String]]) async throws {
    guard let pending = takeApproval(requestID) else {
      throw AgentClientError.requestGone
    }
    let ids = requestID.split(separator: "\u{1F}").dropFirst().map(String.init)
    var payload: [String: Any] = [:]
    for (index, id) in ids.enumerated() where index < answers.count {
      payload[id] = ["answers": answers[index]]
    }
    try answer(pending, result: ["answers": payload])
  }

  func rejectQuestion(requestID: String, sessionID: String) async throws {
    guard let pending = takeApproval(requestID) else {
      throw AgentClientError.requestGone
    }
    try answer(pending, result: ["answers": [:]])
  }

  private func answer(_ pending: PendingApproval, result: [String: Any]) throws {
    guard pending.server.isRunning else { throw AgentClientError.requestGone }
    respond(to: pending.rpcID, result: result, on: pending.server)
  }

  func answerPermission(
    requestID: String,
    sessionID: String,
    decision: PermissionDecision,
    message: String?
  ) async throws {
    guard let pending = takeApproval(requestID) else {
      throw AgentClientError.requestGone
    }
    switch pending.method {
    case "item/commandExecution/requestApproval", "item/fileChange/requestApproval",
         "applyPatchApproval", "execCommandApproval":
      guard let chosen = pending.decisions.isEmpty
        ? Self.decision(for: decision)
        : pending.decisions[decision] ?? (decision == .rejectAlways ? pending.decisions[.reject] : nil)
      else { throw AgentClientError.transport(String(localized: "Codex didn't offer that answer.")) }
      try answer(pending, result: ["decision": chosen])
    case "mcpServer/elicitation/request":
      try answer(pending, result: Self.elicitationAnswer(
        for: decision, persistsForSession: pending.persistsForSession))
    default:
      try answer(pending, result: [
        "permissions": decision == .reject || decision == .rejectAlways ? [:] : pending.permissions,
        "scope": decision == .always ? "session" : "turn",
      ])
    }
  }

  func setPermissionMode(_ mode: String?, sessionID: String) async throws {
    let server = try await server()
    try await ensureThread(id: sessionID, on: server)
    lock.withLock { threads[sessionID]?.permissionMode = mode }
  }

  static func permissionSettings(mode: String?, readOnly: Bool) -> [String: Any] {
    if readOnly {
      return ["permissions": ":read-only", "approvalPolicy": "on-request", "approvalsReviewer": "user"]
    }
    switch mode {
    case "approveForMe":
      return ["permissions": ":workspace", "approvalPolicy": "on-request", "approvalsReviewer": "auto_review"]
    case "fullAccess":
      return [
        "permissions": ":danger-full-access",
        "approvalPolicy": ["granular": [
          "sandbox_approval": false, "rules": false, "skill_approval": false,
          "request_permissions": false, "mcp_elicitations": true,
        ]],
        "approvalsReviewer": "user",
      ]
    default:
      return ["permissions": ":workspace", "approvalPolicy": "on-request", "approvalsReviewer": "user"]
    }
  }

  static func granted(_ asked: JSONObject?) -> [String: Any] {
    (asked?.raw ?? [:]).filter { ["fileSystem", "network"].contains($0.key) && !($0.value is NSNull) }
  }

  static func elicitationPrompt(_ params: JSONObject) -> PermissionPrompt? {
    let meta = params.object("_meta")
    let message = params.string("message") ?? ""
    guard var prompt = PermissionPrompt.elicitation(
      server: meta?.string("connector_name") ?? params.string("serverName") ?? "MCP",
      mode: params.string("mode") ?? "", message: message,
      schema: params.object("requestedSchema"), toolCallID: meta?.string("callId"))
    else { return nil }
    let subject = meta?.array("tool_params_display").compactMap { item -> String? in
      guard let value = item.string("value"), !message.contains(value) else { return nil }
      return "\(item.string("display_name") ?? item.string("name") ?? ""): \(value)"
    } ?? []
    prompt.resources += [meta?.string("subtitle")].compactMap { $0 } + subject
    prompt.offersAlways = meta?.strings("persist").contains("session") ?? false
    return prompt
  }

  static func elicitationAnswer(for decision: PermissionDecision, persistsForSession: Bool) -> [String: Any] {
    guard decision != .reject, decision != .rejectAlways else { return ["action": "decline"] }
    var result: [String: Any] = ["action": "accept", "content": [String: Any]()]
    if decision == .always, persistsForSession { result["_meta"] = ["persist": "session"] }
    return result
  }

  static func decision(for decision: PermissionDecision) -> String {
    switch decision {
    case .once: return "accept"
    case .always: return "acceptForSession"
    case .reject, .rejectAlways: return "decline"
    }
  }

  static func offeredDecisions(_ listed: Any?) -> (decisions: [PermissionDecision: Any], reach: String?) {
    guard let listed = listed as? [Any], !listed.isEmpty else { return ([:], nil) }
    var decisions: [PermissionDecision: Any] = [:]
    var reach: String?
    for item in listed {
      if let name = item as? String {
        switch name {
        case "accept": decisions[.once] = name
        case "acceptForSession":
          decisions[.always] = name
          reach = String(localized: "to this command in this session")
        case "decline": decisions[.reject] = name
        case "cancel" where decisions[.reject] == nil: decisions[.reject] = name
        default: break
        }
      } else if let object = item as? [String: Any], decisions[.always] == nil,
                let amendment = object["acceptWithExecpolicyAmendment"] as? [String: Any],
                let prefix = amendment["execpolicy_amendment"] as? [String] {
        decisions[.always] = object
        reach = String(localized: "to every command that starts with \(prefix.joined(separator: " ")), from now on")
      }
    }
    return (decisions, reach)
  }

  func events() -> AsyncStream<AgentEventEnvelope> {
    AsyncStream { continuation in
      lock.withLock { self.eventContinuation = continuation }
    }
  }

  func shutdown() async {
    let running = lock.withLock { () -> JSONRPCPeer? in
      let value = process
      process = nil
      startTask = nil
      return value
    }
    if let running { serverExited(running, status: 0, stderr: String(localized: "Codex was shut down.")) }
    running?.close()
  }

  func restartIdleProcess() async { await shutdown() }

  private func locate() async -> String? {
    if let executableOverride { return executableOverride }
    return await JSONLineProcess.locate(provider.program)
  }

  private func server() async throws -> JSONRPCPeer {
    let task = lock.withLock { () -> Task<JSONRPCPeer, Error> in
      if let existing = startTask { return existing }
      let task = Task { [self] () async throws -> JSONRPCPeer in
        guard let executable = await locate() else { throw AgentClientError.notInstalled }
        let started = JSONLineProcess(
          executable: executable,
          arguments: Self.appServerArguments(
            config: try? String(
              contentsOf: codexHome.appendingPathComponent("config.toml"), encoding: .utf8)),
          directory: NSHomeDirectory(),
          category: "codex-app-server"
        )
        let peer = JSONRPCPeer(started, name: "Codex")
        peer.onRequest = { [weak self, weak peer] method, id, params in
          guard let peer else { return }
          self?.handleServerRequest(method: method, rpcID: id, params: params, server: peer)
        }
        peer.onNotification = { [weak self, weak peer] method, params in
          guard let self, let peer else { return }
          if method == "serverRequest/resolved" { return self.requestResolved(params, on: peer) }
          self.handleNotification(method: method, params: params)
        }
        started.onExit = { [weak self, weak peer] status, stderr in
          guard let peer else { return }
          self?.serverExited(peer, status: status, stderr: stderr)
        }
        lock.withLock { process = peer }
        do {
          try started.start()
          peer.listen()
          _ = try await requestUnchecked(
            "initialize",
            params: [
              "clientInfo": ["name": "Boltty", "title": "Boltty", "version": Self.bolttyVersion],
              "capabilities": [
                "optOutNotificationMethods": Self.unreadNotifications, "experimentalApi": true,
              ],
            ],
            on: peer
          )
        } catch {
          lock.withLock { if process === peer { process = nil } }
          peer.close()
          throw error
        }
        notify("initialized", params: [:], on: peer)
        scheduleRest()
        return peer
      }
      startTask = task
      return task
    }
    do {
      return try await task.value
    } catch {
      lock.withLock { startTask = nil }
      throw error
    }
  }

  static let unreadNotifications = [
    "turn/diff/updated",
    "item/commandExecution/terminalInteraction",
    "item/fileChange/outputDelta",
    "item/fileChange/patchUpdated",
    "item/plan/delta",
    "item/mcpToolCall/progress",
    "command/exec/outputDelta",
    "process/outputDelta",
    "thread/realtime/outputAudio/delta",
    "thread/realtime/transcript/delta",
  ]

  private static var bolttyVersion: String {
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
  }

  private func serverExited(_ server: JSONRPCPeer, status: Int32, stderr: String) {
    let (cutOff, unanswered, stopped) = lock.withLock { () -> ([String], [AgentEvent], [String]) in
      if process === server {
        process = nil
        startTask = nil
      }
      let asked = approvals.expire { $0.server === server }
      var cutOff: [String] = []
      var stopped: [String] = []
      for thread in threads.values where thread.loadedOn === server || thread.loadedOn == nil {
        thread.loadedOn = nil
        if backgroundTerminals.removeValue(forKey: thread.id) != nil { stopped.append(thread.id) }
        guard thread.currentTurnID != nil || thread.executionState.blocksSending else { continue }
        thread.currentTurnID = nil
        thread.executionState = .failed
        cutOff.append(thread.id)
      }
      return (cutOff, asked, stopped)
    }
    let detail = stderr.isEmpty ? String(localized: "Codex exited (status \(status)).") : stderr
    server.failCalls(with: AgentClientError.serverStartFailed(detail))
    for threadID in stopped { emit(.backgroundWork(sessionID: threadID, tasks: [])) }
    for event in unanswered { emit(event) }
    for threadID in cutOff {
      emit(.sessionFailed(
        sessionID: threadID,
        failure: MessageFailure(name: "CodexExited", message: detail)
      ))
    }
  }

  private typealias RPCFailure = JSONRPCPeer.Failure

  @discardableResult
  private func request(_ method: String, params: [String: Any]) async throws -> JSONObject {
    let server = try await server()
    return try await request(method, params: params, on: server)
  }

  private func request(_ method: String, params: [String: Any], on server: JSONRPCPeer) async throws -> JSONObject {
    do {
      return try await requestUnchecked(method, params: params, on: server)
    } catch let error as RPCFailure {
      throw AgentClientError.transport(error.message)
    }
  }

  private func requestUnchecked(
    _ method: String,
    params: [String: Any],
    on server: JSONRPCPeer
  ) async throws -> JSONObject {
    try await server.call(method, params: params, deadline: Self.requestDeadline)
  }

  static let requestDeadline = JSONRPCPeer.deadline

  private func notify(_ method: String, params: [String: Any], on server: JSONRPCPeer) {
    server.notify(method, params: params)
  }

  private func respond(to rpcID: JSONRPCID, result: [String: Any], on server: JSONRPCPeer) {
    try? server.respond(to: rpcID, result: result)
  }

  private func handleServerRequest(
    method: String, rpcID: JSONRPCID, params: JSONObject, server: JSONRPCPeer
  ) {
    guard let threadID = params.string("threadId") else {
      respond(to: rpcID, result: [:], on: server)
      return
    }
    let conversationID = lock.withLock { conversationResolver }?(threadID) ?? UUID()

    switch method {
    case "item/tool/requestUserInput":
      let questions = params.array("questions")
      let interactionID = ([params.string("itemId") ?? "ask"]
        + questions.compactMap { $0.string("id") }).joined(separator: "\u{1F}")
      rememberApproval(interactionID, PendingApproval(
        rpcID: rpcID, method: method, threadID: threadID, server: server
      ))
      emit(.interactionAsked(PendingInteraction(
        id: interactionID,
        conversationID: conversationID,
        remoteSessionID: threadID,
        kind: .question(QuestionPrompt(
          items: questions.map { question in
            QuestionItem(
              header: question.string("header") ?? "",
              question: question.string("question") ?? "",
              choices: (question["options"] as? [[String: Any]] ?? []).map {
                let option = JSONObject($0)
                return AgentChoice(
                  value: option.string("label") ?? "",
                  label: option.string("label") ?? "",
                  detail: option.string("description")
                )
              },
              allowsMultiple: false,
              allowsCustom: question.bool("isOther") ?? false
            )
          },
          toolCallID: params.string("itemId")
        ))
      )))

    case "item/commandExecution/requestApproval", "execCommandApproval":
      let interactionID = params.string("approvalId")
        ?? params.string("itemId")
        ?? "approval_\(rpcID)"
      let offered = Self.offeredDecisions(params["availableDecisions"])
      rememberApproval(interactionID, PendingApproval(
        rpcID: rpcID, method: method, threadID: threadID, server: server, decisions: offered.decisions
      ))
      emit(.interactionAsked(PendingInteraction(
        id: interactionID,
        conversationID: conversationID,
        remoteSessionID: threadID,
        kind: .permission(PermissionPrompt(
          action: "shell",
          resources: [params.string("command") ?? ""].filter { !$0.isEmpty },
          savePatterns: [],
          toolCallID: params.string("itemId"),
          offersAlways: offered.decisions[.always] != nil,
          alwaysReach: offered.reach
        ))
      )))

    case "item/fileChange/requestApproval", "applyPatchApproval":
      let interactionID = params.string("itemId") ?? "approval_\(rpcID)"
      rememberApproval(interactionID, PendingApproval(
        rpcID: rpcID, method: method, threadID: threadID, server: server
      ))
      emit(.interactionAsked(PendingInteraction(
        id: interactionID,
        conversationID: conversationID,
        remoteSessionID: threadID,
        kind: .permission(PermissionPrompt(
          action: "edit",
          resources: [params.string("reason") ?? String(localized: "Write files")],
          savePatterns: [],
          toolCallID: params.string("itemId")
        ))
      )))

    case "item/permissions/requestApproval":
      let interactionID = params.string("itemId") ?? "approval_\(rpcID)"
      rememberApproval(interactionID, PendingApproval(
        rpcID: rpcID, method: method, threadID: threadID, server: server,
        permissions: Self.granted(params.object("permissions"))
      ))
      emit(.interactionAsked(PendingInteraction(
        id: interactionID,
        conversationID: conversationID,
        remoteSessionID: threadID,
        kind: .permission(PermissionPrompt(
          action: "permissions",
          resources: [params.string("reason") ?? String(localized: "Extra access")]
            + [params.rendered("permissions")].compactMap { $0 },
          savePatterns: [],
          toolCallID: params.string("itemId")
        ))
      )))

    case "mcpServer/elicitation/request":
      guard let prompt = Self.elicitationPrompt(params) else {
        respond(to: rpcID, result: ["action": "decline"], on: server)
        return
      }
      let interactionID = "elicitation_\(UUID().uuidString)"
      rememberApproval(interactionID, PendingApproval(
        rpcID: rpcID, method: method, threadID: threadID, server: server,
        persistsForSession: prompt.offersAlways == true
      ))
      emit(.interactionAsked(PendingInteraction(
        id: interactionID,
        conversationID: conversationID,
        remoteSessionID: threadID,
        kind: .permission(prompt)
      )))

    default:
      respond(to: rpcID, result: [:], on: server)
    }
  }

  private func handleNotification(method: String, params: JSONObject) {
    if let threadID = params.string("threadId"), lock.withLock({ subagents[threadID] != nil }) {
      subagentDid(method, params: params, in: threadID)
      return
    }
    switch method {
    case "turn/started":
      if let threadID = params.string("threadId") { lock.withLock { unloadTokens[threadID] = UUID() } }
      guard let threadID = params.string("threadId"),
            let turn = params.object("turn"), let turnID = turn.string("id")
      else { return }
      lock.withLock {
        threads[threadID]?.currentTurnID = turnID
        threads[threadID]?.executionState = .working
      }
      emit(.messageUpdated(
        sessionID: threadID,
        message: ConversationMessage(id: turnID, role: .agent, createdAt: Date())
      ))
      emit(.executionStateChanged(sessionID: threadID, state: .working))

    case "turn/completed":
      guard let threadID = params.string("threadId"), let turn = params.object("turn") else {
        return
      }
      let turnID = turn.string("id") ?? ""
      let heldHit = lock.withLock { limitHits.removeValue(forKey: threadID) }
      var hit = heldHit
      if let error = turn.object("error") {
        if RateLimitHit.isCodexLimit(error.raw["codexErrorInfo"]) {
          hit = hit ?? RateLimitHit(resetsAt: nil)
        }
        emit(.sessionFailed(
          sessionID: threadID,
          failure: MessageFailure(
            name: turn.string("status") ?? "failed",
            message: error.string("message") ?? String(localized: "That turn ended with an error."),
            rateLimit: hit
          )
        ))
      } else if let hit {
        emit(.sessionFailed(
          sessionID: threadID,
          failure: MessageFailure(
            name: "usageLimitExceeded",
            message: String(localized: "The plan's limit refused this turn."),
            rateLimit: hit
          )
        ))
      }
      let segments: Set<String> = lock.withLock {
        let mine = Set(partHome.values.filter { $0 == turnID || $0.hasPrefix("\(turnID)-after-") })
        partHome = partHome.filter { !mine.contains($0.value) }
        replySegment[turnID] = nil
        return mine.union([turnID])
      }
      for id in segments.sorted() {
        emit(.messageUpdated(
          sessionID: threadID,
          message: ConversationMessage(id: id, role: .agent, createdAt: Date(), completedAt: Date())
        ))
      }
      let ended: ConversationExecutionState = hit == nil ? .idle : .rateLimited
      lock.withLock {
        threads[threadID]?.currentTurnID = nil
        threads[threadID]?.endedTurnID = turnID
        threads[threadID]?.executionState = ended
      }
      emit(.executionStateChanged(sessionID: threadID, state: ended))
      scheduleUnload(threadID)
      listBackgroundTerminals(threadID)

    case "turn/plan/updated":
      guard let threadID = params.string("threadId"), let turnID = params.string("turnId")
      else { return }
      let steps = AgentPlan.codexLive(params)
      guard !steps.isEmpty else { return }
      let planID = "\(turnID)-plan"
      emit(.partUpdated(
        sessionID: threadID, messageID: home(forPart: planID, threadID: threadID, turnID: turnID),
        part: .activity(AgentPlan.activity(id: planID, steps: steps))))

    case "thread/tokenUsage/updated":
      guard let threadID = params.string("threadId"),
            let usage = params.object("tokenUsage").flatMap(AgentContextUsage.codex)
      else { return }
      lock.withLock { contextByThread[threadID] = usage }

    case "item/agentMessage/delta":
      guard let threadID = params.string("threadId"),
            let turnID = params.string("turnId"),
            let itemID = params.string("itemId"),
            let delta = params.string("delta")
      else { return }
      emit(.partDelta(
        sessionID: threadID, messageID: home(forPart: itemID, threadID: threadID, turnID: turnID),
        partID: itemID, kind: .text, delta: delta
      ))

    case "item/reasoning/summaryTextDelta", "item/reasoning/textDelta":
      guard let threadID = params.string("threadId"),
            let turnID = params.string("turnId"),
            let itemID = params.string("itemId"),
            let delta = params.string("delta")
      else { return }
      emit(.partDelta(
        sessionID: threadID, messageID: home(forPart: itemID, threadID: threadID, turnID: turnID),
        partID: itemID, kind: .reasoning, delta: delta
      ))

    case "item/commandExecution/outputDelta":
      guard let threadID = params.string("threadId"), let turnID = params.string("turnId"),
            let itemID = params.string("itemId"), let delta = params.string("delta")
      else { return }
      let now = Date()
      let due = lock.withLock { () -> String? in
        var tail = (liveOutput[itemID]?.text ?? "") + delta
        if tail.utf8.count > Self.liveOutputBytes {
          tail = String(tail.suffix(Self.liveOutputBytes / 2))
        }
        let last = liveOutput[itemID]?.shownAt ?? .distantPast
        let shows = now.timeIntervalSince(last) >= Self.liveOutputInterval
        liveOutput[itemID] = (tail, shows ? now : last)
        return shows ? tail : nil
      }
      guard let due else { return }
      emit(.partUpdated(
        sessionID: threadID, messageID: home(forPart: itemID, threadID: threadID, turnID: turnID),
        part: .activity(AgentActivity(id: itemID, name: "", state: .running, detail: due))))

    case "item/started", "item/completed":
      if method == "item/completed", let id = params.object("item")?.string("id") {
        lock.withLock { liveOutput[id] = nil }
      }
      if method == "item/completed", let threadID = params.string("threadId"),
         let process = params.object("item")?.string("processId") {
        dropBackgroundTerminal(process, of: threadID)
      }
      guard let threadID = params.string("threadId"),
            let turnID = params.string("turnId"),
            let item = params.object("item"),
            let part = CodexMapper.part(from: item, completed: method == "item/completed")
      else { return }
      let messageID = home(forPart: part.id, threadID: threadID, turnID: turnID)
      if case let .activity(activity) = part, let child = item.string("agentThreadId") {
        lock.withLock {
          if subagents[child] == nil {
            subagents[child] = Subagent(parentThreadID: threadID, messageID: messageID, activityID: activity.id)
          }
          subagents[child]?.state = activity.state
        }
      }
      emit(.partUpdated(sessionID: threadID, messageID: messageID, part: part))
      if method == "item/completed", item.string("type") == "plan", let id = item.string("id") {
        askAboutPlan(item.string("text") ?? "", id: id, in: threadID)
      }
      if method == "item/completed", let id = item.string("id"), let prompt = CodexMapper.asyncQuestions(item) {
        askWithoutWaiting(prompt, id: id, in: threadID)
      }

    case "item/autoApprovalReview/completed":
      guard let threadID = params.string("threadId"), let turnID = params.string("turnId"),
            let part = CodexMapper.review(params)
      else { return }
      let target = params.string("targetItemId") ?? part.id
      emit(.partUpdated(
        sessionID: threadID, messageID: home(forPart: target, threadID: threadID, turnID: turnID), part: part))

    case "thread/status/changed":
      guard let threadID = params.string("threadId"),
            let status = params.object("status")?.string("type")
      else { return }
      if status == "idle" {
        lock.withLock { threads[threadID]?.executionState = .idle }
        emit(.executionStateChanged(sessionID: threadID, state: .idle))
      }

    case "mcpServer/startupStatus/updated":
      guard let threadID = params.string("threadId"), let name = params.string("name"),
            let reason = params.string("failureReason") ?? params.rendered("error")
      else { return }
      emit(.note(sessionID: threadID, note: AgentNote(
        kind: .warning, text: String(localized: "\(name) didn't start: \(reason)"))))

    case "error":
      log.debug("codex error: \(params.rendered("message") ?? "", privacy: .public)")
      if params.bool("willRetry") == true, let threadID = params.string("threadId"),
         let message = params.object("error")?.string("message") {
        emit(.note(sessionID: threadID, note: AgentNote(kind: .retry, text: message)))
      }
      if params.bool("willRetry") != true, let threadID = params.string("threadId"),
         RateLimitHit.isCodexLimit(params.object("error")?.raw["codexErrorInfo"]) {
        lock.withLock { limitHits[threadID] = RateLimitHit(resetsAt: nil) }
      }

    default:
      break
    }
  }

  private func subagentDid(_ method: String, params: JSONObject, in threadID: String) {
    guard method == "item/started" || method == "item/completed", let item = params.object("item") else { return }
    let completed = method == "item/completed"
    let changed = lock.withLock { () -> Subagent? in
      guard var agent = subagents[threadID] else { return nil }
      if item.string("type") == "agentMessage" {
        guard completed, item.string("phase") != "commentary", let text = item.string("text"), !text.isEmpty
        else { return nil }
        agent.run.result = InjectedText.withoutCodexDirectives(text)
      } else if case let .activity(activity)? = CodexMapper.part(from: item, completed: completed),
                !activity.isThought {
        if completed {
          agent.run.steps.append(activity.headline)
          agent.run.doing = nil
        } else {
          agent.run.doing = AgentActivityGroup.progress(for: activity)
        }
      } else {
        return nil
      }
      subagents[threadID] = agent
      return agent
    }
    guard let changed else { return }
    emit(.partUpdated(
      sessionID: changed.parentThreadID, messageID: changed.messageID,
      part: .activity(AgentActivity(id: changed.activityID, name: "", state: changed.state, subagent: changed.run))))
  }

  private func rememberApproval(_ id: String, _ approval: PendingApproval) {
    lock.withLock {
      approvals.wait(id, in: approval.threadID, approval)
      threads[approval.threadID]?.executionState = .waiting
    }
  }

  private func requestResolved(_ params: JSONObject, on server: JSONRPCPeer) {
    guard let rpcID = JSONRPCID(params["requestId"]), let threadID = params.string("threadId") else { return }
    let gone = lock.withLock {
      approvals.firstID {
        $0.rpcID == rpcID && $0.server === server && $0.method == "mcpServer/elicitation/request"
      }
    }
    guard let gone, takeApproval(gone) != nil else { return }
    emit(.interactionResolved(sessionID: threadID, requestID: gone, resolution: .expired))
  }

  private func takeApproval(_ id: String) -> PendingApproval? {
    lock.withLock {
      guard let taken = approvals.take(id) else { return nil }
      let stillAsking = approvals.isWaiting(in: taken.threadID)
      if !stillAsking, threads[taken.threadID]?.executionState == .waiting {
        threads[taken.threadID]?.executionState = .working
      }
      return taken
    }
  }

  private func openInteractions(in threadID: String) -> [PendingInteraction] {
    lock.withLock { approvals.open(in: threadID) }
  }

  private func emit(_ event: AgentEvent) {
    let continuation = lock.withLock {
      approvals.note(event)
      return eventContinuation
    }
    continuation?.yield(AgentEventEnvelope(providerID: provider.rawValue, event: event))
  }

  static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval)
    async -> (exitCode: Int32, output: String) {
    guard let answer = await OneShotCommand.run(
      executable, arguments, deadline: timeout, includeStandardError: true
    ) else { return (-1, "") }
    return (answer.exitCode, answer.output)
  }
}
