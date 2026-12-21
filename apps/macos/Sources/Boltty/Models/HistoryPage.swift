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
