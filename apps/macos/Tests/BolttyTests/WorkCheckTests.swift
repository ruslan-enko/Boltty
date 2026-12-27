import XCTest
@testable import Boltty

@MainActor
final class WorkCheckTests: XCTestCase {
  private var root: URL!
  private var store: ConversationStore!
  private var claude: FakeAgentClient!
  private var codex: FakeAgentClient!
  private var engine: ConversationEngine!
  private var chat: ChatWorkspaceCoordinator!
  private var panel: any BolttyAIConversations { chat }

  override func setUp() async throws {
    try await super.setUp()
    try makeTestFolders("/tmp/work")
    root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("boltty-check-\(UUID().uuidString)")
    store = ConversationStore(persistence: ConversationPersistence(
      root: root, trash: { try FileManager.default.removeItem(at: $0) }))
    claude = FakeAgentClient()
    claude.provider = .claude
    codex = FakeAgentClient()
    codex.provider = .codex
    engine = ConversationEngine(store: store, registry: AgentRegistry(clients: [claude, codex]))
    await engine.refreshAvailability()
    chat = ChatWorkspaceCoordinator(store: store, engine: engine)
    chat.attachmentStore = PromptAttachmentStore(directory: root.appendingPathComponent("Pasteboard"))
    chat.routing.preferred = { AgentId.claude.rawValue }
  }

  override func tearDown() async throws {
    try? FileManager.default.removeItem(at: root)
    try await super.tearDown()
  }

  private func message(_ id: String, _ role: ConversationMessage.Role, _ text: String, work: [ConversationPart] = [])
    -> ConversationMessage {
    ConversationMessage(
      id: id, role: role, createdAt: Date(), completedAt: Date(),
      parts: work + [.text(TextPart(id: id + "-text", kind: .text, text: text))])
  }

  private func work() -> UUID {
    let id = store.createConversation(
      title: "Parser", workingDirectory: "/tmp/work", providerID: AgentId.claude.rawValue).id
    let edit = ConversationPart.activity(AgentActivity(
      id: "e1", name: "edit", summary: "Edited", state: .completed, files: ["/tmp/work/parser.swift"],
      diff: FileDiff.between("let a = 1\n", "let a = 2\n"), kind: .edit))
    store.replaceMessages(
      [message("u1", .user, "Fix the parser"), message("a1", .agent, "Fixed, tests pass.", work: [edit])],
      in: id, openInteractions: [])
    return id
  }

  private func waitUntil(_ condition: @escaping () -> Bool) async throws {
    for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertTrue(condition())
  }

  private func rest(_ id: UUID) throws {
    let session = try XCTUnwrap(store.conversation(id: id)?.remoteSessionID)
    store.apply(AgentEventEnvelope(
      providerID: AgentId.codex.rawValue, event: .executionStateChanged(sessionID: session, state: .idle)))
  }

  private func reply(_ text: String, in id: UUID) {
    store.replaceMessages(
      [message("c1", .user, "Check this work."), message("c2", .agent, text)], in: id, openInteractions: [])
  }

  func testAnotherAgentIsGivenTheWorkAndMayChangeNothing() async throws {
    let id = work()
    XCTAssertEqual(panel.offers(id).checkers, [.codex], "never the agent that did the work")

    let check = try XCTUnwrap(panel.check(id, with: AgentId.codex.rawValue))
    try await waitUntil { self.codex.sentMessages.count == 1 }

    let made = try XCTUnwrap(store.conversation(id: check))
    XCTAssertTrue(made.readOnly)
    XCTAssertEqual(made.workingDirectory, "/tmp/work")
    XCTAssertEqual(codex.createdOptions.first?.readOnly, true)
    let prompt = try XCTUnwrap(codex.sentMessages.first?.text)
    XCTAssertTrue(prompt.hasPrefix(WorkCheckRequest.words))
    for given in ["Fix the parser", "Fixed, tests pass.", "/tmp/work/parser.swift (+1 −1)", "+let a = 2"] {
      XCTAssertTrue(prompt.contains(given), "missing: \(given)")
    }
    XCTAssertTrue(claude.sentMessages.isEmpty, "the chat that is checked is left alone")
    let asked = panel.preview(for: check)?.messages.first { $0.role == .user }
    XCTAssertEqual(asked?.plainText.trimmingCharacters(in: .whitespacesAndNewlines), WorkCheckRequest.words)
  }

