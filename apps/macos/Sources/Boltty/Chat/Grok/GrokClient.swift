import Foundation
import os

struct ACPAgent: Sendable {
  let provider: AgentId
  let displayName: String
  var arguments: [String]
  var capabilities: AgentCapabilities
  var executable: (@Sendable () -> String?)? = nil
  var environment: [String: String] = [:]
  var signInCommand: (@Sendable () -> String)? = nil
  var history: (@Sendable (String) throws -> DiskTranscript?)?
  var recordedName: (@Sendable (String) -> String?)? = nil
  var usage: (method: String, read: @Sendable (JSONObject) -> AgentUsage?)? = nil
  var planMethod: String? = nil
  var askMethods: Set<String> = []
  var elicitMethods: Set<String> = []
  var alwaysApproveCommand = false
  var effortConfigID: String? = "reasoning_effort"
  var modelConfigID: String? = nil
  var modeID: @Sendable (AgentSessionOptions) -> String = { $0.planMode && !$0.readOnly ? "plan" : "default" }
  var planFile: (@Sendable (JSONObject) -> String?)? = nil
  var turnLimit: (@Sendable (String) -> MessageFailure?)? = nil
  var reads = Reads()
  var apart: Apart? = nil

  struct Apart: Sendable {
    var arguments: [String]
    var takes: @Sendable (_ permissionMode: String?) -> Bool
  }

  enum LimitsRead: Sendable {
    case answered(AgentUsage?)
    case unsupported
  }

  struct Reads: Sendable {
    var availability: (@Sendable (_ executable: String) async -> AgentAvailability)?
    var models: (@Sendable (_ executable: String) async throws -> [AgentModelOption])?
    var limits: (@Sendable (_ executable: String) async -> LimitsRead)?
    var commands: (@Sendable (_ executable: String, _ folder: String) async -> [AgentCommand])?
    var title: (@Sendable (_ executable: String, _ material: ChatNaming.Material) async -> String?)?
  }

  static let grok = ACPAgent(
    provider: .grok,
    displayName: "Grok",
    arguments: ["--permission-mode", "default", "agent", "stdio"],
    capabilities: [
      .modelSelection, .modelSwitching, .attachments, .images, .interrupt, .workingDirectory,
      .usageLimits, .commands, .planMode,
    ],
    history: { try GrokChatHistoryTranscript.transcript(sessionID: $0) },
    recordedName: { GrokChatHistoryTranscript.recordedName(sessionID: $0) },
    usage: ("_x.ai/billing", { AgentUsage.grok($0) }),
    planMethod: "x.ai/exit_plan_mode",
    askMethods: ["x.ai/ask_user_question", "_x.ai/ask_user_question"],
    elicitMethods: ["x.ai/mcp/elicit", "_x.ai/mcp/elicit"],
    alwaysApproveCommand: true,
    effortConfigID: nil,
    reads: Reads(limits: ACPAgent.grokLimits),
    apart: Apart(arguments: ["--permission-mode", "auto", "agent", "stdio"], takes: { $0 == "auto" })
  )

  static func grokLimits(_ executable: String) async -> LimitsRead {
    guard let answer = await OneShotCommand.run(executable, ["usage", "--json"], deadline: 15),
          answer.exitCode == 0,
          let json = JSONObject(line: answer.output)
    else { return .unsupported }
    return .answered(AgentUsage.grok(json))
  }
}

final class ACPClient: AgentClient, @unchecked Sendable {
  let agent: ACPAgent
  var provider: AgentId { agent.provider }
  var signInCommand: String? { agent.signInCommand?() ?? provider.signInCommand }

  func chatTitle(sessionID: String, material: ChatNaming.Material) async -> String? {
    if let title = agent.reads.title {
      guard let executable = await locate() else { return nil }
      return await title(executable, material)
    }
    guard let read = agent.recordedName else { return nil }
    return await ChatNaming.fromRecord { read(sessionID) }
  }

  var capabilities: AgentCapabilities { agent.capabilities }

  private let log = Logger(subsystem: "com.boltty", category: "acp-client")
  private let lock = NSLock()
  enum Lane: Hashable, Sendable { case usual, apart }

  struct Asked: Hashable, Sendable {
    let lane: Lane
    let id: JSONRPCID
  }

  private var processes: [Lane: JSONLineProcess] = [:]
  private var peers: [Lane: JSONRPCPeer] = [:]
  private var startTasks: [Lane: Task<JSONObject, Error>] = [:]
  private var sessionOffers: [Lane: Set<String>] = [:]
  private var apartSessions: Set<String> = []
  private var eventContinuation: AsyncStream<AgentEventEnvelope>.Continuation?
  private var sessions: [String: LiveSession] = [:]
  private var commandsByFolder: [String: [AgentCommand]] = [:]
  private var commandsBySession: [String: [AgentCommand]] = [:]
  private var personalCommands: [AgentCommand] = []
  private var wantedOptions: [String: AgentSessionOptions] = [:]
  private var ledger = AskLedger<Waiting>()
  private var conversationResolver: (@Sendable (String) -> UUID?)?
  private let executableOverride: String?
  var idleExitDelay: TimeInterval = 600
  private let reaper = IdleReaper()

  init(agent: ACPAgent = .grok, executable: String? = nil) {
    self.agent = agent
    executableOverride = executable
  }

  func setConversationResolver(_ resolve: @escaping @Sendable (String) -> UUID?) {
    lock.withLock { conversationResolver = resolve }
  }

  private final class LiveSession {
    let id: String
    var directory: String
    var model: ModelSelection?
    var effort: String?
    var pendingMessageID: String?
    var messages: [ConversationMessage] = []
    var textSegment = 0
    var planToolCalls: Set<String> = []
    var alwaysApproves: Bool?
    var planning = false
    var modeID = "default"
    var planFile: String?
    var context: AgentContextUsage?

    init(id: String, directory: String, model: ModelSelection?) {
      self.id = id
      self.directory = directory
      self.model = model
    }
  }

  private struct PendingPermission {
    let rpcID: Asked
    let sessionID: String
    let optionsByDecision: [PermissionDecision: String]
    let rejectOptionID: String?
    var isElicitation = false
    var isPicture = false
  }

  private struct PendingPlan {
    let rpcID: Asked
    let sessionID: String
  }

  private struct PendingAsk {
    let rpcID: Asked
    let sessionID: String
    let parts: [(question: String, labels: [String], previews: [String: String], multiple: Bool)]
  }

  private enum Waiting {
    case permission(PendingPermission)
    case plan(PendingPlan)
    case ask(PendingAsk)

    var permission: PendingPermission? { if case let .permission(found) = self { found } else { nil } }
    var plan: PendingPlan? { if case let .plan(found) = self { found } else { nil } }
    var ask: PendingAsk? { if case let .ask(found) = self { found } else { nil } }

    var rpcID: Asked {
      switch self {
      case let .permission(found): found.rpcID
      case let .plan(found): found.rpcID
      case let .ask(found): found.rpcID
      }
    }
  }

