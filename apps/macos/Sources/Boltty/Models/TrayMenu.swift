import Foundation

/// What the menu bar's menu says as it opens: what needs the person, and what runs next.
struct TrayMenu: Equatable {
  struct Chat: Equatable, Identifiable {
    let id: UUID
    let title: String
    let says: String
    let agent: AgentId
    let ring: ChatRing

    /// A limit's bare "1h" would say nothing of what the hour is until.
    func word(now: Date = Date()) -> String { ring.icon == .solidHourglass ? ring.figure.spoken(now: now) : ring.words(now: now) }
  }

  static let mostChats = 5

  var chats: [Chat] = []
  /// Chats that have something to say and no room in the menu.
  var more = 0
  /// Whether any automation is there, on or off, and when the soonest one runs.
  var repeats = false
  var next: Date?
  var showsNotchIsland = true

  /// The chats Now lists but Ask Boltty's, whose answers stand beside their region.
  static func chats(among conversations: [Conversation]) -> [BolttyAISessionItem] {
    let candidates = conversations.filter { chat in
      !chat.isAskBoltty && (chat.hasUnread || chat.lastKnownState.blocksSending)
    }
    return NowFeed.rows(BolttyAISessionList.items(conversations: candidates, selectedID: nil))
  }

  /// "Off" once none of them will run.
  func nextRun(now: Date = Date()) -> String? {
    guard repeats else { return nil }
    guard let next else { return AutomationListRow.offWords }
    let time = LiveWords.left(until: next).said(now: now)
    return String(localized: "tray.next", defaultValue: "in \(time)",
                  comment: "At the end of Automations in the menu bar's menu: when the next one runs, as in 'in 22m'")
  }
}

extension TrayMenu.Chat {
  init?(_ item: BolttyAISessionItem, asks: String?, now: Date = Date()) {
    guard let ring = ChatRing.of(item, now: now) else { return nil }
    self.init(id: item.id, title: item.title, says: NowFeed.says(item, asks: asks), agent: item.agent, ring: ring)
  }
}
