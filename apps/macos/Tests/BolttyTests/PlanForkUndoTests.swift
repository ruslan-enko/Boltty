import XCTest
@testable import Boltty

final class PlanModeTests: XCTestCase {
  func testClaudeCodePlansInPlanModeAndOtherwiseInTheChatsOwn() {
    XCTAssertEqual(ClaudeCodeClient.permissionMode(for: AgentSessionOptions(directory: "/", planMode: true)), "plan")
    XCTAssertEqual(ClaudeCodeClient.permissionMode(for: AgentSessionOptions(directory: "/", permissionMode: "acceptEdits")), "acceptEdits")
    XCTAssertEqual(ClaudeCodeClient.permissionMode(for: AgentSessionOptions(directory: "/")), "default")
  }

  func testAPlanStoredBeforeEndedTurnStillReads() throws {
    let plan = try JSONDecoder().decode(PlanPrompt.self, from: Data(##"{"markdown": "# Plan"}"##.utf8))
    XCTAssertFalse(plan.isAnsweredByMessage)
  }

  func testAChatStoredBeforePlanModeAndForksStillReads() throws {
    let json = #"""
      {"id": "8E7B4B8E-0C4B-4C9A-9C6B-2F3E4B5A6C7D", "title": "t", "workingDirectory": "/",
       "createdAt": 0, "updatedAt": 0}
      """#
    let conversation = try JSONDecoder().decode(Conversation.self, from: Data(json.utf8))
    XCTAssertFalse(conversation.planMode)
    XCTAssertNil(conversation.forkedFrom)
    XCTAssertFalse(conversation.carriesHistory)
  }

  func testAntigravityPlanIsMarkdownInItsBrain() {
    let brain = AntigravityClient.brain
    XCTAssertTrue(AntigravityClient.isPlanFile(brain + "/c1/implementation_plan.md"))
    XCTAssertTrue(AntigravityClient.isPlanFile(brain + "/c1/plan.md"))
    XCTAssertFalse(AntigravityClient.isPlanFile(brain + "/c1/notes.txt"))
    XCTAssertFalse(AntigravityClient.isPlanFile("/tmp/plan.md"))
  }

  func testAntigravityRunsTheChatsModeAndPlansInPlan() {
    let agent = ACPAgent.antigravity(transcriptRoot: URL(fileURLWithPath: "/tmp"))
    XCTAssertEqual(agent.modeID(AgentSessionOptions(directory: "/", permissionMode: "accept-edits")), "accept-edits")
    XCTAssertEqual(agent.modeID(AgentSessionOptions(directory: "/", permissionMode: "skip")), "default")
    XCTAssertEqual(agent.modeID(AgentSessionOptions(directory: "/", permissionMode: "auto", planMode: true)), "plan")
    XCTAssertEqual(agent.modeID(AgentSessionOptions(directory: "/", permissionMode: "auto", readOnly: true)), "default")
  }

  func testPlanStandsInEachLadderWhereItsCLIPutsIt() {
    func ids(_ agent: AgentId) -> [String] { PermissionMode.walk(for: agent, plans: true).map(\.id) }
    XCTAssertEqual(ids(.claude), ["default", "acceptEdits", "plan", "auto", "bypassPermissions"])
    XCTAssertEqual(ids(.antigravity), ["default", "accept-edits", "auto", "plan", "skip"])
    XCTAssertEqual(ids(.codex), ["ask", "approveForMe", "fullAccess", "plan"])
    XCTAssertEqual(ids(.opencode), ["build", "plan"])
    XCTAssertFalse(PermissionMode.ladder(for: .claude).contains { $0.id == PermissionMode.planID },
                   "Settings chooses no plan")
  }

  func testEachCLIAnswersAPlanInItsOwnWords() {
    XCTAssertEqual(ClaudeCodeClient.planAnswers(launchedWith: AgentSessionOptions(directory: "/")),
                   [.useAuto, .approveEdits, .keepPlanning])
    XCTAssertEqual(
      ClaudeCodeClient.planAnswers(launchedWith: AgentSessionOptions(directory: "/", permissionMode: "bypassPermissions")),
      [.bypass, .approveEdits, .keepPlanning])
    XCTAssertEqual(PlanAnswer.implement.message, "Implement the plan.")
    XCTAssertEqual(PlanAnswer.quit.decision, .abandoned)
    XCTAssertEqual(PlanAnswer.useAuto.mode, "auto")
  }
}

@MainActor
final class ForkTests: XCTestCase {
  private func message(_ id: String, _ role: ConversationMessage.Role) -> ConversationMessage {
    ConversationMessage(id: id, role: role, createdAt: Date())
  }

  func testAForkKeepsTheTurnThroughItsLastAnswer() {
    let messages = [
      message("q1", .user), message("a1", .agent), message("a1b", .agent),
      message("q2", .user), message("a2", .agent),
    ]
    XCTAssertEqual(ConversationEngine.messages(messages, throughTurnOf: "a1").map(\.id), ["q1", "a1", "a1b"])
    XCTAssertEqual(ConversationEngine.messages(messages, throughTurnOf: "a2").map(\.id), messages.map(\.id))
    XCTAssertEqual(ConversationEngine.messages(messages, throughTurnOf: nil).count, 5)
  }

  func testClaudeCodeForksFromTheSourceIntoTheNewID() {
    let launched = ["--print", "--session-id", "new", "--model", "haiku"]
    XCTAssertEqual(
      ClaudeCodeClient.forkArguments(launched, id: "new", from: "old", at: "rec"),
      ["--print", "--model", "haiku", "--resume", "old", "--resume-session-at", "rec", "--fork-session",
       "--session-id", "new"])
    XCTAssertFalse(ClaudeCodeClient.forkArguments(launched, id: "new", from: "old", at: nil)
      .contains("--resume-session-at"))
  }

  func testACodexForkReadsItsSourceFirst() throws {
    let sessions = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let day = sessions.appendingPathComponent("2026/11/18")
    try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: sessions) }
    let source = [
      #"{"type":"session_meta","payload":{"id":"src"}}"#,
      #"{"type":"response_item","payload":{"type":"message","role":"user","id":"u1","content":[{"type":"input_text","text":"first"}]}}"#,
      #"{"type":"response_item","payload":{"type":"message","role":"assistant","id":"a1","content":[{"type":"output_text","text":"one"}]}}"#,
      #"{"type":"response_item","payload":{"type":"message","role":"user","id":"u2","content":[{"type":"input_text","text":"left out"}]}}"#,
    ]
    let fork = [
      #"{"type":"session_meta","payload":{"id":"fork","forked_from_id":"src","forked_from_ordinal_exclusive":3}}"#,
      #"{"type":"response_item","payload":{"type":"message","role":"user","id":"u3","content":[{"type":"input_text","text":"after"}]}}"#,
    ]
    try source.joined(separator: "\n").write(to: day.appendingPathComponent("rollout-1-src.jsonl"), atomically: true, encoding: .utf8)
    let forkURL = day.appendingPathComponent("rollout-2-fork.jsonl")
    try fork.joined(separator: "\n").write(to: forkURL, atomically: true, encoding: .utf8)
    XCTAssertEqual(CodexRolloutTranscript.read(at: forkURL).map(\.plainText), ["first", "one", "after"])
  }
}

@MainActor
final class ForkInAnotherAgentTests: XCTestCase {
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
      .appendingPathComponent("boltty-carry-\(UUID().uuidString)")
    store = ConversationStore(persistence: ConversationPersistence(root: root))
    claude = FakeAgentClient()
    claude.provider = .claude
    codex = FakeAgentClient()
    codex.provider = .codex
    engine = ConversationEngine(store: store, registry: AgentRegistry(clients: [claude, codex]))
    await engine.refreshAvailability()
    chat = ChatWorkspaceCoordinator(store: store, engine: engine)
  }

  override func tearDown() async throws {
    try? FileManager.default.removeItem(at: root)
    try await super.tearDown()
  }

  private func said(
    _ id: String, _ role: ConversationMessage.Role, _ words: String, at seconds: TimeInterval
  ) -> ConversationMessage {
    let when = Date(timeIntervalSince1970: seconds)
    return ConversationMessage(
      id: id, role: role, createdAt: when, completedAt: when,
      parts: [.text(TextPart(id: "\(id)-text", kind: .text, text: words))])
  }

  private func waitUntil(_ condition: @escaping () -> Bool) async throws {
    for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertTrue(condition())
  }

  private func claudeChat(_ messages: [ConversationMessage]) -> UUID {
    let id = store.createConversation(
      title: "Parser", workingDirectory: "/tmp/work", providerID: AgentId.claude.rawValue
    ).id
    store.replaceMessages(messages, in: id, openInteractions: [])
    return id
  }

  func testAChatGoesOnInAnotherAgentWithWhatWasSaid() async throws {
    chat.agentPreferences = { AgentPreferences(permissionMode: $0 == AgentId.codex.rawValue ? "fullAccess" : nil) }
    let source = claudeChat([
      said("q1", .user, "Fix the parser", at: 1), said("a1", .agent, "Fixed it in Parser.swift", at: 2),
    ])
    XCTAssertEqual(chat.forkAgents(for: source), [.codex], "never the chat's own agent")

    let forked = try XCTUnwrap(chat.fork(source, after: nil, into: AgentId.codex.rawValue))
    let copy = try XCTUnwrap(store.conversation(id: forked))
    XCTAssertEqual(copy.providerID, AgentId.codex.rawValue)
    XCTAssertEqual(copy.workingDirectory, "/tmp/work")
    XCTAssertEqual(copy.permissionMode, "fullAccess", "Codex's own settings, not Claude Code's")
    XCTAssertTrue(copy.carriesHistory)
    XCTAssertEqual(
      store.transcript(id: forked).messages.map(\.plainText), ["Fix the parser", "Fixed it in Parser.swift"])
    XCTAssertEqual(
      Set(store.transcript(id: forked).messages.compactMap(\.carriedFrom)), [AgentId.claude.rawValue])

    await engine.send(text: "Now add a test", in: forked)
    let first = try XCTUnwrap(codex.sentMessages.first?.text)
    XCTAssertTrue(first.hasPrefix("<earlier-conversation>"))
    XCTAssertTrue(first.contains("[Claude Code]\nFixed it in Parser.swift"))
    XCTAssertTrue(first.hasSuffix("</earlier-conversation>\n\nNow add a test"))
    XCTAssertEqual(store.transcript(id: forked).messages.last?.plainText, "Now add a test")
    XCTAssertEqual(store.conversation(id: forked)?.carriesHistory, false)
    XCTAssertTrue(claude.sentMessages.isEmpty)

    store.setExecutionState(.idle, for: forked)
    await engine.send(text: "And the docs", in: forked)
    XCTAssertEqual(codex.sentMessages.last?.text, "And the docs", "the history goes once")
  }

  func testARereadKeepsWhatWasCarriedAndHidesItInTheFirstRequest() async throws {
    let source = claudeChat([said("q1", .user, "Fix the parser", at: 1), said("a1", .agent, "Fixed", at: 2)])
    let forked = try XCTUnwrap(chat.fork(source, after: nil, into: AgentId.codex.rawValue))
    await engine.send(text: "Now add a test", in: forked)
    let remote = try XCTUnwrap(store.conversation(id: forked)?.remoteSessionID)
    let sent = try XCTUnwrap(codex.sentMessages.first?.text)
    codex.snapshots[remote] = RemoteSessionSnapshot(
      info: RemoteSessionInfo(id: remote, title: "", directory: "/tmp/work"),
      messages: [said("u1", .user, sent, at: 10), said("r1", .agent, "Added", at: 11)],
      state: .idle, openInteractions: [])

    await engine.refresh(conversationID: forked)

    XCTAssertEqual(
      store.transcript(id: forked).messages.map(\.plainText), ["Fix the parser", "Fixed", "Now add a test", "Added"])
  }

  func testARequestNobodyAnsweredWaitsInTheComposer() throws {
    var failed = ConversationMessage(
      id: "failure-1", role: .agent, createdAt: Date(timeIntervalSince1970: 4),
      completedAt: Date(timeIntervalSince1970: 4))
    failed.failure = MessageFailure(name: "RateLimit", message: "Limit reached")
    let source = claudeChat([
      said("q1", .user, "Fix the parser", at: 1), said("a1", .agent, "Fixed", at: 2),
      said("q2", .user, "Now the lexer", at: 3), failed,
    ])

    let forked = try XCTUnwrap(chat.fork(source, after: nil, into: AgentId.codex.rawValue))

    XCTAssertEqual(store.transcript(id: forked).messages.map(\.plainText), ["Fix the parser", "Fixed"])
    XCTAssertEqual(store.conversation(id: forked)?.panelDraft?.typedText, "Now the lexer")
    XCTAssertFalse(store.transcript(id: forked).messages.contains { $0.failure != nil })
  }

  func testATurnCutOffMidwayIsAskedAgainWhereItStopped() async throws {
    var partial = said("a2", .agent, "Started on the lexer", at: 4)
    partial.failure = MessageFailure(name: "RateLimit", message: "Limit reached")
    let source = claudeChat([
      said("q1", .user, "Fix the parser", at: 1), said("a1", .agent, "Fixed", at: 2),
      said("q2", .user, "Now the lexer", at: 3), partial,
    ])

    let forked = try XCTUnwrap(chat.fork(source, after: nil, into: AgentId.codex.rawValue))

    XCTAssertEqual(
      store.transcript(id: forked).messages.map(\.plainText),
      ["Fix the parser", "Fixed", "Now the lexer", "Started on the lexer"],
      "what was done of it goes with it")
    XCTAssertEqual(store.conversation(id: forked)?.panelDraft?.typedText, "Now the lexer")
    await engine.send(text: "Now the lexer", in: forked)
    let first = try XCTUnwrap(codex.sentMessages.first?.text)
    XCTAssertTrue(first.contains("go on from there rather than start over"))
  }

  func testAChatSwitchesAgentInPlaceAndCarriesWhatWasSaid() async throws {
    var partial = said("a2", .agent, "Started on the lexer", at: 4)
    partial.failure = MessageFailure(name: "RateLimit", message: "Limit reached")
    let source = claudeChat([
      said("q1", .user, "Fix the parser", at: 1), said("a1", .agent, "Fixed", at: 2),
      said("q2", .user, "Now the lexer", at: 3), partial,
    ])
    store.setExecutionState(.rateLimited, for: source)

    let draft = try XCTUnwrap(chat.switchAgent(source, to: AgentId.codex.rawValue))

    XCTAssertEqual(draft.typedText, "Now the lexer", "the cut-off request is asked again")
    XCTAssertEqual(store.conversation(id: source)?.providerID, AgentId.codex.rawValue)
    XCTAssertNil(store.conversation(id: source)?.remoteSessionID)
    XCTAssertEqual(store.conversations.count, 1, "no second chat")
    XCTAssertEqual(
      store.transcript(id: source).messages.map(\.carriedFrom),
      Array(repeating: AgentId.claude.rawValue, count: 4))
    await engine.send(text: "Now the lexer", in: source)
    let first = try XCTUnwrap(codex.sentMessages.first?.text)
    XCTAssertTrue(first.hasPrefix("<earlier-conversation>"))
    XCTAssertTrue(first.contains("go on from there rather than start over"))
  }

  private func chatWithWorkBehindIt(_ session: String) async throws -> UUID {
    let id = claudeChat([
      said("q1", .user, "Start the server", at: 1), said("a1", .agent, "Started", at: 2),
    ])
    store.attachRemoteSession(session, to: id, model: nil)
    claude.emit(.backgroundWork(
      sessionID: session, tasks: [BackgroundTask(id: "t1", kind: .command, summary: "npm run dev")]))
    try await waitUntil { self.engine.backgroundWork[id]?.isEmpty == false }
    return id
  }

  func testWorkLeftRunningGoesWithTheSessionHoweverTheChatLeavesIt() async throws {
    engine.start()
    try await waitUntil { self.claude.isStreaming }

    let switched = try await chatWithWorkBehindIt("s1")
    _ = try XCTUnwrap(chat.switchAgent(switched, to: AgentId.codex.rawValue))
    XCTAssertNil(engine.backgroundWork[switched], "the agent it was running under is gone")

    let forgotten = try await chatWithWorkBehindIt("s2")
    engine.forgetConversation(id: forgotten)
    XCTAssertNil(engine.backgroundWork[forgotten])

    let deleted = try await chatWithWorkBehindIt("s3")
    await engine.deleteConversation(id: deleted)
    XCTAssertNil(engine.backgroundWork[deleted])

    let cleared = try await chatWithWorkBehindIt("s4")
    engine.deleteAllConversations()
    XCTAssertNil(engine.backgroundWork[cleared])

    try await waitUntil { Set(self.claude.released) == ["s1", "s2", "s3", "s4"] }
  }

  func testAChatGoesOnByItselfOnceItsLimitResets() async throws {
    let source = claudeChat([
      said("q1", .user, "Fix the parser", at: 1), said("a1", .agent, "Fixed", at: 2),
      said("q2", .user, "Now the lexer", at: 3),
    ])
    store.setExecutionState(.rateLimited, for: source)
    chat.resume(source, at: Date().addingTimeInterval(3600))
    XCTAssertTrue(claude.sentMessages.isEmpty, "nothing goes before the reset")

    store.setResumesAt(Date().addingTimeInterval(-1), for: source)
    chat.watchResumes()
    try await waitUntil { !self.claude.sentMessages.isEmpty }

    XCTAssertEqual(claude.sentMessages.first?.text, "Now the lexer", "a chat with no session asks again")
    XCTAssertNil(store.conversation(id: source)?.resumesAt)
  }

  func testASessionGoesOnWhereItStopped() async throws {
    let source = claudeChat([said("q1", .user, "Fix the parser", at: 1)])
    store.attachRemoteSession("live", to: source, model: nil)
    store.setExecutionState(.rateLimited, for: source)
    store.setResumesAt(Date().addingTimeInterval(-1), for: source)
    chat.watchResumes()
    try await waitUntil { !self.claude.sentMessages.isEmpty }
    XCTAssertEqual(claude.sentMessages.first?.text, ChatWorkspaceCoordinator.resumeWords)
  }

  func testCodexTakesCarriedHistoryAsMessagesOfItsOwn() async throws {
    codex.takesCarriedHistory = true
    let source = claudeChat([
      said("q1", .user, "Fix the parser", at: 1), said("a1", .agent, "Fixed it in Parser.swift", at: 2),
    ])
    _ = try XCTUnwrap(chat.switchAgent(source, to: AgentId.codex.rawValue))

    await engine.send(text: "Now the lexer", in: source)

    XCTAssertEqual(codex.sentMessages.map(\.text), ["Now the lexer"], "no block in the words")
    let turns = try XCTUnwrap(codex.carried.first?.turns)
    XCTAssertEqual(turns.dropFirst().map(\.role), [.user, .agent])
    XCTAssertEqual(turns.dropFirst().map(\.text), ["Fix the parser", "Fixed it in Parser.swift"])
    XCTAssertTrue(turns[0].text.contains("Claude Code"))
    XCTAssertEqual(store.conversation(id: source)?.carriesHistory, false)
    await engine.send(text: "Thanks", in: source)
    XCTAssertEqual(codex.carried.count, 1, "carried once")
  }

  func testCodexHistoryItemsAreResponsesMessages() throws {
    let items = CodexClient.historyItems([
      CarriedHistory.Turn(role: .user, text: "Fix it"), CarriedHistory.Turn(role: .agent, text: "Done"),
    ])
    XCTAssertEqual(items.map { $0["role"] as? String }, ["user", "assistant"])
    let kinds = items.map { (($0["content"] as? [[String: Any]])?.first?["type"] as? String) }
    XCTAssertEqual(kinds, ["input_text", "output_text"])
  }

  func testAnUnansweredRequestMovesWithTheSwitch() throws {
    let source = claudeChat([
      said("q1", .user, "Fix the parser", at: 1), said("a1", .agent, "Fixed", at: 2),
      said("q2", .user, "Now the lexer", at: 3),
    ])

    let draft = try XCTUnwrap(chat.switchAgent(source, to: AgentId.codex.rawValue))

    XCTAssertEqual(draft.typedText, "Now the lexer")
    XCTAssertEqual(store.transcript(id: source).messages.map(\.plainText), ["Fix the parser", "Fixed"])
  }

  func testTheTranscriptSaysWhereTheAgentChanged() {
    var old = said("q1", .user, "One", at: 1)
    old.carriedFrom = AgentId.claude.rawValue
    var answer = said("a1", .agent, "First", at: 2)
    answer.carriedFrom = AgentId.claude.rawValue
    let items = PaletteTranscript.items(
      for: [old, answer, said("q2", .user, "Two", at: 3)], isBusy: false,
      agent: AgentId.codex.rawValue)
    let changes = items.compactMap { item -> AgentId? in
      if case let .agentChange(change) = item { return change.agent }
      return nil
    }
    XCTAssertEqual(changes, [.codex])
  }

  func testCarriedHistoryKeepsTheFirstRequestAndWhatCommandsEndedWith() {
    var run = AgentActivity(id: "c1", name: "Bash", state: .failed, files: [])
    run.kind = .command
    run.input = "swift test"
    run.exitCode = 1
    run.detail = "Compiling\nerror: Lexer.swift:4: expected ')'"
    var work = ConversationMessage(
      id: "a1", role: .agent, createdAt: Date(timeIntervalSince1970: 2), parts: [.activity(run)])
    work.carriedFrom = AgentId.claude.rawValue
    var first = said("q1", .user, "Make the tests pass", at: 1)
    first.carriedFrom = AgentId.claude.rawValue
    let block = CarriedHistory.block(of: [first, work])
    XCTAssertTrue(block.contains("Ran `swift test` · exit 1"))
    XCTAssertTrue(block.contains("expected ')'"))
  }

  func testTheToDoListGoesWithTheChat() {
    var working = ConversationMessage(
      id: "a1", role: .agent, createdAt: Date(timeIntervalSince1970: 1),
      parts: [.activity(AgentPlan.activity(id: "p1", steps: [
        PlanStep(text: "Read the parser", status: .completed),
        PlanStep(text: "Fix the lexer", status: .inProgress),
        PlanStep(text: "Add a test", status: .pending),
      ]))])
    working.carriedFrom = AgentId.claude.rawValue
    let block = CarriedHistory.block(of: [working])
    XCTAssertTrue(block.contains("[x] Read the parser\n[~] Fix the lexer\n[ ] Add a test"))
  }

  func testAWholeSessionForkIsMadeAtOnceAndOnlyFromTheEnd() async throws {
    claude.capabilities = [.forkingAtEnd]
    await engine.refreshAvailability()
    let source = claudeChat([
      said("q1", .user, "One", at: 1), said("a1", .agent, "First", at: 2),
      said("q2", .user, "Two", at: 3), said("a2", .agent, "Second", at: 4),
    ])
    store.attachRemoteSession("ses_source", to: source, model: nil)

    let forked = try XCTUnwrap(engine.fork(source, after: "a2"))
    for _ in 0..<500 where store.conversation(id: forked)?.remoteSessionID == nil { await Task.yield() }

    XCTAssertNotNil(store.conversation(id: forked)?.remoteSessionID, "made before anything is sent to it")
    XCTAssertEqual(claude.createdOptions.last?.forkFrom?.sessionID, "ses_source")
    XCTAssertNil(store.conversation(id: forked)?.forkedFrom)

    let earlier = try XCTUnwrap(engine.fork(source, after: "a1"))
    XCTAssertNil(store.conversation(id: earlier)?.forkedFrom, "a whole-session copy cannot stop at an earlier turn")
    XCTAssertEqual(claude.createdOptions.count, 1)
  }

  func testForkFromHereCarriesTheTurnsThroughThatAnswer() throws {
    let source = claudeChat([
      said("q1", .user, "One", at: 1), said("a1", .agent, "First", at: 2),
      said("q2", .user, "Two", at: 3), said("a2", .agent, "Second", at: 4),
    ])

    let forked = try XCTUnwrap(chat.fork(source, after: "a1", into: AgentId.codex.rawValue))

    XCTAssertEqual(store.transcript(id: forked).messages.map(\.plainText), ["One", "First"])
    XCTAssertNil(store.conversation(id: forked)?.panelDraft)
  }

  func testAnAgentThatCannotAnswerNowStillHandsItsChatOn() async throws {
    claude.availability = .needsLogin("Sign in")
    await engine.refreshAvailability()
    let source = claudeChat([said("q1", .user, "Fix it", at: 1), said("a1", .agent, "Done", at: 2)])
    XCTAssertEqual(chat.forkAgents(for: source), [.codex])
    let onCodex = store.createConversation(
      title: "t", workingDirectory: "/tmp/work", providerID: AgentId.codex.rawValue).id
    store.replaceMessages([said("q", .user, "Hi", at: 1)], in: onCodex, openInteractions: [])
    XCTAssertEqual(chat.forkAgents(for: onCodex), [], "an agent that is not ready takes no chat")
  }

  func testCarriedMessagesStandFirstWhateverTheirTimes() {
    var carried = said("c1", .agent, "earlier", at: 100)
    carried.carriedFrom = AgentId.claude.rawValue
    let id = store.createConversation(title: "t", workingDirectory: "/tmp/work").id
    store.replaceMessages([carried], in: id, openInteractions: [])

    store.upsert(said("o1", .user, "own", at: 50), in: id)

    XCTAssertEqual(store.transcript(id: id).messages.map(\.id), ["c1", "o1"])
  }

  func testACommandStillOpensTheRequest() {
    var carried = said("a1", .agent, "Fixed", at: 1)
    carried.carriedFrom = AgentId.claude.rawValue
    let request = CarriedHistory.request("/review the diff", carrying: [carried])
    XCTAssertTrue(request.hasPrefix("/review the diff\n\n<earlier-conversation>"))
    XCTAssertTrue(request.contains("Their new message is the one just before this block."))
    XCTAssertTrue(CarriedHistory.request("go on", carrying: [carried]).contains("Their new message follows this block."))
    var read = said("u1", .user, request, at: 2)
    read.keepOnlyWhatIsShown()
    XCTAssertEqual(read.plainText, "/review the diff")
  }

  func testALongChatSendsItsLatestMessagesAndSaysTheRestAreLeftOut() {
    let long = String(repeating: "word ", count: 1_500)
    let messages = (0..<20).map { index -> ConversationMessage in
      var message = said("m\(index)", index.isMultiple(of: 2) ? .user : .agent, "\(index) \(long)", at: Double(index))
      message.carriedFrom = AgentId.claude.rawValue
      return message
    }
    let block = CarriedHistory.block(of: messages)
    XCTAssertLessThan(block.count, CarriedHistory.limit + 2_000)
    XCTAssertTrue(block.contains("19 word"))
    XCTAssertTrue(block.contains("[The person]\n0 word"), "the first request is always kept")
    XCTAssertFalse(block.contains("\n1 word"))
    XCTAssertTrue(block.contains("are left out."))
  }
}

@MainActor
final class FileUndoTests: XCTestCase {
  func testTheAlertNamesFilesInTheFolderByTheirPlaceInIt() {
    let text = AgentPaletteController.undoDescription(
      FileUndo(files: ["/work/a.txt", "/elsewhere/b.txt"]), agent: "Claude Code", folder: "/work")
    XCTAssertTrue(text.hasPrefix("a.txt\n/elsewhere/b.txt"))
    XCTAssertTrue(text.hasSuffix("the chat stays as it is."))
  }

  func testAnUndoThatCutsTheChatSaysSo() {
    let text = AgentPaletteController.undoDescription(FileUndo(cutsHistory: true), agent: "OpenCode", folder: "/w")
    XCTAssertEqual(text, "OpenCode puts its changes to files back as they were, and this request and all after it leave the chat.")
  }
}
