import XCTest
@testable import Boltty

@MainActor
final class ConversationPersistenceTests: XCTestCase {
  private var root: URL!

  override func setUp() async throws {
    try await super.setUp()
    root = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("boltty-persist-\(UUID().uuidString)")
  }

  override func tearDown() async throws {
    try? FileManager.default.removeItem(at: root)
    try await super.tearDown()
  }

  private func newStore() -> ConversationStore {
    ConversationStore(persistence: ConversationPersistence(root: root))
  }

  func testAChatUntouchedForDaysStaysOnDiskUntilAskedFor() throws {
    let longAgo = Date().addingTimeInterval(-10 * 24 * 60 * 60)
    let first = ConversationStore(persistence: ConversationPersistence(root: root), clock: { longAgo })
    let conversation = first.createConversation(title: "Old", workingDirectory: "/tmp")
    first.appendUserMessage(id: "m", text: "an old question", attachments: [], to: conversation.id)
    first.close()

    let second = newStore()
    defer { second.close() }
    XCTAssertNil(second.transcripts[conversation.id], "an old chat is not read at launch")
    XCTAssertEqual(second.transcript(id: conversation.id).messages.first?.plainText, "an old question")
    second.letColdTranscriptsGo()
    XCTAssertNil(second.transcripts[conversation.id])
    XCTAssertEqual(second.transcript(id: conversation.id).messages.count, 1, "read again when asked")
  }

  func testOnlyWhatIsShownOfReasoningAndToolOutputIsKept() {
    let output = (1...60).map { "line \($0)" }.joined(separator: "\n")
    var message = ConversationMessage(id: "a", role: .agent, createdAt: Date())
    message.parts = [
      .reasoning(TextPart(id: "r", kind: .reasoning, text: String(repeating: "thinking ", count: 600))),
      .activity(AgentActivity(id: "t", name: "Read", detail: output)),
    ]

    message.keepOnlyWhatIsShown()

    guard case let .reasoning(thought) = message.parts[0], case let .activity(tool) = message.parts[1]
    else { return XCTFail("parts changed kind") }
    XCTAssertEqual(thought.text.count, ConversationMessage.keptReasoning)
    XCTAssertEqual(tool.detail?.split(separator: "\n").count, AgentActivity.keptDetailLines)
    XCTAssertEqual(tool.hiddenLines, 20)
    XCTAssertEqual(
      StepWords.shown(tool.detail ?? "", hiddenLines: tool.hiddenLines ?? 0)
        .split(separator: "\n").last,
      "… \(60 - AgentPaletteMetrics.stepOutputLineCap) more lines")
  }

  func testACommandKeepsTheEndOfItsOutput() {
    let output = (1...60).map { "line \($0)" }.joined(separator: "\n")
    var message = ConversationMessage(id: "a", role: .agent, createdAt: Date())
    message.parts = [.activity(AgentActivity(
      id: "t", name: "Bash", detail: output, kind: .command, input: "make check", exitCode: 2))]

    message.keepOnlyWhatIsShown()
    message.keepOnlyWhatIsShown()

    guard case let .activity(tool) = message.parts[0] else { return XCTFail("parts changed kind") }
    XCTAssertEqual(tool.detail?.split(separator: "\n").first, "line 21")
    XCTAssertEqual(tool.detail?.split(separator: "\n").last, "line 60")
    XCTAssertEqual(tool.hiddenBefore, 20)
    XCTAssertNil(tool.hiddenLines)
    let words = StepWords.text(for: tool).string.split(separator: "\n")
    XCTAssertEqual(words.first, "$ make check")
    XCTAssertEqual(words.dropFirst().first, "… \(60 - AgentPaletteMetrics.stepOutputLineCap) earlier lines")
    XCTAssertEqual(words.last, "line 60")
    let quoted = ChatDeck.quote(of: tool).split(separator: "\n")
    XCTAssertTrue(quoted.contains("$ make check"))
    XCTAssertEqual(quoted.last, "line 60", "what is asked about ends as the command did")
  }

  func testACommandStoredWithItsStartIsStillShownFromItsStart() {
    var old = AgentActivity(
      id: "t", name: "Bash", detail: (1...40).map { "line \($0)" }.joined(separator: "\n"), kind: .command, input: "make")
    old.hiddenLines = 20
    let words = StepWords.text(for: old).string.split(separator: "\n")
    XCTAssertEqual(words.dropFirst().first, "line 1")
    XCTAssertEqual(words.last, "… \(60 - AgentPaletteMetrics.stepOutputLineCap) more lines")
  }

