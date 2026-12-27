import Foundation

/// The chat list's three pages: what wants the person now, every chat, and the chats that repeat.
/// `ChatPicker` holds which one is shown (AGENTS.md, *The chat list*).
enum HistoryPage: Int, CaseIterable, Sendable {
  case now
  case chats
  case automations

  var title: String {
    switch self {
    case .now:
      String(localized: "history.page.now", defaultValue: "Now",
             comment: "The chat list's page of what waits for the person, what works and what finished unread")
    case .chats:
      String(localized: "history.page.chats", defaultValue: "Chats",
             comment: "The chat list's page of every chat")
    case .automations:
      String(localized: "history.page.automations", defaultValue: "Automations",
             comment: "The chat list's page of chats that repeat on a schedule")
    }
  }

  func stepped(by delta: Int) -> HistoryPage {
    let index = min(max(rawValue + delta, 0), Self.allCases.count - 1)
    return HistoryPage(rawValue: index) ?? self
  }

  /// The list opens on Now when something waits for the person or finished unread, else on Chats,
  /// so nobody lands on an empty page.
  static func opening(for items: [BolttyAISessionItem]) -> HistoryPage {
    items.contains { NowFeed.waits($0) || NowFeed.isDoneUnread($0) } ? .now : .chats
  }
}

/// What the pages' own rings say: how many chats want the person, and how long until the next run.
struct HistoryPagesReading: Equatable {
  struct Count: Equatable {
    var tone: RingTone
    var chats: Int
  }

  var now: Count?
  var next: ChatRing.Share?

  var beat: TimeInterval? { next == nil ? nil : 20 }

  static func of(_ items: [BolttyAISessionItem], automations: [AutomationListRow]) -> HistoryPagesReading {
    HistoryPagesReading(
      now: count(items), next: automations.filter { $0.next != nil }.min { $0.next! < $1.next! }?.countdown)
  }

  private static func count(_ items: [BolttyAISessionItem]) -> Count? {
    let wanting = NowFeed.badge(items)
    guard wanting > 0 else { return nil }
    let tone: RingTone = switch items.filter({ !NowFeed.works($0) }).compactMap(NowFeed.urgency).min() {
    case .waits: .waiting
    case .failed: .failed
    case .works, .done, nil: .done
    }
    return Count(tone: tone, chats: wanting)
  }
}
