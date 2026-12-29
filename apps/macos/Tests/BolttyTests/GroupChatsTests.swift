import XCTest
@testable import Boltty

@MainActor
final class GroupChatsTests: XCTestCase {
  private var root: URL!
  private var store: ConversationStore!
  private var clients: [AgentId: FakeAgentClient] = [:]
  private var engine: ConversationEngine!
  private var chat: ChatWorkspaceCoordinator!
  private var rung: [Attention.Notice] = []
  private let folder = "/tmp/work"

  override func setUp() async throws {
    try await super.setUp()
    try makeTestFolders(folder)
    root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("boltty-group-\(UUID().uuidString)")
    try await launch()
  }

  override func tearDown() async throws {
    try? FileManager.default.removeItem(at: root)
    try await super.tearDown()
  }

  private func launch() async throws {
    store = ConversationStore(persistence: ConversationPersistence(
      root: root, trash: { try FileManager.default.removeItem(at: $0) }))
    clients = [:]
    for agent in [AgentId.claude, .codex, .opencode] {
      let client = FakeAgentClient()
      client.provider = agent
      clients[agent] = client
    }
    engine = ConversationEngine(store: store, registry: AgentRegistry(clients: [.claude, .codex, .opencode].map { clients[$0]! }))
    await engine.refreshAvailability()
    chat = ChatWorkspaceCoordinator(store: store, engine: engine)
    chat.agentPreferences = { _ in AgentPreferences() }
    rung = []
    chat.notificationDelivery = { [unowned self] in rung.append($0) }
  }

  private func sent(_ agent: AgentId, _ index: Int) -> String {
    let all = sent(agent)
    return all.indices.contains(index) ? all[index] : ""
  }

  private func sent(_ agent: AgentId) -> [String] { clients[agent]!.sentMessages.map(\.text) }
  private func group(_ id: UUID) -> GroupChat { chat.groups.group(id)! }
  private func states(_ id: UUID) -> [GroupPart.State] { group(id).run!.current.map(\.state) }
  private func helper(_ agent: AgentId, _ id: UUID) -> UUID { group(id).helpers[agent.rawValue]! }

  private func until(_ what: String = "", line: UInt = #line, _ done: () -> Bool) async {
    let end = Date().addingTimeInterval(5)
    while !done(), Date() < end { try? await Task.sleep(for: .milliseconds(5)) }
    XCTAssertTrue(done(), what, line: line)
  }

  private func quiet() async { for _ in 0..<20 { try? await Task.sleep(for: .milliseconds(5)) } }

  private func start(_ members: [AgentId] = [.claude, .codex, .opencode]) async throws -> UUID {
    let id = try XCTUnwrap(chat.groups.start("Fix it and test it", members: members.map(\.rawValue), workingDirectory: folder))
    await until("the lead is asked") { self.sent(members[0]).count == 1 && !self.chat.outbox.isSending(id) }
    return id
  }

  private func say(_ text: String, in id: UUID, files: [String] = []) {
    let edits = files.enumerated().map { index, path in
      ConversationPart.activity(AgentActivity(
        id: "edit-\(index)", name: "edit", summary: "Edited", state: .completed, files: [path], kind: .edit))
    }
    let known = store.transcript(id: id).messages
    store.replaceMessages(
      known + [ConversationMessage(
        id: UUID().uuidString, role: .agent, createdAt: Date(), completedAt: Date(),
        parts: edits + [.text(TextPart(id: "t", kind: .text, text: text))])],
      in: id, openInteractions: [])
    set(.idle, id)
  }

  private func set(_ state: ConversationExecutionState, _ id: UUID) { store.setExecutionState(state, for: id) }

  private func task(_ id: String, _ to: AgentId, files: String = "", after: String = "") -> String {
    "\n<task id=\"\(id)\" to=\"\(to.rawValue)\" title=\"Part \(id)\" files=\"\(files)\" after=\"\(after)\">Do \(id).</task>"
  }

  func testTheWorkIsDividedDoneAndAnsweredInOneChat() async throws {
    let id = try await start()
    XCTAssertTrue(sent(.claude, 0).contains("codex (Codex"))
    XCTAssertEqual(chat.groups.state(of: id), .working)

    say("Codex fixes, OpenCode tests." + task("1", .codex, files: "a.py") + task("2", .opencode, files: "t.py", after: "1"), in: id)
    await until("the first part starts") { self.sent(.codex).count == 1 && !self.chat.outbox.isSending(self.helper(.codex, id)) }
    XCTAssertTrue(sent(.opencode).isEmpty, "the second waits for the first")

    say("Fixed the parser.", in: helper(.codex, id), files: [folder + "/a.py", folder + "/b.py"])
    await until("the second part starts") { self.sent(.opencode).count == 1 && !self.chat.outbox.isSending(self.helper(.opencode, id)) }
    XCTAssertTrue(sent(.opencode, 0).contains("Fixed the parser."), "it is given what it waited for")

    say("Tests pass.", in: helper(.opencode, id))
    await until("the lead gets the reports") { self.sent(.claude).count == 2 && !self.chat.outbox.isSending(id) }
    let reports = sent(.claude, 1)
    XCTAssertTrue(reports.contains("Fixed the parser.") && reports.contains("Tests pass."))
    XCTAssertTrue(reports.contains("also-changed=\"b.py\""), "a file outside the part is named")
    XCTAssertTrue(rung.isEmpty, "nobody is called while the group works")

    say("All fixed and tested.", in: id)
    await until("the run ends") { self.group(id).run?.phase == .done }
    XCTAssertNil(chat.groups.state(of: id))
    XCTAssertEqual(rung.map(\.conversationID), [id])
    XCTAssertEqual(rung.map(\.event), [.finished])
    XCTAssertEqual(
      chat.preview(for: id)?.messages.map(\.plainText).filter { !$0.isEmpty },
      ["Fix it and test it", "Codex fixes, OpenCode tests.", "All fixed and tested."])
  }

