import XCTest
@testable import Boltty

@MainActor
final class GroupChatsLiveTests: XCTestCase {
  private var began = Date()

  private func note(_ words: String) {
    print(String(format: "[group] %5.1f  %@", Date().timeIntervalSince(began), words))
  }

  func testAGroupOfRealAgentsDividesDoesAndAnswers() async throws {
    let environment = ProcessInfo.processInfo.environment
    guard let folder = environment["BOLTTY_LIVE_GROUP"], let words = environment["BOLTTY_LIVE_GROUP_WORDS"] else {
      throw XCTSkip("set TEST_RUNNER_BOLTTY_LIVE_GROUP=<project folder> and _WORDS to spend a group's turns")
    }
    let openCode = OpenCodeClient()
    let claude = ClaudeCodeClient()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("boltty-group-live-\(UUID().uuidString)")
    let store = ConversationStore(persistence: ConversationPersistence(root: root))
    let engine = ConversationEngine(store: store, registry: AgentRegistry(clients: [openCode, claude]))
    engine.start()
    addTeardownBlock {
      await engine.shutdown()
      try? FileManager.default.removeItem(at: root)
    }
    await engine.refreshAvailability()
    var listed: [ModelSelection] = []
    for _ in 0..<20 where !listed.contains(where: { $0.modelID.hasSuffix("-free") }) {
      listed = try await openCode.availableModels().map(\.selection)
      try await Task.sleep(for: .milliseconds(500))
    }
    let free = listed.filter { $0.modelID.hasSuffix("-free") }
    note("free models: \(free.map(\.modelID)) of \(listed.count)")
    let model = try XCTUnwrap(free.first { $0.modelID.contains("deepseek") } ?? free.first, "no free model to lead with")
    let chat = ChatWorkspaceCoordinator(store: store, engine: engine)
    chat.agentPreferences = { provider in
      var preferences = AgentPreferences()
      if provider == AgentId.opencode.rawValue { preferences.model = "\(model.providerID)/\(model.modelID)" }
      if provider == AgentId.claude.rawValue { preferences.permissionMode = "acceptEdits" }
      return preferences
    }
    var rung: [Attention.Notice] = []
    chat.notificationDelivery = { rung.append($0) }

    began = Date()
    let id = try XCTUnwrap(chat.groups.start(
      words, members: [AgentId.opencode.rawValue, AgentId.claude.rawValue], workingDirectory: folder))
    var said = ""
    var asked: Set<String> = []
    var hasAskedMeanwhile = false
    while Date().timeIntervalSince(began) < 480 {
      try await Task.sleep(for: .milliseconds(200))
      guard let group = chat.groups.group(id) else { return XCTFail("the group is gone") }
      let run = group.run
      let parts = run?.current.map { "\($0.id) \($0.to) \($0.title): \($0.state.rawValue)" }.joined(separator: " | ") ?? ""
      let now = "\(run?.phase.rawValue ?? "-") round \(run?.round ?? 0)  \(parts)"
      if now != said { said = now; note(now) }
      for conversation in store.conversations {
        guard let open = store.transcript(id: conversation.id).openInteraction, asked.insert(open.id).inserted else { continue }
        let card = chat.cards.card(for: open, in: conversation.id)
        let detail = card?.detail ?? card?.prompt ?? ""
        let command = detail.split(separator: "\n").last.map(String.init) ?? ""
        let isSafe = ["python3 -m unittest", "python3 -B -m unittest", "ls", "cat ", "git diff", "git status"]
          .contains(where: command.hasPrefix) && !command.contains("rm ")
        let isForPerson = chat.preview(for: id)?.question?.requestID == open.id
        note("ASKS person=\(isForPerson) \(conversation.providerID) helper=\(conversation.isGroupHelper) \(isSafe ? "allowed" : "refused"): \(detail.prefix(200))")
        guard case .permission = open.kind else { continue }
        await engine.reply(permissionID: open.id, in: conversation.id, decision: isSafe ? .once : .reject)
      }
      if run?.phase == .working, !hasAskedMeanwhile, run?.working.isEmpty == false {
        hasAskedMeanwhile = true
        XCTAssertTrue(chat.sendFollowUp("Як справи? Одним реченням.", to: id))
      }
      if let run, !run.isLive { break }
    }

    let run = try XCTUnwrap(chat.groups.group(id)?.run)
    for part in run.parts {
      let time = part.endedAt.flatMap { end in part.startedAt.map { end.timeIntervalSince($0) } } ?? 0
      note("PART \(part.round).\(part.id) \(part.to) \(part.state.rawValue) \(Int(time)) s files=\(part.files) after=\(part.after) strayed=\(part.strayed)\n\(part.report.prefix(400))")
    }
    for message in chat.preview(for: id)?.messages ?? [] {
      let steps = message.parts.compactMap { part -> String? in
        guard case let .activity(step) = part else { return nil }
        return "[\(step.summary ?? step.name) +\(step.subagentDiffs.reduce(0) { $0 + $1.added })]"
      }
      note("\(message.role): \(steps.joined()) \(message.plainText.prefix(500))")
    }
    note("banners: \(rung.map { "\($0.event) \($0.conversationID == id)" }), listed: \(store.orderedConversations.count) of \(store.conversations.count)")
    for helper in chat.groups.group(id)?.helpers.values.map({ $0 }) ?? [] {
      for case let .activity(step) in store.transcript(id: helper).messages.flatMap(\.parts) {
        note("STEP \(step.name) \(step.kind.map { "\($0)" } ?? "-") \(step.state) files=\(step.files.map { ($0 as NSString).lastPathComponent }) "
          + "diff=\(step.diff.map { "+\($0.added)" } ?? "nil") fileDiffs=\(step.fileDiffs?.count ?? 0) \((step.input ?? "").prefix(70).replacingOccurrences(of: "\n", with: "⏎"))")
      }
    }
    let changes = TurnChanges(id: "live", messages: chat.preview(for: id)?.messages ?? [])
    note("FILES \(changes?.files.map { ($0.path as NSString).lastPathComponent } ?? []) +\(changes?.added ?? 0) −\(changes?.removed ?? 0)")
    XCTAssertEqual(run.phase, .done)
    XCTAssertEqual(rung.filter { $0.event == .finished }.map(\.conversationID), [id])
  }

