import Foundation
import SQLite3
import XCTest
@testable import Boltty

@MainActor
final class GrokHistoryTests: XCTestCase {
  private var root: URL!

  override func setUp() async throws {
    root = FileManager.default.temporaryDirectory
      .appendingPathComponent("boltty-grok-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let root = root!
    addTeardownBlock { try? FileManager.default.removeItem(at: root) }
  }

  private var sessions: URL { root.appendingPathComponent("sessions") }
  private var host: URL { root.appendingPathComponent("agent-host/sessions") }

  private func writeHostSession(id: String, records: [String], title: String?, cwd: String) throws {
    let folder = host.appendingPathComponent(id)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var meta: [String: Any] = ["schemaVersion": 1, "sessionId": id, "workspacePaths": [cwd]]
    if let title { meta["title"] = title }
    try JSONSerialization.data(withJSONObject: meta).write(to: folder.appendingPathComponent("meta.json"))

    var handle: OpaquePointer?
    XCTAssertEqual(sqlite3_open(folder.appendingPathComponent("session.sqlite").path, &handle), SQLITE_OK)
    defer { sqlite3_close(handle) }
    sqlite3_exec(handle, "CREATE TABLE ItemTable (key TEXT UNIQUE ON CONFLICT REPLACE, value BLOB);"
      + "CREATE TABLE cursorDiskKV (key TEXT UNIQUE ON CONFLICT REPLACE, value BLOB);", nil, nil, nil)
    func put(_ table: String, _ key: String, _ value: Data) {
      var statement: OpaquePointer?
      sqlite3_prepare_v2(handle, "INSERT INTO \(table) (key, value) VALUES (?1, ?2)", -1, &statement, nil)
      let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
      sqlite3_bind_text(statement, 1, key, -1, transient)
      _ = value.withUnsafeBytes { sqlite3_bind_blob(statement, 2, $0.baseAddress, Int32(value.count), transient) }
      XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
      sqlite3_finalize(statement)
    }
    func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
    var tree = Data()
    for (index, record) in records.enumerated() {
      let hash = (0..<32).map { UInt8(($0 * 7 + index * 13) & 0xFF) }
      put("cursorDiskKV", "agentKv:blob:" + hex(hash), Data(record.utf8))
      tree.append(contentsOf: [0x0A, 0x20] + hash)
    }
    tree.append(contentsOf: [0x52, 0x02, 0x10, 0x02])
    let root = (0..<32).map { _ in UInt8(0xAB) }
    put("cursorDiskKV", "agentKv:blob:" + hex(root), tree)
    put("ItemTable", "agentHost:sessionManifest", Data(#"{"sessionId":"\#(id)","latestRootBlobIdHex":"\#(hex(root))"}"#.utf8))
  }

  private static let hostRecords = [
    #"{"role":"system","content":"You are an AI coding assistant, powered by Grok 4.7."}"#,
    #"{"role":"user","content":"<user_info>\nOS Version: darwin 27.2.0\n</user_info>"}"#,
    #"{"role":"user","content":[{"type":"text","text":"<timestamp>Tuesday, Dec 8, 2026, 5:19 PM (UTC+2)</timestamp>\n<user_query>\nRun `echo probe` and write note.txt\n</user_query>"}]}"#,
    #"{"role":"assistant","content":[{"type":"reasoning","text":"","signature":"x"},{"type":"text","text":"I'll run it."},{"type":"tool-call","toolCallId":"call-1\nfc_1","toolName":"Shell","args":{"command":"echo probe","description":"Echo"}},{"type":"tool-call","toolCallId":"call-2\nfc_2","toolName":"Write","args":{"path":"/Users/me/work/note.txt","contents":"hi"}}]}"#,
    #"{"role":"tool","content":[{"type":"tool-result","toolCallId":"call-1\nfc_1","toolName":"Shell","result":"exit: 0\nprobe\n"}],"providerOptions":{"cursor":{"highLevelToolCallResult":{"outputDigest":{"success":{"command":"echo probe","interleavedOutput":"probe\n"}},"isError":false}}}}"#,
    #"{"role":"tool","content":[{"type":"tool-result","toolCallId":"call-2\nfc_2","toolName":"Write","result":"The file /Users/me/work/note.txt has been created."}]}"#,
    #"{"role":"assistant","content":[{"type":"text","text":"done"}]}"#,
    #"{"role":"user","content":[{"type":"text","text":"<system_reminder>\nThis session was reopened.\n</system_reminder>"},{"type":"text","text":"<timestamp>Tuesday, Dec 8, 2026, 5:22 PM (UTC+2)</timestamp>\n<user_query>\nfetch example.com\n</user_query>"}]}"#,
    #"{"role":"assistant","content":[{"type":"tool-call","toolCallId":"call-3","toolName":"CallDynamicTool","args":{"namespace":"cursor","toolName":"WebFetch","arguments":{"url":"https://example.com"}}}]}"#,
    #"{"role":"tool","content":[{"type":"tool-result","toolCallId":"call-3","toolName":"CallDynamicTool","result":"Example Domain"}]}"#,
    #"{"role":"assistant","content":[{"type":"text","text":"It is an example page."}]}"#,
  ]

  func testGrokTwosRecordIsReadFromItsStore() async throws {
    try writeHostSession(id: "two", records: Self.hostRecords, title: "Echo probe", cwd: "/Users/me/work")

    let snapshot = try await client().loadSession(id: "two")

    XCTAssertEqual(snapshot.messages.map(\.plainText), [
      "Run `echo probe` and write note.txt", "I'll run it.", "done", "fetch example.com", "", "It is an example page.",
    ])
    XCTAssertEqual(snapshot.info.title, "Echo probe")
    XCTAssertEqual(snapshot.info.directory, "/Users/me/work")
    XCTAssertEqual(snapshot.messages[0].createdAt, Date(timeIntervalSince1970: 1_796_743_140))
    let work = snapshot.messages.flatMap(\.parts).compactMap { part -> AgentActivity? in
      if case let .activity(activity) = part { return activity }
      return nil
    }
    XCTAssertEqual(work.map(\.name), ["run_terminal_command", "write", "web_fetch"], "named as the stream names them")
    XCTAssertEqual(work[0].exitCode, 0)
    XCTAssertEqual(work[0].detail, "probe")
    XCTAssertEqual(work[0].input, "echo probe")
    XCTAssertNotNil(work[1].diff)
    XCTAssertEqual(work[1].files, ["/Users/me/work/note.txt"])
    XCTAssertEqual(work[2].input, "https://example.com")
  }

  func testAStampIsReadInItsOwnOffsetAcrossNoonAndMidnight() {
    XCTAssertEqual(
      GrokSessionRecord.date(fromStamp: "Tuesday, Dec 8, 2026, 5:19 PM (UTC+2)"),
      Date(timeIntervalSince1970: 1_796_743_140))
    XCTAssertEqual(
      GrokSessionRecord.date(fromStamp: "Wednesday, Dec 9, 2026, 12:05 AM (UTC-5:30)"),
      Date(timeIntervalSince1970: 1_796_794_500))
    XCTAssertEqual(
      GrokSessionRecord.date(fromStamp: "Wednesday, Dec 9, 2026, 12:05 PM (UTC)"),
      Date(timeIntervalSince1970: 1_796_817_900))
    XCTAssertNil(GrokSessionRecord.date(fromStamp: "Wednesday, Dec 9, 2026, 13:05 PM (UTC)"))
  }

  func testGrokTwosRecordComesBeforeAnOlderCopyOfTheSameChat() throws {
    try writeSession(id: "both", history: [#"{"type":"assistant","content":"old"}"#])
    try writeHostSession(id: "both", records: [#"{"role":"assistant","content":[{"type":"text","text":"new"}]}"#], title: nil, cwd: "/Users/me/work")

    let record = try XCTUnwrap(GrokChatHistoryTranscript.transcript(sessionID: "both", in: sessions, host: host))

    XCTAssertEqual(record.messages.map(\.plainText), ["new"])
  }

  @discardableResult
  private func writeSession(id: String, history: [String]?) throws -> URL {
    let directory = sessions.appendingPathComponent("%2FUsers%2Fme%2Fwork")
      .appendingPathComponent(id)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let summary = #"{"info":{"id":"\#(id)","cwd":"/Users/me/work"},"num_messages":2,"session_summary":"Tray","last_active_at":"2026-09-22T10:00:00.000000Z"}"#
    try summary.write(to: directory.appendingPathComponent("summary.json"), atomically: true, encoding: .utf8)
    if let history {
      try (history.joined(separator: "\n") + "\n").write(
        to: directory.appendingPathComponent("chat_history.jsonl"), atomically: true, encoding: .utf8
      )
    }
    return directory
  }

  private func client(executable: String = "/nonexistent/grok") -> ACPClient {
    let sessions = sessions
    var agent = ACPAgent.grok
    let host = host
    agent.history = { try GrokChatHistoryTranscript.transcript(sessionID: $0, in: sessions, host: host) }
    return ACPClient(agent: agent, executable: executable)
  }

  func testReadingASessionComesFromItsHistoryAndNeverStartsTheAgent() async throws {
    try writeSession(id: "chat", history: [
      #"{"type":"user","content":[{"type":"text","text":"<user_query>\nwhy is the tray blank\n</user_query>"}]}"#,
      #"{"type":"assistant","content":"Looking now."}"#,
    ])

    let snapshot = try await client().loadSession(id: "chat")

    XCTAssertEqual(snapshot.messages.map(\.plainText), ["why is the tray blank", "Looking now."])
    XCTAssertEqual(snapshot.info.directory, "/Users/me/work")
    XCTAssertEqual(snapshot.info.title, "Tray")
  }

  func testASessionThatHasNotTakenATurnIsEmptyRatherThanMissing() async throws {
    try writeSession(id: "fresh", history: nil)

    let snapshot = try await client().loadSession(id: "fresh")

    XCTAssertEqual(snapshot.messages, [])
  }

  func testASessionWithNoDirectoryAndNothingRunningHereIsNotFound() async throws {
    do {
      _ = try await client().loadSession(id: "nowhere")
      XCTFail("there is nothing to read")
    } catch {
      XCTAssertEqual(error as? AgentClientError, .sessionNotFound)
    }
  }

  func testAnUnreadableHistoryIsATransportFailureNotADeletion() async throws {
    let directory = try writeSession(id: "locked", history: [#"{"type":"assistant","content":"x"}"#])
    let history = directory.appendingPathComponent("chat_history.jsonl")
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: history.path)
    addTeardownBlock {
      try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: history.path)
    }

    do {
      _ = try await client().loadSession(id: "locked")
      XCTFail("an unreadable history must not come back as a transcript")
    } catch let error as AgentClientError {
      guard case .transport = error else { return XCTFail("expected transport, got \(error)") }
    }
  }

  private func fixtureAgent(_ source: String = fixture) throws -> String {
    let script = root.appendingPathComponent("grok-fixture")
    try source.write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    return script.path
  }

  private func requests() throws -> [String] {
    let log = root.appendingPathComponent("requests")
    guard FileManager.default.fileExists(atPath: log.path) else { return [] }
    return try String(contentsOf: log, encoding: .utf8)
      .split(separator: "\n")
      .compactMap { JSONObject(line: String($0))?.string("method") }
  }

  func testSendingIntoASessionFromElsewhereLoadsItAndTheReplayIsNotTheReply() async throws {
    let client = ACPClient(agent: .grok, executable: try fixtureAgent())
    addTeardownBlock { await client.shutdown() }
    let events = client.events()
    let received = Task { () -> [String] in
      var deltas: [String] = []
      for await envelope in events {
        if case let .partDelta(_, _, _, _, delta) = envelope.event { deltas.append(delta) }
        if case .executionStateChanged(_, .idle) = envelope.event { break }
      }
      return deltas
    }

    try await client.send(messageID: "msg_1", text: "ping", attachments: [], to: "elsewhere")
    let deltas = await received.value

    XCTAssertEqual(try requests().filter { $0.hasPrefix("session/") },
                   ["session/load", "session/prompt"])
    XCTAssertEqual(deltas, ["pong"], "the replayed history is not this turn's reply")
  }

  func testASessionTheAgentHasLostIsNotFoundSoTheEngineCanStartAnew() async throws {
    let client = ACPClient(agent: .grok, executable: try fixtureAgent())
    addTeardownBlock { await client.shutdown() }

    do {
      try await client.send(messageID: "msg_1", text: "ping", attachments: [], to: "lost")
      XCTFail("a session the agent cannot load must not accept a turn")
    } catch {
      XCTAssertEqual(error as? AgentClientError, .sessionNotFound)
    }
    XCTAssertFalse(try requests().contains("session/prompt"))
  }

  func testConcurrentFirstCallsStartOneAgent() async throws {
    let client = ACPClient(agent: .grok, executable: try fixtureAgent())
    addTeardownBlock { await client.shutdown() }

    async let first = client.usageLimits()
    async let second = client.usageLimits()
    async let third = try? client.availableModels()
    _ = await (first, second, third)

    XCTAssertEqual(try requests().filter { $0 == "initialize" }.count, 1)
  }

  func testUsageLimitsReadsGrok2CLIWithoutStartingACP() async throws {
    let script = #"""
      #!/usr/bin/env python3
      import json, sys
      if sys.argv[1:] == ['usage', '--json']:
          print(json.dumps({'status': 'ok', 'plan': 'SuperGrok', 'usedPercent': 17,
                            'resetsAt': '2026-10-01T15:27:03Z',
                            'period': {'start': '2026-09-24T15:27:03Z', 'end': '2026-10-01T15:27:03Z'}}))
          sys.exit(0)
      sys.exit(1)
      """#
    let client = ACPClient(agent: .grok, executable: try fixtureAgent(script))
    addTeardownBlock { await client.shutdown() }

    let read = await client.usageLimits()
    let usage = try XCTUnwrap(read)

    XCTAssertEqual(usage.windows.map(\.kind), [.weekly])
    XCTAssertEqual(usage.pressing?.usedPercent, 17)
    XCTAssertTrue(try requests().isEmpty)
  }

  func testUsageLimitsDoesNotStartACPWhenGrok2ReportsError() async throws {
    let script = #"""
      #!/usr/bin/env python3
      import json, sys
      if sys.argv[1:] == ['usage', '--json']:
          print(json.dumps({'status': 'error', 'usedPercent': 5, 'plan': 'Free'}))
          sys.exit(0)
      sys.exit(1)
      """#
    let client = ACPClient(agent: .grok, executable: try fixtureAgent(script))
    addTeardownBlock { await client.shutdown() }

    let usage = await client.usageLimits()

    XCTAssertNil(usage)
    XCTAssertTrue(try requests().isEmpty)
  }

  func testUsageLimitsFallsBackToBillingWhenUsageCommandIsUnsupported() async throws {
    let client = ACPClient(agent: .grok, executable: try fixtureAgent())
    addTeardownBlock { await client.shutdown() }

    let read = await client.usageLimits()
    let usage = try XCTUnwrap(read)

    XCTAssertEqual(usage.windows.map(\.kind), [.weekly])
    XCTAssertEqual(usage.pressing?.usedPercent, 30)
    XCTAssertEqual(try requests(), ["initialize", "_x.ai/billing"])
  }

  private static let fixture = #"""
    #!/usr/bin/env python3
    import json, os, sys
    if sys.argv[1:] == ['usage', '--json']:
        sys.stderr.write("Error: `grok usage` can't show your plan's usage here yet.\n")
        sys.exit(1)
    root = os.path.dirname(os.path.abspath(__file__))
    known = set()
    def say(obj):
        print(json.dumps(obj), flush=True)
    def update(sid, text):
        say({'jsonrpc': '2.0', 'method': 'session/update', 'params': {'sessionId': sid,
             'update': {'sessionUpdate': 'agent_message_chunk', 'content': {'type': 'text', 'text': text}}}})
    for line in sys.stdin:
        request = json.loads(line)
        with open(os.path.join(root, 'requests'), 'a') as log:
            log.write(json.dumps(request) + '\n')
        if 'id' not in request:
            continue
        method, params = request['method'], request.get('params', {})
        sid = params.get('sessionId')
        if method == 'session/load':
            if sid == 'lost':
                say({'id': request['id'], 'error': {'code': -32602, 'message': 'session not found'}})
                continue
            if 'cwd' not in params:
                say({'id': request['id'], 'error': {'code': -32602, 'message': 'missing field `cwd`'}})
                continue
            # ACP replays the history before it answers.
            update(sid, 'OLD HISTORY')
            known.add(sid)
            say({'id': request['id'], 'result': {}})
        elif method == 'session/prompt':
            if sid not in known:
                say({'id': request['id'], 'error': {'code': -32602, 'message': 'unknown session'}})
                continue
            update(sid, 'pong')
            say({'id': request['id'], 'result': {'stopReason': 'end_turn'}})
        elif method == '_x.ai/billing':
            say({'id': request['id'], 'result': {
                'config': {'creditUsagePercent': 30.0, 'currentPeriod': {
                    'start': '2026-12-03T15:27:03.926825+00:00',
                    'end': '2026-12-10T15:27:03.926825+00:00'}}}})
        else:
            say({'id': request['id'], 'result': {'protocolVersion': 1,
                 'agentCapabilities': {'loadSession': True}}})
    """#
}

final class ACPPromptBlockTests: XCTestCase {
  func testAPictureGoesAsItsBytesAndAFileAsItsPath() throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("boltty-acp-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
    let picture = folder.appendingPathComponent("image1.png")
    try Data([0x89, 0x50, 0x4E, 0x47]).write(to: picture)
    let notes = folder.appendingPathComponent("notes.txt")
    try Data("hi".utf8).write(to: notes)

    let blocks = ACPClient.promptBlocks(text: "What is this?", attachments: [
      OutgoingAttachment(url: picture, displayName: "image1.png", mimeType: "image/png"),
      OutgoingAttachment(url: notes, displayName: "notes.txt", mimeType: nil),
    ])

    XCTAssertEqual(blocks.count, 3)
    XCTAssertEqual(blocks[0]["text"] as? String, "What is this?")
    XCTAssertEqual(blocks[1]["type"] as? String, "image")
    XCTAssertEqual(blocks[1]["mimeType"] as? String, "image/png")
    XCTAssertEqual(blocks[1]["data"] as? String, Data([0x89, 0x50, 0x4E, 0x47]).base64EncodedString())
    XCTAssertEqual(blocks[2]["text"] as? String, "Attached file: \(notes.path)")
  }
}

@MainActor
final class GrokPlanTests: XCTestCase {
  private var root: URL!

  override func setUp() async throws {
    root = FileManager.default.temporaryDirectory
      .appendingPathComponent("boltty-grok-plan-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let root = root!
    addTeardownBlock { try? FileManager.default.removeItem(at: root) }
  }

  private static let plan = "# Rename the tray\n\n1. Rename it.\n2. Test it."

  private func client(resolving: Bool = true) throws -> ACPClient {
    let script = root.appendingPathComponent("grok-fixture")
    try Self.fixture.write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    var agent = ACPAgent.grok
    agent.history = nil
    let client = ACPClient(agent: agent, executable: script.path)
    if resolving {
      let conversation = UUID()
      client.setConversationResolver { _ in conversation }
    }
    addTeardownBlock { await client.shutdown() }
    return client
  }

  private func responses() throws -> [Int: JSONObject] {
    let text = (try? String(contentsOf: root.appendingPathComponent("responses"), encoding: .utf8)) ?? ""
    var byID: [Int: JSONObject] = [:]
    for line in text.split(separator: "\n") {
      guard let frame = JSONObject(line: String(line)), let id = frame.int("id") else { continue }
      byID[id] = frame
    }
    return byID
  }

  private func turn(
    _ client: ACPClient,
    prompt: String = "plan it",
    answer: ((PendingInteraction) async throws -> Void)? = nil
  ) async throws -> [AgentEvent] {
    let events = client.events()
    let received = Task { () -> [AgentEvent] in
      var seen: [AgentEvent] = []
      for await envelope in events {
        seen.append(envelope.event)
        if case let .interactionAsked(interaction) = envelope.event {
          try? await answer?(interaction)
        }
        if case .executionStateChanged(_, .idle) = envelope.event { break }
      }
      return seen
    }
    try await client.send(messageID: "msg_1", text: prompt, attachments: [], to: "ses_plan")
    return await received.value
  }

  func testThePlanIsAskedAndSentBackWithItsWords() async throws {
    let client = try client()
    let events = try await turn(client) { interaction in
      try await client.answerPlan(
        requestID: interaction.id, sessionID: interaction.remoteSessionID,
        decision: .cancelled, feedback: "  smaller steps ")
    }

    let asked = events.compactMap { event -> PendingInteraction? in
      if case let .interactionAsked(interaction) = event { return interaction }
      return nil
    }
    XCTAssertEqual(asked.count, 1)
    XCTAssertEqual(asked.first?.id, "call-1", "the card is addressed by the tool call")
    XCTAssertEqual(asked.first?.kind, .plan(PlanPrompt(markdown: Self.plan, toolCallID: "call-1", answers: [.approve, .requestChanges, .quit])))
    XCTAssertTrue(events.contains(.interactionResolved(
      sessionID: "ses_plan", requestID: "call-1", resolution: .plan(.cancelled))))

    let answer = try XCTUnwrap(try responses()[900]?.object("result"))
    XCTAssertEqual(answer.string("outcome"), "cancelled")
    XCTAssertEqual(answer.string("feedback"), "smaller steps")
  }

  func testThePlanIsTheTurnsTextAndNotAToolRow() async throws {
    let client = try client()
    let events = try await turn(client) { interaction in
      try await client.answerPlan(
        requestID: interaction.id, sessionID: interaction.remoteSessionID,
        decision: .approved, feedback: nil)
    }

    let activities = events.compactMap { event -> String? in
      if case let .partUpdated(_, _, .activity(activity)) = event { return activity.name }
      return nil
    }
    XCTAssertFalse(activities.contains("exit_plan_mode"), "the plan is not drawn twice")
    let planParts = events.compactMap { event -> String? in
      if case let .partUpdated(_, _, .text(text)) = event { return text.text }
      return nil
    }
    XCTAssertEqual(planParts, [Self.plan])
    let deltas = events.compactMap { event -> String? in
      if case let .partDelta(_, _, partID, _, delta) = event { return "\(partID): \(delta)" }
      return nil
    }
    XCTAssertEqual(deltas, ["msg_1-reply-text: Planning.", "msg_1-reply-text-1: Done."],
                   "what follows the plan is a part of its own, after it")

    let snapshot = try await client.loadSession(id: "ses_plan")
    let reply = try XCTUnwrap(snapshot.messages.first { $0.id == "msg_1-reply" })
    XCTAssertEqual(reply.parts.map(\.id), [
      "msg_1-reply-text", "msg_1-reply-plan-call-1", "msg_1-reply-text-1",
    ])
    XCTAssertEqual(try responses()[900]?.object("result")?.string("outcome"), "approved")
  }

  func testAnEmptyPlanIsStillAsked() async throws {
    let client = try client()
    let events = try await turn(client, prompt: "empty") { interaction in
      try await client.answerPlan(
        requestID: interaction.id, sessionID: interaction.remoteSessionID,
        decision: .abandoned, feedback: "ignored")
    }

    XCTAssertTrue(events.contains { event in
      if case let .interactionAsked(interaction) = event {
        return interaction.kind == .plan(PlanPrompt(markdown: "", toolCallID: "call-1", answers: [.approve, .requestChanges, .quit]))
      }
      return false
    })
    let answer = try XCTUnwrap(try responses()[900]?.object("result"))
    XCTAssertEqual(answer.string("outcome"), "abandoned")
    XCTAssertNil(answer.string("feedback"), "only a plan sent back carries words")
  }

  func testAPlanNoConversationOwnsIsAbandoned() async throws {
    let client = try client(resolving: false)
    let events = try await turn(client)

    XCTAssertFalse(events.contains { if case .interactionAsked = $0 { return true }; return false })
    XCTAssertEqual(try responses()[900]?.object("result")?.string("outcome"), "abandoned")
  }

  func testARequestBolttyDoesNotHaveIsStillMethodNotFound() async throws {
    let client = try client()
    _ = try await turn(client) { interaction in
      try await client.answerPlan(
        requestID: interaction.id, sessionID: interaction.remoteSessionID,
        decision: .approved, feedback: nil)
    }

    XCTAssertEqual(try responses()[901]?.object("error")?.int("code"), -32601)
  }

  func testAPlanAlreadyAnsweredIsGone() async throws {
    let client = try client()
    do {
      try await client.answerPlan(requestID: "call-1", sessionID: "ses_plan", decision: .approved, feedback: nil)
      XCTFail("there is no plan to answer")
    } catch {
      XCTAssertEqual(error as? AgentClientError, .requestGone)
    }
  }

  func testTheThreeAnswersOnTheWire() {
    XCTAssertEqual(ACPClient.planResult(.approved, feedback: "words") as NSDictionary,
                   ["outcome": "approved"])
    XCTAssertEqual(ACPClient.planResult(.cancelled, feedback: " tighter ") as NSDictionary,
                   ["outcome": "cancelled", "feedback": "tighter"])
    XCTAssertEqual(ACPClient.planResult(.cancelled, feedback: "  ") as NSDictionary,
                   ["outcome": "cancelled"])
    XCTAssertEqual(ACPClient.planResult(.abandoned, feedback: nil) as NSDictionary,
                   ["outcome": "abandoned"])
  }

  func testOtherAgentsHaveNoPlanToAnswer() async {
    do {
      try await CodexClient().answerPlan(requestID: "p", sessionID: "s", decision: .approved, feedback: nil)
      XCTFail("Codex never asks for a plan")
    } catch {
      XCTAssertEqual(error as? AgentClientError, .requestGone)
    }
  }

  private static let fixture = #"""
    #!/usr/bin/env python3
    import json, os, sys
    root = os.path.dirname(os.path.abspath(__file__))
    PLAN = '# Rename the tray\n\n1. Rename it.\n2. Test it.'
    def say(obj):
        print(json.dumps(obj), flush=True)
    def log(frame):
        with open(os.path.join(root, 'responses'), 'a') as out:
            out.write(json.dumps(frame) + '\n')
    def update(sid, body):
        say({'jsonrpc': '2.0', 'method': 'session/update',
             'params': {'sessionId': sid, 'update': body}})
    def chunk(sid, text):
        update(sid, {'sessionUpdate': 'agent_message_chunk', 'content': {'type': 'text', 'text': text}})
    def wait_for(rid):
        while True:
            line = sys.stdin.readline()
            if not line:
                sys.exit(0)
            frame = json.loads(line)
            if 'method' not in frame:
                log(frame)
                if frame.get('id') == rid:
                    return frame
    while True:
        line = sys.stdin.readline()
        if not line:
            break
        request = json.loads(line)
        if 'method' not in request:
            log(request)
            continue
        if 'id' not in request:
            continue
        method, params = request['method'], request.get('params', {})
        sid = params.get('sessionId')
        if method == 'session/prompt':
            text = params['prompt'][0]['text']
            chunk(sid, 'Planning.')
            update(sid, {'sessionUpdate': 'tool_call', 'toolCallId': 'call-1', 'title': 'exit_plan_mode',
                         'rawInput': {}, '_meta': {'x.ai/tool': {'name': 'exit_plan_mode', 'kind': 'exit_plan'}}})
            say({'jsonrpc': '2.0', 'id': 901, 'method': 'x.ai/not_a_thing', 'params': {'sessionId': sid}})
            wait_for(901)
            ask = {'sessionId': sid, 'toolCallId': 'call-1'}
            if text != 'empty':
                ask['planContent'] = PLAN
            say({'jsonrpc': '2.0', 'id': 900, 'method': 'x.ai/exit_plan_mode', 'params': ask})
            wait_for(900)
            update(sid, {'sessionUpdate': 'tool_call_update', 'toolCallId': 'call-1', 'status': 'completed'})
            chunk(sid, 'Done.')
            say({'jsonrpc': '2.0', 'id': request['id'], 'result': {'stopReason': 'end_turn'}})
        elif method == '_x.ai/billing':
            say({'id': request['id'], 'result': {
                'config': {'creditUsagePercent': 30.0, 'currentPeriod': {
                    'start': '2026-12-03T15:27:03.926825+00:00',
                    'end': '2026-12-10T15:27:03.926825+00:00'}}}})
        else:
            say({'jsonrpc': '2.0', 'id': request['id'], 'result': {'protocolVersion': 1,
                 'agentCapabilities': {'loadSession': True}}})
    """#
}

@MainActor
final class ACPRecordJoinTests: XCTestCase {
  private func said(_ id: String, _ role: ConversationMessage.Role, _ text: String, at seconds: TimeInterval) -> ConversationMessage {
    ConversationMessage(
      id: id, role: role, createdAt: Date(timeIntervalSince1970: seconds), completedAt: nil,
      parts: [.text(TextPart(id: id + "-text", kind: .text, text: text))])
  }

  func testARunningTurnIsTheLiveOneAndTheRecordStopsBeforeIt() {
    let record = [
      said("grok-1", .user, "first", at: 900), said("grok-2", .agent, "done", at: 900),
      said("grok-3", .user, "make  it\nsolid", at: 900), said("grok-4", .agent, "Low is hollow.", at: 900),
    ]
    let live = [
      said("msg", .user, "make it solid", at: 100), said("msg-reply", .agent, "Low is hollow. Filling it.", at: 101),
    ]
    let joined = ACPClient.record(record, joinedWith: live, running: "msg")
    XCTAssertEqual(joined.map(\.id), ["grok-1", "grok-2", "msg", "msg-reply"],
                   "the turn shows once, in the order it was asked")
  }

  func testAFinishedTurnIsTheRecordWithTheRequestAtItsOwnTime() {
    let record = [said("grok-3", .user, "make it solid", at: 900), said("grok-4", .agent, "Done.", at: 900)]
    let live = [said("msg", .user, "make it solid", at: 100), said("msg-reply", .agent, "Done.", at: 101)]
    let joined = ACPClient.record(record, joinedWith: live, running: nil)
    XCTAssertEqual(joined.map(\.id), ["grok-3", "grok-4"])
    XCTAssertEqual(joined[0].createdAt, Date(timeIntervalSince1970: 100), "sent then, not when the record was read")
  }

  func testARequestTheRecordHasNotWrittenYetIsNotLost() {
    let record = [said("grok-1", .user, "first", at: 900), said("grok-2", .agent, "done", at: 900)]
    let live = [said("msg", .user, "second", at: 100)]
    let joined = ACPClient.record(record, joinedWith: live, running: "msg")
    XCTAssertEqual(joined.map(\.id), ["grok-1", "grok-2", "msg"])
  }
}

@MainActor
final class CodexDirectiveTests: XCTestCase {
  func testTheInAppBrowsersClosingLineIsNotPartOfTheAnswer() {
    let text = """
    Found the difference.

    ::browser-complete{title="Inspected socket support geometry"}

    The variants are not made yet.
    """
    XCTAssertEqual(InjectedText.withoutCodexDirectives(text),
                   "Found the difference.\n\nThe variants are not made yet.")
    XCTAssertEqual(InjectedText.withoutCodexDirectives(#"::browser-complete{title="Stopped browser work"}"#), "")
  }

  func testWordsThatOnlyMentionADirectiveStay() {
    let text = "Codex closes it with `::browser-complete{}` on its own line."
    XCTAssertEqual(InjectedText.withoutCodexDirectives(text), text)
  }
}

final class GrokAccountsTests: XCTestCase {
  private var root: URL!
  private let cursor = FakeAgentClient()
  private let xai = FakeAgentClient()

  override func setUp() async throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent("grok-accounts-\(UUID().uuidString)")
    cursor.provider = .grok
    xai.provider = .grok
  }

  override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

  private func grok(_ defaults: UserDefaults, isUnified: Bool = true, isSignedIn: Bool = true) -> GrokAccounts {
    GrokAccounts(
      cursor: cursor, xai: xai, defaults: defaults, sessionsRoot: root,
      cursorIsSignedIn: { isSignedIn }, commandIsUnified: { isUnified }, update: {})
  }

  func testAChatStaysWithTheAccountItBeganOn() async throws {
    let defaults = isolatedDefaults()
    let grok = grok(defaults)
    grok.choose(account: GrokAccounts.xai)
    let session = try await grok.createSession(id: "a", options: AgentSessionOptions(directory: "/tmp"))
    XCTAssertEqual(xai.createdSessions.count, 1)

    grok.choose(account: GrokAccounts.cursor)
    try await grok.send(messageID: "m", text: "hi", attachments: [], to: session.id)
    XCTAssertEqual(xai.sentMessages.map(\.text), ["hi"])
    XCTAssertTrue(cursor.sentMessages.isEmpty)
  }

  func testAfterARelaunchTheRecordSaysWhoseChatItIs() throws {
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent("%2Ftmp/recorded"), withIntermediateDirectories: true)
    let grok = grok(isolatedDefaults())
    XCTAssertEqual(grok.account(of: "recorded"), GrokAccounts.xai)
    XCTAssertEqual(grok.account(of: "another"), GrokAccounts.cursor)
  }

  func testTheChoiceIsOfferedOnlyWhereTheCommandSpendsCursorsPlan() async {
    let defaults = isolatedDefaults()
    let earlier = await grok(defaults, isUnified: false).accounts()
    XCTAssertTrue(earlier.isEmpty)
    xai.availability = .notInstalled
    let accounts = await grok(defaults).accounts()
    XCTAssertEqual(accounts.map(\.id), [GrokAccounts.xai, GrokAccounts.cursor])
    XCTAssertEqual(accounts.map(\.state), [.notInstalled(GrokXAI.recipe), .ready])
    XCTAssertEqual(accounts.map(\.isChosen), [false, true])
  }

  func testOwnersAreReadOnceSoALaterRecordChangesNothing() async throws {
    let recorded = root.appendingPathComponent("%2Ftmp/recorded")
    try FileManager.default.createDirectory(at: recorded, withIntermediateDirectories: true)
    let grok = grok(isolatedDefaults())
    _ = await grok.probe()
    try FileManager.default.removeItem(at: recorded)
    XCTAssertEqual(grok.account(of: "recorded"), GrokAccounts.xai)
    XCTAssertEqual(grok.account(of: "another"), GrokAccounts.cursor)
  }

  func testASignedOutCursorSaysSoUnlessItAnswers() async {
    let signedOut = grok(isolatedDefaults(), isSignedIn: false)
    var accounts = await signedOut.accounts()
    XCTAssertEqual(accounts.last?.state, .signedOut(command: "grok login"))
    cursor.usage = AgentUsage(windows: [AgentUsageWindow(kind: .weekly, usedPercent: 10)])
    accounts = await signedOut.accounts()
    XCTAssertEqual(accounts.last?.state, .ready, "it answers for its plan, so someone is signed in")
  }

  @MainActor
  func testAChatKeepsItsOwnAccountsModelsLimitsAndRefusals() async throws {
    func option(_ id: String) -> AgentModelOption {
      AgentModelOption(selection: ModelSelection(providerID: "grok", modelID: id), isDefault: true)
    }
    (cursor.models, xai.models) = ([option("cursor-model")], [option("xai-model")])
    for client in [cursor, xai] { client.capabilities.formUnion([.modelSelection, .usageLimits]) }
    let reset = Date().addingTimeInterval(86_400)
    cursor.usage = AgentUsage(windows: [AgentUsageWindow(kind: .weekly, usedPercent: 10, resetsAt: reset)])
    xai.usage = AgentUsage(windows: [AgentUsageWindow(kind: .weekly, usedPercent: 60, resetsAt: reset)])
    let store = ConversationStore(persistence: ConversationPersistence(root: root.appendingPathComponent("store")))
    let engine = ConversationEngine(store: store, client: grok(isolatedDefaults()))
    await engine.refreshAvailability()
    let chat = store.createConversation(workingDirectory: NSHomeDirectory(), providerID: "grok").id
    await engine.send(text: "hi", in: chat)
    XCTAssertEqual(cursor.sentMessages.count, 1)

    await engine.choose(account: GrokAccounts.xai, for: .grok)
    XCTAssertEqual(engine.modelsByProvider["grok"]?.map(\.selection.modelID), ["xai-model"])
    XCTAssertEqual(engine.models(for: chat).map(\.selection.modelID), ["cursor-model"])
    XCTAssertEqual(engine.usageByProvider["grok"]?.pressing?.usedPercent, 60)
    XCTAssertEqual(engine.usage(for: chat)?.pressing?.usedPercent, 10)

    engine.routing.markSpent("grok", in: chat, until: nil)
    XCTAssertFalse(engine.routing.isSpent("grok"), "Cursor's refusal says nothing of xAI")
    await engine.choose(account: GrokAccounts.cursor, for: .grok)
    XCTAssertTrue(engine.routing.isSpent("grok"))
  }

  func testTheUnifiedGrokIsToldByItsVersion() {
    XCTAssertTrue(GrokXAI.isUnified(version: "grok 2.0.31 (6601fc1d2a9d, public 1.0.122) [unified]"))
    XCTAssertFalse(GrokXAI.isUnified(version: "grok 1.0.122 (d45bc0d81417) [stable]"))
    XCTAssertFalse(GrokXAI.isUnified(version: nil))
  }

  func testTheInstallerGetsAHomeOfItsOwnAndNoFolderToLinkInto() {
    let recipe = GrokXAI.recipe
    XCTAssertEqual(recipe.environment["HOME"], GrokXAI.root.path)
    XCTAssertEqual(recipe.environment["PATH"], "/usr/bin:/bin:/usr/sbin:/sbin")
  }

  func testTheXAIPlanIsNamed() {
    let usage = AgentUsage.grok(JSONObject([
      "config": [
        "creditUsagePercent": 4.0,
        "currentPeriod": ["start": "2026-12-24T15:27:03.926825+00:00", "end": "2026-12-31T15:27:03.926825+00:00"],
      ], "subscription_tier": "X Premium",
    ]))
    XCTAssertEqual(usage?.plan, "X Premium")
    XCTAssertEqual(usage?.windows.first?.kind, .weekly)
    XCTAssertEqual(usage?.windows.first?.usedPercent, 4)
  }
}
