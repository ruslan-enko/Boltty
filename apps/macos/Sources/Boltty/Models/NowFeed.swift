import Foundation

enum NowFeed {
  static func waits(_ item: BolttyAISessionItem) -> Bool { item.state == .blocked }

  static func works(_ item: BolttyAISessionItem) -> Bool { item.state == .running }

  static func isDoneUnread(_ item: BolttyAISessionItem) -> Bool {
    item.hasUnread && !waits(item) && !works(item)
  }

  enum Urgency: Int, Comparable, Sendable {
    case waits, failed, works, done

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
  }

  static func urgency(_ item: BolttyAISessionItem) -> Urgency? {
    if waits(item) { return .waits }
    if works(item) { return .works }
    guard item.isNews else { return nil }
    return item.state == .failed ? .failed : .done
  }

  static func rows(_ items: [BolttyAISessionItem], ticked: [UUID: Urgency] = [:]) -> [BolttyAISessionItem] {
    let wanted: [(item: BolttyAISessionItem, urgency: Urgency)] = items.compactMap { item in
      guard let place = ticked[item.id] ?? urgency(item) else { return nil }
      return (item, place)
    }
    return wanted
      .sorted { $0.urgency != $1.urgency ? $0.urgency < $1.urgency : $0.item.updatedAt > $1.item.updatedAt }
      .map(\.item)
  }

  /// The line under a chat's name: what it asks, why it failed, what it does or said.
  static func says(_ item: BolttyAISessionItem, asks: @autoclosure () -> String?) -> String {
    switch urgency(item) {
    case .waits: asks() ?? item.subtitle
    case .failed, nil where item.state == .failed: item.progress.why?.words ?? item.subtitle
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

  /// What the Active page's badge counts: what waits and what finished unread, not what works.
  static func badge(_ items: [BolttyAISessionItem]) -> Int {
    items.filter { waits($0) || isDoneUnread($0) }.count
  }
}
