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

  // MARK: Active

  func testActivePutsWhatWaitsFirstThenFailedThenWorkingThenDone() {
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

  func testActiveBadgeCountsWaitingAndUnreadNotWorking() {
    let items = [item("a", state: .blocked), item("b", state: .running), item("c", unread: true), item("d")]
    XCTAssertEqual(NowFeed.badge(items), 2)
  }

  func testAWaitingChatThatIsAlsoUnreadIsCountedOnce() {
    XCTAssertEqual(NowFeed.badge([item("a", state: .blocked, unread: true)]), 1)
    XCTAssertEqual(NowFeed.rows([item("a", state: .blocked, unread: true)]).count, 1)
  }

  // MARK: Pages

  func testTheListOpensOnActiveOnlyWhenSomethingWantsThePerson() {
    XCTAssertEqual(HistoryPage.opening(for: [item("a"), item("b", state: .running)]), .chats)
    XCTAssertEqual(HistoryPage.opening(for: [item("a"), item("b", state: .blocked)]), .active)
    XCTAssertEqual(HistoryPage.opening(for: [item("a", unread: true)]), .active)
  }

  func testSteppingStopsAtTheEnds() {
    XCTAssertEqual(HistoryPage.active.stepped(by: -1), .active)
    XCTAssertEqual(HistoryPage.active.stepped(by: 1), .upNext)
    XCTAssertEqual(HistoryPage.chats.stepped(by: 1), .groups)
    XCTAssertEqual(HistoryPage.groups.stepped(by: 1), .groups)
    XCTAssertEqual(HistoryPage.chats.stepped(by: 1, among: HistoryPage.offered(groups: false)), .chats)
  }

  func testPickerOpensOnActiveAndKeepsThePageWhileOpen() {
    var picker = ChatPicker()
    let waits = item("waits", state: .blocked)
    picker.update([item("a"), waits], transcripts: [:])
    picker.open()
    XCTAssertEqual(picker.page, .active)
    XCTAssertEqual(picker.rows.map(\.id), [waits.id])
    picker.update([item("a")], transcripts: [:])
    XCTAssertEqual(picker.page, .active)
  }

  func testTypingSearchesChatsFromAnyPage() {
    var picker = ChatPicker()
    picker.update([item("alpha", state: .blocked), item("beta")], transcripts: [:])
    picker.open()
    XCTAssertEqual(picker.page, .active)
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
    XCTAssertEqual(picker.page, .groups)
    XCTAssertFalse(picker.stepPage(by: 1, pointer: still))
    XCTAssertTrue(picker.stepPage(by: -2, pointer: still))
    XCTAssertEqual(picker.page, .upNext)
    XCTAssertTrue(picker.rows.isEmpty)
  }

  func testWithOneAgentTheGroupsPageIsThereOnlyForAGroup() {
    var picker = ChatPicker()
    picker.setListed([.opencode])
    picker.update([item("a")], transcripts: [:])
    XCTAssertEqual(picker.pages, [.active, .upNext, .chats])
    var group = item("b")
    group.members = [
      GroupRoom.Member(agent: .claude, mood: .calm, line: ""), GroupRoom.Member(agent: .codex, mood: .calm, line: ""),
    ]
    picker.update([item("a"), group], transcripts: [:])
    XCTAssertEqual(picker.pages, HistoryPage.allCases)
  }

  // MARK: Folders

  func testAFolderIsNamedByItsLastPart() {
    XCTAssertEqual(ChatFolder.label(for: "/Users/me/Projects/boltty", home: "/Users/me"), "boltty")
    XCTAssertEqual(ChatFolder.label(for: "/Users/me", home: "/Users/me"), "Home")
  }

  // MARK: Up Next

  private func automation(_ name: String, schedule: AutomationSchedule?, paused: AutomationRun.Skip? = nil) -> Automation {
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

  func testUpNextStandsByTheSoonestThenWhatWaitsForStartThenPaused() {
    let evening = AutomationSchedule.daily(hour: 18, minute: 0, weekdays: AutomationSchedule.everyDay)
    let rows = AutomationListRow.rows(
      [automation("off", schedule: Self.nine, paused: .byPerson), automation("someday", schedule: nil),
       automation("evening", schedule: evening), automation("once", schedule: .once(hour.addingTimeInterval(7200))),
       automation("morning", schedule: Self.nine)],
      now: hour, calendar: utc)
    XCTAssertEqual(rows.map(\.name), ["morning", "once", "evening", "someday", "off"])
    XCTAssertEqual(rows.map(\.press), [nil, nil, nil, .start, .resume])
    XCTAssertEqual(rows.map(\.figure.repeats), [true, false, true, false, true])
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
    let row = AutomationListRow.row(for: automation, latest: failed.id, now: hour, calendar: utc)
    XCTAssertEqual(row.ring?.parts, Automation.failuresBeforePause)
    XCTAssertEqual(row.press, .resume)
    XCTAssertNil(row.countdown)
    XCTAssertEqual(row.latestChat, failed.id)
  }

  func testTheTabsSayWhatWantsThePersonAndTheSoonestRun() {
    let rows = AutomationListRow.rows(
      [automation("later", schedule: .daily(hour: 18, minute: 0, weekdays: AutomationSchedule.everyDay)),
       automation("soon", schedule: Self.nine)], now: hour, calendar: utc)
    let reading = HistoryPagesReading.of(
      [item("a", state: .blocked), item("b", state: .finished, unread: true), item("c", state: .running)], automations: rows)
    XCTAssertEqual(reading.active?.tone, .waiting)
    XCTAssertEqual(reading.next, rows[0].countdown)
    XCTAssertNil(HistoryPagesReading.of([item("a")], automations: []).active)
  }

  func testTheKeysWalkToDosAndWithNoneTheReadyMadeOnes() {
    let rows = AutomationListRow.rows(
      [automation("a", schedule: Self.nine), automation("b", schedule: .hourly)], now: hour, calendar: utc)
    var picker = ChatPicker()
    picker.update([item("chat")], transcripts: [:])
    picker.open()
    picker.setAutomations(rows, suggestions: ["git", "disk"])
    _ = picker.stepPage(by: -1, pointer: still)
    XCTAssertEqual(picker.page, .upNext)
    XCTAssertEqual(picker.stops, rows.map { .automation($0.id) })
    XCTAssertEqual(picker.selectedStop, .automation(rows[0].id))
    XCTAssertNil(picker.selectedID, "a to-do is no chat")
    XCTAssertEqual(picker.moveToEnd(last: true, pointer: still), .automation(rows[1].id))
    picker.setAutomations(rows.reversed(), suggestions: [])
    XCTAssertEqual(picker.automations.map(\.id), rows.map(\.id), "the order holds while the list is open")

    picker.setAutomations([], suggestions: ["git", "disk"])
    XCTAssertEqual(picker.selectedStop, .suggestion("git"))
    XCTAssertEqual(picker.move(by: 1, pointer: still), .suggestion("disk"))
  }
}
