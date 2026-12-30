import XCTest
@testable import Boltty

final class AutomationTests: XCTestCase {
  private var calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Kyiv")!
    calendar.firstWeekday = 2
    return calendar
  }()

  private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
  }

  private func automation(_ schedule: AutomationSchedule, created: Date) -> Automation {
    Automation(name: "Brief", request: "What changed?", workingDirectory: "/tmp", schedule: schedule, createdAt: created)
  }

  func testRepeatInTheAtListComesFromTwoLettersOfItsWords() {
    XCTAssertTrue(RepeatMention.matching("r").isEmpty)
    XCTAssertEqual(RepeatMention.matching("rep").count, 4)
    XCTAssertEqual(RepeatMention.matching("hour").map(\.schedule), [AutomationSchedule.hourly])
    XCTAssertTrue(RepeatMention.matching("readme").isEmpty)
  }

  func testDailyRunsNextAtItsTimeOnAChosenDay() {
    let weekdays = AutomationSchedule.daily(hour: 9, minute: 0, weekdays: AutomationSchedule.weekdays)
    XCTAssertEqual(weekdays.next(after: date(2026, 12, 9, 8), calendar: calendar), date(2026, 12, 9, 9))
    XCTAssertEqual(weekdays.next(after: date(2026, 12, 9, 9), calendar: calendar), date(2026, 12, 10, 9))
    XCTAssertEqual(weekdays.next(after: date(2026, 12, 11, 10), calendar: calendar), date(2026, 12, 14, 9))
  }

  func testAPeriodIsMeasuredFromTheRunBefore() {
    let weekdays = AutomationSchedule.daily(hour: 9, minute: 0, weekdays: AutomationSchedule.weekdays)
    for schedule in [weekdays, .hourly, .daily(hour: 9, minute: 0, weekdays: [2])] {
      var date = Date(timeIntervalSince1970: 1_000_000)
      for _ in 0..<8 {
        guard let next = schedule.next(after: date), let after = schedule.next(after: next) else { return XCTFail("never runs") }
        XCTAssertEqual(schedule.last(before: after), next)
        date = next
      }
    }
  }

  func testWhatARunCameToIsKeptWithThatRun() throws {
    var automation = Automation(name: "a", request: "r", workingDirectory: "/tmp", schedule: .hourly)
    let first = UUID(), second = UUID()
    for chat in [first, second] { automation.record(AutomationRun(due: Date(), conversationID: chat)) }
    automation.finish(chat: first, said: "Two need an answer", failed: false)
    automation.finish(chat: second, said: nil, failed: true, why: .busy)
    automation.finish(chat: UUID(), said: "nobody's", failed: false)
    let read = try JSONDecoder().decode(Automation.self, from: JSONEncoder().encode(automation))
    XCTAssertEqual(read.runs.map(\.said), ["Two need an answer", nil])
    XCTAssertEqual(read.runs.map(\.failed), [false, true])
    XCTAssertEqual(read.runs.last?.why, .busy)
  }

  func testAnIntervalCountsFromMidnight() {
    let hourly = AutomationSchedule.every(minutes: 60)
    XCTAssertEqual(hourly.next(after: date(2026, 12, 9, 10, 20), calendar: calendar), date(2026, 12, 9, 11))
    XCTAssertEqual(hourly.next(after: date(2026, 12, 9, 23, 30), calendar: calendar), date(2026, 12, 10, 0))
  }

  func testARunDueNowRunsOnceAndThenWaits() {
    var brief = automation(.daily(hour: 9, minute: 0, weekdays: AutomationSchedule.everyDay), created: date(2026, 12, 8, 12))
    XCTAssertEqual(brief.due(at: date(2026, 12, 9, 9, 1), calendar: calendar), .run(due: date(2026, 12, 9, 9)))
    brief.record(AutomationRun(due: date(2026, 12, 9, 9), started: date(2026, 12, 9, 9, 1)))
    XCTAssertEqual(brief.due(at: date(2026, 12, 9, 9, 2), calendar: calendar), .later(date(2026, 12, 10, 9)))
  }

  func testASleepRunsOnlyTheLatestAndMissesWhatIsTooLate() {
    let hourly = automation(.every(minutes: 60), created: date(2026, 12, 9, 6, 30))
    XCTAssertEqual(hourly.due(at: date(2026, 12, 9, 10, 20), calendar: calendar), .run(due: date(2026, 12, 9, 10)))
    XCTAssertEqual(hourly.due(at: date(2026, 12, 9, 10, 40), calendar: calendar), .missed(due: date(2026, 12, 9, 10)))
  }

  func testAPausedOrEmptyAutomationIsNeverDue() {
    var brief = automation(.every(minutes: 15), created: date(2026, 12, 9, 6))
    brief.pausedBecause = .folderGone
    XCTAssertEqual(brief.due(at: date(2026, 12, 9, 7), calendar: calendar), .later(nil))
    brief.pausedBecause = nil
    brief.request = "  "
    XCTAssertEqual(brief.due(at: date(2026, 12, 9, 7), calendar: calendar), .later(nil))
  }

  func testOnlyTheLatestRunsAreKept() {
    var brief = automation(.every(minutes: 15), created: date(2026, 12, 9))
    for step in 0..<(Automation.keptRuns + 5) {
      brief.record(AutomationRun(due: date(2026, 12, 9).addingTimeInterval(TimeInterval(step * 900))))
    }
    XCTAssertEqual(brief.runs.count, Automation.keptRuns)
    XCTAssertEqual(brief.runs.last?.due, date(2026, 12, 9).addingTimeInterval(TimeInterval((Automation.keptRuns + 4) * 900)))
  }

  @MainActor
  func testANewScheduleStartsFromNowAndEndsAPause() {
    let store = AutomationStore(automations: [automation(.every(minutes: 15), created: date(2026, 12, 1))])
    let id = store.automations[0].id
    store.pause(id, because: .failedTooOften)
    let now = date(2026, 12, 9, 12, 5)
    store.reschedule(id, to: .daily(hour: 9, minute: 0, weekdays: AutomationSchedule.everyDay), now: now)
    XCTAssertNil(store.automations[0].pausedBecause)
    XCTAssertEqual(store.automations[0].due(at: now, calendar: calendar), .later(date(2026, 12, 10, 9)))
  }

  func testATimeKeepsTheChosenDays() {
    let weekdays = AutomationSchedule.daily(hour: 9, minute: 0, weekdays: AutomationSchedule.weekdays)
    XCTAssertEqual(weekdays.at(hour: 18, minute: 30), .daily(hour: 18, minute: 30, weekdays: AutomationSchedule.weekdays))
    XCTAssertEqual(AutomationSchedule.hourly.at(hour: 8, minute: 0), .daily(hour: 8, minute: 0, weekdays: AutomationSchedule.everyDay))
  }

  func testTheListShowsOneRowPerAutomationOutsideASearch() {
    let automationID = UUID()
    var older = Conversation(title: "Brief", workingDirectory: "/tmp", updatedAt: Date(timeIntervalSince1970: 1))
    older.automationID = automationID
    var newer = Conversation(title: "Brief", workingDirectory: "/tmp", updatedAt: Date(timeIntervalSince1970: 2))
    newer.automationID = automationID
    let other = Conversation(title: "Other", workingDirectory: "/tmp")
    let transcripts = [older.id, newer.id, other.id].reduce(into: [UUID: ConversationTranscript]()) {
      $0[$1] = ConversationTranscript()
    }
    let rows = BolttyAISessionList.items(
      conversations: [other, newer, older], transcripts: transcripts, selectedID: nil, toDos: ToDoMarks(repeating: [automationID]))
    XCTAssertEqual(rows.map(\.id), [other.id, newer.id])
    XCTAssertEqual(rows.map(\.repeats), [false, true])
    let found = BolttyAISessionList.items(
      conversations: [other, newer, older], transcripts: transcripts, selectedID: nil, query: "Brief")
    XCTAssertEqual(Set(found.map(\.id)), [newer.id, older.id])
  }

  func testAStoredChatWithoutAnAutomationReadsAsNone() throws {
    let conversation = Conversation(title: "Plain", workingDirectory: "/tmp")
    let data = try JSONEncoder().encode(conversation)
    XCTAssertNil(try JSONDecoder().decode(Conversation.self, from: data).automationID)
  }
}

