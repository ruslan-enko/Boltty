import Foundation

/// The Now page: chats waiting for the person, chats working, chats finished and not read yet.
enum NowFeed {
  static let waitingID = "now.waiting"
  static let workingID = "now.working"
  static let doneID = "now.done"

  static func waits(_ item: BolttyAISessionItem) -> Bool { item.state == .blocked }

  static func works(_ item: BolttyAISessionItem) -> Bool { item.state == .running }

  static func isDoneUnread(_ item: BolttyAISessionItem) -> Bool {
    item.hasUnread && !waits(item) && !works(item)
  }

  static func sections(_ items: [BolttyAISessionItem]) -> [AgentHistory.Section] {
    let newestFirst = items.sorted { $0.updatedAt > $1.updatedAt }
    return [
      AgentHistory.Section(
        id: waitingID,
        title: String(localized: "history.now.waiting", defaultValue: "Waiting for you",
                      comment: "Heading on the Now page over chats that wait for the person's answer"),
        items: newestFirst.filter(waits)),
      AgentHistory.Section(
        id: workingID,
        title: String(localized: "history.now.working", defaultValue: "Working",
                      comment: "Heading on the Now page over chats whose agent is working"),
        items: newestFirst.filter(works)),
      AgentHistory.Section(
        id: doneID,
        title: String(localized: "history.now.done", defaultValue: "Finished, unread",
                      comment: "Heading on the Now page over finished chats the person has not opened"),
        items: newestFirst.filter(isDoneUnread)),
    ].filter { !$0.items.isEmpty }
  }

  /// What the Now page's badge counts: what waits and what finished unread, not what works.
  static func badge(_ items: [BolttyAISessionItem]) -> Int {
    items.filter { waits($0) || isDoneUnread($0) }.count
  }
}
