import XCTest
@testable import Boltty

@MainActor
final class ToDoTests: XCTestCase {
  private var root: URL!
  private var store: ConversationStore!
  private var client: FakeAgentClient!
  private var chat: ChatWorkspaceCoordinator!
  private var scheduler: AutomationScheduler!
  private let now = Date()

  override func setUp() async throws {
    try await super.setUp()
    try makeTestFolders("/tmp/work")
    root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("boltty-todo-\(UUID().uuidString)")
    store = ConversationStore(persistence: ConversationPersistence(
      root: root, trash: { try FileManager.default.removeItem(at: $0) }))
    client = FakeAgentClient()
    client.provider = .claude
    let engine = ConversationEngine(store: store, registry: AgentRegistry(clients: [client]))
    await engine.refreshAvailability()
    chat = ChatWorkspaceCoordinator(store: store, engine: engine)
    let scheduler = AutomationScheduler(automations: chat.automations, coordinator: chat)
    chat.onRunAutomationNow = { scheduler.runNow($0) }
    self.scheduler = scheduler
  }

  override func tearDown() async throws {
    try? FileManager.default.removeItem(at: root)
    try await super.tearDown()
  }

  private func draft(_ words: String, _ when: ToDoDraft.When, id: UUID? = nil) -> ToDoDraft {
    ToDoDraft(id: id, words: words, folder: "/tmp/work", when: when)
  }

  private static let daily = AutomationSchedule.daily(hour: 9, minute: 0, weekdays: AutomationSchedule.everyDay)

  private var upNext: [AutomationListRow] { chat.automationRows(now: now) }
  private var active: [BolttyAISessionItem] { NowFeed.rows(chat.switcherItems()) }

  private func finishedRun() throws -> UUID {
    let id = try XCTUnwrap(chat.automations.automations.first?.lastRun?.conversationID)
    store.setExecutionState(.working, for: id)
    store.setExecutionState(.idle, for: id)
    store.markRead(id)
    return id
  }

  private func waitUntil(_ condition: @escaping () -> Bool) async throws {
    for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertTrue(condition())
  }

  func testAToDoForLaterWaitsForStart() throws {
    XCTAssertEqual(chat.save(draft("Rename the screenshots", .later), now: now), .upNext)
    XCTAssertEqual(upNext.map(\.press), [.start])
    XCTAssertEqual(chat.automations.automations[0].due(at: .distantFuture), .later(nil), "it never runs by itself")
    XCTAssertEqual(chat.startToDo(upNext[0].id), .active)
    XCTAssertTrue(upNext.isEmpty, "it stands on one page at a time")
  }

  func testAnEmptyToDoIsNotAdded() {
    XCTAssertNil(chat.save(draft("  \n", .now), now: now))
    XCTAssertTrue(chat.automations.automations.isEmpty)
  }

  func testADoneToDoStaysThoughReadUntilItIsTickedOff() throws {
    XCTAssertEqual(chat.save(draft("Rename the screenshots", .now), now: now), .active)
    let id = try finishedRun()
    XCTAssertEqual(active.map(\.id), [id])

    chat.tick(chat: id, true)
    XCTAssertTrue(active.isEmpty)
    XCTAssertTrue(upNext.isEmpty)
    chat.tick(chat: id, false)
    XCTAssertEqual(active.map(\.id), [id], "the same press takes it back")

    chat.tick(chat: id, true)
    chat.letTickedGo()
    XCTAssertTrue(chat.automations.automations.isEmpty)
    XCTAssertNotNil(store.conversation(id: id), "its chat stays on Chats")
  }

  func testARepeatingToDoTickedOffWaitsForItsNextTime() throws {
    _ = chat.save(draft("Check the build", .at(Self.daily)), now: now)
    let toDo = upNext[0].id
    chat.startToDo(toDo)
    let id = try finishedRun()
    XCTAssertTrue(upNext.isEmpty)

    chat.tick(chat: id, true)
    chat.letTickedGo()
    XCTAssertEqual(upNext.map(\.id), [toDo])
    XCTAssertNotNil(chat.toDoReturns(id, now: now))
  }

  func testTickedOffBeforeItsTimeARepeatingToDoLetsOneRunGoBy() throws {
    _ = chat.save(draft("Check the build", .at(Self.daily)), now: now)
    let first = try XCTUnwrap(upNext[0].next)
    chat.tick(toDo: upNext[0].id, true, now: now)
    let second = try XCTUnwrap(upNext[0].next)
    XCTAssertEqual(second.timeIntervalSince(first) / 3600, 24, accuracy: 1.01)
    XCTAssertEqual(chat.automations.automations[0].due(at: first.addingTimeInterval(60)), .later(second))
    chat.tick(toDo: upNext[0].id, false, now: now)
    XCTAssertEqual(upNext[0].next, first)
  }