  func testHelpersAreNowhereInTheListsAndGoWithTheirGroup() async throws {
    let id = try await start()
    say("Dividing." + task("1", .codex), in: id)
    await until { self.sent(.codex).count == 1 }

    XCTAssertEqual(store.conversations.count, 2)
    XCTAssertEqual(store.orderedConversations.map(\.id), [id])
    XCTAssertEqual(chat.trayMenu().chats.count + chat.trayMenu().more, 1)

    let session = try XCTUnwrap(store.conversation(id: helper(.codex, id))?.remoteSessionID)
    await engine.deleteConversation(id: id)
    await until("the group goes too") { self.chat.groups.groups.isEmpty }
    XCTAssertTrue(store.conversations.isEmpty)
    await until("its turn is stopped") { self.clients[.codex]!.stopped.contains(session) }
  }

  func testAHelpersQuestionCallsThePersonToTheGroup() async throws {
    let id = try await start()
    say("Dividing." + task("1", .codex), in: id)
    await until { self.sent(.codex).count == 1 && !self.chat.outbox.isSending(self.helper(.codex, id)) }

    set(.waiting, helper(.codex, id))
    await until("a banner rings") { !self.rung.isEmpty }
    XCTAssertEqual(rung.map(\.conversationID), [id])
    XCTAssertEqual(chat.groups.asking(in: id), [helper(.codex, id)])
    XCTAssertEqual(chat.groups.state(of: id), .waiting)
  }

  private func ask(_ question: String, _ options: [String], in id: UUID) -> String {
    let request = UUID().uuidString
    let prompt = QuestionPrompt(items: [QuestionItem(
      header: "", question: question, choices: options.map { AgentChoice(value: $0) }, allowsMultiple: false,
      allowsCustom: false)])
    store.replaceMessages(store.transcript(id: id).messages, in: id, openInteractions: [PendingInteraction(
      id: request, conversationID: id, remoteSessionID: store.conversation(id: id)?.remoteSessionID ?? "",
      kind: .question(prompt))])
    set(.waiting, id)
    return request
  }

  func testAHelpersQuestionIsAnsweredByTheLeadWhenItCanBe() async throws {
    let id = try await start()
    say("Dividing." + task("1", .codex), in: id)
    await until { self.sent(.codex).count == 1 && !self.chat.outbox.isSending(self.helper(.codex, id)) }

    let question = ask("Which format?", ["Day first", "Month first"], in: helper(.codex, id))
    await until("the lead is asked") { self.sent(.claude).count == 2 && !self.chat.outbox.isSending(id) }
    XCTAssertTrue(sent(.claude, 1).contains("Which format?") && sent(.claude, 1).contains("Month first"))
    XCTAssertTrue(rung.isEmpty, "the person is not called for what the lead can answer")
    XCTAssertEqual(chat.groups.state(of: id), .working)

    say("Codex asked about dates: day first.\n<answer>day first</answer>", in: id)
    await until("Codex gets it") { !self.clients[.codex]!.questionReplies.isEmpty }
    XCTAssertEqual(clients[.codex]!.questionReplies.map(\.requestID), [question])
    XCTAssertEqual(clients[.codex]!.questionReplies.map(\.answers), [[["Day first"]]])
    XCTAssertTrue(rung.isEmpty)
    XCTAssertEqual(chat.preview(for: id)?.messages.last { !$0.plainText.isEmpty }?.plainText, "Codex asked about dates: day first.")
  }

  func testAQuestionTheLeadCannotAnswerGoesToThePerson() async throws {
    for reply in ["<ask-person/>", "<answer>Year first</answer>", "No idea."] {
      await chat.prepareForTermination()
      try await launch()
      let id = try await start()
      say("Dividing." + task("1", .codex), in: id)
      await until { self.sent(.codex).count == 1 && !self.chat.outbox.isSending(self.helper(.codex, id)) }
      let question = ask("Which format?", ["Day first", "Month first"], in: helper(.codex, id))
      await until { self.sent(.claude).count == 2 && !self.chat.outbox.isSending(id) }

      say(reply, in: id)
      await until("the person is called") { self.rung.map(\.event) == [.needsAnswer] }
      XCTAssertEqual(rung.map(\.conversationID), [id])
      XCTAssertEqual(chat.groups.state(of: id), .waiting)
      XCTAssertEqual(chat.preview(for: id)?.question?.requestID, question)
      await quiet()
      XCTAssertEqual(sent(.claude).count, 2, "it is asked once")
      XCTAssertTrue(clients[.codex]!.questionReplies.isEmpty)

      let card = try XCTUnwrap(chat.preview(for: id)?.question)
      let answered = await chat.cards.answer(card, with: .choices(["Month first"]))
      XCTAssertTrue(answered)
      XCTAssertEqual(clients[.codex]!.questionReplies.map(\.answers), [[["Month first"]]])
    }
  }