  private func waiting<Found>(_ requestID: String, _ kind: (Waiting) -> Found?) -> Found? {
    lock.withLock { ledger[requestID].flatMap(kind) }
  }

  private func take<Found>(_ requestID: String, _ kind: (Waiting) -> Found?) -> Found? {
    lock.withLock {
      guard let found = ledger[requestID].flatMap(kind) else { return nil }
      _ = ledger.take(requestID)
      return found
    }
  }

  func probe() async -> AgentAvailability {
    guard let executable = await locate() else { return .notInstalled }
    if let availability = agent.reads.availability { return await availability(executable) }
    do {
      let result = try await connect()
      _ = result
      guard let version = await version() else {
        return .unavailable(AgentAvailability.silent(agent.displayName))
      }
      return .available(version: version)
    } catch {
      log.notice("\(self.agent.displayName, privacy: .public) did not start: \(error.localizedDescription, privacy: .public)")
      return .unavailable(AgentAvailability.silent(agent.displayName))
    }
  }

  func availableModels() async throws -> [AgentModelOption] {
    if let models = agent.reads.models {
      guard let executable = await locate() else { throw AgentClientError.notInstalled }
      return try await models(executable)
    }
    let initialized = try await connect()
    let models: JSONObject
    if let state = initialized.object("_meta")?.object("modelState"),
       !state.array("availableModels").isEmpty {
      models = state
    } else {
      let result = try await request("session/new", params: [
        "cwd": FileManager.default.currentDirectoryPath,
        "mcpServers": []
      ])
      guard let listed = result.object("models") else {
        throw AgentClientError.transport("\(agent.displayName) opened a session without a model list.")
      }
      models = listed
    }
    let current = models.string("currentModelId")
    let options = models.array("availableModels").compactMap { model -> AgentModelOption? in
      guard let id = model.string("modelId") else { return nil }
      return AgentModelOption(
        selection: ModelSelection(providerID: provider.rawValue, modelID: id),
        isDefault: id == current,
        effortOptions: Self.efforts(in: model)
      )
    }
    guard !options.isEmpty else {
      throw AgentClientError.transport("\(agent.displayName) listed no models.")
    }
    return options
  }

  func usageLimits() async -> AgentUsage? {
    if let limits = agent.reads.limits {
      guard let executable = await locate() else { return nil }
      switch await limits(executable) {
      case let .answered(usage): return usage
      case .unsupported: break
      }
    }
    guard let usage = agent.usage,
          (try? await connect()) != nil,
          let result = try? await request(usage.method, params: [:])
    else { return nil }
    return usage.read(result)
  }

  private static func efforts(in model: JSONObject) -> [AgentEffortOption] {
    model.object("_meta")?.array("reasoningEfforts").compactMap { effort in
      guard let value = effort.string("value") ?? effort.string("id") else { return nil }
      return AgentEffortOption(
        value: value,
        label: effort.string("label"),
        detail: effort.string("description")
      )
    } ?? []
  }

  func createSession(id: String, options: AgentSessionOptions) async throws -> RemoteSessionInfo {
    let lane = lane(for: options)
    _ = try await connect(lane)
    var params: [String: Any] = ["cwd": options.directory, "mcpServers": [Any]()]
    let forking = options.forkFrom != nil && offers("fork", on: lane)
    if forking, let fork = options.forkFrom { params["sessionId"] = fork.sessionID }
    let result = try await request(forking ? "session/fork" : "session/new", on: lane, params: params)
    guard let sessionID = result.string("sessionId") else {
      throw AgentClientError.transport("\(agent.displayName) did not return a session id.")
    }
    place(sessionID, on: lane)

    let session = LiveSession(id: sessionID, directory: options.directory, model: options.model)
    session.effort = options.effort
    lock.withLock {
      sessions[sessionID] = session
      wantedOptions[sessionID] = options
    }
    await applyLeniently(model: options.model, effort: options.effort, to: sessionID)
    if agent.modeID(options) != "default" { try? await set(mode: agent.modeID(options), on: sessionID) }
    try? await set(alwaysApproving: Self.alwaysApproves(options), on: sessionID)

    return RemoteSessionInfo(
      id: sessionID,
      title: provider.shortDisplayName,
      directory: options.directory,
      model: options.model
    )
  }

  private func applyLeniently(model: ModelSelection?, effort: String?, to sessionID: String) async {
    if let model { try? await set(model: model, on: sessionID) }
    if let effort, agent.effortConfigID != nil { try? await set(effort: effort, on: sessionID) }
  }

  private func set(model: ModelSelection, on sessionID: String) async throws {
    if let config = agent.modelConfigID {
      _ = try await request("session/set_config_option", params: [
        "sessionId": sessionID, "configId": config, "value": model.modelID
      ])
      return
    }
    _ = try await request("session/set_model", params: [
      "sessionId": sessionID, "modelId": model.modelID
    ])
  }

  private func set(mode: String, on sessionID: String) async throws {
    _ = try await request("session/set_mode", params: ["sessionId": sessionID, "modeId": mode])
    lock.withLock {
      sessions[sessionID]?.modeID = mode
      sessions[sessionID]?.planning = mode == "plan"
    }
  }

  static let alwaysApproveMode = "alwaysApprove"

  static func alwaysApproves(_ options: AgentSessionOptions) -> Bool {
    options.permissionMode == alwaysApproveMode && !options.readOnly
  }

  private func set(alwaysApproving: Bool, on sessionID: String) async throws {
    guard agent.alwaysApproveCommand,
          lock.withLock({ sessions[sessionID]?.alwaysApproves }) != alwaysApproving
    else { return }
    _ = try await request("session/prompt", params: [
      "sessionId": sessionID,
      "prompt": [["type": "text", "text": "/always-approve " + (alwaysApproving ? "on" : "off")]],
    ])
    lock.withLock { sessions[sessionID]?.alwaysApproves = alwaysApproving }
  }

  private func set(effort: String, on sessionID: String) async throws {
    guard let config = agent.effortConfigID else { return }
    _ = try await request("session/set_config_option", params: [
      "sessionId": sessionID, "configId": config, "value": effort
    ])
  }

  func prepareSession(_ id: String, options: AgentSessionOptions) async throws {
    let lane = lane(for: options)
    if lane != self.lane(of: id) {
      await letGo(id)
      place(id, on: lane)
    }
    lock.withLock { wantedOptions[id] = options }
    _ = try await connect(lane)
    try await ensureLoaded(id)
    let current = lock.withLock { () -> (model: ModelSelection?, effort: String?, mode: String) in
      let session = sessions[id]
      defer {
        session?.directory = options.directory
      }
      return (session?.model, session?.effort, session?.modeID ?? "default")
    }
    if agent.modeID(options) != current.mode {
      try await set(mode: agent.modeID(options), on: id)
    }
    if let model = options.model, model.modelID != current.model?.modelID {
      try await set(model: model, on: id)
      lock.withLock { sessions[id]?.model = model }
    }
    if let effort = options.effort, effort != current.effort, agent.effortConfigID != nil {
      try await set(effort: effort, on: id)
    }
    lock.withLock { sessions[id]?.effort = options.effort }
    try await set(alwaysApproving: Self.alwaysApproves(options), on: id)
  }

