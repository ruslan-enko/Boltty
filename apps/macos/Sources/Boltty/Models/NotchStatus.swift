import Foundation

enum NotchBadge: Hashable {
  case working, approval, answer, limit, failed, stopped, done

  var icon: BolttyIcon {
    switch self {
    case .working: .solidThinking
    case .approval: .solidLock
    case .answer: .solidQuestion
    case .limit: .solidHourglass
    case .failed: .solidAlert
    case .stopped: .solidStop
    case .done: .solidCheck
    }
  }
}

struct NotchChat: Equatable, Identifiable {
  let id: UUID
  let agent: AgentId?
  let state: ConversationExecutionState
  let title: String
  let badge: NotchBadge
  let words: String
  let line: String

  var agentKey: String { agent?.rawValue ?? id.uuidString }
  var emotion: MascotEmotion { badge == .done ? .happy : MascotEmotion(executionState: state) }
  var isNews: Bool { state != .working }
}

struct NotchStatus: Equatable {
  static let maximumFaces = 3
  static let maximumRows = 5

  private(set) var chats: [NotchChat] = []

  var isQuiet: Bool { chats.isEmpty }
  var front: NotchChat? { chats.first }
  var isUnderWay: Bool { chats.contains { $0.state == .working || $0.state == .waiting } }

  var leaders: [NotchChat] {
    var seen = Set<String>()
    return Array(chats.filter { seen.insert($0.agentKey).inserted }.prefix(Self.maximumFaces))
  }

  var rows: [NotchChat] {
    let leading = Set(leaders.map(\.id))
    let room = Self.maximumRows - leading.count
    let rest = Set(chats.lazy.filter { !leading.contains($0.id) }.prefix(room).map(\.id))
    return chats.filter { leading.contains($0.id) || rest.contains($0.id) }
  }

  var hiddenCount: Int { chats.count - rows.count }

  func news(since old: NotchStatus) -> NotchChat? {
    chats.first { chat in
      chat.isNews && !old.chats.contains { $0.id == chat.id && $0.state == chat.state && $0.words == chat.words }
    }
  }

  static func select(from conversations: [Conversation], preferredID: UUID?,
                     waitingOn: [UUID: PendingInteraction.Kind] = [:]) -> Self {
    func before(_ lhs: Conversation, _ rhs: Conversation) -> Bool {
      if rank(lhs) != rank(rhs) { return rank(lhs) > rank(rhs) }
      if (lhs.id == preferredID) != (rhs.id == preferredID) { return lhs.id == preferredID }
      return lhs.updatedAt > rhs.updatedAt
    }
    return Self(chats: conversations.filter { rank($0) > 0 }.sorted(by: before).map {
      describe($0, waitingOn: waitingOn[$0.id])
    })
  }

  private static func rank(_ conversation: Conversation) -> Int {
    guard Attention.counts(conversation) else { return 0 }
    switch conversation.lastKnownState {
    case .waiting: return 5
    case .working: return 4
    case .failed, .interrupted, .rateLimited: return conversation.hasUnread ? 3 : 0
    case .idle: return conversation.hasUnread ? 2 : 0
    }
  }

  private static func describe(_ conversation: Conversation, waitingOn: PendingInteraction.Kind?) -> NotchChat {
    let state = conversation.lastKnownState
    let ask = Attention.ask(for: waitingOn)
    let words = Attention.words(for: state, ask: ask)
    let badge: NotchBadge = switch state {
    case .working: .working
    case .waiting: ask == .approval ? .approval : .answer
    case .rateLimited: .limit
    case .failed: .failed
    case .interrupted: .stopped
    case .idle: .done
    }
    let agent = AgentId(rawValue: conversation.providerID)
    let title = Attention.title(conversation)
    let name = switch state {
    case .waiting, .working: agent?.shortDisplayName ?? "Boltty"
    case .idle, .failed, .interrupted, .rateLimited: title
    }
    return NotchChat(
      id: conversation.id, agent: agent, state: state, title: title, badge: badge, words: words,
      line: [name, words].joined(separator: ", "))
  }

  static func asks(in transcripts: [UUID: ConversationTranscript]) -> [UUID: PendingInteraction.Kind] {
    transcripts.compactMapValues { ($0.openInteraction ?? $0.interactions.last)?.kind }
  }
}
