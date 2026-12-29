import Foundation

enum HistoryPage: Int, CaseIterable, Sendable {
  case active
  case upNext
  case chats
  case groups

  var title: String {
    switch self {
    case .active:
      String(localized: "history.page.active", defaultValue: "Active",
             comment: "The list's page of to-dos and chats that wait for the person, work, or are done and not ticked off")
    case .upNext:
      String(localized: "history.page.upNext", defaultValue: "Up Next",
             comment: "The list's page of to-dos that wait for their time or to be started")
    case .chats:
      String(localized: "history.page.chats", defaultValue: "Chats",
             comment: "The chat list's page of every chat")
    case .groups:
      String(localized: "history.page.groups", defaultValue: "Groups",
             comment: "The chat list's page of chats with several agents in each")
    }
  }

  static func offered(groups: Bool) -> [HistoryPage] { groups ? allCases : allCases.filter { $0 != .groups } }

  func stepped(by delta: Int, among pages: [HistoryPage] = allCases) -> HistoryPage {
    pages.firstIndex(of: self).map { pages[min(max($0 + delta, 0), pages.count - 1)] } ?? self
  }

  /// The list opens on Active when something waits for the person or finished unread, else on Chats,
  /// so nobody lands on an empty page.
  static func opening(for items: [BolttyAISessionItem]) -> HistoryPage {
    items.contains { NowFeed.waits($0) || NowFeed.isDoneUnread($0) } ? .active : .chats
  }
}

/// What the pages' own rings say: how many chats want the person, and how long until the next run.
struct HistoryPagesReading: Equatable {
  struct Count: Equatable {
    var tone: RingTone
    var chats: Int
  }

  var active: Count?
  var next: ChatRing.Share?

  var beat: TimeInterval? { next == nil ? nil : 20 }

  static func of(_ items: [BolttyAISessionItem], automations: [AutomationListRow]) -> HistoryPagesReading {
    HistoryPagesReading(
      active: count(items), next: automations.filter { $0.next != nil }.min { $0.next! < $1.next! }?.countdown)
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