  func setPermissionMode(_ mode: String?, sessionID: String) async throws {
    lock.withLock { wantedOptions[sessionID]?.permissionMode = mode }
  }

  func loadSession(id: String) async throws -> RemoteSessionSnapshot {
    let live = lock.withLock { sessions[id] }
    let state: ConversationExecutionState = live?.pendingMessageID == nil ? .idle : .working
    let found: DiskTranscript?
    do {
      found = try agent.history?(id)
    } catch {
      throw AgentClientError.transport(String(describing: error))
    }
    if let disk = found {
      let turn = lock.withLock { (live?.messages ?? [], live?.pendingMessageID) }
      return try RemoteSessionSnapshot.assemble(
        id: id, name: provider.shortDisplayName,
        record: .init(
          title: disk.title, directory: disk.directory,
          messages: Self.record(disk.messages, joinedWith: turn.0, running: turn.1)),
        live: live.map { .init(directory: $0.directory, model: $0.model, state: state) },
        open: openInteractions(in: id))
    }
    if agent.history != nil, live == nil { throw AgentClientError.sessionNotFound }
    if live == nil { try await ensureLoaded(id) }
    let session = lock.withLock { sessions[id] } ?? LiveSession(
      id: id, directory: FileManager.default.currentDirectoryPath, model: nil
    )
    return RemoteSessionSnapshot(
      info: RemoteSessionInfo(
        id: session.id,
        title: provider.shortDisplayName,
        directory: session.directory,
        model: session.model
      ),
      messages: session.messages,
      state: state,
      openInteractions: openInteractions(in: id)
    )
  }

  static func record(
    _ record: [ConversationMessage], joinedWith live: [ConversationMessage], running pending: String?
  ) -> [ConversationMessage] {
    var messages = record
    let sent = live.filter { $0.role == .user }
    var recorded = messages.indices.filter { messages[$0].role == .user }
    var dated = sent
    while let index = recorded.last, let request = dated.last,
          Self.sameWords(messages[index], request) {
      messages[index].createdAt = request.createdAt
      recorded.removeLast()
      dated.removeLast()
    }
    guard let pending, let start = live.firstIndex(where: { $0.id == pending }) else { return messages }
    if let last = messages.lastIndex(where: { $0.role == .user }), Self.sameWords(messages[last], live[start]) {
      messages.removeSubrange(last...)
    }
    return messages + live[start...]
  }

