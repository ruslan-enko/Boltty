import Foundation

@MainActor
final class ChatOutbox {
  struct Sending {
    let text: String
    let messageCount: Int
    let sentAt: Date
  }

  struct ChatStart: Equatable {
    var model: ModelSelection?
    var effort: String?
    var permissionMode: String?
  }

  private struct Queued {
    var words: String
    var pictures: [ConversationAttachment]
    var draft: PromptDraft
  }

  private struct AutomaticRoute {
    var prompt: String
    var pictures: [ConversationAttachment]
    var tried: [String]
  }

  private let store: ConversationStore
  private let engine: ConversationEngine
  var settings: (_ providerID: String) -> ChatStart
  var onHandOver: (_ id: UUID) -> Void = { _ in }
  var dress: (_ words: String, _ id: UUID) -> String = { words, _ in words }
  var holds: (_ id: UUID) -> Bool = { _ in false }

  private var sending: [UUID: Sending] = [:]
  private var tasks: [UUID: Task<Void, Never>] = [:]
  private var failed: [UUID: String] = [:]
  private var queued: [UUID: Queued] = [:]
  private var automatic: [UUID: AutomaticRoute] = [:]
  private var handOvers: [UUID: AgentHandOver] = [:]

  init(store: ConversationStore, engine: ConversationEngine, settings: @escaping (_ providerID: String) -> ChatStart) {
    self.store = store
    self.engine = engine
    self.settings = settings
  }

  func pending(_ id: UUID) -> Sending? { sending[id] }
  func isSending(_ id: UUID) -> Bool { sending[id] != nil }
  func isRoutedAutomatically(_ id: UUID) -> Bool { automatic[id] != nil }
  func failedPrompt(_ id: UUID) -> String? { failed[id] }
  func queuedPrompt(_ id: UUID) -> String? { queued[id]?.words }
  func queuedPictures(_ id: UUID) -> [ConversationAttachment] { queued[id]?.pictures ?? [] }
  func handOver(_ id: UUID) -> AgentHandOver? { handOvers[id] }

  func start(_ prompt: String, pictures: [ConversationAttachment], in id: UUID, routedFrom providerID: String?) {
    if let providerID {
      automatic[id] = AutomaticRoute(prompt: prompt, pictures: pictures, tried: [providerID])
    }
    send(prompt, pictures: pictures, to: id)
  }

  func sendFollowUp(_ prompt: String, pictures: [ConversationAttachment] = [], to id: UUID) -> Bool {
    guard let conversation = store.conversation(id: id),
          !conversation.lastKnownState.blocksSending, sending[id] == nil
    else { return false }
    automatic[id] = nil
    handOvers[id] = nil
    send(prompt, pictures: pictures, to: id)
    return true
  }

  @discardableResult
  func queue(
    _ prompt: String, pictures: [ConversationAttachment] = [], draft: PromptDraft? = nil, to id: UUID
  ) -> BolttyAIFollowUp.QueuedSend {
    let outcome: BolttyAIFollowUp.QueuedSend = queued[id] == nil ? .queued : .added
    var waiting = queued[id] ?? Queued(words: "", pictures: [], draft: PromptDraft())
    waiting.words = QueuedWords.adding(prompt, to: queued[id]?.words)
    waiting.pictures += pictures
    waiting.draft.append(draft ?? PromptDraft(prompt))
    queued[id] = waiting
    store.objectWillChange.send()
    flush()
    return outcome
  }

  @discardableResult
  func steer(
    _ prompt: String, pictures: [ConversationAttachment] = [], draft: PromptDraft? = nil, to id: UUID
  ) -> BolttyAIFollowUp.QueuedSend {
    guard pictures.isEmpty, engine.canSteer(id) else {
      return queue(prompt, pictures: pictures, draft: draft, to: id)
    }
    Task { @MainActor [weak self] in
      guard let self, await !self.engine.steer(text: prompt, in: id) else { return }
      self.queue(prompt, draft: draft, to: id)
    }
    return .steered
  }

  func sendOrQueue(_ prompt: String, to id: UUID) {
    if !sendFollowUp(prompt, to: id) { queue(prompt, to: id) }
  }

  @discardableResult
  func cancelQueued(_ id: UUID) -> PromptDraft? { takeQueued(id)?.draft }

  private func takeQueued(_ id: UUID) -> Queued? {
    guard let waiting = queued.removeValue(forKey: id) else { return nil }
    store.objectWillChange.send()
    return waiting
  }

