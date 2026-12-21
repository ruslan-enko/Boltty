@testable import Boltty
import XCTest

final class HistoryPagesTests: XCTestCase {
  private let still = CGPoint(x: 10, y: 10)

  private func item(_ title: String, state: AgentReportedState? = nil, unread: Bool = false, folder: String? = nil) -> BolttyAISessionItem {
    var row = BolttyAISessionItem.row(title)
    row.state = state
    row.hasUnread = unread
    row.workingDirectory = folder
    return row
  }

  // MARK: Now

  func testNowGroupsWaitingThenWorkingThenDoneUnread() {
    let waits = item("waits", state: .blocked)
    let works = item("works", state: .running)
    let done = item("done", state: .finished, unread: true)
    let read = item("read", state: .finished)
    let sections = NowFeed.sections([read, done, works, waits])
    XCTAssertEqual(sections.map(\.id), [NowFeed.waitingID, NowFeed.workingID, NowFeed.doneID])
    XCTAssertEqual(sections.map { $0.items.map(\.title) }, [["waits"], ["works"], ["done"]])
  }

  func testNowLeavesOutEmptyGroups() {
    XCTAssertEqual(NowFeed.sections([item("works", state: .running)]).map(\.id), [NowFeed.workingID])
    XCTAssertTrue(NowFeed.sections([item("read")]).isEmpty)
  }

  func testNowBadgeCountsWaitingAndUnreadNotWorking() {
    let items = [item("a", state: .blocked), item("b", state: .running), item("c", unread: true), item("d")]
    XCTAssertEqual(NowFeed.badge(items), 2)
  }

  func testAWaitingChatThatIsAlsoUnreadIsCountedOnce() {
    XCTAssertEqual(NowFeed.badge([item("a", state: .blocked, unread: true)]), 1)
    XCTAssertEqual(NowFeed.sections([item("a", state: .blocked, unread: true)]).map(\.id), [NowFeed.waitingID])
  }

  // MARK: Pages

  func testTheListOpensOnNowOnlyWhenSomethingWantsThePerson() {
    XCTAssertEqual(HistoryPage.opening(for: [item("a"), item("b", state: .running)]), .chats)
    XCTAssertEqual(HistoryPage.opening(for: [item("a"), item("b", state: .blocked)]), .now)
    XCTAssertEqual(HistoryPage.opening(for: [item("a", unread: true)]), .now)
  }

  func testSteppingStopsAtTheEnds() {
    XCTAssertEqual(HistoryPage.now.stepped(by: -1), .now)
    XCTAssertEqual(HistoryPage.now.stepped(by: 1), .chats)
    XCTAssertEqual(HistoryPage.automations.stepped(by: 1), .automations)
  }

  func testPickerOpensOnNowAndKeepsThePageWhileOpen() {
    var picker = ChatPicker()
    let waits = item("waits", state: .blocked)
    picker.update([item("a"), waits], transcripts: [:])
    picker.open()
    XCTAssertEqual(picker.page, .now)
    XCTAssertEqual(picker.rows.map(\.id), [waits.id])
    picker.update([item("a")], transcripts: [:])
    XCTAssertEqual(picker.page, .now)
  }

  func testTypingSearchesChatsFromAnyPage() {
    var picker = ChatPicker()
    picker.update([item("alpha", state: .blocked), item("beta")], transcripts: [:])
    picker.open()
    XCTAssertEqual(picker.page, .now)
    picker.search("beta", keepingSelection: false)
    XCTAssertEqual(picker.page, .chats)
    XCTAssertEqual(picker.rows.map(\.title), ["beta"])
  }

  func testArrowsWalkThePages() {
    var picker = ChatPicker()
    picker.update([item("a")], transcripts: [:])
    picker.open()
    XCTAssertEqual(picker.page, .chats)
    XCTAssertTrue(picker.stepPage(by: 1, pointer: still))
    XCTAssertEqual(picker.page, .automations)
    XCTAssertTrue(picker.rows.isEmpty)
    XCTAssertFalse(picker.stepPage(by: 1, pointer: still))
  }

  func testTheAgentFilterAppliesOnChatsOnly() {
    var picker = ChatPicker()
    let claude = BolttyAISessionItem.row("claude", .claude)
    var codex = BolttyAISessionItem.row("codex", .codex)
    codex.state = .blocked
    picker.update([claude, codex], transcripts: [:])
    picker.open()
    picker.choose(page: .chats)
    picker.choose(tab: .claude)
    XCTAssertEqual(picker.rows.map(\.id), [claude.id])
    picker.choose(page: .now)
    XCTAssertEqual(picker.rows.map(\.id), [codex.id])
  }

  // MARK: Folders

  func testAFolderIsNamedByItsLastPart() {
    XCTAssertEqual(ChatFolder.label(for: "/Users/me/Projects/boltty", home: "/Users/me"), "boltty")
    XCTAssertEqual(ChatFolder.label(for: "/Users/me", home: "/Users/me"), "Home")
  }

  // MARK: Automations

  private func automation(_ name: String, schedule: AutomationSchedule, paused: AutomationRun.Skip? = nil) -> Automation {
    var made = Automation(
      name: name, request: "do it", providerID: AgentId.claude.rawValue, workingDirectory: "/tmp",
      schedule: schedule, createdAt: Date(timeIntervalSince1970: 0))
    made.pausedBecause = paused
    return made
  }

  func testAutomationRowsPutTheSoonestFirstAndPausedLast() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let now = Date(timeIntervalSince1970: 8 * 3600)
    let rows = AutomationListRow.rows([
      automation("evening", schedule: .daily(hour: 18, minute: 0, weekdays: AutomationSchedule.everyDay)),
      automation("off", schedule: .daily(hour: 9, minute: 0, weekdays: AutomationSchedule.everyDay), paused: .byPerson),
      automation("morning", schedule: .daily(hour: 9, minute: 0, weekdays: AutomationSchedule.everyDay)),
    ], now: now, calendar: calendar)
    XCTAssertEqual(rows.map(\.name), ["morning", "evening", "off"])
    XCTAssertEqual(rows.map(\.isOn), [true, true, false])
    XCTAssertEqual(rows.first?.agent, .claude)
  }

  func testOnlyAPauseThePersonDidNotChooseIsAWarning() {
    let byPerson = AutomationListRow.row(for: automation("a", schedule: .hourly, paused: .byPerson))
    let failed = AutomationListRow.row(for: automation("b", schedule: .hourly, paused: .failedTooOften))
    XCTAssertFalse(byPerson.isWarning)
    XCTAssertTrue(failed.isWarning)
    XCTAssertEqual(failed.caption, AutomationWords.skip(.failedTooOften))
  }
}
