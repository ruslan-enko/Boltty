import Foundation

@MainActor
final class Attention {
  enum Event: Equatable, Sendable {
    case finished, failed, limited, needsApproval, needsAnswer
  }

  struct Notice: Equatable, Sendable {
    let conversationID: UUID
    let event: Event
    let title: String
    let status: String
    let rings: Bool
    let marksUnread: Bool
    let readsAloud: Bool
  }

  private var previous: [UUID: ConversationExecutionState] = [:]
  private var stopping: Set<UUID> = []

  init(_ conversations: [Conversation] = []) {
    previous = Dictionary(
      conversations.map { ($0.id, $0.lastKnownState) }, uniquingKeysWith: { first, _ in first })
  }

  func stopRequested(_ id: UUID) { stopping.insert(id) }

  func handedOver(_ id: UUID) { previous[id] = .idle }

  func notices(
    in conversations: [Conversation],
    selected: UUID?,
    transcript: (UUID) -> ConversationTranscript,
    handsOver: (Conversation, ConversationExecutionState) -> Bool = { _, _ in false },
    speaker: (Conversation, Event) -> UUID? = { conversation, _ in counts(conversation) ? conversation.id : nil }
  ) -> [Notice] {
    var notices: [Notice] = []
    for conversation in conversations {
      let id = conversation.id
      let state = conversation.lastKnownState
      let old = previous[id]
      previous[id] = state
      guard let old, old != state else { continue }
      if handsOver(conversation, old) { continue }
      if state == .working, !old.blocksSending { stopping.remove(id) }
      let stopped = !state.blocksSending && stopping.remove(id) != nil
      guard !stopped else { continue }
      let ask: () -> PendingInteraction.Kind? = {
        let record = transcript(id)
        return (record.openInteraction ?? record.interactions.last)?.kind
      }
      guard let event = Self.event(from: old, to: state, ask: ask),
            let speaker = speaker(conversation, event),
            let chat = speaker == id ? conversation : conversations.first(where: { $0.id == speaker })
      else { continue }
      notices.append(Self.notice(
        of: event, in: chat, by: conversation.providerID, selected: selected, transcript: transcript(speaker)))
    }
    let ids = Set(conversations.map(\.id))
    previous = previous.filter { ids.contains($0.key) }
    stopping.formIntersection(ids)
    return notices
  }

  static func notice(
    of event: Event, in chat: Conversation, by providerID: String, selected: UUID?, transcript: ConversationTranscript
  ) -> Notice {
    let seen = chat.id == selected || (selected != nil && chat.check?.source == selected)
    return Notice(
      conversationID: chat.id,
      event: event,
      title: title(chat, transcript: transcript),
      status: sentence(event, agent: AgentId(rawValue: providerID)?.shortDisplayName),
      rings: !seen,
      marksUnread: !seen,
      readsAloud: event == .finished)
  }

  private static func event(
    from old: ConversationExecutionState, to state: ConversationExecutionState,
    ask: () -> PendingInteraction.Kind?
  ) -> Event? {
    switch state {
    case .working, .interrupted: nil
    case .idle: old.blocksSending ? .finished : nil
    case .failed: .failed
    case .rateLimited: .limited
    case .waiting: Self.ask(for: ask()) == .approval ? .needsApproval : .needsAnswer
    }
  }
}

extension Attention {
  enum Ask { case approval, answer }

  nonisolated static func counts(_ conversation: Conversation) -> Bool { !conversation.isAskBoltty }

  nonisolated static func title(_ conversation: Conversation, transcript: ConversationTranscript = ConversationTranscript()) -> String {
    ChatTitle.forRow(conversation, transcript: transcript)
  }

  nonisolated static func ask(for kind: PendingInteraction.Kind?) -> Ask {
    switch kind {
    case .permission?, .plan?: .approval
    case .question?, nil: .answer
    }
  }

  nonisolated static func words(for state: ConversationExecutionState, ask: Ask?) -> String {
    switch state {
    case .working: String(localized: "Working")
    case .waiting: ask == .approval ? String(localized: "Needs your approval") : String(localized: "Needs your answer")
    case .failed: RowFigure.failed
    case .interrupted: RowFigure.stopped
    case .rateLimited: String(localized: "Limit used up")
    case .idle: String(localized: "Done")
    }
  }

  nonisolated static func sentence(_ event: Event, agent: String?) -> String {
    let name = agent ?? "Boltty"
    return switch event {
    case .finished: String(localized: "\(name) finished")
    case .failed: String(localized: "\(name) didn't finish")
    case .limited: String(localized: "\(name)'s limit is used up")
    case .needsApproval: String(localized: "\(name) needs your approval")
    case .needsAnswer: String(localized: "\(name) needs your answer")
    }
  }
}

enum DisplayTextSanitizer {
  static func sanitize(_ value: String) -> String {
    value
      .unicodeScalars
      .map { CharacterSet.controlCharacters.contains($0) ? " " : String($0) }
      .joined()
      .split(whereSeparator: \Character.isWhitespace)
      .joined(separator: " ")
  }

  static func truncate(_ value: String, limit: Int) -> String {
    let clean = sanitize(value)
    guard clean.count > limit else { return clean }
    return String(clean.prefix(limit)) + "…"
  }
}
