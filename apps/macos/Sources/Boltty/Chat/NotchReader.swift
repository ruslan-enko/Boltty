import Combine
import Foundation

@MainActor
final class NotchReader {
  private struct Seen: Equatable {
    var state: ConversationExecutionState
    var updated: Date
    var parts: Int
  }

  private weak var chat: ChatWorkspaceCoordinator?
  private var over: [UUID: (seen: Seen, turn: NotchTurn)] = [:]

  var changes: AnyPublisher<Void, Never> {
    guard let chat else { return Empty().eraseToAnyPublisher() }
    return chat.store.objectWillChange.map { _ in () }.merge(with: chat.usageChanged).eraseToAnyPublisher()
  }

  init(_ chat: ChatWorkspaceCoordinator) { self.chat = chat }

  func facts(of chats: [NotchChat]) -> [UUID: NotchFacts] {
    guard let chat else { return [:] }
    let ids = Set(chats.map(\.id))
    over = over.filter { ids.contains($0.key) }
    return Dictionary(uniqueKeysWithValues: chats.map { ($0.id, facts(of: $0, in: chat)) })
  }

  private func facts(of one: NotchChat, in chat: ChatWorkspaceCoordinator) -> NotchFacts {
    var facts = NotchFacts(turn: turn(of: one, in: chat))
    facts.contextLeft = chat.contextUsage(for: one.id)?.leftPercent
    facts.limitLeft = one.agent.flatMap { chat.usage(providerID: $0.rawValue)?.pressing }?.leftPercent
    switch one.badge {
    case .approval, .answer:
      facts.question = chat.preview(for: one.id)?.question
      facts.askedAt = chat.store.transcripts[one.id]?.openInteraction?.askedAt
    case .limit, .failed:
      facts.failure = chat.preview(for: one.id).flatMap(AgentFailureReport.make).map {
        NotchFacts.Failure($0, windows: chat.usage(providerID: one.agent?.rawValue ?? "")?.windows ?? [])
      }
    case .working, .stopped, .done: break
    }
    return facts
  }

  private func turn(of one: NotchChat, in chat: ChatWorkspaceCoordinator) -> NotchTurn {
    guard let transcript = chat.store.transcripts[one.id] else { return NotchTurn() }
    guard one.state != .working, let updated = chat.store.conversation(id: one.id)?.updatedAt else {
      return NotchTurn.reading(transcript, isOver: false)
    }
    let seen = Seen(
      state: one.state, updated: updated, parts: transcript.messages.reduce(0) { $0 + 1 + $1.parts.count })
    if let known = over[one.id], known.seen == seen { return known.turn }
    let turn = NotchTurn.reading(transcript, isOver: one.state != .waiting)
    over[one.id] = (seen, turn)
    return turn
  }

  func perform(_ action: NotchAction, in id: UUID) async -> Bool {
    guard let chat else { return false }
    switch action {
    case .open:
      return false
    case let .answer(question, answer):
      return await chat.cards.answer(question, with: answer)
    case let .retry(words):
      return chat.sendFollowUp(words, to: id)
    case let .resume(date):
      chat.resume(id, at: date)
      if date != nil { chat.store.markRead(id) }
      return true
    case let .ask(agent):
      guard chat.conversation(id: id)?.panelDraft?.isEffectivelyEmpty != false,
            let draft = chat.switchAgent(id, to: agent.rawValue) else { return false }
      let isWords = draft.attachments.isEmpty && !draft.isEffectivelyEmpty
      if isWords, chat.sendFollowUp(draft.typedText, to: id) { return true }
      chat.saveDraft(draft, for: id)
      return false
    }
  }
}

extension NotchFacts.Failure {
  init(_ report: AgentFailureReport, windows: [AgentUsageWindow]) {
    words = report.words
    retry = report.retryPrompt
    resets = report.retryReturns ?? report.resumesAt
    resumesAt = report.resumesAt
    resumes = report.resumes
    next = report.handOver
    window = AgentUsageWindow.length(resettingAt: resets, in: windows)
  }
}

extension AgentUsageWindow {
  static func length(resettingAt reset: Date?, in windows: [AgentUsageWindow]) -> TimeInterval? {
    guard let reset else { return nil }
    return windows.first { $0.resetsAt.map { abs($0.timeIntervalSince(reset)) < 120 } == true }?.length
  }

  var length: TimeInterval? {
    switch kind {
    case .session: 5 * 3600
    case .weekly: 7 * 86_400
    case let .other(minutes): Double(minutes) * 60
    case .named: nil
    }
  }
}
