import Foundation

enum GrokChatHistoryTranscript {
  static let readLimit = 24 << 20

  static func read(at url: URL) -> [ConversationMessage] {
    var messages: [ConversationMessage] = []
    var openCalls: [String: (messageIndex: Int, activityID: String)] = [:]
    var index = 0

    _ = try? FileTail.forEachLine(of: url, maxBytes: readLimit) { line in
      index += 1
      guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
      else { return true }

      switch record["type"] as? String {
      case "user":
        guard record["synthetic_reason"] == nil else { return true }
        let spoken = Self.text(in: record["content"])
        let text = InjectedText.inside(spoken, tag: "user_query") ?? spoken
        guard !text.isEmpty,
              !InjectedText.isScaffolding(text, tags: InjectedText.grokTags)
        else { return true }
        messages.append(
          Self.message(id: "grok-\(index)", role: .user, text: text)
        )

      case "assistant":
        let text = Self.text(in: record["content"])
        var message = Self.message(id: "grok-\(index)", role: .agent, text: text)
        for call in record["tool_calls"] as? [[String: Any]] ?? [] {
          guard let id = call["id"] as? String else { continue }
          let name = call["name"] as? String ?? "tool"
          let input = (call["arguments"] as? String).flatMap(JSONObject.init(line:))?.raw ?? [:]
          if let steps = AgentPlan.todos(input) {
            message.parts.append(.activity(AgentPlan.activity(id: id, steps: steps)))
          } else {
            let diff = FileDiff.forTool(name, input: input)
            let file = (input["file_path"] ?? input["path"]) as? String
            message.parts.append(.activity(AgentActivity(
              id: id,
              name: name,
              state: .completed,
              files: diff == nil ? [] : [file].compactMap { $0 },
              diff: diff,
              kind: kind(ofTool: name),
              input: ACPToolCall.input(JSONObject(input))
            )))
          }
          openCalls[id] = (messages.count, id)
        }
        guard !message.parts.isEmpty else { return true }
        messages.append(message)

      case "reasoning":
        let summaries = (record["summary"] as? [[String: Any]] ?? [])
          .compactMap { $0["text"] as? String }
          .joined(separator: "\n")
          .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !summaries.isEmpty else { return true }
        let id = record["id"] as? String ?? "grok-reasoning-\(index)"
        messages.append(
          ConversationMessage(
            id: id, role: .agent, createdAt: Date(), completedAt: Date(),
            parts: [.reasoning(TextPart(id: "\(id)-reasoning", kind: .reasoning, text: summaries))]
          )
        )

      case "tool_result":
        guard let callID = record["tool_call_id"] as? String,
              let open = openCalls.removeValue(forKey: callID),
              messages.indices.contains(open.messageIndex)
        else { return true }
        let (exit, detail) = Self.exitLine(Self.text(in: record["content"]))
        guard !detail.isEmpty || exit != nil else { return true }
        messages[open.messageIndex].parts = messages[open.messageIndex].parts.map { part in
          guard case var .activity(activity) = part, activity.id == open.activityID
          else { return part }
          if !detail.isEmpty { activity.detail = String(detail.prefix(4000)) }
          activity.exitCode = exit
          return .activity(activity)
        }

      default:
        break
      }
      return true
    }
    return messages
  }

  /// A command's result opens "exit: N" (1.0.104).
  static func exitLine(_ text: String) -> (exit: Int?, rest: String) {
    guard text.hasPrefix("exit: ") else { return (nil, text) }
    let line = text.prefix { !$0.isNewline }
    guard let code = Int(line.dropFirst("exit: ".count)) else { return (nil, text) }
    return (code, String(text.dropFirst(line.count).drop { $0.isNewline }))
  }

  static func kind(ofTool name: String) -> AgentActivity.Kind? {
    switch name {
    case "run_terminal_command", "bash", "run_command": .command
    case "read_file", "list_dir", "view_file": .read
    case "search_replace", "write", "edit_file", "write_file": .edit
    case "grep", "glob", "search", "codebase_search": .search
    case "web_search", "web_fetch", "x_keyword_search", "x_semantic_search": .browse
    case "todo_write", "image_gen", "image_edit": .other
    default: nil
    }
  }