  func testTwoRealAgentsEachDoTheirOwnTaskAtOnce() async throws {
    guard let folder = ProcessInfo.processInfo.environment["BOLTTY_LIVE_TASKS"] else {
      throw XCTSkip("set TEST_RUNNER_BOLTTY_LIVE_TASKS=<project folder> to spend three short turns")
    }
    let openCode = OpenCodeClient()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("boltty-tasks-live-\(UUID().uuidString)")
    let store = ConversationStore(persistence: ConversationPersistence(root: root))
    let engine = ConversationEngine(store: store, registry: AgentRegistry(clients: [openCode, ClaudeCodeClient()]))
    engine.start()
    addTeardownBlock {
      await engine.shutdown()
      try? FileManager.default.removeItem(at: root)
    }
    await engine.refreshAvailability()
    var free: ModelSelection?
    for _ in 0..<20 where free == nil {
      let listed = try await openCode.availableModels().map(\.selection).filter { $0.modelID.hasSuffix("-free") }
      free = listed.first { $0.modelID.contains("deepseek") } ?? listed.first
      try await Task.sleep(for: .milliseconds(500))
    }
    let model = try XCTUnwrap(free, "no free model")
    let chat = ChatWorkspaceCoordinator(store: store, engine: engine)
    chat.agentPreferences = { provider in
      var preferences = AgentPreferences()
      if provider == AgentId.opencode.rawValue { preferences.model = "\(model.providerID)/\(model.modelID)" }
      if provider == AgentId.claude.rawValue { preferences.permissionMode = "acceptEdits" }
      return preferences
    }
    began = Date()
    let id = try XCTUnwrap(chat.openGroup(workingDirectory: folder))
    func give(_ words: String) { XCTAssertTrue(chat.giveErrands(words, words: words, pictures: [], steering: false, in: id)) }
    var asked: Set<String> = []
    func settle() async throws {
      var said = ""
      while Date().timeIntervalSince(began) < 90, chat.groups.group(id)?.isAtWork == true {
        try await Task.sleep(for: .milliseconds(200))
        let room = chat.preview(for: id)?.group
        let now = room?.members.map { "\($0.agent.rawValue) \($0.mood) \($0.line)" }.joined(separator: " | ") ?? ""
        if now != said { said = now; note(now) }
        for conversation in store.conversations {
          guard let open = store.transcript(id: conversation.id).openInteraction, asked.insert(open.id).inserted else { continue }
          let card = chat.cards.card(for: open, in: conversation.id)
          note("ASKS \(conversation.providerID) in \(conversation.permissionMode ?? "-"): \(card?.prompt ?? "") \((card?.detail ?? "").prefix(200))")
          let isOurs = card?.detail?.contains(folder) == true
          await engine.reply(permissionID: open.id, in: conversation.id, decision: isOurs ? .once : .reject)
        }
      }
    }
    give("@Claude write hello.txt with the one word Hello, with your Write tool, not the shell. @OpenCode write bye.txt with the one word Bye.")
    try await settle()
    give("@Claude in one short sentence: which file did OpenCode write, and what is in it? Do not open any file.")
    try await settle()
    for message in chat.preview(for: id)?.messages ?? [] where !message.plainText.isEmpty {
      note("\(message.role) \(message.member ?? "-"): \(message.plainText)")
    }
    XCTAssertEqual(chat.groups.group(id)?.jobs.map(\.state), [.done, .done, .done])
    XCTAssertTrue(FileManager.default.fileExists(atPath: folder + "/hello.txt"))
    XCTAssertTrue(FileManager.default.fileExists(atPath: folder + "/bye.txt"))
    XCTAssertTrue(chat.preview(for: id)?.messages.last?.plainText.localizedCaseInsensitiveContains("bye.txt") == true)
  }
}
