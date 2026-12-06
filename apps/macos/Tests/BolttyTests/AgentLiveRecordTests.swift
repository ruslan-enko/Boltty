import XCTest
@testable import Boltty

final class AgentLiveRecordTests: XCTestCase {
  private var root: URL!
  private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")

  override func setUp() async throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  }

  override func tearDown() async throws {
    try? FileManager.default.removeItem(at: root)
  }

  func testOpenCodeShowsLiveWhatItsRecordReadsBack() throws {
    let data = try Data(contentsOf: fixtures.appendingPathComponent("opencode-commands.json"))
    let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var live: [ConversationMessage] = []
    for event in fixture["events"] as? [[String: Any]] ?? [] {
      let frame = try JSONDecoder().decode(
        OpenCodeDTO.EventFrame.self, from: JSONSerialization.data(withJSONObject: event))
      for domain in OpenCodeClient.domainEvents(from: frame, resolver: nil) {
        guard case let .partUpdated(_, messageID, part) = domain else { continue }
        Self.change(&live, messageID) { $0.upsert(part) }
      }
    }
    let page = try JSONDecoder().decode(
      OpenCodeDTO.ListEnvelope<OpenCodeDTO.Message>.self,
      from: JSONSerialization.data(withJSONObject: fixture["messages"] as Any))
    let record = page.data.compactMap(OpenCodeMapper.message(from:)).sorted { $0.createdAt < $1.createdAt }

    let rows = Self.rows(live)
    XCTAssertEqual(rows, Self.rows(record))
    XCTAssertEqual(rows.map(\.input), ["for i in 1 2 3 4 5; do echo line $i; sleep 1; done", "ls /no/such/dir", "seq 1 3000"])
    XCTAssertEqual(rows.map(\.exit), [0, 1, 0])
    XCTAssertEqual(rows.map(\.kind), [.command, .command, .command])
  }

  func testACutOpenCodeOutputSaysWhereTheWholeOfItIs() {
    let shown = "1\n2\n\n[lines 1001-2000 of 3000 cut (5 KB); full output saved to /tmp/x/sh_1.out]\n2001"
    XCTAssertEqual(OpenCodeMapper.savedOutputPath(in: shown), "/tmp/x/sh_1.out")
    XCTAssertEqual(OpenCodeMapper.output(["ls: no such dir\n", "Exit code: 1"], exit: 1), "ls: no such dir\n")
  }

  func testGrokShowsLiveWhatItsRecordReadsBack() async throws {
    let live = try await acpMessages(
      agent: .grok, replaying: "grok-commands.jsonl")
    let record = GrokChatHistoryTranscript.read(
      at: fixtures.appendingPathComponent("grok-commands/chat_history.jsonl"))

    let rows = Self.rows(live)
    XCTAssertEqual(rows, Self.rows(record))
    XCTAssertEqual(rows.map(\.name), ["run_terminal_command", "run_terminal_command", "run_terminal_command"])
    XCTAssertEqual(rows.map(\.exit), [0, 1, 0])
    XCTAssertEqual(rows.first?.output, "line 1")
  }

  func testAntigravityShowsLiveWhatItsRecordReadsBack() async throws {
    let live = try await acpMessages(
      agent: .antigravity(transcriptRoot: root, skipsPermissions: false), replaying: "antigravity-commands.jsonl")
    let record = try AntigravityTranscript.read(at: fixtures.appendingPathComponent("antigravity-commands.db"))

    let rows = Self.rows(live)
    XCTAssertEqual(Array(rows.prefix(2)), Array(Self.rows(record).prefix(2)))
    XCTAssertEqual(rows.map(\.name), ["run_command", "run_command", "run_command"])
    XCTAssertEqual(rows.map(\.exit), [0, 1, 0])
    XCTAssertEqual(rows.map(\.summary), ["Print numbered lines with sleep", "List nonexistent directory", "Print sequence 1 to 3000"])
    XCTAssertFalse(record.contains { $0.failure != nil }, "a 503 the turn went on from was a retry")
  }

  func testCodexShowsASubagentLiveAsItsRecordReadsBack() async throws {
    let script = try replayer("codex-subagent.jsonl")
    let home = fixtures.appendingPathComponent("codex-subagent")
    let client = CodexClient(executable: script.path, codexHome: home)
    let live = try await messages(of: client)
    let record = try XCTUnwrap(CodexRolloutTranscript.transcript(
      threadID: "01a24c0b-6dcb-7501-9cb7-6759e0dcf4c2", codexHome: home)).messages

    let agents = { (messages: [ConversationMessage]) in
      messages.flatMap(\.parts).compactMap { part -> AgentActivity? in
        guard case let .activity(activity) = part, activity.kind == .agent else { return nil }
        return activity
      }
    }
    let shown = try XCTUnwrap(agents(live).first)
    XCTAssertEqual(agents(live).count, 1, "one row for the subagent, none for spawning or waiting")
    XCTAssertEqual(agents(record).map(\.subagent), [shown.subagent])
    XCTAssertEqual(agents(record).map(\.summary), [shown.summary])
    XCTAssertEqual(shown.summary, "read notes")
    XCTAssertEqual(shown.state, .completed)
    XCTAssertEqual(shown.subagent?.steps.count, 1)
    XCTAssertEqual(shown.subagent?.result, "`notes.txt` contains:\nalpha\nbeta")
    XCTAssertFalse(Self.rows(record).contains { $0.name.contains("agent") && $0.kind != .agent })
    XCTAssertTrue(live.map(\.plainText).joined().hasSuffix("`notes.txt` contains `alpha` and `beta`."))
  }

  private struct Row: Equatable {
    let call: String
    let name: String
    let kind: AgentActivity.Kind?
    let input: String?
    let summary: String?
    let exit: Int?
    let state: AgentActivity.State
    let output: String?
  }

  private static func rows(_ messages: [ConversationMessage]) -> [Row] {
    messages.flatMap(\.parts).compactMap { part in
      guard case let .activity(activity) = part else { return nil }
      let call = activity.id.range(of: "call").map { String(activity.id[$0.lowerBound...]) } ?? activity.id
      let output = activity.detail.flatMap { detail in
        TerminalText.clean(detail).split(whereSeparator: \.isNewline)
          .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
      }
      return Row(
        call: call, name: activity.name, kind: activity.kind, input: activity.input, summary: activity.summary,
        exit: activity.exitCode, state: activity.state, output: output)
    }
  }

  private static func change(_ messages: inout [ConversationMessage], _ id: String, _ body: (inout ConversationMessage) -> Void) {
    if let index = messages.firstIndex(where: { $0.id == id }) {
      body(&messages[index])
    } else {
      var message = ConversationMessage(id: id, role: .agent, createdAt: Date())
      body(&message)
      messages.append(message)
    }
  }

  private func replayer(_ recording: String) throws -> URL {
    let script = root.appendingPathComponent("agent")
    try """
      #!/bin/sh
      BOLTTY_REPLAY_GAP=0.02 BOLTTY_REPLAY='\(fixtures.appendingPathComponent(recording).path)' \\
        exec /usr/bin/python3 '\(fixtures.appendingPathComponent("replay-cli.py").path)' "$@"
      """.write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    return script
  }

  private func acpMessages(agent: ACPAgent, replaying recording: String) async throws -> [ConversationMessage] {
    try await messages(of: ACPClient(agent: agent, executable: replayer(recording).path))
  }

  private func messages(of client: some AgentClient) async throws -> [ConversationMessage] {
    let events = client.events()
    let session = try await client.createSession(
      id: client.makeSessionID(), options: AgentSessionOptions(directory: root.path))
    try await client.send(messageID: "m1", text: "go", attachments: [], to: session.id)

    let collect = Task { () -> [ConversationMessage] in
      var messages: [ConversationMessage] = []
      for await envelope in events where envelope.event.sessionID == session.id {
        switch envelope.event {
        case let .interactionAsked(asked):
          try? await client.answerPermission(requestID: asked.id, sessionID: session.id, decision: .once, message: nil)
        case let .partUpdated(_, messageID, part):
          Self.change(&messages, messageID) { $0.upsert(part) }
        case let .partDelta(_, messageID, partID, kind, delta):
          Self.change(&messages, messageID) { $0.appendDelta(delta, toPart: partID, kind: kind) }
        case let .executionStateChanged(_, state) where state == .idle:
          return messages
        default:
          break
        }
      }
      return messages
    }
    let deadline = Task { try? await Task.sleep(for: .seconds(20)); collect.cancel() }
    let messages = await collect.value
    deadline.cancel()
    await client.shutdown()
    return messages
  }
}