  private static func sameWords(_ one: ConversationMessage, _ other: ConversationMessage) -> Bool {
    func words(_ message: ConversationMessage) -> String {
      message.plainText.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    return words(one) == words(other)
  }

  private func ensureLoaded(_ id: String) async throws {
    guard lock.withLock({ sessions[id] }) == nil else { return }
    let wanted = lock.withLock { wantedOptions[id] }
    let directory = wanted?.directory ?? FileManager.default.currentDirectoryPath
    do {
      _ = try await request(offers("resume", on: lane(of: id)) ? "session/resume" : "session/load", params: [
        "sessionId": id, "cwd": directory, "mcpServers": [Any]()
      ])
    } catch {
      log.debug("session/load refused \(id, privacy: .public): \(String(describing: error), privacy: .public)")
      throw AgentClientError.sessionNotFound
    }
    lock.withLock {
      if sessions[id] == nil {
        let session = LiveSession(id: id, directory: directory, model: wanted?.model)
        session.effort = wanted?.effort
        sessions[id] = session
      }
    }
    await applyLeniently(model: wanted?.model, effort: wanted?.effort, to: id)
    if let wanted {
      if agent.modeID(wanted) != "default" { try? await set(mode: agent.modeID(wanted), on: id) }
      if Self.alwaysApproves(wanted) { try? await set(alwaysApproving: true, on: id) }
    }
  }

  func messageExists(id: String, in sessionID: String) async throws -> Bool {
    lock.withLock { sessions[sessionID]?.messages.contains { $0.id == id } ?? false }
  }

  static func promptBlocks(text: String, attachments: [OutgoingAttachment]) -> [[String: Any]] {
    var blocks: [[String: Any]] = []
    if !text.isEmpty { blocks.append(["type": "text", "text": text]) }
    for attachment in attachments {
      let mime = attachment.mimeType ?? MIMEType.guess(for: attachment.url) ?? ""
      if mime.hasPrefix("image/"), let data = try? Data(contentsOf: attachment.url) {
        blocks.append(["type": "image", "mimeType": mime, "data": data.base64EncodedString()])
      } else {
        blocks.append(["type": "text", "text": "Attached file: \(attachment.url.path)"])
      }
    }
    return blocks
  }

  func send(
    messageID: String,
    text: String,
    attachments: [OutgoingAttachment],
    to sessionID: String
  ) async throws {
    _ = try await connect(lane(of: sessionID))
    try await ensureLoaded(sessionID)
    guard lock.withLock({ sessions[sessionID] }) != nil else {
      throw AgentClientError.sessionNotFound
    }

    lock.withLock {
      ledger.forgetAnsweredByMessage(in: sessionID)
      sessions[sessionID]?.pendingMessageID = messageID
      sessions[sessionID]?.textSegment = 0
      sessions[sessionID]?.messages.append(
        ConversationMessage(id: messageID, role: .user, createdAt: Date(), parts: [
          .text(TextPart(id: "\(messageID)-text", kind: .text, text: text))
        ])
      )
    }
    emit(.executionStateChanged(sessionID: sessionID, state: .working))

    Task { [weak self] in
      guard let self else { return }
      do {
        let result = try await self.request("session/prompt", params: [
          "sessionId": sessionID,
          "prompt": Self.promptBlocks(text: text, attachments: attachments)
        ], deadline: nil, keepingRefusal: true)
        self.finishTurn(sessionID: sessionID, stopReason: result.string("stopReason"))
      } catch {
        self.finishTurn(sessionID: sessionID, stopReason: nil, failure: self.turnFailure(error))
      }
    }
  }

  private func turnFailure(_ error: Error) -> MessageFailure {
    guard let refusal = error as? JSONRPCPeer.Failure else {
      return MessageFailure(name: "\(agent.displayName)TurnError", message: error.localizedDescription)
    }
    return MessageFailure(
      name: refusal.reason ?? "\(agent.displayName)TurnError",
      message: refusal.detail ?? refusal.message,
      rateLimit: RateLimitHit.acp(refusal))
  }

  private func finishTurn(sessionID: String, stopReason: String?, failure: MessageFailure? = nil) {
    let planFile = lock.withLock { () -> String? in
      defer { sessions[sessionID]?.planFile = nil }
      return sessions[sessionID]?.planning == true ? sessions[sessionID]?.planFile : nil
    }
    if stopReason == "end_turn", let planFile,
       let markdown = try? String(contentsOfFile: planFile, encoding: .utf8),
       !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
       let conversationID = lock.withLock({ conversationResolver })?(sessionID) {
      emit(.interactionAsked(PendingInteraction(
        id: "plan-\(UUID().uuidString)", conversationID: conversationID, remoteSessionID: sessionID,
        kind: .plan(PlanPrompt(markdown: markdown, toolCallID: nil, endedTurn: true, answers: [.proceed]))
      )))
    }
    let recordedLimit = stopReason == "end_turn" ? agent.turnLimit?(sessionID) : nil
    let limit = recordedLimit ?? failure
    let finished: (reply: ConversationMessage, wording: [String])? = lock.withLock {
      guard let session = sessions[sessionID], let messageID = session.pendingMessageID
      else { return nil }
      session.pendingMessageID = nil
      let replyID = "\(messageID)-reply"
      guard let index = session.messages.firstIndex(where: { $0.id == replyID }) else { return nil }
      session.messages[index].completedAt = Date()
      var wording: [String] = []
      if recordedLimit != nil {
        wording = session.messages[index].parts.compactMap { if case .text = $0 { $0.id } else { nil } }
        session.messages[index].parts.removeAll { wording.contains($0.id) }
      }
      return (session.messages[index], wording)
    }
    if let finished {
      emit(.messageUpdated(sessionID: sessionID, message: finished.reply))
      for part in finished.wording {
        emit(.partRemoved(sessionID: sessionID, messageID: finished.reply.id, partID: part))
      }
    }
    if let limit {
      emit(.sessionFailed(sessionID: sessionID, failure: limit))
      emit(.executionStateChanged(sessionID: sessionID, state: limit.rateLimit != nil ? .rateLimited : .failed))
    } else {
      emit(.executionStateChanged(sessionID: sessionID, state: .idle))
    }
  }

  func stop(sessionID: String) async throws {
    notify("session/cancel", params: ["sessionId": sessionID])
  }

  func answerQuestion(requestID: String, sessionID: String, answers: [[String]]) async throws {
    guard let ask = take(requestID, \.ask) else {
      throw AgentClientError.requestGone
    }
    respond(to: ask.rpcID, result: Self.askResult(ask.parts, answers: answers))
  }

  func rejectQuestion(requestID: String, sessionID: String) async throws {
    guard let ask = take(requestID, \.ask) else {
      throw AgentClientError.requestGone
    }
    respond(to: ask.rpcID, result: ["outcome": "cancelled"])
  }

  static func askResult(
    _ parts: [(question: String, labels: [String], previews: [String: String], multiple: Bool)],
    answers: [[String]]
  ) -> [String: Any] {
    var chosen: [String: [String]] = [:]
    var annotations: [String: [String: String]] = [:]
    for (index, part) in parts.enumerated() {
      let values = (index < answers.count ? answers[index] : [])
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
      guard !values.isEmpty else { continue }
      let labels = values.filter(part.labels.contains)
      let notes = values.filter { !part.labels.contains($0) }
      chosen[part.question] = labels.isEmpty ? ["Other"] : labels
      var annotation: [String: String] = [:]
      if !part.multiple, let preview = labels.compactMap({ part.previews[$0] }).first { annotation["preview"] = preview }
      if !notes.isEmpty { annotation["notes"] = notes.joined(separator: "\n") }
      if !annotation.isEmpty { annotations[part.question] = annotation }
    }
    var result: [String: Any] = ["outcome": "accepted", "answers": chosen]
    if !annotations.isEmpty { result["annotations"] = annotations }
    return result
  }

  func answerPermission(
    requestID: String,
    sessionID: String,
    decision: PermissionDecision,
    message: String?
  ) async throws {
    guard let waiting = waiting(requestID, \.permission) else {
      throw AgentClientError.requestGone
    }
    let option = waiting.isElicitation ? nil : Self.option(for: decision, among: waiting.optionsByDecision)
    guard waiting.isElicitation || option != nil else {
      throw AgentClientError.transport("\(agent.displayName) offered no option for that answer.")
    }
    guard take(requestID, \.permission) != nil else {
      throw AgentClientError.requestGone
    }
    if waiting.isElicitation {
      respond(to: waiting.rpcID, result: Self.elicitationResult(decision))
      emit(.interactionResolved(
        sessionID: sessionID, requestID: requestID, resolution: .permission(decision)))
      return
    }
    respond(to: waiting.rpcID, result: [
      "outcome": ["outcome": "selected", "optionId": option ?? ""]
    ])
    emit(.interactionResolved(
      sessionID: sessionID,
      requestID: requestID,
      resolution: .permission(decision)
    ))
  }

  func answerPlan(
    requestID: String,
    sessionID: String,
    decision: PlanDecision,
    feedback: String?
  ) async throws {
    guard let waiting = waiting(requestID, \.plan) else {
      throw AgentClientError.requestGone
    }
    try deliver(to: waiting.rpcID, result: Self.planResult(decision, feedback: feedback))
    _ = take(requestID, \.plan)
    if decision == .approved, var options = lock.withLock({ wantedOptions[sessionID] }),
       lock.withLock({ sessions[sessionID]?.planning ?? false }) {
      options.planMode = false
      lock.withLock { wantedOptions[sessionID] = options }
      try? await set(mode: agent.modeID(options), on: sessionID)
    }
    emit(.interactionResolved(
      sessionID: sessionID,
      requestID: requestID,
      resolution: .plan(decision)
    ))
  }

  static func option(
    for decision: PermissionDecision, among offered: [PermissionDecision: String]
  ) -> String? {
    offered[decision]
  }

  static func elicitationResult(_ decision: PermissionDecision) -> [String: Any] {
    decision == .reject ? ["outcome": "decline"] : ["outcome": "accept", "content": [String: Any]()]
  }

  static func planResult(_ decision: PlanDecision, feedback: String?) -> [String: Any] {
    var result: [String: Any] = ["outcome": decision.rawValue]
    let words = feedback?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if decision == .cancelled, !words.isEmpty { result["feedback"] = words }
    return result
  }

  func events() -> AsyncStream<AgentEventEnvelope> {
    AsyncStream { continuation in
      lock.withLock { self.eventContinuation = continuation }
    }
  }

  func shutdown() async {
    await shutdown(.usual)
    await shutdown(.apart)
  }

  private func shutdown(_ lane: Lane) async {
    let (peer, process) = lock.withLock { (peers[lane], processes[lane]) }
    peer?.stopListening()
    process?.closeInput()
    process?.terminate()
    lock.withLock {
      processes[lane] = nil
      peers[lane] = nil
      startTasks[lane] = nil
      sessions = sessions.filter { (apartSessions.contains($0.key) ? Lane.apart : .usual) != lane }
      _ = ledger.expire { $0.ask == nil && $0.rpcID.lane == lane }
    }
  }

  func restartIdleProcess() async { await shutdown() }

  func release(sessionID: String) async {
    await letGo(sessionID)
    place(sessionID, on: .usual)
  }

  private func letGo(_ sessionID: String) async {
    let lane = lane(of: sessionID)
    let loaded = lock.withLock {
      defer {
        sessions[sessionID] = nil
        wantedOptions[sessionID] = nil
      }
      return sessions[sessionID] != nil && peers[lane]?.isRunning == true
    }
    if loaded, offers("close", on: lane) {
      _ = try? await request("session/close", params: ["sessionId": sessionID])
    }
  }

  private func offers(_ capability: String, on lane: Lane) -> Bool {
    lock.withLock { sessionOffers[lane]?.contains(capability) == true }
  }

  private func lane(of sessionID: String) -> Lane {
    lock.withLock { apartSessions.contains(sessionID) } ? .apart : .usual
  }

  private func lane(for options: AgentSessionOptions) -> Lane {
    guard let apart = agent.apart, !options.readOnly, apart.takes(options.permissionMode) else { return .usual }
    return .apart
  }

  private func place(_ sessionID: String, on lane: Lane) {
    lock.withLock { apartSessions.toggle(sessionID, on: lane == .apart) }
  }

  @discardableResult
  private func connect(_ lane: Lane = .usual) async throws -> JSONObject {
    let task = lock.withLock { () -> Task<JSONObject, Error> in
      if let started = startTasks[lane] { return started }
      let task = Task { try await self.launch(lane) }
      startTasks[lane] = task
      return task
    }
    do {
      return try await task.value
    } catch {
      lock.withLock { startTasks[lane] = nil }
      throw error
    }
  }

  private func launch(_ lane: Lane) async throws -> JSONObject {
    guard let executable = await locate() else { throw AgentClientError.notInstalled }

    let process = JSONLineProcess(
      executable: executable,
      arguments: lane == .apart ? agent.apart?.arguments ?? agent.arguments : agent.arguments,
      environment: agent.environment,
      category: agent.provider.rawValue
    )
    let peer = JSONRPCPeer(process, name: agent.displayName)
    peer.onRequest = { [weak self] method, id, params in
      self?.handleRequest(method, id: Asked(lane: lane, id: id), params: params)
    }
    peer.onNotification = { [weak self] method, params in self?.handleNotification(method, params: params) }
    peer.onEnd = { [weak self, weak process] in
      guard let self, let process else { return }
      self.ended(process, on: lane)
    }
    process.onExit = { [weak self, weak process, weak peer] status, stderr in
      guard let self else { return }
      self.lock.withLock {
        if let process, self.processes[lane] === process {
          self.processes[lane] = nil
          self.peers[lane] = nil
          self.startTasks[lane] = nil
        }
      }
      peer?.failCalls(with: AgentClientError.serverStartFailed(
        JSONLineProcess.exitDetail(status: status, stderr: stderr)
      ))
    }
    try process.start()
    lock.withLock {
      processes[lane] = process
      peers[lane] = peer
    }
    peer.listen()

    let answer: JSONObject
    do {
      answer = try await request("initialize", on: lane, params: [
        "protocolVersion": 1,
        "clientCapabilities": ["fs": ["readTextFile": false, "writeTextFile": false]]
      ])
    } catch {
      lock.withLock {
        if processes[lane] === process {
          processes[lane] = nil
          peers[lane] = nil
        }
      }
      peer.close()
      throw error
    }
    let offered = answer.object("agentCapabilities")?.object("sessionCapabilities")?.raw.keys.map { $0 } ?? []
    lock.withLock { sessionOffers[lane] = Set(offered) }
    scheduleRest()
    return answer
  }

  private func scheduleRest() {
    reaper.arm(after: idleExitDelay) { [weak self] in await self?.restIfUnused() }
  }

  private func restIfUnused() async {
    for lane in [Lane.usual, .apart] {
      let unused = lock.withLock {
        processes[lane] != nil && peers[lane]?.isAwaitingAnswers != true
          && !ledger.all.contains { $0.rpcID.lane == lane }
          && !sessions.values.contains { $0.pendingMessageID != nil && (apartSessions.contains($0.id) ? Lane.apart : .usual) == lane }
      }
      guard unused else { continue }
      log.debug("letting the idle \(self.provider.rawValue, privacy: .public) process go")
      await shutdown(lane)
    }
  }

  private func ended(_ process: JSONLineProcess, on lane: Lane) {
    let asked = lock.withLock { () -> [AgentEvent]? in
      guard processes[lane] == nil || processes[lane] === process else { return nil }
      sessions = sessions.filter { (apartSessions.contains($0.key) ? Lane.apart : .usual) != lane }
      return ledger.expire { $0.rpcID.lane == lane }
    }
    guard let asked else { return }
    for event in asked { emit(event) }
    if lock.withLock({ peers.values.allSatisfy { !$0.isRunning } }) { emit(.connection(.offline)) }
  }

  private func handleRequest(_ method: String, id: Asked, params: JSONObject) {
    if let planMethod = agent.planMethod, method == planMethod || method == "_" + planMethod {
      return handlePlan(id: id, params: params)
    }
    if agent.askMethods.contains(method) {
      return handleAsk(id: id, params: params)
    }
    if agent.elicitMethods.contains(method) {
      return handleElicitation(id: id, params: params)
    }
    guard method == "session/request_permission" else {
      // Answer -32601, never an empty result: the agent waits on it, and empty reads as success.
      respond(to: id, errorCode: -32601, message: "Boltty does not implement \(method).")
      return
    }
    guard let sessionID = params.string("sessionId") else {
      return respond(to: id, errorCode: -32602, message: "A permission request names its session.")
    }

    let options = params.array("options")
    var byDecision: [PermissionDecision: String] = [:]
    var reject: String?
    for option in options {
      guard let optionID = option.string("optionId") else { continue }
      switch option.string("kind") {
      case "allow_once": byDecision[.once] = optionID
      case "allow_always": byDecision[.always] = optionID
      case "reject_once":
        byDecision[.reject] = optionID
        reject = optionID
      case "reject_always":
        byDecision[.rejectAlways] = optionID
        if reject == nil { reject = optionID }
      default: continue
      }
    }

    let isPicture = Self.makesPicture(params.object("toolCall"))

    let requestID = params.object("toolCall")?.string("toolCallId") ?? UUID().uuidString
    lock.withLock {
      ledger.wait(requestID, in: sessionID, .permission(PendingPermission(
        rpcID: id,
        sessionID: sessionID,
        optionsByDecision: byDecision,
        rejectOptionID: reject,
        isPicture: isPicture
      )))
    }

    guard let conversationID = lock.withLock({ conversationResolver })?(sessionID) else {
      if let reject { respond(to: id, result: ["outcome": ["outcome": "selected", "optionId": reject]]) }
      lock.withLock { _ = ledger.take(requestID) }
      return
    }
    let tool = params.object("toolCall")
    let asked = Self.permissionSubject(of: tool)
    emit(.interactionAsked(PendingInteraction(
      id: requestID,
      conversationID: conversationID,
      remoteSessionID: sessionID,
      kind: .permission(PermissionPrompt(
        action: asked.action,
        resources: asked.resources,
        savePatterns: [],
        toolCallID: tool?.string("toolCallId"),
        offersAlways: byDecision[.always] != nil,
        alwaysReach: byDecision[.always] == nil ? nil : Self.alwaysReach(of: tool),
        offersRejectAlways: byDecision[.rejectAlways] != nil
      ))
    )))
  }

  static func alwaysReach(of tool: JSONObject?) -> String {
    guard let command = tool?.object("rawInput")?.string("command"), !command.isEmpty else {
      return String(localized: "in every Grok chat")
    }
    return String(localized: "to \(command) in every Grok chat")
  }

  static func makesPicture(_ tool: JSONObject?) -> Bool {
    let name = tool?.object("_meta")?.object("x.ai/tool")?.string("name")
    return name == "image_gen" || name == "image_edit"
  }

  static func permissionSubject(of tool: JSONObject?) -> (action: String, resources: [String]) {
    let command = tool?.object("rawInput")?.string("command")
    let paths = (tool?.array("locations") ?? []).compactMap { $0.string("path") }
    let title = tool?.string("title")
    let kind = tool?.string("kind")
    let label = tool?.object("_meta")?.object("x.ai/tool")?.string("label")
    let action = (kind == "other" ? label : nil) ?? kind ?? (command == nil ? title : "execute") ?? "run a tool"
    if let command { return (action, [command]) }
    if !paths.isEmpty { return (action, paths) }
    if let title, title != action { return (action, [title]) }
    return (action, [])
  }

  private func handleAsk(id: Asked, params outer: JSONObject) {
    let params = outer.object("params").flatMap { $0.raw["questions"] != nil ? $0 : nil } ?? outer
    guard let sessionID = params.string("sessionId") else {
      return respond(to: id, errorCode: -32602, message: "A question names its session.")
    }
    guard let conversationID = lock.withLock({ conversationResolver })?(sessionID) else {
      return respond(to: id, result: ["outcome": "cancelled"])
    }
    let questions = params.array("questions")
    var parts: [(question: String, labels: [String], previews: [String: String], multiple: Bool)] = []
    var items: [QuestionItem] = []
    for question in questions {
      let text = question.string("question") ?? ""
      var options = question.array("options")
      if options.isEmpty { options = [JSONObject(["label": "OK", "description": "Continue"])] }
      let labels = options.compactMap { $0.string("label") }
      var previews: [String: String] = [:]
      for option in options {
        if let label = option.string("label"), let preview = option.string("preview") { previews[label] = preview }
      }
      let multiple = question.bool("multiSelect") ?? false
      parts.append((text, labels, previews, multiple))
      items.append(QuestionItem(
        key: question.string("id"),
        header: "",
        question: text,
        choices: options.compactMap { option in
          guard let label = option.string("label") else { return nil }
          return AgentChoice(value: label, label: label, detail: option.string("description"))
        },
        allowsMultiple: multiple,
        allowsCustom: true
      ))
    }
    let requestID = params.string("toolCallId") ?? UUID().uuidString
    lock.withLock { ledger.wait(requestID, in: sessionID, .ask(PendingAsk(rpcID: id, sessionID: sessionID, parts: parts))) }
    emit(.interactionAsked(PendingInteraction(
      id: requestID,
      conversationID: conversationID,
      remoteSessionID: sessionID,
      kind: .question(QuestionPrompt(items: items, toolCallID: params.string("toolCallId")))
    )))
  }

  private func handleElicitation(id: Asked, params: JSONObject) {
    let toolCallID = params.string("toolCallId")
    guard let sessionID = params.string("sessionId"),
          let conversationID = lock.withLock({ conversationResolver })?(sessionID),
          let prompt = PermissionPrompt.elicitation(
            server: params.string("serverName") ?? "MCP", mode: params.string("mode"),
            message: params.string("message"), schema: params.object("requestedSchema"), toolCallID: toolCallID)
    else { return respond(to: id, result: ["outcome": "decline"]) }
    let requestID = toolCallID ?? UUID().uuidString
    lock.withLock {
      ledger.wait(requestID, in: sessionID, .permission(PendingPermission(
        rpcID: id, sessionID: sessionID, optionsByDecision: [:], rejectOptionID: nil, isElicitation: true)))
    }
    emit(.interactionAsked(PendingInteraction(
      id: requestID, conversationID: conversationID, remoteSessionID: sessionID, kind: .permission(prompt)
    )))
  }

  private func handlePlan(id: Asked, params: JSONObject) {
    guard let sessionID = params.string("sessionId") else {
      return respond(to: id, errorCode: -32602, message: "A plan names its session.")
    }
    let toolCallID = params.string("toolCallId")
    let markdown = params.string("planContent") ?? ""
    guard let conversationID = lock.withLock({ conversationResolver })?(sessionID) else {
      return respond(to: id, result: Self.planResult(.abandoned, feedback: nil))
    }
    let requestID = toolCallID ?? UUID().uuidString
    lock.withLock { ledger.wait(requestID, in: sessionID, .plan(PendingPlan(rpcID: id, sessionID: sessionID))) }
    writePlan(markdown, toolCallID: toolCallID, in: sessionID)
    emit(.interactionAsked(PendingInteraction(
      id: requestID,
      conversationID: conversationID,
      remoteSessionID: sessionID,
      kind: .plan(PlanPrompt(markdown: markdown, toolCallID: toolCallID, answers: [.approve, .requestChanges, .quit]))
    )))
  }

  private func writePlan(_ markdown: String, toolCallID: String?, in sessionID: String) {
    guard let messageID = lock.withLock({ sessions[sessionID]?.pendingMessageID }) else { return }
    let replyID = "\(messageID)-reply"
    if let toolCallID {
      lock.withLock { _ = sessions[sessionID]?.planToolCalls.insert(toolCallID) }
      let rowID = "\(replyID)-\(toolCallID)"
      let hadRow: Bool = lock.withLock {
        guard let session = sessions[sessionID],
              let index = session.messages.firstIndex(where: { $0.id == replyID }),
              session.messages[index].parts.contains(where: { $0.id == rowID }) else { return false }
        session.messages[index].removePart(id: rowID)
        return true
      }
      if hadRow { emit(.partRemoved(sessionID: sessionID, messageID: replyID, partID: rowID)) }
    }
    guard !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    let part = ConversationPart.text(TextPart(
      id: "\(replyID)-plan-\(toolCallID ?? UUID().uuidString)", kind: .text, text: markdown
    ))
    upsert(part, in: sessionID, replyID: replyID)
    lock.withLock { sessions[sessionID]?.textSegment += 1 }
    emit(.partUpdated(sessionID: sessionID, messageID: replyID, part: part))
  }

  private func isPlanTool(_ update: JSONObject, id toolID: String, in sessionID: String) -> Bool {
    guard agent.planMethod != nil else { return false }
    if lock.withLock({ sessions[sessionID]?.planToolCalls.contains(toolID) ?? false }) { return true }
    let isPlan = update.object("_meta")?.object("x.ai/tool")?.string("kind") == "exit_plan"
      || update.string("title") == "exit_plan_mode"
    if isPlan { lock.withLock { _ = sessions[sessionID]?.planToolCalls.insert(toolID) } }
    return isPlan
  }


  func commands(folder: String) async -> [AgentCommand] {
    if let commands = agent.reads.commands {
      guard let executable = await locate() else { return [] }
      return await commands(executable, folder)
    }
    return lock.withLock {
      if let known = commandsByFolder[folder] { return known }
      for (id, session) in sessions where session.directory == folder {
        if let listed = commandsBySession[id] { return listed }
      }
      return personalCommands
    }
  }

  static func commands(in listed: [JSONObject]) -> (all: [AgentCommand], personal: [AgentCommand]) {
    var all: [AgentCommand] = []
    var personal: [AgentCommand] = []
    var seen = Set<String>()
    for entry in listed {
      guard let meta = entry.object("_meta"), meta.string("path") != nil,
            let name = entry.string("name"), seen.insert(name).inserted
      else { continue }
      let hint = entry.object("input")?.string("hint")
      let command = AgentCommand(name: name, summary: entry.string("description") ?? "", argumentHint: hint)
      all.append(command)
      if meta.string("scope") != "project" { personal.append(command) }
    }
    return (all, personal)
  }

  private func rememberCommands(_ listed: [JSONObject], of sessionID: String) {
    let found = Self.commands(in: listed)
    // It can come before `session/new` answers and the session is known here.
    lock.withLock {
      commandsBySession[sessionID] = found.all
      personalCommands = found.personal
      if let folder = sessions[sessionID]?.directory { commandsByFolder[folder] = found.all }
    }
  }

  private func handleNotification(_ method: String, params: JSONObject) {
    guard method == "session/update" else { return }
    guard let sessionID = params.string("sessionId"),
          let update = params.object("update") else { return }

    if update.string("sessionUpdate") == "current_mode_update" {
      let mode = update.string("currentModeId") ?? "default"
      lock.withLock {
        sessions[sessionID]?.modeID = mode
        sessions[sessionID]?.planning = mode == "plan"
      }
      return
    }
    if update.string("sessionUpdate") == "available_commands_update" {
      rememberCommands(update.array("availableCommands"), of: sessionID)
      return
    }
    if update.string("sessionUpdate") == "usage_update" {
      if let used = update.int("used"), let size = update.int("size"), size > 0 {
        lock.withLock { sessions[sessionID]?.context = AgentContextUsage(usedTokens: used, limitTokens: size) }
      }
      return
    }

    let messageID = lock.withLock { sessions[sessionID]?.pendingMessageID }
    guard let messageID else { return }
    let replyID = "\(messageID)-reply"

    switch update.string("sessionUpdate") {
    case "agent_message_chunk":
      appendDelta(update, to: sessionID, replyID: replyID, kind: .text)
    case "agent_thought_chunk":
      appendDelta(update, to: sessionID, replyID: replyID, kind: .reasoning)
    case "tool_call", "tool_call_update":
      guard let toolID = update.string("toolCallId"),
            !isPlanTool(update, id: toolID, in: sessionID) else { return }
      let state: AgentActivity.State = switch update.string("status") {
      case "completed": .completed
      case "failed": .failed
      default: .running
      }
      if let path = update.object("rawInput").flatMap({ agent.planFile?($0) }) {
        lock.withLock { sessions[sessionID]?.planFile = path }
      }
      let id = "\(replyID)-\(toolID)"
      let input = update.object("rawInput")?.raw ?? [:]
      if let steps = AgentPlan.todos(input) {
        let plan = AgentPlan.activity(id: id, steps: steps)
        upsert(.activity(plan), in: sessionID, replyID: replyID)
        emit(.partUpdated(sessionID: sessionID, messageID: replyID, part: .activity(plan)))
        return
      }
      let known = lock.withLock { () -> AgentActivity? in
        guard let parts = sessions[sessionID]?.messages.first(where: { $0.id == replyID })?.parts else { return nil }
        for case let .activity(activity) in parts where activity.id == id { return activity }
        return nil
      }
      if known == nil { lock.withLock { sessions[sessionID]?.textSegment += 1 } }
      let name = known?.name ?? ACPToolCall.name(of: update) ?? "tool"
      let edits = update.array("content").filter { $0.string("type") == "diff" }
      let diff = FileDiff.joined(edits.compactMap(ACPToolCall.diff(of:))) ?? FileDiff.forTool(name, input: input)
      var activity = AgentActivity(
        id: id,
        name: name,
        summary: known?.summary ?? ACPToolCall.summary(of: update.object("rawInput")),
        state: state,
        detail: ACPToolCall.output(of: update),
        files: edits.compactMap { $0.string("path") },
        diff: diff,
        kind: ACPToolCall.kind(update.string("kind")),
        input: ACPToolCall.input(update.object("rawInput")),
        exitCode: state == .running ? nil : ACPToolCall.exitCode(of: update)
      )
      activity.fileDiffs = FileDiff.perFile(edits.compactMap { edit in
        edit.string("path").map { ($0, ACPToolCall.diff(of: edit)) }
      })
      if known == nil { activity.startedAt = Date() }
      if state != .running { activity.endedAt = Date() }
      upsert(.activity(activity), in: sessionID, replyID: replyID)
      emit(.partUpdated(sessionID: sessionID, messageID: replyID, part: .activity(activity)))
    case "plan":
      guard let steps = AgentPlan.todos(update.raw) else { return }
      let plan = AgentPlan.activity(id: "\(replyID)-plan", steps: steps)
      upsert(.activity(plan), in: sessionID, replyID: replyID)
      emit(.partUpdated(sessionID: sessionID, messageID: replyID, part: .activity(plan)))
    default:
      return
    }
  }

  private func appendDelta(
    _ update: JSONObject,
    to sessionID: String,
    replyID: String,
    kind: ConversationPart.TextKind
  ) {
    guard let delta = update.object("content")?.string("text"), !delta.isEmpty else { return }
    let segment = lock.withLock { sessions[sessionID]?.textSegment ?? 0 }
    let partID = "\(replyID)-\(kind.rawValue)" + (segment > 0 ? "-\(segment)" : "")
    let created = ensureReply(in: sessionID, replyID: replyID)
    lock.withLock {
      guard let session = sessions[sessionID],
            let index = session.messages.firstIndex(where: { $0.id == replyID }) else { return }
      session.messages[index].appendDelta(delta, toPart: partID, kind: kind)
    }
    if let created { emit(.messageUpdated(sessionID: sessionID, message: created)) }
    emit(.partDelta(
      sessionID: sessionID,
      messageID: replyID,
      partID: partID,
      kind: kind,
      delta: delta
    ))
  }

  private func upsert(_ part: ConversationPart, in sessionID: String, replyID: String) {
    let created = ensureReply(in: sessionID, replyID: replyID)
    lock.withLock {
      guard let session = sessions[sessionID],
            let index = session.messages.firstIndex(where: { $0.id == replyID }) else { return }
      session.messages[index].upsert(part)
    }
    if let created { emit(.messageUpdated(sessionID: sessionID, message: created)) }
  }

  private func ensureReply(in sessionID: String, replyID: String) -> ConversationMessage? {
    lock.withLock {
      guard let session = sessions[sessionID] else { return nil }
      if session.messages.contains(where: { $0.id == replyID }) { return nil }
      let reply = ConversationMessage(id: replyID, role: .agent, createdAt: Date(), parts: [])
      session.messages.append(reply)
      return reply
    }
  }

  static let requestDeadline = JSONRPCPeer.deadline

  private func request(
    _ method: String,
    on chosen: Lane? = nil,
    params: [String: Any],
    deadline: TimeInterval? = requestDeadline,
    keepingRefusal: Bool = false
  ) async throws -> JSONObject {
    let lane = chosen ?? (params["sessionId"] as? String).map(lane(of:)) ?? .usual
    guard let peer = lock.withLock({ peers[lane] }) else {
      throw AgentClientError.transport("\(agent.displayName) is not running.")
    }
    do {
      return try await peer.call(method, params: params, deadline: deadline)
    } catch let failure as JSONRPCPeer.Failure where !keepingRefusal {
      throw AgentClientError.transport(failure.message)
    }
  }

  private func notify(_ method: String, params: [String: Any]) {
    let lane = (params["sessionId"] as? String).map(lane(of:)) ?? .usual
    lock.withLock({ peers[lane] })?.notify(method, params: params)
  }

  private func respond(to id: Asked, result: [String: Any]) {
    try? lock.withLock({ peers[id.lane] })?.respond(to: id.id, result: result)
  }

  private func deliver(to id: Asked, result: [String: Any]) throws {
    guard let peer = lock.withLock({ peers[id.lane] }) else {
      throw AgentClientError.transport("\(agent.displayName) stopped responding.")
    }
    try peer.respond(to: id.id, result: result)
  }

  private func respond(to id: Asked, errorCode: Int, message: String) {
    lock.withLock({ peers[id.lane] })?.respond(to: id.id, errorCode: errorCode, message: message)
  }

  func contextUsage(sessionID: String) async -> AgentContextUsage? {
    lock.withLock { sessions[sessionID]?.context }
  }

  private func openInteractions(in sessionID: String) -> [PendingInteraction] {
    lock.withLock {
      ledger.open(in: sessionID)
    }
  }

  private func emit(_ event: AgentEvent) {
    let continuation = lock.withLock {
      ledger.note(event)
      return eventContinuation
    }
    continuation?.yield(
      AgentEventEnvelope(providerID: provider.rawValue, id: nil, sequence: nil, event: event)
    )
    if case let .executionStateChanged(_, state) = event, !state.blocksSending { scheduleRest() }
  }

  private func locate() async -> String? {
    if let executableOverride { return executableOverride }
    if let executable = agent.executable { return executable() }
    return await JSONLineProcess.locate(provider.program)
  }

  private func version() async -> String? {
    guard let executable = await locate(),
          let answer = await OneShotCommand.run(
            executable, ["--version"], deadline: OneShotCommand.versionDeadline
          )
    else { return nil }
    return answer.output
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .components(separatedBy: .newlines).first
  }
}

extension Set {
  mutating func toggle(_ member: Element, on: Bool) {
    if on { insert(member) } else { remove(member) }
  }
}

enum ACPToolCall {
  static func kind(_ raw: String?) -> AgentActivity.Kind? {
    switch raw {
    case "read": .read
    case "edit", "delete", "move": .edit
    case "search": .search
    case "execute": .command
    case "fetch": .browse
    default: nil
    }
  }

