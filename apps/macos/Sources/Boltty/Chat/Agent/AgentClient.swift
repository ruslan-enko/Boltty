import Foundation

protocol AgentClient: AnyObject, Sendable {
  var provider: AgentId { get }

  var capabilities: AgentCapabilities { get }

  func probe() async -> AgentAvailability

  func availableModels() async throws -> [AgentModelOption]

  var modelListLifetime: TimeInterval { get }

  func makeSessionID() -> String

  func createSession(
    id: String,
    options: AgentSessionOptions
  ) async throws -> RemoteSessionInfo

  func prepareSession(_ id: String, options: AgentSessionOptions) async throws

  func loadSession(id: String) async throws -> RemoteSessionSnapshot

  func send(
    messageID: String,
    text: String,
    attachments: [OutgoingAttachment],
    to sessionID: String
  ) async throws

  func messageExists(id: String, in sessionID: String) async throws -> Bool

  func stop(sessionID: String) async throws

  func answerQuestion(
    requestID: String,
    sessionID: String,
    answers: [[String]]
  ) async throws

  func rejectQuestion(requestID: String, sessionID: String) async throws

  func answerPermission(
    requestID: String,
    sessionID: String,
    decision: PermissionDecision,
    message: String?
  ) async throws

  func answerPlan(
    requestID: String,
    sessionID: String,
    decision: PlanDecision,
    feedback: String?
  ) async throws

  func events() -> AsyncStream<AgentEventEnvelope>

  func setPermissionMode(_ mode: String?, sessionID: String) async throws

  /// nil means "cannot tell": the caller must re-read.

  func usageLimits() async -> AgentUsage?

  var signInCommand: String? { get }

  var account: AgentAccount.ID? { get }
  func accounts() async -> [AgentAccount]
  func choose(account: AgentAccount.ID)
  func account(of sessionID: String) -> AgentAccount.ID?
  func serving(_ sessionID: String) -> AgentClient

  func contextUsage(sessionID: String) async -> AgentContextUsage?

  func compact(sessionID: String) async throws

  func commands(folder: String) async -> [AgentCommand]

  func previewUndo(sessionID: String, question: Int, directory: String) async throws -> FileUndo
  func stopBackgroundWork(_ taskIDs: [String], sessionID: String) async throws
  func undo(sessionID: String, question: Int, directory: String) async throws -> FileUndo

  func steer(messageID: String, text: String, to sessionID: String) async throws

  func carry(_ turns: [CarriedHistory.Turn], into sessionID: String) async throws -> Bool


  func shutdown() async

  func release(sessionID: String) async

  func restartIdleProcess() async

  func chatTitle(sessionID: String, material: ChatNaming.Material) async -> String?

  func setConversationResolver(_ resolve: @escaping @Sendable (String) -> UUID?)
}

extension AgentClient {
  var modelListLifetime: TimeInterval { ConversationEngine.modelListLifetime }
  func prepareSession(_ id: String, options: AgentSessionOptions) async throws {}
  func usageLimits() async -> AgentUsage? { nil }
  var signInCommand: String? { provider.signInCommand }
  var account: AgentAccount.ID? { nil }
  func accounts() async -> [AgentAccount] { [] }
  func choose(account: AgentAccount.ID) {}
  func account(of sessionID: String) -> AgentAccount.ID? { account }
  func serving(_ sessionID: String) -> AgentClient { self }
  func commands(folder: String) async -> [AgentCommand] { [] }
  func stopBackgroundWork(_ taskIDs: [String], sessionID: String) async throws {
    throw AgentClientError.transport(String(localized: "This agent can't stop its background work."))
  }
  func previewUndo(sessionID: String, question: Int, directory: String) async throws -> FileUndo {
    throw AgentClientError.transport(String(localized: "This agent can't undo its changes."))
  }
  func undo(sessionID: String, question: Int, directory: String) async throws -> FileUndo {
    throw AgentClientError.transport(String(localized: "This agent can't undo its changes."))
  }
  func contextUsage(sessionID: String) async -> AgentContextUsage? { nil }
  func carry(_ turns: [CarriedHistory.Turn], into sessionID: String) async throws -> Bool { false }
  func steer(messageID: String, text: String, to sessionID: String) async throws {
    throw AgentClientError.transport(String(localized: "This agent can't take messages while it works."))
  }
  func compact(sessionID: String) async throws {
    throw AgentClientError.transport(String(localized: "This agent can't compact a chat."))
  }
  func setConversationResolver(_ resolve: @escaping @Sendable (String) -> UUID?) {}
  func answerPlan(
    requestID: String,
    sessionID: String,
    decision: PlanDecision,
    feedback: String?
  ) async throws {
    throw AgentClientError.requestGone
  }
  func setPermissionMode(_ mode: String?, sessionID: String) async throws {}
  func release(sessionID: String) async {}
  func restartIdleProcess() async {}
  func chatTitle(sessionID: String, material: ChatNaming.Material) async -> String? { nil }
}

