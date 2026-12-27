@testable import Boltty
import XCTest

@MainActor
final class TrayMenuTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_700_000_000)

  private func chat(
    _ title: String, _ state: ConversationExecutionState, unread: Bool = false, asksBoltty: Bool = false
  ) -> Conversation {
    var chat = Conversation(providerID: AgentId.claude.rawValue, title: title, workingDirectory: "/tmp")
    (chat.lastKnownState, chat.hasUnread, chat.isAskBoltty) = (state, unread, asksBoltty)
    return chat
  }

  func testTheMenuListsWhatNowListsButAskBolttysChats() {
    let chats = [
      chat("read", .idle), chat("done", .idle, unread: true), chat("works", .working),
      chat("asks", .waiting), chat("region", .working, asksBoltty: true), chat("broke", .failed, unread: true),
    ]
    let ids = TrayMenu.chats(among: chats).map(\.id)
    XCTAssertEqual(ids, [chats[3].id, chats[5].id, chats[2].id, chats[1].id])
  }

  func testAutomationsSaysWhenTheSoonestRunsOrThatNoneWill() {
    XCTAssertNil(TrayMenu().nextRun(now: now), "nothing repeats")
    XCTAssertEqual(TrayMenu(repeats: true).nextRun(now: now), "Off")
    XCTAssertEqual(TrayMenu(repeats: true, next: now.addingTimeInterval(22 * 60)).nextRun(now: now), "in 22m")
  }

  func testRowsFollowWhatGoesOnAndAPressSaysWhich() throws {
    let working = try XCTUnwrap(TrayMenu.Chat(
      BolttyAISessionItem(
        id: UUID(), title: "Fix the form", subtitle: "Running npm test", agent: .claude, isCurrent: false,
        updatedAt: now, state: .running, progress: ChatProgress(done: 3, steps: 7)),
      asks: nil))
    var says = TrayMenu(chats: [working], more: 2, repeats: true, showsNotchIsland: true)
    var pressed: [TrayMenuItems.Action] = []
    let live = TrayMenuItems(), menu = NSMenu()
    live.reads = { says }
    live.onAction = { pressed.append($0) }
    live.fill(menu)
    XCTAssertEqual(menu.items.count, 7)
    XCTAssertEqual(menu.items[0].accessibilityLabel(), "Fix the form, Claude Code, 3 of 7, Running npm test")

    for index in [0, 1, 3, 4, 5] { menu.performActionForItem(at: index) }
    XCTAssertEqual(pressed, [.chat(working.id), .chats, .panel, .automations, .notchIsland(false)])

    let panel = menu.items[3]
    says = TrayMenu(showsNotchIsland: false)
    live.sync()
    XCTAssertEqual(menu.items.count, 3, "with nothing going on only the actions stand")
    XCTAssertTrue(menu.items[0] === panel, "a row that stays is the same row")
    pressed = []
    menu.performActionForItem(at: 1)
    XCTAssertEqual(pressed, [.notchIsland(true)])
  }

  func testAnOpenMenuKeepsItsRowsAndChangesOnlyTheirWords() throws {
    func chat(_ id: UUID, _ done: Int) throws -> TrayMenu.Chat {
      try XCTUnwrap(TrayMenu.Chat(
        BolttyAISessionItem(
          id: id, title: "Fix the form", subtitle: "", agent: .claude, isCurrent: false, updatedAt: now, state: .running,
          progress: ChatProgress(done: done, steps: 7)), asks: nil))
    }
    let first = UUID()
    var says = TrayMenu(chats: [try chat(first, 3)])
    let live = TrayMenuItems(), menu = NSMenu()
    live.reads = { says }
    live.fill(menu)
    let rows = menu.items

    says = TrayMenu(chats: [try chat(UUID(), 1), try chat(first, 4)], more: 1, repeats: true)
    live.sync(isOpen: true)
    XCTAssertEqual(menu.items, rows)
    XCTAssertEqual(rows[0].accessibilityLabel(), "Fix the form, Claude Code, 4 of 7")

    live.sync()
    XCTAssertEqual(menu.items.count, rows.count + 3, "opened again it has the other chat, 1 More… and Automations")
  }

  func testASpentLimitSaysWhatItsTimeIsUntil() {
    let item = BolttyAISessionItem(
      id: UUID(), title: "t", subtitle: "Limit used up", agent: .codex, isCurrent: false, updatedAt: now, state: .failed,
      hasUnread: true, progress: ChatProgress(end: .limit(until: now.addingTimeInterval(3 * 3600))))
    XCTAssertEqual(TrayMenu.Chat(item, asks: nil, now: now)?.word(now: now), "3h to reset")
  }

  func testALongNameEndsBeforeTheWordAtTheRowsEnd() {
    let long = String(repeating: "Rewrite the onboarding copy ", count: 6)
    XCTAssertTrue(TrayRow.fitted(long, width: 200).hasSuffix("…"))
    XCTAssertEqual(TrayRow.fitted("Short", width: 200), "Short")
  }
}