  func testTheLeadHearsWhatThePersonToldAHelper() async throws {
    let id = try await start()
    say("Dividing." + task("1", .codex), in: id)
    await until { self.sent(.codex).count == 1 && !self.chat.outbox.isSending(self.helper(.codex, id)) }
    XCTAssertTrue(chat.groups.tell("Leave the old names", to: "codex", in: id))
    XCTAssertFalse(chat.groups.tell("Hello", to: "opencode", in: id), "it has no part now")

    say("Halfway.", in: helper(.codex, id))
    await until("Codex gets the words first") { self.sent(.codex).last == "Leave the old names" && !self.chat.outbox.isSending(self.helper(.codex, id)) }
    XCTAssertEqual(sent(.claude).count, 1)
    say("Done.", in: helper(.codex, id))
    await until { self.sent(.claude).count == 2 }
    XCTAssertTrue(sent(.claude).last?.contains("Leave the old names") == true)
  }

  func testAReportIsAStepOfTheChatAndItsFilesAreTheTurns() async throws {
    let id = try await start()
    say("Dividing." + task("1", .codex, files: "a.py") + task("2", .opencode, files: "b.py"), in: id)
    await until { self.sent(.codex).count == 1 && self.sent(.opencode).count == 1 }
    await until { !self.chat.outbox.isSending(self.helper(.codex, id)) && !self.chat.outbox.isSending(self.helper(.opencode, id)) }
    say("Fixed the parser.", in: helper(.codex, id), files: [folder + "/a.py"])
    say("Wrote tests.", in: helper(.opencode, id), files: [folder + "/b.py"])
    await until { self.sent(.claude).count == 2 && !self.chat.outbox.isSending(id) }
    say("All done.", in: id)
    await until { self.group(id).run?.phase == .done }

    func steps() -> [AgentActivity] {
      chat.preview(for: id)!.messages.flatMap(\.parts).compactMap { if case let .activity(step) = $0 { step } else { nil } }
    }
    XCTAssertEqual(Set(steps().map(\.summary)), ["Codex: Part 1", "OpenCode: Part 2"])
    XCTAssertEqual(Set(steps().compactMap(\.subagent?.result)), ["Fixed the parser.", "Wrote tests."])
    let messages = chat.preview(for: id)!.messages
    XCTAssertEqual(messages.last?.plainText, "All done.")
    XCTAssertEqual(Set(TurnChanges(id: "t", messages: messages)?.files.map(\.path) ?? []), [folder + "/a.py", folder + "/b.py"])

    XCTAssertTrue(chat.sendFollowUp("And the docs", to: id))
    await until { self.sent(.claude).count == 3 && !self.chat.outbox.isSending(id) }
    XCTAssertEqual(steps().count, 2, "a new run keeps what the one before did")
  }

  func testWhileTheLeadsAnswerIsOnItsWayThePersonIsNotAsked() async throws {
    let id = try await start()
    say("Dividing." + task("1", .codex), in: id)
    await until { self.sent(.codex).count == 1 && !self.chat.outbox.isSending(self.helper(.codex, id)) }
    clients[.codex]!.answerDelay = .milliseconds(80)
    _ = ask("Which format?", ["Day first", "Month first"], in: helper(.codex, id))
    await until { self.sent(.claude).count == 2 && !self.chat.outbox.isSending(id) }

    var asked = false
    let watch = store.objectWillChange.sink { [unowned self] _ in
      DispatchQueue.main.async { MainActor.assumeIsolated { asked = asked || !self.chat.groups.asking(in: id).isEmpty } }
    }
    say("<answer>Day first</answer>", in: id)
    await until("Codex gets it") { !self.clients[.codex]!.questionReplies.isEmpty }
    await quiet()
    watch.cancel()
    XCTAssertFalse(asked)
    XCTAssertEqual(group(id).run?.forPerson, [])
  }

  func testAnAnswerThatDidNotReachTheHelperCallsThePerson() async throws {
    let id = try await start()
    say("Dividing." + task("1", .codex), in: id)
    await until { self.sent(.codex).count == 1 && !self.chat.outbox.isSending(self.helper(.codex, id)) }
    clients[.codex]!.questionError = .transport("no network")
    _ = ask("Which format?", ["Day first", "Month first"], in: helper(.codex, id))
    await until { self.sent(.claude).count == 2 && !self.chat.outbox.isSending(id) }
    say("<answer>Day first</answer>", in: id)
    await until("the person is called") { self.rung.map(\.event) == [.needsAnswer] }
    XCTAssertEqual(rung.map(\.conversationID), [id])
    XCTAssertEqual(chat.groups.asking(in: id), [helper(.codex, id)])
  }

  func testAChatWhoseGroupEndedAfterAQuitIsNotCutOffAgain() async throws {
    let id = try await start([.claude, .codex])
    say("Dividing." + task("1", .codex), in: id)
    await until { self.sent(.codex).count == 1 && !self.chat.outbox.isSending(self.helper(.codex, id)) }
    await chat.prepareForTermination()
    try await launch()
    XCTAssertTrue(chat.groups.remove("codex", from: id))
    XCTAssertFalse(chat.groups.resume(id), "nobody is left to go on")
    XCTAssertTrue(chat.sendFollowUp("Thanks", to: id))
    await until { self.sent(.claude).count == 1 && !self.chat.outbox.isSending(id) }
    say("You are welcome.", in: id)
    await chat.prepareForTermination()
    try await launch()
    XCTAssertEqual(store.conversation(id: id)?.lastKnownState, .idle)
  }

