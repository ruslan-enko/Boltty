import XCTest
@testable import Boltty

final class ClaudeCodeLiveRecordTests: XCTestCase {
  private var root: URL!
  private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")

  override func setUp() async throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  }

  override func tearDown() async throws {
    try? FileManager.default.removeItem(at: root)
  }

  func testWhatIsShownLiveIsWhatTheRecordReadsBack() async throws {
    let live = try await liveMessages(replaying: "claude-subagent.jsonl")
    let record = ClaudeCodeTranscript.read(at: fixtures.appendingPathComponent("claude-subagent/session.jsonl"))
      .messages.filter { $0.role == .agent }

    XCTAssertEqual(live.map(\.id), record.map(\.id))
    XCTAssertEqual(live.map(Shown.init), record.map(Shown.init))
  }

  func testASubagentIsOneRowWithItsStepsAndResult() async throws {
    let record = ClaudeCodeTranscript.read(at: fixtures.appendingPathComponent("claude-subagent/session.jsonl"))
    let agent = record.messages.flatMap(\.parts).compactMap { part -> AgentActivity? in
      if case let .activity(activity) = part, activity.name == "Agent" { return activity }
      return nil
    }
    XCTAssertEqual(agent.count, 1)
    XCTAssertEqual(agent.first?.kind, .agent)
    XCTAssertEqual(agent.first?.state, .completed)
    XCTAssertEqual(agent.first?.subagent?.steps, ["Read auth.py"])
    XCTAssertEqual(agent.first?.subagent?.result, "refresh")
    XCTAssertNil(agent.first?.detail)
    XCTAssertFalse(record.messages.flatMap(\.parts).contains { part in
      if case let .activity(activity) = part { return activity.name == "Read" }
      return false
    })
  }

  func testACommandKeepsWhatWasRun() {
    let record = ClaudeCodeTranscript.read(at: fixtures.appendingPathComponent("claude-subagent/session.jsonl"))
    let bash = record.messages.flatMap(\.parts).compactMap { part -> AgentActivity? in
      if case let .activity(activity) = part, activity.name == "Bash" { return activity }
      return nil
    }.first
    XCTAssertEqual(bash?.kind, .command)
    XCTAssertEqual(bash?.input, "ls -1")
    XCTAssertEqual(bash?.summary, "List the folder")
    XCTAssertEqual(bash?.detail, "auth.py\nmain.py")
  }

  private struct Shown: Equatable {
    let words: [String]
    let work: [String]

    init(_ message: ConversationMessage) {
      words = message.parts.compactMap { part in
        guard case let .text(text) = part else { return nil }
        let trimmed = text.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
      }
      work = message.parts.compactMap { part in
        guard case let .activity(activity) = part else { return nil }
        let run = activity.subagent.map { "\($0.steps) → \($0.result ?? "")" } ?? ""
        return [
          activity.id, activity.name, activity.kind?.rawValue ?? "", activity.input ?? "",
          activity.summary ?? "", activity.state.rawValue,
          activity.detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", run,
        ].joined(separator: " | ")
      }
    }
  }

  private func liveMessages(replaying recording: String) async throws -> [ConversationMessage] {
    let script = root.appendingPathComponent("claude")
    try """
      #!/bin/sh
      BOLTTY_REPLAY_GAP=0.02 BOLTTY_REPLAY='\(fixtures.appendingPathComponent(recording).path)' \\
        exec /usr/bin/python3 '\(fixtures.appendingPathComponent("replay-cli.py").path)' "$@"
      """.write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    let client = ClaudeCodeClient(executable: script.path)
    let events = client.events()
    let id = client.makeSessionID()
    _ = try await client.createSession(id: id, options: AgentSessionOptions(directory: root.path))
    try await client.send(messageID: "m1", text: "go", attachments: [], to: id)

    let collect = Task { () -> [ConversationMessage] in
      var messages: [ConversationMessage] = []
      var idles = 0
      func change(_ messageID: String, _ body: (inout ConversationMessage) -> Void) {
        if let index = messages.firstIndex(where: { $0.id == messageID }) {
          body(&messages[index])
        } else {
          var message = ConversationMessage(id: messageID, role: .agent, createdAt: Date())
          body(&message)
          messages.append(message)
        }
      }
      for await envelope in events where envelope.event.sessionID == id {
        switch envelope.event {
        case let .messageUpdated(_, message) where message.role == .agent:
          change(message.id) { $0.completedAt = message.completedAt ?? $0.completedAt }
        case let .partUpdated(_, messageID, part):
          change(messageID) { $0.upsert(part) }
        case let .partDelta(_, messageID, partID, kind, delta):
          change(messageID) { $0.appendDelta(delta, toPart: partID, kind: kind) }
        case let .executionStateChanged(_, state) where state == .idle:
          idles += 1
          if idles == 2 { return messages }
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
    return messages.filter { !$0.parts.isEmpty }
  }
}