  static func input(_ raw: JSONObject?) -> String? {
    guard let raw else { return nil }
    for key in ["command", "cmd", "CommandLine", "query", "url", "Url", "pattern", "Query"] {
      if let value = raw.string(key), !value.isEmpty { return value }
    }
    return nil
  }

  /// The tool's own name: Grok's `title` turns into "Execute `…`" once the call is known (1.0.104).
  static func name(of update: JSONObject) -> String? {
    update.string("name") ?? update.object("_meta")?.object("x.ai/tool")?.string("name")
      ?? update.string("title") ?? update.string("kind")
  }

  static func summary(of raw: JSONObject?) -> String? {
    raw?.string("toolAction") ?? raw?.string("toolSummary")
  }

  /// Antigravity tells the model "Command exited with code N.\n\nCommand output:\n" before a command's
  /// output, at times after "Created At:" and "Completed At:" lines (1.5.25); the record keeps it without.
  static func withoutPreamble(_ text: String) -> String {
    let marks = ["Created At: ", "Completed At: ", "Command exited with code "]
    var lines = text.split(separator: "\n", omittingEmptySubsequences: false)[...]
    guard lines.first.map({ line in marks.contains { line.hasPrefix($0) } }) == true else { return text }
    while let line = lines.first, line.isEmpty || marks.contains(where: { line.hasPrefix($0) }) { lines = lines.dropFirst() }
    if lines.first == "Command output:" { lines = lines.dropFirst() }
    return lines.joined(separator: "\n")
  }