  func testPanelDraftKeepsFileCardsAfterTheOriginalIsDeletedAndRelaunches() throws {
    let first = newStore()
    let conversation = first.createConversation(title: "Files", workingDirectory: "/tmp")
    let source = root.appendingPathComponent("source.txt")
    try Data("persistent attachment".utf8).write(to: source)
    let card = PromptAttachment.file(source, label: "file1")
    first.setPanelDraft(PromptDraft(elements: [.text("Read "), .attachment(card)]), for: conversation.id)
    first.close()
    try FileManager.default.removeItem(at: source)
    let second = newStore()
    defer { second.close() }
    let draft = try XCTUnwrap(second.conversation(id: conversation.id)?.panelDraft)
    XCTAssertEqual(draft.typedText, "Read ")
    XCTAssertEqual(draft.attachments.first?.id, card.id)
    guard case let .file(url) = draft.attachments.first?.payload else { return XCTFail("Missing saved file") }
    XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "persistent attachment")
  }

  func testSentFilesSurviveARelaunchAndLiftTheRequest() throws {
    let first = newStore()
    let conversation = first.createConversation(title: "Files", workingDirectory: "/tmp")
    let report = SentFile(path: "/tmp/report.pdf", label: "file1", name: "report.pdf")
    first.recordSentFiles([report], for: conversation.id)
    first.recordSentFiles(
      [SentFile(path: report.path, label: "file2", name: "again.pdf")], for: conversation.id)
    first.appendUserMessage(
      id: "m", text: "Summarise /tmp/report.pdf", attachments: [], to: conversation.id)
    first.close()

    let second = newStore()
    defer { second.close() }
    XCTAssertEqual(second.conversation(id: conversation.id)?.sentFiles, [report],
                   "a path already remembered keeps its first name")
    let engine = ConversationEngine(store: second, client: FakeAgentClient())
    let panel: any BolttyAIConversations = ChatWorkspaceCoordinator(store: second, engine: engine)
    let request = try XCTUnwrap(panel.preview(for: conversation.id)?.messages.first)
    XCTAssertEqual(request.plainText, "Summarise file1")
    XCTAssertEqual(request.resultFiles, [report.path])
  }

  func testDuplicateIndexRowsCanLaunchCoordinatorWithoutLosingHistory() throws {
    let original = newStore()
    let first = original.createConversation(title: "First", workingDirectory: "/tmp")
    let second = original.createConversation(title: "Second", workingDirectory: "/tmp")
    original.appendUserMessage(id: "saved-message", text: "Saved history", attachments: [], to: first.id)
    original.setDraft("Unsent draft", for: first.id)
    original.select(first.id)
    original.close()

    let indexURL = root.appendingPathComponent("index.json")
    var index = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: indexURL)) as? [String: Any])
    var rows = try XCTUnwrap(index["conversations"] as? [[String: Any]])
    let duplicate = try XCTUnwrap(rows.first)
    rows.append(contentsOf: [duplicate, duplicate])
    index["conversations"] = rows
    let duplicatedData = try JSONSerialization.data(withJSONObject: index)
    try duplicatedData.write(to: indexURL)

    let restored = newStore()
    defer { restored.close() }
    let engine = ConversationEngine(store: restored, client: FakeAgentClient())
    let coordinator = ChatWorkspaceCoordinator(store: restored, engine: engine)
    XCTAssertEqual(restored.conversations.map(\.id), [first.id, second.id])
    XCTAssertEqual(restored.selectedConversationID, first.id)
    XCTAssertEqual(restored.conversation(id: first.id)?.draft, "Unsent draft")
    XCTAssertEqual(restored.transcript(id: first.id).messages.map(\.plainText), ["Saved history"])
    let panel: any BolttyAIConversations = coordinator
    XCTAssertNotNil(panel.preview(for: first.id))
    XCTAssertEqual(try Data(contentsOf: indexURL), duplicatedData,
      "loading must not rewrite or delete the original index")
  }

  func testHistoryAndDraftsSurviveARelaunch() {
    let first = newStore()
    let conversation = first.createConversation(title: "Invoices", workingDirectory: "/tmp/w")
    first.attachRemoteSession("ses_1", to: conversation.id, model: nil)
    first.appendUserMessage(id: "msg_1", text: "sort them", attachments: [], to: conversation.id)
    first.setDraft("and then email", for: conversation.id)
    first.select(conversation.id)
    first.close()

    let second = newStore()
    XCTAssertEqual(second.conversations.count, 1)
    let restored = second.conversation(id: conversation.id)
    XCTAssertEqual(restored?.title, "Invoices")
    XCTAssertEqual(restored?.draft, "and then email")
    XCTAssertEqual(restored?.remoteSessionID, "ses_1")
    XCTAssertEqual(second.selectedConversationID, conversation.id)
    XCTAssertEqual(
      second.transcript(id: conversation.id).messages.map(\.plainText),
      ["sort them"]
    )
  }

  func testAnUnfinishedReplyComesBackAsInterruptedAndIsNotRerun() {
    let first = newStore()
    let conversation = first.createConversation(title: "Long job", workingDirectory: "/tmp/w")
    first.attachRemoteSession("ses_1", to: conversation.id, model: nil)
    first.appendUserMessage(id: "msg_1", text: "build it", attachments: [], to: conversation.id)
    first.setExecutionState(.working, for: conversation.id)
    first.close()

    let second = newStore()
    XCTAssertEqual(
      second.conversation(id: conversation.id)?.lastKnownState,
      .interrupted,
      "a spinner for work this process is not doing would be a lie, and idle "
        + "would hide that the task was cut short rather than never started"
    )
    XCTAssertFalse(
      second.conversation(id: conversation.id)?.lastKnownState.blocksSending ?? true,
      "the turn is over — the composer must send"
    )
    XCTAssertEqual(second.transcript(id: conversation.id).messages.count, 1)
  }

  func testEveryStoredStateComesBackSendable() {
    let expected: [(ConversationExecutionState, ConversationExecutionState)] = [
      (.idle, .idle), (.working, .interrupted), (.waiting, .interrupted),
      (.failed, .failed), (.interrupted, .interrupted), (.rateLimited, .rateLimited),
    ]
    let first = newStore()
    let ids = expected.map { stored, _ in
      let chat = first.createConversation(title: "\(stored)", workingDirectory: "/tmp/w")
      first.attachRemoteSession("ses_\(stored)", to: chat.id, model: nil)
      first.setExecutionState(stored, for: chat.id)
      return chat.id
    }
    first.close()

    let second = newStore()
    for (id, (stored, back)) in zip(ids, expected) {
      let state = second.conversation(id: id)?.lastKnownState
      XCTAssertEqual(state, back, "stored \(stored)")
      XCTAssertFalse(state?.blocksSending ?? true, "stored \(stored) must not hold the composer")
    }
  }

  func testAChatStoredWaitingComesBackWithItsCardPutAway() {
    let first = newStore()
    let chat = first.createConversation(title: "Asks", workingDirectory: "/tmp/w")
    first.attachRemoteSession("ses_1", to: chat.id, model: nil)
    first.appendUserMessage(id: "msg_1", text: "edit it", attachments: [], to: chat.id)
    first.apply(AgentEventEnvelope(id: "ask", sequence: 1, event: .interactionAsked(
      PendingInteraction(
        id: "per_1", conversationID: chat.id, remoteSessionID: "ses_1",
        kind: .permission(PermissionPrompt(
          action: "edit", resources: ["App.swift"], savePatterns: [], toolCallID: nil))))))
    XCTAssertEqual(first.conversation(id: chat.id)?.lastKnownState, .waiting)
    first.close()

    let second = newStore()
    XCTAssertEqual(second.conversation(id: chat.id)?.lastKnownState, .interrupted)
    XCTAssertNil(
      second.transcript(id: chat.id).openInteraction,
      "the process that asked is gone; a card nobody can hear must not ask"
    )
    XCTAssertEqual(second.transcript(id: chat.id).interactions.first?.resolution, .expired)
  }

  func testAChatStoredWaitingOnAQuestionComesBackStillAsking() {
    let first = newStore()
    let chat = first.createConversation(title: "Asks", workingDirectory: "/tmp/w")
    first.attachRemoteSession("ses_1", to: chat.id, model: nil)
    first.appendUserMessage(id: "msg_1", text: "go", attachments: [], to: chat.id)
    first.apply(AgentEventEnvelope(id: "ask", sequence: 1, event: .interactionAsked(
      PendingInteraction(
        id: "que_1", conversationID: chat.id, remoteSessionID: "ses_1",
        kind: .question(QuestionPrompt(items: [QuestionItem(
          header: "UI", question: "Which?", choices: [],
          allowsMultiple: false, allowsCustom: true)]))))))
    first.close()

    let second = newStore()
    XCTAssertEqual(second.conversation(id: chat.id)?.lastKnownState, .interrupted)
    XCTAssertNil(second.transcript(id: chat.id).openInteraction, "it holds nothing up")
    XCTAssertEqual(second.transcript(id: chat.id).lateQuestion?.id, "que_1")
  }

  func testACorruptTranscriptCostsOneConversationNotTheApp() {
    let first = newStore()
    let good = first.createConversation(title: "Fine", workingDirectory: "/tmp")
    let bad = first.createConversation(title: "Broken", workingDirectory: "/tmp")
    first.appendUserMessage(id: "m1", text: "ok", attachments: [], to: good.id)
    first.appendUserMessage(id: "m2", text: "also ok", attachments: [], to: bad.id)
    first.close()

    let persistence = ConversationPersistence(root: root, claimingOwnership: false)
    try! Data("{ not json".utf8).write(to: persistence.transcriptURL(bad.id))

    let second = newStore()
    XCTAssertEqual(second.conversations.count, 2, "both rows still exist")
    XCTAssertEqual(second.transcript(id: good.id).messages.map(\.plainText), ["ok"])
    XCTAssertTrue(second.transcript(id: bad.id).messages.isEmpty)
    XCTAssertTrue(second.damagedConversationIDs.contains(bad.id))
    XCTAssertEqual(second.subtitle(for: bad.id), "History couldn't be read")
  }

  func testAttachmentsAreCopiedIntoTheConversationAndKept() throws {
    let store = newStore()
    let conversation = store.createConversation(title: "Files", workingDirectory: "/tmp")

    let source = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("boltty-source-\(UUID().uuidString).txt")
    try Data("payload".utf8).write(to: source)

    let attachment = try XCTUnwrap(store.importAttachment(from: source, into: conversation.id))
    XCTAssertEqual(attachment.displayName, source.lastPathComponent)
    let copy = try XCTUnwrap(attachment.url)
    XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))

    try FileManager.default.removeItem(at: source)
    XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
    XCTAssertEqual(try Data(contentsOf: copy), Data("payload".utf8))
  }

  func testAnUnsupportedAttachmentIsMarkedRatherThanPromisedAsAnalysed() throws {
    let store = newStore()
    let conversation = store.createConversation(title: "Files", workingDirectory: "/tmp")
    let source = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("boltty-\(UUID().uuidString).sqlite3")
    try Data("binary".utf8).write(to: source)

    let attachment = try XCTUnwrap(store.importAttachment(from: source, into: conversation.id))
    XCTAssertFalse(attachment.isAnalysable)
    try? FileManager.default.removeItem(at: source)
  }

  func testDeletingAConversationRemovesItsFiles() {
    let store = newStore()
    let conversation = store.createConversation(title: "Temp", workingDirectory: "/tmp")
    store.appendUserMessage(id: "m", text: "hi", attachments: [], to: conversation.id)
    store.flush()

    let path = ConversationPersistence(root: root, claimingOwnership: false)
      .transcriptURL(conversation.id).path
    XCTAssertTrue(FileManager.default.fileExists(atPath: path))

    store.deleteConversation(id: conversation.id)
    store.flush()
    XCTAssertFalse(FileManager.default.fileExists(atPath: path))
  }

  func testASecondInstanceGoesReadOnlyInsteadOfInterleavingWrites() {
    let first = newStore()
    let conversation = first.createConversation(title: "Owned", workingDirectory: "/tmp")
    first.flush()
    XCTAssertFalse(first.isReadOnly)

    let second = newStore()
    XCTAssertTrue(second.isReadOnly, "the directory already has an owner")

    second.createConversation(title: "From the other copy", workingDirectory: "/tmp")
    second.flush()

    let reader = ConversationPersistence(root: root, claimingOwnership: false)
    let onDisk = reader.load()
    XCTAssertEqual(onDisk.conversations.map(\.id), [conversation.id])
  }

  func testOwnershipIsHandedOverWhenTheOwnerCloses() {
    let first = newStore()
    XCTAssertFalse(first.isReadOnly)
    first.close()

    let second = newStore()
    XCTAssertFalse(second.isReadOnly, "a relaunch must be able to take the store")
  }

  func testThirdPartyOpenCodeSessionsAreNotAdopted() {
    let store = newStore()
    XCTAssertFalse(
      store.apply(
        AgentEventEnvelope(
          id: "evt_1",
          sequence: 1,
          event: .messageUpdated(
            sessionID: "ses_from_the_tui",
            message: ConversationMessage(id: "msg_x", role: .agent, createdAt: Date())
          )
        )
      )
    )
    XCTAssertTrue(store.conversations.isEmpty)
  }
}