struct AgentSessionOptions: Equatable, Sendable {
  var directory: String
  var model: ModelSelection?
  var effort: String?
  var permissionMode: String?
  var readOnly: Bool
  var planMode: Bool
  var forkFrom: ForkPoint?

  init(
    directory: String,
    model: ModelSelection? = nil,
    effort: String? = nil,
    permissionMode: String? = nil,
    readOnly: Bool = false,
    planMode: Bool = false,
    forkFrom: ForkPoint? = nil
  ) {
    self.directory = directory
    self.model = model
    self.effort = effort
    self.permissionMode = permissionMode
    self.readOnly = readOnly
    self.planMode = planMode
    self.forkFrom = forkFrom
  }
}

enum AgentAvailability: Equatable, Sendable {
  case available(version: String?)
  case notInstalled
  case needsLogin(String)
  case unavailable(String)

  static func silent(_ name: String) -> String { String(localized: "\(name) is installed but didn't answer.") }

  var isAvailable: Bool {
    if case .available = self { return true }
    return false
  }

  var isSignedOut: Bool {
    if case .needsLogin = self { return true }
    return false
  }

  var isInstalled: Bool {
    switch self {
    case .available, .needsLogin, .unavailable: return true
    case .notInstalled: return false
    }
  }
}

extension AgentClient {
  var providerID: String { provider.rawValue }

  func makeSessionID() -> String { AgentSessionID.opaque() }
}

enum AgentSessionID {
  static func opaque() -> String { "ses_" + suffix() }

  static func uuid() -> String { UUID().uuidString.lowercased() }

  private static func suffix() -> String {
    let alphabet = "abcdefghijklmnopqrstuvwxyz0123456789"
    return String((0..<24).map { _ in alphabet.randomElement()! })
  }
}

struct AgentModelOption: Identifiable, Equatable, Sendable {
  let selection: ModelSelection
  var isDefault: Bool
  var effortOptions: [AgentEffortOption] = []
  var id: String { "\(selection.providerID)/\(selection.modelID)" }
}

extension Array where Element == AgentModelOption {
  func option(stored: String?) -> AgentModelOption? {
    guard let stored, !stored.isEmpty else { return nil }
    return first { $0.id == stored } ?? first { $0.selection.modelID == stored }
  }

  func option(for selection: ModelSelection?) -> AgentModelOption? {
    guard let selection else { return nil }
    return first { $0.selection.providerID == selection.providerID && $0.selection.modelID == selection.modelID }
      ?? first { $0.selection.modelID == selection.modelID }
  }

  var agentDefault: AgentModelOption? { first(where: \.isDefault) ?? first }
}

struct AgentEffortOption: Identifiable, Equatable, Sendable {
  let value: String
  var label: String
  var detail: String?

  var id: String { value }

  init(value: String, label: String? = nil, detail: String? = nil) {
    self.value = value
    self.label = label ?? AgentEffortOption.title(for: value)
    self.detail = detail
  }

