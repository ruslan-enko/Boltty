import Foundation

#if DEBUG
@propertyWrapper
final class Locked<Value>: @unchecked Sendable {
  private let lock = NSLock()
  private var value: Value

  init(wrappedValue: Value) { value = wrappedValue }

  var wrappedValue: Value {
    get { lock.withLock { value } }
    set { lock.withLock { value = newValue } }
  }
}

final class FakeAgentClient: AgentClient, @unchecked Sendable {
  var provider = AgentId.opencode
  var capabilities: AgentCapabilities = [
    .modelSelection, .modelSwitching, .effortReset, .permissions, .questions, .attachments, .images,
    .interrupt, .resumeSession, .workingDirectory
  ]

  func usageLimits() async -> AgentUsage? { usage }
  func contextUsage(sessionID: String) async -> AgentContextUsage? { context }
  func compact(sessionID: String) async throws {
    lock.withLock { compacted.append(sessionID) }
  }
  func activityHistory() async -> AgentActivityHistory? { history }
  func carry(_ turns: [CarriedHistory.Turn], into sessionID: String) async throws -> Bool {
    guard takesCarriedHistory else { return false }
    lock.withLock { carried.append((turns, sessionID)) }
    return true
  }

  func steer(messageID: String, text: String, to sessionID: String) async throws {
    if let steerError { throw steerError }
    lock.withLock { steered.append((messageID, text, sessionID)) }
  }

  private let lock = NSLock()
  private var continuation: AsyncStream<AgentEventEnvelope>.Continuation?
  private var sequence = 0

  @Locked private(set) var createdSessions: [RemoteSessionInfo] = []
  @Locked private(set) var createdOptions: [AgentSessionOptions] = []
  @Locked private(set) var permissionModeChanges: [(sessionID: String, mode: String?)] = []
  @Locked private(set) var sentMessages: [(id: String, text: String, sessionID: String)] = []
  @Locked private(set) var stopped: [String] = []
  @Locked private(set) var released: [String] = []
  @Locked private(set) var loadedSessions: [String] = []
  var isStreaming: Bool { lock.withLock { continuation != nil } }
  @Locked private(set) var questionReplies: [(requestID: String, answers: [[String]])] = []
  @Locked private(set) var permissionReplies: [(requestID: String, decision: PermissionDecision)] = []
  @Locked private(set) var permissionMessages: [String?] = []
  @Locked private(set) var planReplies: [(requestID: String, decision: PlanDecision, feedback: String?)] = []

  var availability: AgentAvailability = .available(version: "fake")
  var models: [AgentModelOption] = [
    AgentModelOption(
      selection: ModelSelection(providerID: "anthropic", modelID: "claude-sonnet-5"),
      isDefault: true
    )
  ]
  var usage: AgentUsage?
  var context: AgentContextUsage?
  @Locked private(set) var compacted: [String] = []
  var history: AgentActivityHistory?
  @Locked private(set) var steered: [(id: String, text: String, sessionID: String)] = []
  var takesCarriedHistory = false
  @Locked private(set) var carried: [(turns: [CarriedHistory.Turn], sessionID: String)] = []
  var steerError: AgentClientError?
  var createSessionError: AgentClientError?
  var sendError: AgentClientError?
  var sendErrorCount: Int?
  var sendHangs = false
  var modelsHang = false
  private var heldModelReads: [CheckedContinuation<Void, Never>] = []
  var existingMessages: Set<String> = []
  var existingMessagesAnswer: (@Sendable (String) -> Bool)?
  var existingMessagesError: AgentClientError?
  var permissionError: AgentClientError?
  var planError: AgentClientError?
  var questionError: AgentClientError?
  var snapshots: [String: RemoteSessionSnapshot] = [:]
  var loadSessionError: AgentClientError?
  var missedAnythingAnswer: Bool?

  func probe() async -> AgentAvailability { availability }

  @Locked private(set) var preparedSessions: [(id: String, options: AgentSessionOptions)] = []
  var prepareError: AgentClientError?
  func prepareSession(_ id: String, options: AgentSessionOptions) async throws {
    if let prepareError { throw prepareError }
    lock.withLock { preparedSessions.append((id, options)) }
  }

  private(set) var processRestarts = 0
  func restartIdleProcess() async { lock.withLock { processRestarts += 1 } }

  func availableModels() async throws -> [AgentModelOption] {
    await withCheckedContinuation { continuation in
      let held = lock.withLock { () -> Bool in
        guard modelsHang else { return false }
        heldModelReads.append(continuation)
        return true
      }
      if !held { continuation.resume() }
    }
    return models
  }