  @discardableResult
  func abandon(_ id: UUID) -> Bool {
    guard let task = tasks[id] else { return false }
    automatic[id] = nil
    failed[id] = sending[id]?.text
    task.cancel()
    tasks[id] = nil
    sending[id] = nil
    if store.conversation(id: id)?.lastKnownState.blocksSending == true {
      store.setExecutionState(.failed, for: id)
    }
    store.objectWillChange.send()
    return true
  }

  func stop(_ id: UUID) {
    if let waiting = takeQueued(id) { failed[id] = waiting.words }
    abandon(id)
  }

  func forget(_ id: UUID) {
    sending[id] = nil
    failed[id] = nil
  }

  func flush() {
    guard !queued.isEmpty else { return }
    let live = Set(store.conversations.map(\.id))
    queued = queued.filter { live.contains($0.key) }
    for conversation in store.conversations {
      guard let waiting = queued[conversation.id],
            !conversation.lastKnownState.blocksSending, sending[conversation.id] == nil,
            !holds(conversation.id)
      else { continue }
      queued[conversation.id] = nil
      _ = sendFollowUp(waiting.words, pictures: waiting.pictures, to: conversation.id)
    }
  }

  func stateChanged(_ conversation: Conversation, from old: ConversationExecutionState) -> Bool {
    switch conversation.lastKnownState {
    case .failed, .rateLimited:
      return handOverIfDue(conversation.id)
    case .idle where !old.blocksSending, .working:
      return false
    case .idle, .waiting, .interrupted:
      automatic[conversation.id] = nil
      return false
    }
  }

  func keepOnly(_ ids: Set<UUID>) {
    automatic = automatic.filter { ids.contains($0.key) }
    handOvers = handOvers.filter { ids.contains($0.key) }
  }

  private func send(_ prompt: String, pictures: [ConversationAttachment], to id: UUID) {
    guard !prompt.isEmpty || !pictures.isEmpty else { return }
    sending[id] = Sending(text: prompt, messageCount: store.transcript(id: id).messages.count, sentAt: Date())
    failed[id] = nil
    store.setDraft(prompt, for: id)
    store.objectWillChange.send()
    tasks[id]?.cancel()
    tasks[id] = Task { [weak self] in
      defer {
        if let self {
          self.sending[id] = nil
          self.tasks[id] = nil
          self.store.objectWillChange.send()
          self.flush()
        }
      }
      guard let engine = self?.engine, let words = self?.dress(prompt, id) else { return }
      let sent = await engine.send(text: words, attachments: pictures, in: id)
      guard let self, !Task.isCancelled else { return }
      if !sent { self.failed[id] = prompt }
      if self.automatic[id] != nil {
        // After this task has let go of the chat: the hand-over sends again.
        Task { @MainActor [weak self] in
          guard let self, !self.handOverIfDue(id), !sent else { return }
          self.automatic[id] = nil
          self.store.objectWillChange.send()
        }
      }
    }
  }

  @discardableResult
  private func handOverIfDue(_ id: UUID) -> Bool {
    guard let route = automatic[id], let conversation = store.conversation(id: id) else { return false }
    guard sending[id] == nil, !store.isReadOnly else { return false }
    guard engine.notices[id]?.folderIsGone != true else {
      automatic[id] = nil
      return false
    }
    let state = conversation.lastKnownState
    let neverSent = failed[id] != nil && !state.blocksSending
    guard state == .failed || state == .rateLimited || neverSent else { return false }
    let messages = store.transcript(id: id).messages
    let decision = AgentHandOver.decide(
      state: state, failure: messages.last { $0.failure != nil }?.failure,
      turn: messages, readOnly: conversation.readOnly,
      markSpent: { engine.routing.markSpent(conversation.providerID, in: id, until: $0) },
      next: { engine.routing.nextWithPlanLeft(
        forPictures: !route.pictures.isEmpty, excluding: Set(route.tried)) })
    guard case let .moves(next, verdict) = decision,
          let from = AgentId(rawValue: conversation.providerID),
          let to = AgentId(rawValue: next)
    else {
      automatic[id] = nil
      return false
    }
    automatic[id]?.tried.append(next)
    handOvers[id] = AgentHandOver(from: from, to: to, reason: verdict.reason)
    let start = settings(next)
    engine.handOver(
      conversationID: id, to: next, model: start.model, effort: start.effort,
      permissionMode: start.permissionMode)
    onHandOver(id)
    send(route.prompt, pictures: route.pictures, to: id)
    return true
  }
}

enum QueuedWords {
  static func adding(_ words: String, to queued: String?) -> String {
    [queued, words].compactMap { $0 }.joined(separator: "\n\n")
  }
}