  static func diff(of edit: JSONObject) -> FileDiff? {
    guard let new = edit.string("newText") else { return nil }
    let details = edit.object("_meta")?.array("details") ?? []
    let placed = details.compactMap { detail -> FileDiff? in
      guard let old = detail.string("old_string"), let new = detail.string("new_string"),
            let oldLine = detail.int("old_line"), let newLine = detail.int("new_line") else { return nil }
      return old.isEmpty
        ? FileDiff.between(nil, new, isNewFile: true) : FileDiff.between(old, new, at: .init(old: oldLine, new: newLine))
    }
    if !details.isEmpty, placed.count == details.count { return FileDiff.joined(placed) }
    return FileDiff.between(edit.string("oldText"), new)
  }

  static func output(of update: JSONObject) -> String? {
    let words = update.array("content").compactMap { block -> String? in
      guard block.string("type") == "content" else { return nil }
      return block.object("content")?.string("text")
    }.joined(separator: "\n")
    // Grok's first update of a command carries the command's description where its output goes.
    if !words.isEmpty, words == update.object("rawInput")?.string("description") { return nil }
    if !words.isEmpty { return withoutPreamble(words) }
    if let text = update.string("rawOutput") { return text }
    let raw = update.object("rawOutput")
    return raw?.string("output") ?? raw?.string("stdout") ?? raw?.string("content")
  }

  static func exitCode(of update: JSONObject) -> Int? {
    let raw = update.object("rawOutput")
    return raw?.int("exit_code") ?? raw?.int("exitCode")
  }
}
