import Foundation

enum NowFeed {
  static func waits(_ item: BolttyAISessionItem) -> Bool { item.state == .blocked }

  static func works(_ item: BolttyAISessionItem) -> Bool { item.state == .running }

  static func isDoneUnread(_ item: BolttyAISessionItem) -> Bool {
    item.hasUnread && !waits(item) && !works(item)
  }

  enum Urgency: Int, Comparable {
    case waits, failed, works, done

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
  }

  static func urgency(_ item: BolttyAISessionItem) -> Urgency? {
    if waits(item) { return .waits }
    if works(item) { return .works }
    guard item.hasUnread else { return nil }
    return item.state == .failed ? .failed : .done
  }

  static func rows(_ items: [BolttyAISessionItem]) -> [BolttyAISessionItem] {
    items.compactMap { item in urgency(item).map { (item, $0) } }
      .sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0.updatedAt > $1.0.updatedAt }
      .map(\.0)
  }

  /// The line under a chat's name: what it asks, why it failed, what it does or said.
  static func says(_ item: BolttyAISessionItem, asks: @autoclosure () -> String?) -> String {
    switch urgency(item) {
    case .waits: asks() ?? item.subtitle
    case .failed: item.progress.why?.words ?? item.subtitle
    case .works, .done, nil: item.subtitle
    }
  }

  /// The line under its name already says what it asks or why it failed, so no word at the row's end repeats it.
  static func saysWhy(_ item: BolttyAISessionItem, asks: @autoclosure () -> String? = nil) -> Bool {
    switch urgency(item) {
    case .waits: asks() != nil
    case .failed: if case .limit? = item.progress.end { false } else { true }
    case .works, .done, nil: false
    }
  }

  /// What the Now page's badge counts: what waits and what finished unread, not what works.
  static func badge(_ items: [BolttyAISessionItem]) -> Int {
    items.filter { waits($0) || isDoneUnread($0) }.count
  }
}
