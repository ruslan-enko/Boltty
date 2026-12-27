import AppKit
import SwiftUI
import XCTest
@testable import Boltty

@MainActor
final class NotchMascotTests: XCTestCase {
  private static let away = CGPoint(x: 100, y: 100)
  private static let menus = CGPoint(x: 200, y: 970)
  private static let onNotch = CGPoint(x: 756, y: 970)

  private var pointer = NotchMascotTests.away

  private func geometry(hasNotch: Bool = true) -> NotchGeometry {
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    guard hasNotch else {
      return NotchGeometry(screen: screen, notch: CGRect(x: 756, y: 958, width: 0, height: 24), bar: 24)
    }
    return NotchGeometry(screen: screen, notch: CGRect(x: 660, y: 950, width: 192, height: 32), bar: 33)
  }

  private func dock(hasNotch: Bool = true) -> NotchMascotController {
    let dock = NotchMascotController()
    let geometry = geometry(hasNotch: hasNotch)
    dock.geometryProvider = { geometry }
    dock.readsPointer = { [unowned self] in pointer }
    dock.arrivalDelay = 0
    addTeardownBlock { @MainActor in dock.shutdown() }
    return dock
  }

  private func point(_ dock: NotchMascotController, at place: CGPoint) {
    pointer = place
    dock.pointForTesting()
  }

