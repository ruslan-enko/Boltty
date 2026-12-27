import XCTest
@testable import Boltty

@MainActor
final class ChatOutboxTests: XCTestCase {
  private var root: URL!
  private var store: ConversationStore!
  private var claude: FakeAgentClient!
  private var codex: FakeAgentClient!
  private var engine: ConversationEngine!
  private var chat: ChatWorkspaceCoordinator!

  override func setUp() async throws {
    try await super.setUp()
    try makeTestFolders("/tmp/work")
    root = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("boltty-outbox-\(UUID().uuidString)")
    store = ConversationStore(persistence: ConversationPersistence(
      root: root, trash: { try FileManager.default.removeItem(at: $0) }))
    claude = FakeAgentClient()
    claude.provider = .claude
    codex = FakeAgentClient()
    codex.provider = .codex
    engine = ConversationEngine(store: store, registry: AgentRegistry(clients: [claude, codex]))
    await engine.refreshAvailability()
    chat = ChatWorkspaceCoordinator(store: store, engine: engine)
    chat.routing.isAutomatic = { true }
    chat.routing.preferred = { AgentId.claude.rawValue }
  }

  func testSettingsNamesTheAgentTheNextChatGoesTo() throws {
    let settings = BolttyAISettingsModel(
      appModel: AppModel(settings: AppSettings(), defaults: isolatedDefaults("boltty.tests.nextChat")),
      engine: engine)
    XCTAssertEqual(settings.nextChatAgent, .claude)

    chat.routing.markSpent(AgentId.claude.rawValue, until: nil)

    XCTAssertEqual(settings.nextChatAgent, .codex, "a limit met in a chat counts in Settings too")
    let id = try XCTUnwrap(chat.startConversation(
      prompt: "hello", id: UUID(), workingDirectory: "/tmp/work"))
    XCTAssertEqual(store.conversation(id: id)?.providerID, settings.nextChatAgent?.rawValue)
  }

  override func tearDown() async throws {
    try? FileManager.default.removeItem(at: root)
    try await super.tearDown()
  }

  private func start(_ prompt: String) throws -> UUID {
    try XCTUnwrap(chat.startConversation(
      prompt: prompt, id: UUID(), workingDirectory: "/tmp/work", providerID: nil, pictures: []))
  }

  private func settle(until done: () -> Bool) async {
    let end = Date().addingTimeInterval(5)
    while !done(), Date() < end { try? await Task.sleep(for: .milliseconds(5)) }
  }

  func testAFirstTurnThatFailsBeforeAnythingIsSaidGoesToTheNextAgentInTheSameChat() async throws {
    claude.createSessionError = .transport("offline")
    let id = try start("tidy my downloads")
    XCTAssertEqual(store.conversation(id: id)?.providerID, AgentId.claude.rawValue)

    await settle { !codex.sentMessages.isEmpty }

    XCTAssertEqual(store.conversation(id: id)?.providerID, AgentId.codex.rawValue)
    XCTAssertEqual(codex.sentMessages.map(\.text), ["tidy my downloads"])
    XCTAssertEqual(chat.outbox.handOver(id), AgentHandOver(from: .claude, to: .codex, reason: .failed))
  }

  func testEachAgentIsTriedOnceAndTheLastFailureStands() async throws {
    claude.createSessionError = .transport("offline")
    codex.createSessionError = .transport("offline")
    let id = try start("tidy my downloads")

    await settle { store.conversation(id: id)?.providerID == AgentId.codex.rawValue && !chat.outbox.isSending(id) }
    for _ in 0..<50 { await Task.yield() }

    XCTAssertEqual(store.conversation(id: id)?.providerID, AgentId.codex.rawValue)
    XCTAssertEqual(chat.outbox.failedPrompt(id), "tidy my downloads")
    XCTAssertTrue(claude.sentMessages.isEmpty)
    XCTAssertTrue(codex.sentMessages.isEmpty)
  }

  func testAnAgentChosenByThePersonFailsAsItDid() async throws {
    claude.createSessionError = .transport("offline")
    let id = try XCTUnwrap(chat.startConversation(
      prompt: "tidy my downloads", id: UUID(), workingDirectory: "/tmp/work",
      providerID: AgentId.claude.rawValue, pictures: []))

    await settle { !chat.outbox.isSending(id) }
    for _ in 0..<50 { await Task.yield() }

    XCTAssertEqual(store.conversation(id: id)?.providerID, AgentId.claude.rawValue)
    XCTAssertNil(chat.outbox.handOver(id))
    XCTAssertEqual(chat.outbox.failedPrompt(id), "tidy my downloads")
    XCTAssertTrue(codex.createdSessions.isEmpty)
  }

  func testWordsThatNeverArrivedComeBackOnceAndGoWithTheirRetry() async throws {
    claude.createSessionError = .transport("offline")
    let id = try XCTUnwrap(chat.startConversation(
      prompt: "tidy my downloads", id: UUID(), workingDirectory: "/tmp/work",
      providerID: AgentId.claude.rawValue, pictures: []))
    XCTAssertNil(chat.takeUnsentDraft(for: id), "still on its way")
    await settle { !chat.outbox.isSending(id) }

    let words = try XCTUnwrap(chat.takeUnsentDraft(for: id))
    XCTAssertEqual(words.typedText, "tidy my downloads")
    XCTAssertNil(chat.takeUnsentDraft(for: id), "taken once")
    XCTAssertEqual(chat.preview(for: id)?.retryPrompt, "tidy my downloads")

    claude.createSessionError = nil
    chat.saveDraft(words, for: id)
    XCTAssertTrue(chat.sendFollowUp("tidy my downloads", to: id))
    XCTAssertEqual(store.conversation(id: id)?.panelDraft, PromptDraft())
  }