  static func title(for value: String) -> String {
    switch value {
    case "low": return String(localized: "Low")
    case "medium": return String(localized: "Medium")
    case "high": return String(localized: "High")
    case "xhigh": return String(localized: "Extra high")
    case "max": return String(localized: "Max")
    case "minimal", "none": return String(localized: "Minimal")
    default: return value.prefix(1).uppercased() + value.dropFirst()
    }
  }
}

struct FileUndo: Equatable, Sendable {
  var files: [String] = []
  var insertions: Int?
  var deletions: Int?
  var cutsHistory = false
}

struct RemoteSessionInfo: Equatable, Sendable {
  let id: String
  var title: String
  var directory: String
  var model: ModelSelection?
}

struct AskLedger<Pending> {
  private var waiting: [String: (sessionID: String, pending: Pending)] = [:]
  private var shown = OpenAsks()

  var isEmpty: Bool { waiting.isEmpty }

  var all: [Pending] { waiting.values.map(\.pending) }

  subscript(requestID: String) -> Pending? { waiting[requestID]?.pending }

  func isWaiting(in sessionID: String) -> Bool { waiting.values.contains { $0.sessionID == sessionID } }

  func firstID(where match: (Pending) -> Bool) -> String? {
    waiting.first { match($0.value.pending) }?.key
  }

  mutating func wait(_ requestID: String, in sessionID: String, _ pending: Pending) {
    waiting[requestID] = (sessionID, pending)
  }

  mutating func take(_ requestID: String) -> Pending? { waiting.removeValue(forKey: requestID)?.pending }

  mutating func expire(where match: (Pending) -> Bool = { _ in true }) -> [AgentEvent] {
    let gone = waiting.filter { match($0.value.pending) }
    for id in gone.keys { waiting[id] = nil }
    return gone.map { .interactionResolved(sessionID: $0.value.sessionID, requestID: $0.key, resolution: .expired) }
  }

  mutating func note(_ event: AgentEvent) { shown.note(event) }

  mutating func forgetAnsweredByMessage(in sessionID: String) { shown.forgetAnsweredByMessage(in: sessionID) }

  func open(in sessionID: String) -> [PendingInteraction] { shown.open(in: sessionID) { waiting[$0] != nil } }
}

private struct OpenAsks: Sendable {
  private var shown: [String: PendingInteraction] = [:]

  mutating func note(_ event: AgentEvent) {
    switch event {
    case let .interactionAsked(interaction): shown[interaction.id] = interaction
    case let .interactionResolved(_, requestID, _): shown[requestID] = nil
    default: break
    }
  }

  mutating func forgetAnsweredByMessage(in sessionID: String) {
    shown = shown.filter { !($0.value.remoteSessionID == sessionID && $0.value.waitsForMessage) }
  }

  func open(in sessionID: String, waiting: (String) -> Bool) -> [PendingInteraction] {
    shown.values
      .filter { $0.remoteSessionID == sessionID && ($0.waitsForMessage || waiting($0.id)) }
      .sorted { $0.askedAt < $1.askedAt }
  }
}

private extension PendingInteraction {
  var waitsForMessage: Bool {
    if case let .plan(plan) = kind { plan.isAnsweredByMessage } else { false }
  }
}

struct RemoteSessionSnapshot: Equatable, Sendable {
  var info: RemoteSessionInfo
  var messages: [ConversationMessage]
  var state: ConversationExecutionState
  var openInteractions: [PendingInteraction]
}

extension RemoteSessionSnapshot {
  struct Record {
    var title: String?
    var directory: String?
    var messages: [ConversationMessage]
  }

  struct Live {
    var directory: String
    var model: ModelSelection?
    var state: ConversationExecutionState
  }

  static func assemble(
    id: String, name: String, record: Record?, live: Live?, open: [PendingInteraction]
  ) throws -> RemoteSessionSnapshot {
    guard let record else {
      guard let live else { throw AgentClientError.sessionNotFound }
      return RemoteSessionSnapshot(
        info: RemoteSessionInfo(id: id, title: name, directory: live.directory, model: live.model),
        messages: [], state: live.state, openInteractions: open)
    }
    return RemoteSessionSnapshot(
      info: RemoteSessionInfo(
        id: id, title: record.title ?? name,
        directory: live?.directory ?? record.directory ?? NSHomeDirectory(),
        model: live?.model),
      messages: record.messages, state: live?.state ?? .idle, openInteractions: open)
  }
}