  private func until(_ why: String, _ holds: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(20)
    while Date() < deadline, !holds() { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertTrue(holds(), why)
  }

  private func chat(_ agent: AgentId = .claude, _ state: ConversationExecutionState, unread: Bool = false,
                    title: String = "Task", updated: TimeInterval = 0) -> Conversation {
    Conversation(providerID: agent.rawValue, title: title, workingDirectory: "/tmp",
                 updatedAt: Date(timeIntervalSince1970: 1_000_000 + updated), hasUnread: unread, lastKnownState: state)
  }

  private let permission = PendingInteraction.Kind.permission(
    PermissionPrompt(action: "bash", resources: ["ls"], savePatterns: [], toolCallID: nil))
  private let question = PendingInteraction.Kind.question(QuestionPrompt(items: [], toolCallID: nil))

  func testApprovalTakesPriorityOverWorkInAnotherChat() {
    let working = chat(.claude, .working), waiting = chat(.codex, .waiting)
    let status = NotchStatus.select(from: [working, waiting], preferredID: working.id)
    XCTAssertEqual(status.front?.id, waiting.id)
    XCTAssertEqual(status.front?.badge, .answer)
  }

  func testReadFailuresDoNotMaskCurrentWorkOrStayForever() {
    let failure = chat(.claude, .failed), working = chat(.codex, .working)
    XCTAssertEqual(NotchStatus.select(from: [failure, working], preferredID: nil).chats.map(\.id), [working.id])
    XCTAssertTrue(NotchStatus.select(from: [failure], preferredID: nil).isQuiet)
  }

  func testUnreadCompletionAndFailureStayUntilRead() {
    for (state, line) in [(ConversationExecutionState.idle, "Task, Done"), (.failed, "Task, Failed")] {
      let status = NotchStatus.select(from: [chat(.claude, state, unread: true)], preferredID: nil)
      XCTAssertEqual(status.front?.line, line)
    }
  }

  func testAWaitingChatSaysWhatItWaitsFor() {
    let waiting = chat(.codex, .waiting)
    func line(_ asks: [UUID: PendingInteraction.Kind]) -> String? {
      NotchStatus.select(from: [waiting], preferredID: nil, waitingOn: asks).front?.line
    }
    XCTAssertEqual(line([waiting.id: permission]), "Codex, Needs your approval")
    XCTAssertEqual(line([waiting.id: .plan(PlanPrompt(markdown: "# Steps", toolCallID: "call-1"))]),
                   "Codex, Needs your approval")
    XCTAssertEqual(line([waiting.id: question]), "Codex, Needs your answer")
    XCTAssertEqual(line([UUID(): permission]), "Codex, Needs your answer", "another chat's permission is not this one's")
  }

  func testWhatStandsAtARowsEndIsWhatTheChatCameTo() {
    func badge(_ state: ConversationExecutionState, _ ask: PendingInteraction.Kind? = nil) -> NotchBadge? {
      let chat = chat(.claude, state, unread: true)
      return NotchStatus.select(from: [chat], preferredID: nil, waitingOn: ask.map { [chat.id: $0] } ?? [:]).front?.badge
    }
    XCTAssertEqual(badge(.working), .working)
    XCTAssertEqual(badge(.waiting, permission), .approval)
    XCTAssertEqual(badge(.waiting, question), .answer)
    XCTAssertEqual(badge(.rateLimited), .limit)
    XCTAssertEqual(badge(.failed), .failed)
    XCTAssertEqual(badge(.interrupted), .stopped)
    XCTAssertEqual(badge(.idle), .done)
  }

  func testTheTimeOfATurnReadsAsAClock() {
    XCTAssertEqual([0, 9, 134, 3725].map(NotchClock.words), ["0:00", "0:09", "2:14", "1:02:05"])
  }

  func testAChatAsksWhatIsOpenOrWhatItLastAsked() {
    let waiting = chat(.codex, .waiting)
    func ask(_ id: String, _ kind: PendingInteraction.Kind, answered: Bool = false) -> PendingInteraction {
      PendingInteraction(id: id, conversationID: waiting.id, remoteSessionID: "session", kind: kind,
                         resolution: answered ? .permission(.once) : nil)
    }
    func asks(_ interactions: [PendingInteraction]) -> PendingInteraction.Kind? {
      NotchStatus.asks(in: [waiting.id: ConversationTranscript(interactions: interactions)])[waiting.id]
    }
    XCTAssertEqual(asks([ask("per", permission, answered: true)]), permission, "until the chat says it works")
    XCTAssertEqual(asks([ask("per", permission, answered: true), ask("que", question)]), question)
    XCTAssertEqual(asks([ask("per", permission), ask("que", question)]), permission, "the one the card draws")
    XCTAssertNil(asks([]))
  }

  func testOneFacePerAgentTheMostUrgentFirstAndEveryChatAmongTheRows() {
    let older = chat(.claude, .working, updated: 1), newer = chat(.claude, .working, updated: 2)
    let codex = chat(.codex, .waiting), read = chat(.grok, .idle)
    let status = NotchStatus.select(from: [older, codex, newer, read], preferredID: nil)
    XCTAssertEqual(status.leaders.map(\.id), [codex.id, newer.id], "a read chat has no face")
    XCTAssertEqual(status.rows.map(\.id), [codex.id, newer.id, older.id])
    XCTAssertEqual(status.hiddenCount, 0)
  }

  func testRowsKeepEveryFaceThatIsShownAndCountTheRest() {
    let claude = (0..<5).map { chat(.claude, .working, updated: TimeInterval(100 - $0)) }
    let grok = chat(.grok, .working, updated: 0)
    let status = NotchStatus.select(from: claude + [grok], preferredID: nil)
    XCTAssertEqual(status.rows.count, NotchStatus.maximumRows)
    XCTAssertTrue(status.rows.contains { $0.id == grok.id })
    XCTAssertEqual(status.hiddenCount, 6 - NotchStatus.maximumRows)
  }

  func testNewsIsAnEventAndWorkIsNot() {
    var claude = chat(.claude, .working)
    let quiet = NotchStatus(), working = NotchStatus.select(from: [claude], preferredID: nil)
    XCTAssertNil(working.news(since: quiet))
    claude.lastKnownState = .waiting
    let approval = NotchStatus.select(from: [claude], preferredID: nil, waitingOn: [claude.id: permission])
    XCTAssertEqual(approval.news(since: working)?.id, claude.id)
    XCTAssertNil(approval.news(since: approval))
    let answer = NotchStatus.select(from: [claude], preferredID: nil, waitingOn: [claude.id: question])
    XCTAssertNotNil(answer.news(since: approval), "a question after the approval is asked anew")
  }

  func testWorkIsReadOffTheTurnThatRuns() {
    let before = Date(timeIntervalSince1970: 1_000), asked = Date(timeIntervalSince1970: 2_000)
    func tool(_ id: String) -> ConversationPart {
      .activity(AgentActivity(id: id, name: "bash", summary: "npm test", state: .completed, kind: .command))
    }
    let transcript = ConversationTranscript(messages: [
      ConversationMessage(id: "1", role: .user, createdAt: before),
      ConversationMessage(id: "2", role: .agent, createdAt: before, parts: [tool("a"), tool("b")]),
      ConversationMessage(id: "3", role: .user, createdAt: asked),
      ConversationMessage(id: "4", role: .agent, createdAt: asked, parts: [tool("c")]),
    ])
    let turn = NotchTurn.reading(transcript, isOver: false)
    XCTAssertEqual(turn.made, 1, "the turn before is not counted")
    XCTAssertEqual(turn.since, asked)
  }

  func testTheMenuBarIsTheAppsWhileThePersonIsInIt() {
    var island = NotchIsland(isNeeded: true)
    XCTAssertEqual(island.posture, .resting)
    island.isSpeaking = true
    XCTAssertEqual(island.posture, .speaking)
    island.pointer = .menuBar
    XCTAssertEqual(island.posture, .tucked, "words give way too")
    island.pointer = .island
    XCTAssertEqual(island.posture, .speaking, "the pointer on a card keeps it: its answer is about to be pressed")
    island.isSpeaking = false
    XCTAssertEqual(island.posture, .open)
    island.menuIsOpen = true
    XCTAssertEqual(island.posture, .tucked, "an open menu has the bar to itself")
  }

  func testItIsAwayWhenOffHeldOrNotNeeded() {
    XCTAssertEqual(NotchIsland(isNeeded: false).posture, .away)
    XCTAssertEqual(NotchIsland(isOn: false, isNeeded: true).posture, .away)
    XCTAssertEqual(NotchIsland(isNeeded: true, isHeld: true).posture, .away)
  }

  func testFullScreenKeepsTheNotchQuietAndLeavesAScreenWithNone() {
    XCTAssertEqual(NotchIsland(isNeeded: true, isFullScreen: true, isSpeaking: true).posture, .resting)
    XCTAssertEqual(NotchIsland(isNeeded: true, hasNotch: false, isFullScreen: true).posture, .away)
  }

  func testThePointerAmongTheMenusIsNotOnTheIsland() {
    for hasNotch in [true, false] {
      let geometry = geometry(hasNotch: hasNotch)
      let status = NotchStatus.select(from: [chat(.claude, .working)], preferredID: nil)
      func zone(_ place: CGPoint, _ posture: NotchIsland.Posture) -> NotchIsland.Pointer {
        geometry.zone(of: place, posture: posture, pose: geometry.pose(posture, status: status))
      }
      for posture in [NotchIsland.Posture.resting, .tucked, .open] {
        XCTAssertEqual(zone(Self.menus, posture), .menuBar)
        XCTAssertEqual(zone(Self.away, posture), .elsewhere)
        XCTAssertEqual(zone(Self.onNotch, posture), .island)
      }
    }
  }

  func testAMenuUnderATuckedFaceIsReached() {
    let geometry = geometry(), status = NotchStatus.select(from: [chat(.claude, .working)], preferredID: nil)
    let onFace = CGPoint(x: geometry.notch.minX - 14, y: Self.menus.y)
    func reads(_ posture: NotchIsland.Posture) -> (NotchIsland.Pointer, Bool) {
      let pose = geometry.pose(posture, status: status)
      return (geometry.zone(of: onFace, posture: posture, pose: pose),
              geometry.takesPress(at: onFace, posture: posture, pose: pose))
    }
    XCTAssertTrue(reads(.resting) == (.island, true))
    XCTAssertTrue(reads(.tucked) == (.menuBar, false))
  }

  func testPressesBesideTheOpenIslandGoToTheAppUnderIt() {
    let geometry = geometry(), status = NotchStatus.select(from: [chat(.claude, .working)], preferredID: nil)
    let pose = geometry.pose(.open, status: status, card: NotchCard.of(status.chats[0], NotchFacts()))
    func takes(_ place: CGPoint) -> Bool { geometry.takesPress(at: place, posture: .open, pose: pose) }
    XCTAssertTrue(takes(CGPoint(x: 756, y: 982 - geometry.bar - 20)))
    XCTAssertFalse(takes(CGPoint(x: 756 - geometry.cardWidth / 2 - 4, y: Self.menus.y)), "the menus beside it")
    XCTAssertFalse(takes(CGPoint(x: 756, y: 500)))
  }

  func testAnEventIsSaidAndFoldsAway() async throws {
    for state in [ConversationExecutionState.idle, .waiting] {
      let dock = dock()
      dock.wordsDuration = 0.1
      let news = chat(.codex, state, unread: state == .idle)
      dock.update(conversations: [news], roster: MascotRoster(), waitingOn: [news.id: permission])
      dock.setPanelVisible(false, screen: nil, conversationID: nil)
      XCTAssertEqual(dock.posture, .speaking)
      XCTAssertEqual(dock.wordsForTesting, state == .idle ? "Task, Done" : "Codex, Needs your approval")
      try await until("folded back to the face") { dock.posture == .resting && dock.wordsForTesting == nil }
    }
  }

  func testWorkIsShownAndNotSaid() {
    let dock = dock()
    var claude = chat(.claude, .working)
    dock.update(conversations: [claude], roster: MascotRoster())
    XCTAssertEqual(dock.posture, .resting, "work begun before the panel was ever opened is shown too")
    claude.lastKnownState = .waiting
    dock.update(conversations: [claude], roster: MascotRoster(), waitingOn: [claude.id: question])
    XCTAssertEqual(dock.wordsForTesting, "Claude, Needs your answer")
  }

  func testACardFoldsAsItsChatGoesBackToWork() {
    let dock = dock()
    var claude = chat(.claude, .waiting)
    dock.update(conversations: [claude], roster: MascotRoster(), waitingOn: [claude.id: permission])
    XCTAssertEqual(dock.posture, .speaking)
    claude.lastKnownState = .working
    dock.update(conversations: [claude], roster: MascotRoster())
    XCTAssertEqual(dock.posture, .resting, "answered elsewhere, it asks for nothing")
    XCTAssertNil(dock.wordsForTesting)
  }

  func testThePointerOnACardKeepsIt() async throws {
    let dock = dock()
    dock.wordsDuration = 0.4
    dock.update(conversations: [chat(.claude, .idle, unread: true)], roster: MascotRoster())
    dock.setPanelVisible(false, screen: nil, conversationID: nil)
    XCTAssertEqual(dock.posture, .speaking)
    point(dock, at: CGPoint(x: 756, y: 982 - geometry().bar - 20))
    try await Task.sleep(for: .seconds(0.8))
    XCTAssertEqual(dock.posture, .speaking, "past the time it would have folded")
    point(dock, at: Self.away)
    try await until("folded once the pointer left") { dock.posture == .resting }
  }

  func testACardUnderThePointerIsNotChangedForAnotherChats() async throws {
    let dock = dock()
    dock.wordsDuration = 0.4
    let ask = chat(.codex, .waiting, updated: 1)
    var claude = chat(.claude, .working)
    dock.update(conversations: [ask, claude], roster: MascotRoster(), waitingOn: [ask.id: permission])
    dock.setPanelVisible(false, screen: nil, conversationID: nil)
    XCTAssertEqual(dock.cardForTesting?.id.chat, ask.id)
    point(dock, at: CGPoint(x: 756, y: 982 - geometry().bar - 20))
    try await Task.sleep(for: .seconds(0.8))
    claude.lastKnownState = .waiting
    dock.update(conversations: [ask, claude], roster: MascotRoster(), waitingOn: [ask.id: permission, claude.id: permission])
    XCTAssertEqual(dock.cardForTesting?.id.chat, ask.id, "its Allow is about to be pressed")
  }

  func testAnAnswerIsPressedOnlyOnceItHasStoodLongEnoughToBeRead() async throws {
    let dock = dock(), ask = chat(.codex, .waiting)
    dock.update(facts: [ask.id: NotchFacts(question: NotchDesk.ask("ls"))])
    dock.update(conversations: [ask], roster: MascotRoster(), waitingOn: [ask.id: permission])
    let content = try XCTUnwrap(dock.windowForTesting.contentView)
    func buttons(in view: NSView) -> [NSButton] { view.subviews.flatMap { ($0 as? NSButton).map { [$0] } ?? buttons(in: $0) } }
    let allow = try XCTUnwrap(buttons(in: content).last)
    func pressed() -> NSView? { content.hitTest(content.convert(CGPoint(x: allow.bounds.midX, y: allow.bounds.midY), from: allow)) }
    content.layoutSubtreeIfNeeded()
    XCTAssertFalse(pressed() === allow, "the second click of a pair is not an answer")
    try await until("its answers take a press") { pressed() === allow }
  }

  func testAnAnswerThatWentStaysAndOneThatDidNotOpensTheChat() async throws {
    let dock = dock(), ask = chat(.codex, .waiting)
    dock.update(conversations: [ask], roster: MascotRoster(), waitingOn: [ask.id: permission])
    var reaches = true, asked: [NotchAction] = [], opened: [UUID?] = []
    dock.onAct = { _, action in asked.append(action); return reaches }
    dock.onOpen = { opened.append($0) }
    dock.pressForTesting(.retry("Again"), in: ask.id)
    try await until("carried out") { asked.count == 1 }
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(opened, [])
    reaches = false
    dock.pressForTesting(.retry("Again"), in: ask.id)
    try await until("the chat opened") { opened == [ask.id] }
    dock.pressForTesting(.open, in: ask.id)
    XCTAssertEqual(opened, [ask.id, ask.id])
    XCTAssertEqual(asked.count, 2, "opening a chat is not the agent's to carry out")
  }

  func testWordsDoNotDropOnThePointer() {
    let dock = dock()
    var claude = chat(.claude, .working)
    dock.update(conversations: [claude], roster: MascotRoster())
    point(dock, at: CGPoint(x: 756, y: 982 - geometry().bar - 12))
    claude.lastKnownState = .idle
    claude.hasUnread = true
    dock.update(conversations: [claude], roster: MascotRoster())
    XCTAssertEqual(dock.posture, .resting)
    XCTAssertNil(dock.wordsForTesting)
  }

  func testATallCardDoesNotDropOnThePointerEither() {
    let dock = dock()
    var claude = chat(.claude, .working)
    dock.update(conversations: [claude], roster: MascotRoster())
    let facts = NotchFacts(question: AgentQuestion(
      kind: .permission, requestID: "ask", header: nil, prompt: String(repeating: "Run this command now? ", count: 4),
      detail: "bash\n" + String(repeating: "ls -la ", count: 12), options: [], allowsMultiple: false, allowsCustom: false))
    claude.lastKnownState = .waiting
    let news = NotchStatus.select(from: [claude], preferredID: nil, waitingOn: [claude.id: permission]).chats[0]
    let layout = NotchCardLayout(NotchCard.of(news, facts))
    XCTAssertGreaterThan(layout.height, NotchCardLayout.turnHeight)
    point(dock, at: CGPoint(x: 756, y: 982 - geometry().cardFrame(layout).maxY + 4))
    dock.update(facts: [claude.id: facts])
    dock.update(conversations: [claude], roster: MascotRoster(), waitingOn: [claude.id: permission])
    XCTAssertEqual(dock.posture, .resting)
    XCTAssertNil(dock.wordsForTesting)
  }

  func testRetryIsOfferedAgainWhenTheTurnFailsAgain() throws {
    let dock = dock()
    var claude = chat(.claude, .failed, unread: true), asked: [NotchAction] = []
    dock.onAct = { _, action in asked.append(action); return true }
    dock.update(facts: [claude.id: NotchFacts(failure: .init(retry: "Again"))])
    dock.update(conversations: [claude], roster: MascotRoster())
    dock.setPanelVisible(false, screen: nil, conversationID: nil)
    let content = try XCTUnwrap(dock.windowForTesting.contentView)
    func retry() throws -> GlassPillLabelButton { try XCTUnwrap(SceneViews.first(GlassPillLabelButton.self, in: content)) }
    try retry().performClick(nil)
    XCTAssertFalse(try retry().isEnabled, "pressed once")
    claude.lastKnownState = .working
    dock.update(conversations: [claude], roster: MascotRoster())
    claude.lastKnownState = .failed
    dock.update(conversations: [claude], roster: MascotRoster())
    XCTAssertEqual(dock.posture, .speaking)
    XCTAssertTrue(try retry().isEnabled)
  }

  func testAnAnswerThatSaysSomethingElseIsPressedAnew() throws {
    let view = NotchCardView(frame: .zero), id = UUID(), back = Date().addingTimeInterval(3600)
    var asked: [NotchAction] = []
    view.onAct = { asked.append($1) }
    func show(_ title: String, _ action: NotchAction) {
      view.show(NotchCard(
        id: .init(chat: id, badge: .limit), title: "Limit",
        shape: .aside(command: nil, wait: nil, words: "", buttons: [.init(title: title, action: action)])),
        wing: 76, inset: 15, band: 32)
    }
    func press() throws { try XCTUnwrap(SceneViews.first(GlassPillLabelButton.self, in: view)).performClick(nil) }
    show("Don't Continue", .resume(nil))
    try press()
    show("Continue at 14:30", .resume(back))
    XCTAssertFalse(view.takesPress, "a second click of the same press is not an answer")
    try press()
    XCTAssertEqual(asked, [.resume(nil), .resume(back)])
  }

  func testTheLimitIsReadAgainAsATurnEnds() {
    let dock = dock()
    var claude = chat(.claude, .working), ended: [UUID] = []
    dock.onTurnEnd = { ended.append($0) }
    dock.update(conversations: [claude], roster: MascotRoster())
    claude.lastKnownState = .waiting
    dock.update(conversations: [claude], roster: MascotRoster(), waitingOn: [claude.id: permission])
    XCTAssertEqual(ended, [])
    (claude.lastKnownState, claude.hasUnread) = (.idle, true)
    dock.update(conversations: [claude], roster: MascotRoster())
    XCTAssertEqual(ended, [claude.id])
  }

  func testThePointerAmongTheMenusTucksItAndLeavingBringsItBack() async throws {
    let dock = dock()
    dock.update(conversations: [chat(.claude, .working)], roster: MascotRoster())
    point(dock, at: Self.menus)
    XCTAssertEqual(dock.posture, .tucked, "at once")
    XCTAssertTrue(dock.windowForTesting.ignoresMouseEvents)
    point(dock, at: Self.away)
    try await until("back once the pointer has left") { dock.posture == .resting }
  }

  func testAMenuTakesTheBarUntilItCloses() {
    let dock = dock()
    dock.update(conversations: [chat(.claude, .working)], roster: MascotRoster())
    dock.menuForTesting(isOpen: true)
    XCTAssertEqual(dock.posture, .resting, "a menu opened elsewhere is no matter of the menu bar's")
    pointer = Self.menus
    dock.menuForTesting(isOpen: true)
    pointer = Self.away
    XCTAssertEqual(dock.posture, .tucked, "though the pointer is down in the menu")
    dock.menuForTesting(isOpen: false)
    XCTAssertEqual(dock.posture, .resting)
  }

  func testThePointerOnTheNotchOpensItAndPassingDoesNot() async throws {
    let dock = dock()
    dock.update(conversations: [chat(.claude, .working)], roster: MascotRoster())
    point(dock, at: Self.onNotch)
    XCTAssertEqual(dock.posture, .resting, "not until it rests there")
    try await until("opened") { dock.posture == .open }
    XCTAssertFalse(dock.windowForTesting.ignoresMouseEvents)
    point(dock, at: Self.away)
    try await until("closed") { dock.posture == .resting }
  }

  func testSwitchedOffItIsGoneAndSwitchedOnItIsBack() async throws {
    let dock = dock()
    dock.update(conversations: [chat(.claude, .working)], roster: MascotRoster())
    dock.isOn = false
    XCTAssertEqual(dock.posture, .away)
    try await until("the window goes too") { !dock.windowForTesting.isVisible }
    dock.update(conversations: [chat(.claude, .waiting)], roster: MascotRoster())
    XCTAssertEqual(dock.posture, .away, "nothing brings it out while it is off")
    dock.isOn = true
    XCTAssertNotEqual(dock.posture, .away)
    XCTAssertTrue(dock.windowForTesting.isVisible)
  }

  func testTheSwitchInSettingsActsWhileAnAgentWorks() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("notch-\(UUID())")
    addTeardownBlock { try? FileManager.default.removeItem(at: root) }
    let defaults = isolatedDefaults("boltty.tests.notch")
    let store = ConversationStore(persistence: ConversationPersistence(root: root))
    let app = AppModel(settings: AppSettings(), defaults: defaults)
    let engine = ConversationEngine(store: store, registry: AgentRegistry(clients: []))
    let settings = BolttyAISettingsModel(appModel: app, engine: engine)
    let dock = dock()
    let coordinator = ChatWorkspaceCoordinator(store: store, engine: engine)
    dock.follow(coordinator, settings: app.$settings)
    let id = store.createConversation(workingDirectory: "/tmp", providerID: "claude").id
    store.setExecutionState(.working, for: id)
    try await until("it comes out as the work begins") { dock.posture == .resting }

    let window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 760, height: 1600), styleMask: .titled, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: BolttyAISettingsView(
      model: settings, navigation: SettingsNavigation(defaults: defaults)))
    window.orderFrontRegardless()
    addTeardownBlock { @MainActor in window.orderOut(nil) }
    var control: NSSwitch?
    try await until("the switch under the island's preview") {
      control = Self.switchUnderTheSample(in: window)
      return control != nil
    }
    let toggle = try XCTUnwrap(control)

    try click(toggle)
    try await until("off, and the island goes") { !app.settings.showsNotchIsland && dock.posture == .away }
    try await until("its window too") { !dock.windowForTesting.isVisible }
    try click(toggle)
    try await until("on, and back in the same turn") { app.settings.showsNotchIsland && dock.posture == .resting }
    XCTAssertEqual(dock.facesForTesting, [id])
  }

  private static func switchUnderTheSample(in window: NSWindow) -> NSSwitch? {
    guard let content = window.contentView,
          let sample = SceneViews.all(NotchSampleView.self, in: content).first else { return nil }
    let foot = sample.convert(sample.bounds, to: nil).minY
    return SceneViews.all(NSSwitch.self, in: content)
      .filter { $0.convert($0.bounds, to: nil).midY < foot }
      .max { $0.convert($0.bounds, to: nil).midY < $1.convert($1.bounds, to: nil).midY }
  }

  private func click(_ control: NSView) throws {
    let window = try XCTUnwrap(control.window)
    let middle = control.convert(CGPoint(x: control.bounds.midX, y: control.bounds.midY), to: nil)
    func event(_ type: NSEvent.EventType) throws -> NSEvent {
      try XCTUnwrap(NSEvent.mouseEvent(
        with: type, location: middle, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    NSApp.postEvent(try event(.leftMouseUp), atStart: false)
    window.sendEvent(try event(.leftMouseDown))
  }

  func testNothingToSayMeansNoIsland() async throws {
    let dock = dock()
    dock.update(conversations: [chat(.claude, .idle)], roster: MascotRoster())
    dock.setPanelVisible(false, screen: nil, conversationID: nil)
    XCTAssertFalse(dock.windowForTesting.isVisible, "an idle, read chat is nothing to say")
    var claude = chat(.claude, .working)
    dock.update(conversations: [claude], roster: MascotRoster())
    XCTAssertTrue(dock.windowForTesting.isVisible)
    claude.lastKnownState = .idle
    dock.update(conversations: [claude], roster: MascotRoster())
    XCTAssertEqual(dock.posture, .away)
    try await until("ordered out") { !dock.windowForTesting.isVisible }
  }

  func testAFaceComesAndGoesWithItsChat() {
    let dock = dock()
    let claude = chat(.claude, .working), codex = chat(.codex, .waiting)
    dock.update(conversations: [claude], roster: MascotRoster())
    XCTAssertEqual(dock.facesForTesting, [claude.id])
    dock.update(conversations: [claude, codex], roster: MascotRoster())
    XCTAssertEqual(dock.facesForTesting, [codex.id, claude.id])
    dock.update(conversations: [codex], roster: MascotRoster())
    XCTAssertEqual(dock.facesForTesting, [codex.id])
  }

  func testThePanelHidesItAndAnOldExitCannotHideTheNextArrival() async throws {
    let dock = dock()
    dock.update(conversations: [chat(.claude, .working)], roster: MascotRoster())
    XCTAssertFalse(dock.windowForTesting.canBecomeKey)
    dock.setPanelVisible(true, screen: nil, conversationID: nil)
    XCTAssertEqual(dock.posture, .away)
    dock.setPanelVisible(false, screen: nil, conversationID: nil)
    try await Task.sleep(for: .seconds(Motion.standard * 3))
    XCTAssertTrue(dock.windowForTesting.isVisible)
    XCTAssertEqual(dock.posture, .resting)
    dock.shutdown()
    dock.setPanelVisible(false, screen: nil, conversationID: nil)
    XCTAssertFalse(dock.windowForTesting.isVisible, "quitting never brings it back")
  }

  func testNoScreenMeansNoWindow() {
    let dock = dock()
    dock.geometryProvider = { nil }
    dock.update(conversations: [chat(.claude, .working)], roster: MascotRoster())
    XCTAssertEqual(dock.posture, .away)
    XCTAssertFalse(dock.windowForTesting.isVisible)
  }
}