  func testGroupsStoredByTheFirstBuildAreRead() throws {
    let id = UUID(), helper = UUID()
    let stored = """
      {"version":1,"groups":[{"id":"\(id)","members":["claude","codex"],"helpers":{"codex":"\(helper)"},"past":[],
      "run":{"request":"Fix it","folder":"/tmp/work","phase":"working","round":1,"askedToMend":false,
      "forPerson":[],"leadsTried":[],"startedAt":"2026-12-29T13:00:00Z","parts":[{"id":"1","round":1,"to":"codex",
      "title":"Tests","files":["a.py"],"after":[],"brief":"Write them","state":"working","report":"","strayed":[],
      "tried":[],"told":[],"goesOn":false,"startedAt":"2026-12-29T13:00:01Z"}]}}]}
      """
    let old = root.appendingPathComponent("old")
    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    try Data(stored.utf8).write(to: old.appendingPathComponent("groups.json"))
    let group = try XCTUnwrap(ConversationPersistence(root: old).loadGroups().first, "a field added since must be optional")
    XCTAssertEqual(group.helpers, ["codex": helper])
    XCTAssertEqual(group.run?.working.map(\.title), ["Tests"])
  }

  func testTheLeadIsWhoeverTheChatIsWithWhenAnotherIsAdded() async throws {
    let id = try await start([.claude, .codex])
    say("Done.", in: id)
    await until { self.group(id).run?.phase == .done }
    XCTAssertTrue(chat.groups.remove("codex", from: id))
    XCTAssertNotNil(chat.switchAgent(id, to: "codex"))
    XCTAssertEqual(chat.groups.members(of: id), [])
    XCTAssertTrue(chat.groups.add("opencode", to: id))
    XCTAssertEqual(chat.groups.members(of: id), ["codex", "opencode"])
  }

  func testATurnThatRanAsAnAgentWasAddedStillSaysItIsOver() async throws {
    let id = chat.startConversationInBackground(prompt: "Look at this", providerID: "claude", workingDirectory: folder).id
    await until { self.sent(.claude).count == 1 && !self.chat.outbox.isSending(id) }
    set(.working, id)
    await quiet()
    XCTAssertTrue(chat.groups.add("codex", to: id))
    say("It is a parser.", in: id)
    await until("it rings") { self.rung.map(\.event) == [.finished] }
  }

  func testBolttysOwnWordsNeverComeBackToTheComposer() async throws {
    let id = try await start([.claude, .codex])
    say("Dividing." + task("1", .codex), in: id)
    await until { self.sent(.codex).count == 1 && !self.chat.outbox.isSending(self.helper(.codex, id)) }
    for agent in [AgentId.claude, .codex] { clients[agent]!.sendError = .transport("no network") }
    say("Done.", in: helper(.codex, id))
    await until("it fails") { self.group(id).run?.phase == .failed }
    XCTAssertTrue(chat.outbox.failedPrompt(id).map(GroupProtocol.isOwn) == true)
    XCTAssertNil(chat.takeUnsentDraft(for: id))
  }

  func testAGroupTickedOffAtWorkGoesOn() async throws {
    let id = try await start()
    say("Dividing." + task("1", .codex), in: id)
    await until { self.sent(.codex).count == 1 }
    chat.tick(chat: id, true)
    XCTAssertTrue(chat.settled.contains(id), "it ends in silence, and is not taken for done while a helper works")
  }

  func testAnAgentAddedToAChatMakesItAGroupAndTheLastOneTakenOutEndsIt() async throws {
    chat.agentPreferences = { _ in
      var preferences = AgentPreferences()
      preferences.permissionMode = "bypassPermissions"
      return preferences
    }
    let id = chat.startConversationInBackground(prompt: "Look at this", providerID: "claude", workingDirectory: folder).id
    await until { self.sent(.claude).count == 1 && !self.chat.outbox.isSending(id) }
    say("It is a parser.", in: id)
    XCTAssertEqual(chat.offers(id).members, GroupMembers(addable: [.codex, .opencode]))

    XCTAssertTrue(chat.groups.add("codex", to: id))
    XCTAssertFalse(chat.groups.add("codex", to: id))
    XCTAssertEqual(chat.groups.members(of: id), ["claude", "codex"])
    XCTAssertEqual(store.conversation(id: id)?.permissionMode, "auto", "no agent in a group is left to ask nothing")
    XCTAssertTrue(sent(.claude).count == 1, "nothing is sent by it")
    XCTAssertTrue(chat.sendFollowUp("Fix and test it", to: id))
    await until { self.sent(.claude).count == 2 && !self.chat.outbox.isSending(id) }
    XCTAssertTrue(sent(.claude, 1).contains("lead it") && sent(.claude, 1).hasSuffix("Fix and test it"))
    XCTAssertEqual(chat.offers(id).members, GroupMembers(with: [.codex], addable: [.opencode], isAtWork: true))
    XCTAssertFalse(chat.groups.remove("codex", from: id), "not while the group works")
    say("Done.", in: id)
    await until { self.group(id).run?.phase == .done }

    XCTAssertTrue(chat.groups.remove("codex", from: id))
    XCTAssertEqual(chat.groups.members(of: id), [])
    rung = []
    XCTAssertTrue(chat.sendFollowUp("Thanks", to: id))
    await until { self.sent(.claude).count == 3 && !self.chat.outbox.isSending(id) }
    XCTAssertEqual(sent(.claude, 2), "Thanks")
    XCTAssertEqual(
      chat.preview(for: id)?.messages.filter { $0.role == .user }.map(\.plainText),
      ["Look at this", "Fix and test it", "Thanks"], "what was said in the group still reads as it did")
    set(.working, id)
    say("You are welcome.", in: id)
    await until("it rings as any chat") { self.rung.map(\.event) == [.finished] }
  }