  func testAnOrdinaryChatIsTickedOffByReadingIt() {
    let id = store.createConversation(title: "Parser", workingDirectory: "/tmp/work", providerID: "claude").id
    store.markUnread(id)
    XCTAssertEqual(active.map(\.id), [id])
    chat.tick(chat: id, true)
    XCTAssertEqual(store.conversation(id: id)?.hasUnread, false)
    chat.tick(chat: id, false)
    XCTAssertEqual(store.conversation(id: id)?.hasUnread, true)
  }

  func testTickedOffAtWorkItGoesOnAndSaysNothingMoreUnlessItFails() async throws {
    var rang: [Attention.Event] = []
    chat.notificationDelivery = { rang.append($0.event) }
    let chats = (0..<2).map { _ in
      store.createConversation(title: "Parser", workingDirectory: "/tmp/work", providerID: "claude").id
    }
    try await waitUntil { self.store.conversations.count == 2 }
    for id in chats {
      store.setExecutionState(.working, for: id)
      try await Task.sleep(for: .milliseconds(30))
      chat.tick(chat: id, true)
      XCTAssertEqual(chat.switcherItems().first { $0.id == id }?.isTicked, true)
    }
    store.setExecutionState(.idle, for: chats[0])
    store.setExecutionState(.failed, for: chats[1])
    try await waitUntil { self.store.conversation(id: chats[1])?.hasUnread == true }
    XCTAssertEqual(store.conversation(id: chats[0])?.hasUnread, false)
    XCTAssertEqual(rang, [.failed])
  }

  func testAOneTimeToDoRunsOnceEvenAfterALongSleepOrAnEarlyStart() throws {
    let at = now.addingTimeInterval(3600)
    _ = chat.save(draft("Send the report", .at(.once(at))), now: now)
    let toDo = chat.automations.automations[0]
    XCTAssertEqual(toDo.due(at: now), .later(at))
    XCTAssertEqual(toDo.due(at: at.addingTimeInterval(9 * 86_400)), .run(due: at), "asleep through it, it still runs")
    chat.startToDo(toDo.id)
    XCTAssertEqual(chat.automations.automations[0].due(at: at.addingTimeInterval(60)), .later(nil))
  }

  func testATimeAlreadyPastStartsAtOnce() {
    XCTAssertEqual(chat.save(draft("Send the report", .at(.once(now.addingTimeInterval(-60)))), now: now), .active)
  }

  func testChangingAToDoKeepsWhatItIsAndTakesTheNewWords() throws {
    _ = chat.save(draft("Check the build", .at(Self.daily)), now: now)
    let id = upNext[0].id
    var changed = ToDoDraft(try XCTUnwrap(chat.toDo(id)))
    XCTAssertEqual(changed.when, .at(Self.daily))
    (changed.words, changed.when, changed.agent) = ("Check the tests", .later, .claude)
    XCTAssertEqual(chat.save(changed, now: now), .upNext)
    XCTAssertEqual(upNext.map(\.id), [id])
    XCTAssertEqual(upNext.map(\.name), ["Check the tests"])
    XCTAssertEqual(upNext.map(\.press), [.start])
    XCTAssertEqual(chat.toDo(id)?.providerID, AgentId.claude.rawValue)
  }

  func testAPausedToDoGoesOnFromNow() {
    _ = chat.save(draft("Check the build", .at(Self.daily)), now: now)
    let id = upNext[0].id
    chat.setPaused(true, toDo: id)
    XCTAssertEqual(upNext.map(\.press), [.resume])
    XCTAssertNil(upNext[0].next)
    chat.setPaused(false, toDo: id)
    XCTAssertNil(upNext[0].press)
    XCTAssertNotNil(upNext[0].next)
  }

  func testAOneTimeToDoGoesWithItsChatAndARepeatingOneStays() async throws {
    _ = chat.save(draft("Send the report", .now), now: now)
    _ = chat.save(draft("Check the build", .at(Self.daily)), now: now)
    let once = try XCTUnwrap(chat.automations.automations.first { !$0.repeats }?.lastRun?.conversationID)
    await chat.deleteChat(id: once)
    try await waitUntil { self.chat.automations.automations.count == 1 }
    XCTAssertEqual(upNext.map(\.name), ["Check the build"])
  }

