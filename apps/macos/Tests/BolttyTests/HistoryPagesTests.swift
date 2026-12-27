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

  private let hour = Date(timeIntervalSince1970: 8 * 3600)
  private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }
  private static let nine = AutomationSchedule.daily(hour: 9, minute: 0, weekdays: AutomationSchedule.everyDay)

  private func ran(_ automation: Automation, _ chat: BolttyAISessionItem) -> Automation {
    var automation = automation
    automation.record(AutomationRun(due: Date(timeIntervalSince1970: 0), conversationID: chat.id))
    return automation
  }

  func testAutomationsStandByWhatNeedsThePersonThenByTheSoonest() {
    let asks = item("asks", state: .blocked), works = item("works", state: .running)
    let failed = item("failed", state: .failed, unread: true), done = item("done", state: .finished, unread: true)
    let chats = [asks, works, failed, done]
    let evening = AutomationSchedule.daily(hour: 18, minute: 0, weekdays: AutomationSchedule.everyDay)
    let quiet = [
      automation("off", schedule: Self.nine, paused: .byPerson), automation("evening", schedule: evening),
      automation("paused", schedule: Self.nine, paused: .failedTooOften), automation("morning", schedule: Self.nine),
    ]
    let rows = AutomationListRow.rows(
      quiet + [done, works, failed, asks].map { ran(automation($0.title, schedule: Self.nine), $0) },
      now: hour, calendar: utc
    ) { automation in .init(run: chats.first { $0.id == automation.lastRun?.conversationID }) }
    XCTAssertEqual(rows.map(\.name), ["asks", "failed", "works", "done", "morning", "evening", "paused", "off"])
    XCTAssertEqual(rows.map(\.ring?.tone), [.waiting, .failed, .working, .done, .idle, .idle, .failed, nil])
    XCTAssertEqual(rows.map(\.isOn), [true, true, true, true, true, true, false, false])
  }

  func testAQuietAutomationCountsDownItsPeriodAndSaysWhatItsLastRunSaid() {
    let chat = item("run")
    var daily = ran(automation("daily", schedule: Self.nine), chat)
    var row = AutomationListRow.row(for: daily, now: hour, calendar: utc)
    XCTAssertEqual(row.ring?.drawn(now: hour) ?? 0, 1.0 / 24, accuracy: 0.001)
    XCTAssertEqual(row.next, hour.addingTimeInterval(3600))
    daily.finish(chat: chat.id, said: "Two need an answer today", failed: false)
    row = AutomationListRow.row(for: daily, now: hour, calendar: utc)
    XCTAssertEqual(row.says, "Two need an answer today")
    daily.finish(chat: chat.id, said: nil, failed: true, why: .busy)
    row = AutomationListRow.row(for: daily, now: hour, calendar: utc)
    XCTAssertEqual(row.says, AgentFailureReport.Brief.busy.words, "read, its failure is still what the last run came to")
  }

  func testAPausedAutomationIsNotDrawnAsTheRunThatPausedIt() {
    let failed = item("failed", state: .failed, unread: true)
    var automation = ran(automation("prices", schedule: Self.nine), failed)
    automation.pausedBecause = .failedTooOften
    let row = AutomationListRow.row(for: automation, chat: .init(run: failed, latest: failed.id), now: hour, calendar: utc)
    XCTAssertEqual(row.ring?.parts, Automation.failuresBeforePause)
    XCTAssertFalse(row.isOn)
    XCTAssertNil(row.countdown)
    XCTAssertEqual(row.latestChat, failed.id)
  }

  func testTheTabsSayWhatWantsThePersonAndTheSoonestRun() {
    let rows = AutomationListRow.rows(
      [automation("later", schedule: .daily(hour: 18, minute: 0, weekdays: AutomationSchedule.everyDay)),
       automation("soon", schedule: Self.nine)], now: hour, calendar: utc)
    let reading = HistoryPagesReading.of(
      [item("a", state: .blocked), item("b", state: .finished, unread: true), item("c", state: .running)], automations: rows)
    XCTAssertEqual(reading.now?.tone, .waiting)
    XCTAssertEqual(reading.next, rows[0].countdown)
    XCTAssertNil(HistoryPagesReading.of([item("a")], automations: []).now)
  }

  func testTheKeysWalkAutomationsAndTheirSuggestions() {
    let rows = AutomationListRow.rows(
      [automation("a", schedule: Self.nine), automation("b", schedule: .hourly)], now: hour, calendar: utc)
    var picker = ChatPicker()
    picker.update([item("chat")], transcripts: [:])
    picker.open()
    picker.setAutomations(rows, suggestions: ["disk"])
    _ = picker.stepPage(by: 1, pointer: still)
    XCTAssertEqual(picker.page, .automations)
    XCTAssertEqual(picker.stops, rows.map { .automation($0.id) } + [.suggestion("disk")])
    XCTAssertEqual(picker.selectedStop, .automation(rows[0].id))
    XCTAssertNil(picker.selectedID, "an automation is no chat")
    XCTAssertEqual(picker.moveToEnd(last: true, pointer: still), .suggestion("disk"))
    XCTAssertEqual(picker.move(by: -1, pointer: still), .automation(rows[1].id))
    picker.setAutomations(rows.reversed(), suggestions: [])
    XCTAssertEqual(picker.automations.map(\.id), rows.map(\.id), "the order holds while the list is open")
    XCTAssertEqual(picker.selectedStop, .automation(rows[1].id))
  }

  func testSuggestionsAreOneStepForUpAndDownAndAreWalkedSideways() {
    let rows = AutomationListRow.rows([automation("a", schedule: Self.nine)], now: hour, calendar: utc)
    var picker = ChatPicker()
    picker.update([item("chat")], transcripts: [:])
    picker.open()
    picker.setAutomations(rows, suggestions: ["git", "downloads", "disk"])
    _ = picker.stepPage(by: 1, pointer: still)
    XCTAssertNil(picker.moveAside(by: 1, pointer: still), "from an automation ← and → are the pages'")
    XCTAssertEqual(picker.move(by: 1, pointer: still), .suggestion("git"))
    XCTAssertEqual(picker.moveAside(by: 1, pointer: still), .suggestion("downloads"))
    XCTAssertNil(picker.move(by: 1, pointer: still), "nothing stands under them")
    XCTAssertEqual(picker.move(by: -1, pointer: still), .automation(rows[0].id), "↑ leaves them from any of them")

    picker.setAutomations([], suggestions: ["git", "downloads", "disk"])
    XCTAssertEqual(picker.selectedStop, .suggestion("git"))
    XCTAssertNil(picker.moveAside(by: -1, pointer: still), "past the first one ← turns the page")
    _ = picker.moveAside(by: 1, pointer: still)
    XCTAssertTrue(picker.isAtTop)
  }
}