  func testAChatGoneOnWithInAnotherAgentIsLedByIt() async throws {
    let id = try await start([.claude, .codex])
    say("Done.", in: id)
    await until { self.group(id).run?.phase == .done }
    XCTAssertNotNil(chat.switchAgent(id, to: "codex"))
    XCTAssertEqual(chat.groups.members(of: id), ["codex", "claude"])
  }

  func testAForkOfAGroupIsAnOrdinaryChatThatReadsAsItDid() async throws {
    let id = try await start([.claude, .codex])
    say("Dividing." + task("1", .codex), in: id)
    await until { self.sent(.codex).count == 1 && !self.chat.outbox.isSending(self.helper(.codex, id)) }
    say("Fixed.", in: helper(.codex, id))
    await until { self.sent(.claude).count == 2 && !self.chat.outbox.isSending(id) }
    say("All done.", in: id)
    await until { self.group(id).run?.phase == .done }

    let copy = try XCTUnwrap(chat.fork(id, after: nil, into: "opencode"))
    XCTAssertEqual(chat.groups.members(of: copy), [])
    let shown = chat.preview(for: copy)?.messages.map(\.plainText) ?? []
    XCTAssertTrue(shown.contains("Fix it and test it") && shown.contains("All done."))
    XCTAssertFalse(shown.contains { $0.contains("[Boltty:") || $0.contains("<task") })
    XCTAssertTrue(chat.sendFollowUp("Go on", to: copy))
    await until { self.sent(.opencode).count == 1 }
    XCTAssertFalse(sent(.opencode, 0).contains("lead it") || sent(.opencode, 0).contains("<task"))
  }

  func testAPartWhoseAgentIsSpentGoesToAnother() async throws {
    let id = try await start()
    say("Dividing." + task("1", .codex, files: "a.py"), in: id)
    await until { self.sent(.codex).count == 1 && !self.chat.outbox.isSending(self.helper(.codex, id)) }

    set(.rateLimited, helper(.codex, id))
    await until("another takes it") { self.sent(.opencode).count + self.sent(.claude).count == 2 }
    XCTAssertEqual(group(id).run?.current.first?.tried, ["codex"])
    XCTAssertTrue(chat.routing.isSpent("codex"))
    XCTAssertTrue(rung.isEmpty)
  }

  func testAPartThatBreaksMidwayIsToldToTheLead() async throws {
    let id = try await start()
    say("Dividing." + task("1", .codex, files: "a.py"), in: id)
    await until { self.sent(.codex).count == 1 && !self.chat.outbox.isSending(self.helper(.codex, id)) }

    let part = helper(.codex, id)
    set(.working, part)
    say("Half of it is done.", in: part)
    set(.failed, part)
    await until("the lead hears of it") { self.sent(.claude).count == 2 }
    XCTAssertTrue(sent(.claude, 1).contains("Half of it is done."))
  }

  func testWhenTheLeadCannotGoOnAnotherLeads() async throws {
    let id = try await start([.claude, .codex])
    set(.rateLimited, id)
    await until("Codex is asked to lead") { self.sent(.codex).count == 1 }
    XCTAssertEqual(group(id).members, ["codex", "claude"])
    XCTAssertEqual(store.conversation(id: id)?.providerID, "codex")
    XCTAssertTrue(sent(.codex, 0).contains("you, codex, lead it"))
    XCTAssertTrue(sent(.codex, 0).contains("Fix it and test it"))
    XCTAssertTrue(rung.isEmpty)
  }

  func testWithNobodyLeftToLeadTheGroupSaysSoOnce() async throws {
    let id = try await start([.claude, .codex])
    set(.rateLimited, id)
    await until { self.sent(.codex).count == 1 && !self.chat.outbox.isSending(id) }
    set(.failed, id)
    await until("it fails") { self.group(id).run?.phase == .failed }
    await quiet()
    XCTAssertEqual(rung.map(\.event), [.failed])
  }

  func testStopEndsEveryPartAndAsksNothingMoreOfTheLead() async throws {
    let id = try await start()
    say("Dividing." + task("1", .codex, files: "a.py") + task("2", .opencode, files: "b.py"), in: id)
    await until { self.sent(.codex).count == 1 && self.sent(.opencode).count == 1 }
    await until { !self.chat.outbox.isSending(self.helper(.codex, id)) && !self.chat.outbox.isSending(self.helper(.opencode, id)) }

    await chat.stopConversation(id: id)
    await until("both are stopped") { self.clients[.codex]!.stopped.count == 1 && self.clients[.opencode]!.stopped.count == 1 }
    for agent in [AgentId.codex, .opencode] { set(.idle, helper(agent, id)) }
    await quiet()
    XCTAssertEqual(group(id).run?.phase, .stopped)
    XCTAssertEqual(sent(.claude).count, 1)
    XCTAssertTrue(rung.isEmpty)
  }