struct OutgoingAttachment: Equatable, Sendable {
  var url: URL
  var displayName: String
  var mimeType: String?
}

struct AgentEventEnvelope: Equatable, Sendable {
  var providerID: String?
  let id: String?
  let sequence: Int?
  let event: AgentEvent

  init(
    providerID: String? = nil,
    id: String? = nil,
    sequence: Int? = nil,
    event: AgentEvent
  ) {
    self.providerID = providerID
    self.id = id
    self.sequence = sequence
    self.event = event
  }

  func stamped(with providerID: String) -> AgentEventEnvelope {
    var copy = self
    copy.providerID = providerID
    return copy
  }
}

struct BackgroundTask: Equatable, Sendable {
  enum Kind: Equatable, Sendable {
    case command
    case agent
    case other
  }

  let id: String
  let kind: Kind
  let summary: String
}

struct AgentNote: Equatable, Sendable {
  enum Kind: Equatable, Sendable {
    case status
    case retry
    case warning
  }

  var kind: Kind
  var text: String
}

enum AgentEvent: Equatable, Sendable {
  case connection(AgentConnectionState)
  case messageUpdated(sessionID: String, message: ConversationMessage)
  case messageRemoved(sessionID: String, messageID: String)
  case partUpdated(sessionID: String, messageID: String, part: ConversationPart)
  case partDelta(
    sessionID: String,
    messageID: String,
    partID: String,
    kind: ConversationPart.TextKind,
    delta: String
  )
  case partRemoved(sessionID: String, messageID: String, partID: String)
  case executionStateChanged(sessionID: String, state: ConversationExecutionState)
  case sessionFailed(sessionID: String, failure: MessageFailure)
  case interactionAsked(PendingInteraction)
  case interactionResolved(
    sessionID: String,
    requestID: String,
    resolution: PendingInteraction.Resolution
  )
  case fileChanged(sessionID: String, path: String)
  case note(sessionID: String, note: AgentNote)
  case backgroundWork(sessionID: String, tasks: [BackgroundTask])
  case sessionDeleted(sessionID: String)
  case modelsChanged

  var sessionID: String? {
    switch self {
    case .connection, .modelsChanged: return nil
    case let .messageUpdated(id, _), let .messageRemoved(id, _),
         let .partUpdated(id, _, _), let .partDelta(id, _, _, _, _),
         let .partRemoved(id, _, _), let .executionStateChanged(id, _),
         let .sessionFailed(id, _), let .fileChanged(id, _), let .note(id, _), let .backgroundWork(id, _),
         let .sessionDeleted(id):
      return id
    case let .interactionAsked(interaction):
      return interaction.remoteSessionID
    case let .interactionResolved(id, _, _):
      return id
    }
  }
}

enum AgentClientError: LocalizedError, Equatable {
  case notInstalled
  case serverStartFailed(String)
  case startupTimedOut
  case processExited(Int32)
  case unauthorized
  case sessionNotFound
  case requestGone
  /// May or may not have been accepted: resolve by asking, never retry.
  case indeterminate(String)
  case transport(String)

  var errorDescription: String? {
    switch self {
    case .notInstalled:
      return String(localized: "That agent isn't installed.")
    case let .serverStartFailed(detail):
      return String(localized: "The agent couldn't start: \(detail)")
    case .startupTimedOut:
      return String(localized: "The agent didn't become ready in time.")
    case let .processExited(code):
      return String(localized: "The agent stopped unexpectedly (status \(code)).")
    case .unauthorized:
      return String(localized: "The agent rejected Boltty's credentials.")
    case .sessionNotFound:
      return String(localized: "This chat is no longer on the agent's server.")
    case .requestGone:
      return String(localized: "That request is no longer open.")
    case let .indeterminate(detail):
      return String(localized: "Boltty couldn't confirm whether that was sent: \(detail)")
    case let .transport(detail):
      return detail
    }
  }
}