  func testAutomationsFromBeforeReadAsRepeatingToDos() throws {
    let stored = """
      {"id":"\(UUID().uuidString)","name":"Brief","request":"What changed?","readOnly":false,"workingDirectory":"/tmp/work",
       "schedule":{"every":{"minutes":60}},"createdAt":0,
       "runs":[{"due":1,"conversationID":"\(UUID().uuidString)"}]}
      """
    let read = try JSONDecoder().decode(Automation.self, from: Data(stored.utf8))
    XCTAssertTrue(read.repeats)
    XCTAssertNil(read.standing, "a run long read does not come back to Active")
  }

  func testTickedRowsKeepTheirPlacesUntilTheListCloses() {
    func row(_ title: String) -> BolttyAISessionItem {
      var row = BolttyAISessionItem.row(title)
      (row.state, row.hasUnread) = (.finished, true)
      return row
    }
    var first = row("first"), picker = ChatPicker()
    let second = row("second")
    picker.update([first, second], transcripts: [:])
    picker.open()
    let order = picker.rows.map(\.id)
    picker.tick(.chat(first.id), true)
    first.hasUnread = false
    picker.update([first, second], transcripts: [:])
    XCTAssertEqual(picker.rows.map(\.id), order)
    XCTAssertTrue(picker.isTicked(first))
    first.hasUnread = true
    picker.update([first, second], transcripts: [:])
    XCTAssertFalse(picker.isTicked(first), "news since brings it back")

    picker.tick(.chat(first.id), true)
    first.hasUnread = false
    picker.update([first, second], transcripts: [:])
    picker.close()
    picker.open()
    XCTAssertEqual(picker.rows.map(\.id), [second.id])
  }

  private func makeList(_ page: HistoryPage) -> (list: ChatListView, events: () -> [ChatListEvent]) {
    let list = ChatListView()
    list.frame = NSRect(x: 0, y: 0, width: 584, height: 500)
    list.reads.draft = { _ in ToDoDraft(folder: "/tmp/work", when: .later) }
    list.picker.open()
    _ = list.picker.choose(page: page)
    var events: [ChatListEvent] = []
    list.onEvent = { events.append($0) }
    list.show(.pages(hasFoot: true, agent: nil))
    list.layoutSubtreeIfNeeded()
    return (list, { events })
  }

  func testPlusWritesAToDoAndReturnSavesIt() throws {
    let (list, events) = makeList(.active)
    XCTAssertTrue(list.beginToDo())
    let editor = try XCTUnwrap(list.editor)
    XCTAssertEqual(editor.draft.when, .now, "on Active it starts at once")
    editor.text.insertPlainText("Rename the screenshots")
    XCTAssertTrue(editor.textView(editor.text, doCommandBy: #selector(NSResponder.insertNewline(_:))))
    let saved = events().compactMap { if case .save(let draft) = $0 { draft } else { nil } }
    XCTAssertEqual(saved.map(\.words), ["Rename the screenshots"])
    XCTAssertEqual(saved.map(\.when), [.now])
  }

  func testTabWalksTheChoicesAndSpacePressesTheLitOne() throws {
    let (list, events) = makeList(.active)
    XCTAssertTrue(list.beginToDo())
    let editor = try XCTUnwrap(list.editor)
    editor.text.insertPlainText("Call")
    for _ in 0..<2 { _ = editor.textView(editor.text, doCommandBy: #selector(NSResponder.insertTab(_:))) }
    editor.text.insertText(" ", replacementRange: editor.text.selectedRange())
    XCTAssertEqual(editor.draft.when, .later)
    XCTAssertEqual(editor.draft.words, "Call", "Space pressed the choice and typed nothing")
    let saved = events().compactMap { if case .save(let draft) = $0 { draft } else { nil } }
    XCTAssertEqual(saved.map(\.when), [.later], "a choice of when adds the to-do")
    editor.text.insertText("s", replacementRange: editor.text.selectedRange())
    XCTAssertEqual(editor.draft.words, "Calls", "a letter goes on with the words")
  }

  func testAHalfWrittenToDoWaitsForTheNextPlus() throws {
    let (list, _) = makeList(.upNext)
    XCTAssertTrue(list.beginToDo())
    list.editor?.text.insertPlainText("Rename")
    list.endWriting()
    XCTAssertNil(list.editor)
    XCTAssertTrue(list.beginToDo())
    XCTAssertEqual(list.editor?.draft.words, "Rename")
    list.endWriting(isSaved: true)
    XCTAssertTrue(list.beginToDo())
    XCTAssertEqual(list.editor?.draft.words, "")
  }

  func testOnChatsPlusStartsAChat() {
    let (list, _) = makeList(.chats)
    XCTAssertFalse(list.beginToDo())
  }
}