  func testOnePartMayBeStoppedAndTheLeadIsTold() async throws {
    let id = try await start()
    say("Dividing." + task("1", .codex, files: "a.py"), in: id)
    await until { self.sent(.codex).count == 1 && !self.chat.outbox.isSending(self.helper(.codex, id)) }

    chat.groups.stopPart("1", in: id)
    await until("the lead is told") { self.sent(.claude).count == 2 }
    XCTAssertTrue(sent(.claude, 1).contains(GroupProtocol.stoppedReport))
  }

  func testWordsWhileTheGroupWorksGoToTheLeadAndChangeNoRun() async throws {
    let id = try await start()
    say("Dividing." + task("1", .codex, files: "a.py"), in: id)
    await until { self.sent(.codex).count == 1 }

    XCTAssertTrue(chat.sendFollowUp("How is it going?", to: id))
    await until { self.sent(.claude).count == 2 && !self.chat.outbox.isSending(id) }
    XCTAssertTrue(sent(.claude, 1).contains("still at work"))
    XCTAssertEqual(chat.preview(for: id)?.messages.last { $0.role == .user }?.plainText, "How is it going?")
    say("Codex is on it.", in: id)
    await quiet()
    XCTAssertEqual(states(id), [.working])

    say("Done.", in: helper(.codex, id))
    await until("the reports still come") { self.sent(.claude).count == 3 }
  }

  func testWordsQueuedOverTheDivisionDoNotSwallowIt() async throws {
    let id = try await start()
    chat.queueFollowUp("And be quick", to: id)
    say("Dividing." + task("1", .codex, files: "a.py"), in: id)
    await until("the part starts") { self.sent(.codex).count == 1 }
    await until("the words follow") { self.sent(.claude).count == 2 }
    XCTAssertTrue(sent(.claude, 1).hasSuffix("And be quick"))
  }

  func testAFollowUpOnceItIsOverStartsANewRun() async throws {
    let id = try await start()
    say("Nothing to divide, done.", in: id)
    await until { self.group(id).run?.phase == .done }
    XCTAssertTrue(chat.sendFollowUp("Now the docs", to: id))
    await until { self.sent(.claude).count == 2 }
    XCTAssertEqual(group(id).run?.request, "Now the docs")
    XCTAssertEqual(group(id).run?.phase, .dividing)
  }

  func testNoAgentInAGroupIsLeftToAskNothing() async throws {
    chat.agentPreferences = { provider in
      var preferences = AgentPreferences()
      preferences.permissionMode = provider == "claude" ? "bypassPermissions" : "fullAccess"
      return preferences
    }
    let id = try await start()
    say("Dividing." + task("1", .codex), in: id)
    await until { self.sent(.codex).count == 1 }
    XCTAssertEqual(store.conversation(id: id)?.permissionMode, "auto")
    XCTAssertEqual(store.conversation(id: helper(.codex, id))?.permissionMode, "approveForMe")
  }

  func testAQuitStartsNothingByItselfAndGoesOnWhenAsked() async throws {
    let id = try await start()
    say("Dividing." + task("1", .codex, files: "a.py"), in: id)
    await until { self.sent(.codex).count == 1 && !self.chat.outbox.isSending(self.helper(.codex, id)) }
    await chat.prepareForTermination()

    try await launch()
    await quiet()
    XCTAssertEqual(group(id).run?.phase, .interrupted)
    XCTAssertTrue(sent(.codex).isEmpty && sent(.claude).isEmpty)
    XCTAssertTrue(rung.isEmpty)
    let card = try XCTUnwrap(chat.preview(for: id).flatMap(AgentFailureReport.make), "the chat says it was cut off")

    XCTAssertTrue(chat.sendFollowUp(try XCTUnwrap(card.retryPrompt), to: id))
    await until("the part goes on") { self.sent(.codex).count == 1 }
    XCTAssertEqual(sent(.codex), [GroupProtocol.goOn])
    XCTAssertTrue(sent(.claude).isEmpty)
  }

  func testAGroupStartedRightAfterLaunchStays() async throws {
    await chat.prepareForTermination()
    try await launch()
    let id = try XCTUnwrap(chat.groups.start("Fix it", members: ["claude", "codex"], workingDirectory: folder))
    await until { self.sent(.claude).count == 1 }
    await quiet()
    XCTAssertNotNil(chat.groups.group(id), "a list of chats read before it was made says nothing of it")
    XCTAssertTrue(sent(.claude, 0).contains("lead it"))
  }

  func testAGroupNeedsTwoAgentsThatAreReady() {
    XCTAssertNil(chat.groups.start("x", members: ["claude"], workingDirectory: folder))
    XCTAssertNil(chat.groups.start("x", members: ["claude", "claude"], workingDirectory: folder))
    XCTAssertNil(chat.groups.start("x", members: ["claude", "grok"], workingDirectory: folder))
    XCTAssertTrue(store.conversations.isEmpty)
  }

  // MARK: A task for one, by its name

  private func open() async throws -> UUID {
    let id = try XCTUnwrap(chat.openGroup(workingDirectory: folder))
    let order = group(id).members
    XCTAssertEqual(Set(order), ["claude", "codex", "opencode"])
    return id
  }

  private func place(_ agent: AgentId, _ id: UUID) -> UUID { group(id).lead == agent.rawValue ? id : helper(agent, id) }
  private func isIdle(_ agent: AgentId, _ id: UUID) -> Bool { !chat.outbox.isSending(place(agent, id)) }
  private func shown(_ id: UUID) -> [String] {
    (chat.preview(for: id)?.messages ?? []).filter { !$0.plainText.isEmpty }.map { "\($0.role == .user ? "→" : "←") \($0.member ?? "-") \($0.plainText)" }
  }