extension FakeBolttyAIConversations {
  func repetition(of id: UUID) -> AutomationRepetition? {
    AutomationRepetition(schedule: nil, anchor: Date(), pausedBecause: nil)
  }
  func setRepeat(_ id: UUID, question messageID: String?, to schedule: AutomationSchedule?) {}
  func repeatSentRequest(_ id: UUID, request: String, on schedule: AutomationSchedule) {}
  func runAutomationNow(chat id: UUID) {}
  func toDo(_ id: UUID) -> Automation? { nil }
  func toDoReturns(_ chat: UUID, now: Date) -> Date? { toDosReturn[chat] }
  func tick(chat id: UUID, _ isTicked: Bool) {
    guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
    if rows[index].state != .running { rows[index].hasUnread = !isTicked }
  }
  func tick(toDo id: UUID, _ isTicked: Bool, now: Date) {}
  func letTickedGo() {}
  func save(_ draft: ToDoDraft, now: Date) -> HistoryPage? { .upNext }
  func startToDo(_ id: UUID) -> HistoryPage { .active }
  func setPaused(_ isPaused: Bool, toDo id: UUID) {}
  func move(toDo id: UUID, to folder: String, now: Date) {}
  var toDos: [Automation] { [] }
  func deleteToDo(_ id: UUID) {}
}