  static func output(
    sessionID: String, toolID: String, root: URL = defaultRoot, host: URL = GrokSessionRecord.defaultRoot
  ) -> String? {
    if GrokSessionRecord.folder(sessionID: sessionID, in: host) != nil {
      return GrokSessionRecord.output(sessionID: sessionID, toolID: toolID, in: host)
    }
    guard let folder = locate(sessionID: sessionID, in: root) else { return nil }
    let callID = toolID.range(of: "call-").map { String(toolID[$0.lowerBound...]) } ?? toolID
    // A command's whole output is kept beside the record as terminal/<call>.log (1.0.104).
    if let log = try? String(contentsOf: folder.appendingPathComponent("terminal/\(callID).log"), encoding: .utf8) {
      return log
    }
    let url = folder.appendingPathComponent("chat_history.jsonl")
    var found: String?
    _ = try? FileTail.forEachLine(of: url, maxBytes: readLimit) { line in
      guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
            record["type"] as? String == "tool_result",
            let callID = record["tool_call_id"] as? String,
            toolID == callID || toolID.hasSuffix("-" + callID)
      else { return true }
      found = Self.exitLine(Self.text(in: record["content"])).rest
      return true
    }
    return found
  }

  static var defaultRoot: URL {
    URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".grok/sessions")
  }

  static func locate(sessionID: String, in root: URL) -> URL? {
    guard let places = try? FileManager.default.contentsOfDirectory(
      at: root, includingPropertiesForKeys: nil
    ) else { return nil }
    for place in places {
      let directory = place.appendingPathComponent(sessionID)
      var isDirectory: ObjCBool = false
      if FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
         isDirectory.boolValue {
        return directory
      }
    }
    return nil
  }

  static func recordedName(
    sessionID: String, in root: URL = defaultRoot, host: URL = GrokSessionRecord.defaultRoot
  ) -> String? {
    if GrokSessionRecord.folder(sessionID: sessionID, in: host) != nil {
      return GrokSessionRecord.recordedName(sessionID: sessionID, in: host)
    }
    guard let directory = locate(sessionID: sessionID, in: root),
          let data = try? Data(contentsOf: directory.appendingPathComponent("summary.json")),
          let summary = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    else { return nil }
    return summary["generated_title"] as? String ?? summary["session_summary"] as? String
  }

  static func transcript(
    sessionID: String, in root: URL = defaultRoot, host: URL = GrokSessionRecord.defaultRoot
  ) throws -> DiskTranscript? {
    if let record = try GrokSessionRecord.transcript(sessionID: sessionID, in: host) { return record }
    guard let directory = locate(sessionID: sessionID, in: root) else { return nil }
    let history = directory.appendingPathComponent("chat_history.jsonl")
    let exists = FileManager.default.fileExists(atPath: history.path)
    if exists, !FileManager.default.isReadableFile(atPath: history.path) {
      throw NativeSessionStoreError.unreadable(path: history.path, reason: "permission denied")
    }
    let messages = exists ? read(at: history) : []
    let row = try? GrokSessionStore(root: root).session(for: .chat(id: sessionID, at: directory))
    return DiskTranscript(messages: messages, directory: row?.workingDirectory, title: row?.title)
  }

  private static func message(
    id: String, role: ConversationMessage.Role, text: String
  ) -> ConversationMessage {
    var message = ConversationMessage(
      id: id, role: role, createdAt: Date(), completedAt: Date()
    )
    if !text.isEmpty {
      message.parts.append(.text(TextPart(id: "\(id)-text", kind: .text, text: text)))
    }
    return message
  }

  private static func text(in value: Any?) -> String {
    if let text = value as? String {
      return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    guard let parts = value as? [[String: Any]] else { return "" }
    return parts
      .compactMap { $0["text"] as? String }
      .joined(separator: "\n")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