  private func give(_ words: String, in id: UUID, steering: Bool = false) -> Bool {
    chat.giveErrands(words, words: words, pictures: [], steering: steering, in: id)
  }

  func testTwoAgentsWorkOnTheirOwnTasksAtOnceInOneChat() async throws {
    let id = try await open()
    XCTAssertTrue(give("@Claude fix the login @Codex write the tests", in: id))
    await until("both are asked") {
      self.sent(.claude).count == 1 && self.sent(.codex).count == 1 && self.isIdle(.claude, id) && self.isIdle(.codex, id)
    }
    XCTAssertTrue(sent(.claude, 0).contains("fix the login"))
    XCTAssertFalse(sent(.claude, 0).contains("write the tests"), "each is given only its own")
    XCTAssertTrue(sent(.codex, 0).contains("write the tests"))
    XCTAssertFalse(sent(.codex, 0).contains("fix the login"))
    XCTAssertTrue(sent(.opencode).isEmpty)
    XCTAssertEqual(chat.groups.state(of: id), .working)

    say("14 tests pass.", in: place(.codex, id))
    await until("the second is done first") { self.group(id).jobs.map(\.state) == [.working, .done] }
    XCTAssertEqual(rung.map(\.event), [.finished])
    XCTAssertEqual(chat.groups.state(of: id), .working, "the other still works")
    XCTAssertEqual(shown(id), ["→ claude fix the login", "→ codex write the tests", "← codex 14 tests pass."])

    say("The login works.", in: place(.claude, id))
    await until("all is over") { !self.group(id).isAtWork }
    XCTAssertEqual(shown(id), [
      "→ claude fix the login", "← claude The login works.", "→ codex write the tests", "← codex 14 tests pass.",
    ])
    XCTAssertNil(chat.groups.state(of: id))
    XCTAssertEqual(store.conversation(id: id)?.title, "fix the login")
  }

  func testATaskForABusyAgentWaitsItsTurn() async throws {
    let id = try await open()
    XCTAssertTrue(give("@Codex write the tests", in: id))
    await until { self.sent(.codex).count == 1 && self.isIdle(.codex, id) }
    XCTAssertTrue(give("@Codex then the docs", in: id))
    await quiet()
    XCTAssertEqual(sent(.codex).count, 1)
    XCTAssertEqual(group(id).jobs.map(\.state), [.working, .waiting])
    say("Tests done.", in: place(.codex, id))
    await until("the next one starts") { self.sent(.codex).count == 2 && self.isIdle(.codex, id) }
    XCTAssertEqual(group(id).jobs.map(\.state), [.done, .working])
  }

  func testAnAgentKnowsWhatWasSaidToTheOthers() async throws {
    let id = try await open()
    XCTAssertTrue(give("@Codex draw a logo", in: id))
    await until { self.sent(.codex).count == 1 && self.isIdle(.codex, id) }
    say("The logo is in logo.svg.", in: place(.codex, id))
    await until { !self.group(id).isAtWork }
    XCTAssertTrue(give("@Claude use the logo Codex drew", in: id))
    await until { self.sent(.claude).count == 1 }
    XCTAssertTrue(sent(.claude, 0).contains("draw a logo"))
    XCTAssertTrue(sent(.claude, 0).contains("The logo is in logo.svg."))
    XCTAssertFalse(shown(id).contains { $0.contains("said-in-the-group") }, "Boltty's own words are not shown")
  }

  func testATaskThatFailedSaysWhoseItWasAndGoesAgain() async throws {
    let id = try await open()
    XCTAssertTrue(give("@Claude fix it @Codex test it", in: id))
    await until { self.sent(.claude).count == 1 && self.sent(.codex).count == 1 && self.isIdle(.claude, id) && self.isIdle(.codex, id) }
    let chatOfCodex = place(.codex, id)
    store.replaceMessages(
      store.transcript(id: chatOfCodex).messages + [ConversationMessage(
        id: "broken", role: .agent, createdAt: Date(), completedAt: Date(), failure: MessageFailure(name: "Error", message: "Overloaded"))],
      in: chatOfCodex, openInteractions: [])
    set(.failed, chatOfCodex)
    await until("it is told") { self.rung.map(\.event) == [.failed] }
    XCTAssertEqual(chat.groups.state(of: id), .working, "one broken task holds nobody up")
    say("Fixed.", in: place(.claude, id))
    await until { !self.group(id).isAtWork }
    let preview = try XCTUnwrap(chat.preview(for: id))
    XCTAssertEqual(preview.group?.failing, .codex)
    XCTAssertEqual(preview.retryPrompt, "@Codex test it")
    XCTAssertTrue(give("@Codex test it", in: id))
    await until("it is asked again") { self.sent(.codex).count == 2 }
    XCTAssertNil(chat.preview(for: id)?.group?.failing)
  }

  func testOneMayBeStoppedAndTheOtherGoesOn() async throws {
    let id = try await open()
    XCTAssertTrue(give("@Claude fix it @Codex test it", in: id))
    await until { self.sent(.claude).count == 1 && self.sent(.codex).count == 1 && self.isIdle(.claude, id) && self.isIdle(.codex, id) }
    chat.stopMember(.codex, in: id)
    XCTAssertEqual(group(id).jobs.map(\.state), [.working, .stopped])
    let session = try XCTUnwrap(store.conversation(id: place(.codex, id))?.remoteSessionID)
    await until { self.clients[.codex]!.stopped.contains(session) }
    XCTAssertTrue(rung.isEmpty, "a stop is no news")
  }

