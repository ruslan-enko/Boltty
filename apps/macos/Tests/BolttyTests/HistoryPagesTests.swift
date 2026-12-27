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

  func testNowPutsWhatWaitsFirstThenFailedThenWorkingThenDone() {
    let waits = item("waits", state: .blocked)
    let failed = item("failed", state: .failed, unread: true)
    let works = item("works", state: .running)
    let done = item("done", state: .finished, unread: true)
    let read = item("read", state: .finished)
    let failedAndRead = item("failed, read", state: .failed)
    XCTAssertEqual(
      NowFeed.rows([failedAndRead, read, done, works, failed, waits]).map(\.title),
      ["waits", "failed", "works", "done"])
  }

  func testAFoldedFolderSaysItsMostUrgentChat() {
    let items = [
      item("works", state: .running, folder: "/a"), item("waits", state: .blocked, folder: "/a"),
      item("quiet", folder: "/b"),
    ]
    let shut = AgentHistory.sections(items, collapsed: [AgentHistory.folderID("/a"), AgentHistory.folderID("/b")])
    XCTAssertEqual(shut.map(\.lead?.title), ["waits", nil])
    XCTAssertEqual(AgentHistory.sections(items).map(\.lead?.title), [nil, nil])
  }

  func testNowBadgeCountsWaitingAndUnreadNotWorking() {
    let items = [item("a", state: .blocked), item("b", state: .running), item("c", unread: true), item("d")]
    XCTAssertEqual(NowFeed.badge(items), 2)
  }

  func testAWaitingChatThatIsAlsoUnreadIsCountedOnce() {
    XCTAssertEqual(NowFeed.badge([item("a", state: .blocked, unread: true)]), 1)
    XCTAssertEqual(NowFeed.rows([item("a", state: .blocked, unread: true)]).count, 1)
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

  func testASearchPutsChatsNamedSoFirstAndQuotesTheRest() {
    var picker = ChatPicker()
    let said = item("Notch corner"), named = item("Why is the build slow?")
    let words = ConversationTranscript(messages: [ConversationMessage(
      id: "m", role: .agent, createdAt: Date(),
      parts: [.text(TextPart(id: "t", kind: .text, text: "Fixed.\n**The next build** keeps the old mask."))])])
    picker.update([said, named], transcripts: [said.id: words])
    picker.open()
    picker.search("build", keepingSelection: false)
    XCTAssertEqual(picker.rows.map(\.title), ["Why is the build slow?", "Notch corner"])
    XCTAssertEqual(picker.snippet(for: said), "The next build keeps the old mask.")
    XCTAssertNil(picker.snippet(for: named))
  }

  func testASnippetFarInItsLineOpensNearTheWord() {
    XCTAssertEqual(
      BolttyAISessionList.snippet(of: "build", in: "The first thing I looked at was whether the build runs twice"),
      "…at was whether the build runs twice")
    XCTAssertNil(BolttyAISessionList.snippet(of: "build", in: "nothing here"))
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