  func releaseModels() {
    let held = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
      modelsHang = false
      defer { heldModelReads.removeAll() }
      return heldModelReads
    }
    for continuation in held { continuation.resume() }
  }

  func createSession(
    id: String,
    options: AgentSessionOptions
  ) async throws -> RemoteSessionInfo {
    if let createSessionError { throw createSessionError }
    let info = RemoteSessionInfo(
      id: id, title: "Untitled", directory: options.directory, model: options.model
    )
    lock.withLock {
      createdSessions.append(info)
      createdOptions.append(options)
    }
    return info
  }

  func setPermissionMode(_ mode: String?, sessionID: String) async throws {
    lock.withLock { permissionModeChanges.append((sessionID, mode)) }
  }

  func missedAnything(sessionID: String) async -> Bool? { missedAnythingAnswer }

  func clearLoadedSessions() { lock.withLock { loadedSessions.removeAll() } }

  func loadSession(id: String) async throws -> RemoteSessionSnapshot {
    lock.withLock { loadedSessions.append(id) }
    if let loadSessionError { throw loadSessionError }
    guard let snapshot = snapshots[id] else { throw AgentClientError.sessionNotFound }
    return snapshot
  }

  func send(
    messageID: String,
    text: String,
    attachments: [OutgoingAttachment],
    to sessionID: String
  ) async throws {
    if let sendError, takeSendFailure() { throw sendError }
    if sendHangs { try await Task.sleep(nanoseconds: 60_000_000_000) }
    lock.withLock { sentMessages.append((messageID, text, sessionID)) }
    existingMessages.insert(messageID)
  }

  private func takeSendFailure() -> Bool {
    lock.withLock {
      guard let remaining = sendErrorCount else { return true }
      guard remaining > 0 else { return false }
      sendErrorCount = remaining - 1
      return true
    }
  }

  func messageExists(id: String, in sessionID: String) async throws -> Bool {
    if let existingMessagesError { throw existingMessagesError }
    if let existingMessagesAnswer { return existingMessagesAnswer(id) }
    return existingMessages.contains(id)
  }

  var stopDelays: [String: TimeInterval] = [:]

  func stop(sessionID: String) async throws {
    if let delay = lock.withLock({ stopDelays[sessionID] }) {
      try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
    }
    lock.withLock { stopped.append(sessionID) }
  }

  func release(sessionID: String) async {
    lock.withLock { released.append(sessionID) }
  }

  var chatTitleAnswer: String?
  @Locked private(set) var chatTitleRequests: [ChatNaming.Material] = []

  func chatTitle(sessionID: String, material: ChatNaming.Material) async -> String? {
    lock.withLock {
      chatTitleRequests.append(material)
      return chatTitleAnswer
    }
  }

  func answerQuestion(requestID: String, sessionID: String, answers: [[String]]) async throws {
    if let questionError { throw questionError }
    lock.withLock { questionReplies.append((requestID, answers)) }
  }

  func rejectQuestion(requestID: String, sessionID: String) async throws {
    if let questionError { throw questionError }
    lock.withLock { questionReplies.append((requestID, [])) }
  }

  func answerPermission(
    requestID: String,
    sessionID: String,
    decision: PermissionDecision,
    message: String?
  ) async throws {
    if let permissionError { throw permissionError }
    lock.withLock {
      permissionReplies.append((requestID, decision))
      permissionMessages.append(message)
    }
  }

  func answerPlan(
    requestID: String,
    sessionID: String,
    decision: PlanDecision,
    feedback: String?
  ) async throws {
    if let planError { throw planError }
    lock.withLock { planReplies.append((requestID, decision, feedback)) }
  }

  func events() -> AsyncStream<AgentEventEnvelope> {
    AsyncStream { continuation in
      lock.withLock { self.continuation = continuation }
    }
  }

  func shutdown() async {
    lock.withLock { continuation?.finish() }
  }

  func emit(_ event: AgentEvent, id: String? = nil, sequence explicit: Int? = nil) {
    let envelope = lock.withLock { () -> AgentEventEnvelope in
      self.sequence += 1
      return AgentEventEnvelope(
        id: id ?? "evt_\(self.sequence)",
        sequence: explicit ?? self.sequence,
        event: event
      )
    }
    continuation?.yield(envelope)
  }

  func streamReply(
    sessionID: String,
    messageID: String,
    partID: String = "prt_1",
    chunks: [String],
    finish: Bool = true
  ) {
    emit(.executionStateChanged(sessionID: sessionID, state: .working))
    emit(
      .messageUpdated(
        sessionID: sessionID,
        message: ConversationMessage(id: messageID, role: .agent, createdAt: Date())
      )
    )
    for chunk in chunks {
      emit(
        .partDelta(
          sessionID: sessionID,
          messageID: messageID,
          partID: partID,
          kind: .text,
          delta: chunk
        )
      )
    }
    guard finish else { return }
    emit(.executionStateChanged(sessionID: sessionID, state: .idle))
  }
}
#endif