  func testARetryLeavesOtherWordsInTheComposer() async throws {
    claude.createSessionError = .transport("offline")
    let id = try XCTUnwrap(chat.startConversation(
      prompt: "tidy my downloads", id: UUID(), workingDirectory: "/tmp/work",
      providerID: AgentId.claude.rawValue, pictures: []))
    await settle { !chat.outbox.isSending(id) }

    chat.saveDraft(PromptDraft("tidy my downloads, but keep the films"), for: id)
    XCTAssertTrue(chat.sendFollowUp("tidy my downloads", to: id))

    XCTAssertEqual(
      store.conversation(id: id)?.panelDraft?.typedText, "tidy my downloads, but keep the films")
  }

  func testWordsHandedToTheNextAgentDoNotComeBack() async throws {
    claude.createSessionError = .transport("offline")
    let id = try start("tidy my downloads")

    await settle { !codex.sentMessages.isEmpty && !chat.outbox.isSending(id) }

    XCTAssertNil(chat.takeUnsentDraft(for: id))
  }

  func testAStopIsNotAFailure() async throws {
    claude.sendHangs = true
    let id = try start("tidy my downloads")
    await settle { !claude.createdSessions.isEmpty }

    await chat.stopConversation(id: id)
    for _ in 0..<100 { await Task.yield() }

    XCTAssertEqual(store.conversation(id: id)?.providerID, AgentId.claude.rawValue)
    XCTAssertNil(chat.outbox.handOver(id))
    XCTAssertTrue(codex.createdSessions.isEmpty)
  }

  func testEditMessageGivesBackEveryQueuedDraftAsItWasTyped() throws {
    let id = try start("tidy my downloads")
    var first = PromptDraft("run the build")
    first.append(.file(URL(fileURLWithPath: "/tmp/work/a.png"), label: "a.png"))
    XCTAssertEqual(chat.outbox.queue("run the build /tmp/work/a.png", draft: first, to: id), .queued)
    XCTAssertEqual(chat.outbox.queue("and the tests", to: id), .added)
    var both = first
    both.append(PromptDraft("and the tests"))
    XCTAssertEqual(chat.outbox.cancelQueued(id), both)
    XCTAssertNil(chat.outbox.queuedPrompt(id))
  }

  func testWordsQueuedTwiceStandABlankLineApart() {
    XCTAssertEqual(QueuedWords.adding("and the tests", to: "run the build"), "run the build\n\nand the tests")
    XCTAssertEqual(QueuedWords.adding("run the build", to: nil), "run the build")
  }

  func testASpentPlanIsMarkedAndTheNextAgentAnswers() {
    let reset = Date(timeIntervalSince1970: 1_000)
    let hit = MessageFailure(name: "limit", message: "used up", rateLimit: RateLimitHit(resetsAt: reset))
    var spent: [Date?] = []
    let decision = AgentHandOver.decide(
      state: .failed, failure: hit, turn: [], readOnly: false,
      markSpent: { spent.append($0) }, next: { "codex" })
    XCTAssertEqual(decision, .moves(to: "codex", AgentHandOver.Verdict(reason: .spent, resetsAt: reset)))
    XCTAssertEqual(spent, [reset])
    XCTAssertEqual(
      decide(state: .rateLimited).verdict, AgentHandOver.Verdict(reason: .spent))
    XCTAssertEqual(decide(state: .failed), .moves(to: "codex", AgentHandOver.Verdict(reason: .failed)))
  }

  func testWhatTheAgentSaidOrDidKeepsTheTurnWhereItIs() {
    let read = ConversationMessage(
      id: "a", role: .agent, createdAt: Date(),
      parts: [.activity(AgentActivity(id: "t", name: "Read", state: .completed))])
    let said = ConversationMessage(id: "b", role: .agent, createdAt: Date(), parts: [.text(TextPart(id: "t", kind: .text, text: "Half an answer"))])
    XCTAssertEqual(decide(turn: [read]), .stays(AgentHandOver.Verdict(reason: .failed)))
    XCTAssertEqual(decide(turn: [read], readOnly: true), .moves(to: "codex", AgentHandOver.Verdict(reason: .failed)))
    XCTAssertEqual(decide(turn: [said], readOnly: true), .stays(AgentHandOver.Verdict(reason: .failed)))
  }

  func testNoAgentLeftKeepsTheFailure() {
    XCTAssertEqual(decide(next: nil), .stays(AgentHandOver.Verdict(reason: .failed)))
  }

  private func decide(
    state: ConversationExecutionState = .failed, turn: [ConversationMessage] = [], readOnly: Bool = false,
    next: String? = "codex"
  ) -> AgentHandOver.Decision {
    AgentHandOver.decide(
      state: state, failure: nil, turn: turn, readOnly: readOnly, markSpent: { _ in }, next: { next })
  }
}