  func testTheCheckIsToldInTheChatItIsAbout() async throws {
    let id = work()
    let check = try XCTUnwrap(panel.check(id, with: AgentId.codex.rawValue))
    XCTAssertEqual(panel.preview(for: id)?.check?.state, .checking)
    XCTAssertEqual(panel.offers(id).checkers, [], "one check at a time")
    try await waitUntil { !self.chat.outbox.isSending(check) }
    try rest(check)

    reply("Two things.\n\n<verdict problems=\"2\"/>", in: check)
    XCTAssertEqual(panel.preview(for: id)?.check?.state, .problems(2))
    XCTAssertEqual(panel.preview(for: check)?.messages.last?.plainText, "Two things.")
    XCTAssertEqual(panel.preview(for: check)?.check?.opens, id, "the check leads back to the work")

    reply("It holds up.\n\n<verdict problems=\"0\"/>", in: check)
    XCTAssertEqual(panel.preview(for: id)?.check?.state, .clean)

    reply("It looks fine.", in: check)
    XCTAssertEqual(panel.preview(for: id)?.check?.state, .unsaid, "nothing is claimed that was not said")
  }

  func testTheFindingsGoBackToTheAgentThatDidTheWork() async throws {
    let id = work()
    let check = try XCTUnwrap(panel.check(id, with: AgentId.codex.rawValue))
    try await waitUntil { !self.chat.outbox.isSending(check) }
    try rest(check)
    reply("parser.swift:1 is off by one.\n\n<verdict problems=\"1\"/>", in: check)

    XCTAssertEqual(panel.fixChecked(check), id)
    try await waitUntil { self.claude.sentMessages.count == 1 }

    let prompt = try XCTUnwrap(claude.sentMessages.first?.text)
    XCTAssertTrue(prompt.contains("parser.swift:1 is off by one."))
    XCTAssertFalse(prompt.contains("<verdict"))
    XCTAssertNil(panel.preview(for: id)?.check, "the chat has moved on from what was checked")
  }

  func testACheckDoesNotDecideWhoTakesTheNextChat() throws {
    chat.routing.isAutomatic = { true }
    chat.routing.preferred = { nil }
    let id = work()
    let before = chat.plannedProviderID()
    _ = try XCTUnwrap(panel.check(id, with: AgentId.codex.rawValue))
    XCTAssertEqual(chat.plannedProviderID(), before)
  }

  func testAVerdictIsReadOnlyWhereItWasGiven() {
    XCTAssertEqual(WorkCheckVerdict.problems(in: "x\n<verdict problems=\"3\"/>"), 3)
    XCTAssertEqual(WorkCheckVerdict.problems(in: "<verdict problems=0 />"), 0)
    XCTAssertNil(WorkCheckVerdict.problems(in: "<verdict problems=\"N\"/>"))
    XCTAssertNil(WorkCheckVerdict.problems(in: "3 problems"))
    XCTAssertEqual(WorkCheckVerdict.without("Done.\n\n<verdict prob"), "Done.", "still arriving")
    XCTAssertEqual(
      WorkCheckVerdict.without("The <verdict> tag is parsed wrongly.\n\nMore."),
      "The <verdict> tag is parsed wrongly.\n\nMore.")
  }

  func testLongChangesAreNamedButNotSentWhole() throws {
    let long = String(repeating: "x", count: WorkCheckRequest.changesLimit)
    let turn = try XCTUnwrap(TurnChanges(id: "t", messages: [message("a", .agent, "Done", work: [
      .activity(AgentActivity(
        id: "e", name: "write", summary: "", state: .completed, files: ["/tmp/work/a.txt"],
        diff: FileDiff.between(nil, long), kind: .edit)),
    ])]))
    let told = try XCTUnwrap(WorkCheckRequest.changes(turn))
    XCTAssertTrue(told.contains("/tmp/work/a.txt"))
    XCTAssertLessThan(told.count, 1000)
  }
}