  func testWordsToNobodyGoToEveryone() async throws {
    let id = try await open()
    XCTAssertFalse(give("Redo the landing page", in: id))
    XCTAssertTrue(chat.sendFollowUp("Redo the landing page", pictures: [], to: id))
    let lead = AgentId(rawValue: group(id).lead)!
    await until("the first one divides") { self.sent(lead).count == 1 }
    XCTAssertEqual(group(id).run?.request, "Redo the landing page")
  }

  func testNamingAnAgentInAnOrdinaryChatBringsItIn() async throws {
    let id = UUID()
    XCTAssertNotNil(chat.startConversation(prompt: "Fix it", id: id, workingDirectory: folder, providerID: "claude", pictures: []))
    await until { self.sent(.claude).count == 1 && !self.chat.outbox.isSending(id) }
    say("Fixed.", in: id)
    XCTAssertFalse(give("@Claude and the docs", in: id), "its own agent needs no name")
    XCTAssertNil(chat.groups.group(id))
    XCTAssertTrue(give("@Codex check what Claude did", in: id))
    await until { self.sent(.codex).count == 1 }
    XCTAssertEqual(group(id).members, ["claude", "codex"])
    XCTAssertTrue(sent(.codex, 0).contains("Fixed."))
    XCTAssertEqual(sent(.claude).count, 1)
  }

  func testAnEmptyGroupTakesAndLosesFacesAndGoesIfLeft() async throws {
    let id = try await open()
    XCTAssertEqual(chat.preview(for: id)?.group?.isNew, true)
    XCTAssertFalse(chat.switcherItems().contains { $0.id == id }, "nothing was asked, so there is nothing to list")
    let lead = AgentId(rawValue: group(id).lead)!
    XCTAssertTrue(chat.toggleMember(lead, in: id))
    XCTAssertEqual(group(id).members.count, 2)
    XCTAssertEqual(store.conversation(id: id)?.providerID, group(id).lead)
    XCTAssertFalse(chat.toggleMember(AgentId(rawValue: group(id).lead)!, in: id), "two at least stay")
    XCTAssertTrue(chat.toggleMember(lead, in: id))
    chat.letGoOfUntouchedGroup(id)
    XCTAssertNil(store.conversation(id: id))
    await until { self.chat.groups.groups.isEmpty }
  }

  func testAGroupWithATaskIsListedWithItsFaces() async throws {
    let id = try await open()
    XCTAssertTrue(give("@Codex test it", in: id))
    await until { self.sent(.codex).count == 1 && self.isIdle(.codex, id) }
    chat.letGoOfUntouchedGroup(id)
    let item = try XCTUnwrap(chat.switcherItems().first { $0.id == id })
    XCTAssertTrue(item.isGroup)
    XCTAssertEqual(item.state, .running)
    XCTAssertEqual(item.members.first { $0.agent == .codex }?.mood, .atWork)

    var picker = ChatPicker()
    picker.update([item], transcripts: [:])
    picker.open()
    picker.choose(page: .chats)
    XCTAssertTrue(picker.rows.isEmpty)
    picker.choose(page: .groups)
    XCTAssertEqual(picker.rows.map(\.id), [id])
    picker.search("test", keepingSelection: false)
    XCTAssertEqual(picker.rows.map(\.id), [id])
  }

  func testAMemberSaysWhetherItAsksForLeaveOrForAnAnswer() async throws {
    let id = try await open()
    XCTAssertTrue(give("@Codex test it", in: id))
    await until { self.sent(.codex).count == 1 && self.isIdle(.codex, id) }
    let helper = helper(.codex, id)
    func asked() -> Attention.Ask? { chat.preview(for: id)?.group?.members.first { $0.mood == .asks }?.ask }

    _ = ask("Which format?", ["Day first", "Month first"], in: helper)
    XCTAssertEqual(asked(), .answer)
    XCTAssertEqual(chat.switcherItems().first { $0.id == id }?.progress.ask, .answer)

    store.replaceMessages(store.transcript(id: helper).messages, in: helper, openInteractions: [PendingInteraction(
      id: "p", conversationID: helper, remoteSessionID: "", kind: .permission(PermissionPrompt(
        action: "bash", resources: ["ls"], savePatterns: [], toolCallID: nil)))])
    XCTAssertEqual(asked(), .approval)
    XCTAssertEqual(chat.switcherItems().first { $0.id == id }?.progress.ask, .approval)
  }

  func testATaskCutOffByAQuitGoesOnWhenAsked() async throws {
    let id = try await open()
    XCTAssertTrue(give("@Codex test it", in: id))
    await until { self.sent(.codex).count == 1 && self.isIdle(.codex, id) }
    await chat.prepareForTermination()
    try await launch()
    XCTAssertEqual(group(id).jobs.map(\.state), [.interrupted])
    await quiet()
    XCTAssertTrue(sent(.codex).isEmpty, "nothing starts by itself")
    XCTAssertTrue(chat.sendFollowUp(AgentFailureReport.continueRequest, pictures: [], to: id))
    await until("it goes on") { self.sent(.codex).count == 1 }
    XCTAssertEqual(group(id).jobs.map(\.state), [.working])
  }
}
