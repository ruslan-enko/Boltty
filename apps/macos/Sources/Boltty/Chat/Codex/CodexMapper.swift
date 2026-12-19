import Foundation

enum CodexMapper {
  static func review(_ params: JSONObject) -> ConversationPart? {
    guard let id = params.string("reviewId"), let review = params.object("review") else { return nil }
    let approved = review.string("status") == "approved"
    let risk = review.string("riskLevel").map(riskWords)
    let verdict = approved ? String(localized: "Auto-review approved") : String(localized: "Auto-review refused")
    let command = params.object("action")?.string("command")
    return .activity(AgentActivity(
      id: "review-" + id,
      name: "review",
      summary: [verdict, risk].compactMap { $0 }.joined(separator: " · "),
      state: approved ? .completed : .failed,
      detail: [command, review.string("rationale")].compactMap { $0 }.joined(separator: "\n\n"),
      endedAt: Date()
    ))
  }

  private static func riskWords(_ level: String) -> String {
    switch level {
    case "low": String(localized: "low risk")
    case "medium": String(localized: "medium risk")
    case "high": String(localized: "high risk")
    case "critical": String(localized: "critical risk")
    default: level
    }
  }

  static func asyncQuestions(_ item: JSONObject) -> QuestionPrompt? {
    guard item.string("type") == "agentMessage" else { return nil }
    let items = item.array("questions").compactMap { question -> QuestionItem? in
      guard let title = question.string("title"), !title.isEmpty else { return nil }
      return QuestionItem(
        header: "",
        question: title,
        choices: question.strings("options").map { AgentChoice(value: $0) },
        allowsMultiple: false,
        allowsCustom: true)
    }
    guard !items.isEmpty else { return nil }
    return QuestionPrompt(items: items, toolCallID: item.string("id"))
  }

  static func part(from item: JSONObject, completed: Bool) -> ConversationPart? {
    guard let id = item.string("id") else { return nil }
    switch item.string("type") {
    case "contextCompaction":
      return .activity(AgentCompaction.activity(id: id))

    case "agentMessage":
      return .text(TextPart(
        id: id, kind: .text, text: InjectedText.withoutCodexDirectives(item.string("text") ?? "")))

    case "plan":
      return .text(TextPart(id: id, kind: .text, text: item.string("text") ?? ""))

    case "reasoning":
      let summary = item.strings("summary")
      let text = summary.isEmpty
        ? item.strings("content").joined(separator: "\n")
        : summary.joined(separator: "\n\n")
      return .reasoning(TextPart(id: id, kind: .reasoning, text: text))

    case "commandExecution":
      return .activity(command(item, id: id, completed: completed))

    case "fileChange":
      let files = (item["changes"] as? [String: Any]).map { Array($0.keys) }
        ?? item.array("changes").compactMap { $0.string("path") }
      let changes = item.array("changes").map { change in
        (path: change.string("path") ?? "", diff: change.string("diff").flatMap {
          FileDiff.unified($0, isNewFile: change.object("kind")?.string("type") == "add")
        })
      }
      var edit = AgentActivity(
        id: id,
        name: "edit",
        summary: files.count == 1
          ? String(localized: "Edited \((files[0] as NSString).lastPathComponent)")
          : String(localized: "Edited \(files.count) files"),
        state: state(item.string("status"), completed: completed),
        files: files,
        endedAt: completed ? Date() : nil,
        diff: FileDiff.joined(changes.compactMap(\.diff)),
        kind: .edit
      )
      edit.fileDiffs = FileDiff.perFile(changes.filter { !$0.path.isEmpty })
      return .activity(edit)

    case "mcpToolCall", "dynamicToolCall":
      return .activity(AgentActivity(
        id: id,
        name: item.string("tool") ?? "tool",
        summary: item.object("arguments")?.string("title")
          ?? item.string("server").map { "\($0) · \(item.string("tool") ?? "")" },
        state: state(item.string("status"), completed: completed),
        detail: (item["result"] is NSNull ? nil : item.toolOutput("result")) ?? item.rendered("error"),
        endedAt: completed ? Date() : nil
      ))

    case "webSearch":
      return .activity(AgentActivity(
        id: id,
        name: "search",
        summary: item.string("query").map { String(localized: "Searched \($0)") },
        state: completed ? .completed : .running,
        endedAt: completed ? Date() : nil,
        kind: .browse,
        input: item.string("query")
      ))

    case "imageView":
      return .activity(AgentActivity(
        id: id,
        name: "image",
        summary: item.string("path").map { String(localized: "Viewed \(($0 as NSString).lastPathComponent)") },
        state: .completed,
        files: [item.string("path")].compactMap { $0 },
        kind: .read
      ))

    case "imageGeneration":
      var picture = AgentActivity(
        id: id,
        name: "image_generation",
        summary: String(localized: "Made a picture"),
        state: state(item.string("status"), completed: completed),
        detail: item.rendered("failure"),
        endedAt: completed ? Date() : nil,
        kind: .other,
        input: item.string("revisedPrompt")
      )
      picture.made = [item.string("savedPath")].compactMap { $0 }
      return .activity(picture)

    case "subAgentActivity":
      return subagent(item).map(ConversationPart.activity)

    default:
      return nil
    }
  }

  static func subagent(_ item: JSONObject) -> AgentActivity? {
    guard let thread = item.string("agentThreadId") else { return nil }
    let task = ((item.string("agentPath") ?? "") as NSString).lastPathComponent
      .replacingOccurrences(of: "_", with: " ")
    let state: AgentActivity.State = switch item.string("kind") {
    case "completed": .completed
    case "interrupted": .interrupted
    default: .running
    }
    return AgentActivity(
      id: subagentID(thread),
      name: "agent",
      summary: task.isEmpty ? nil : task,
      state: state,
      endedAt: state == .running ? nil : Date(),
      kind: .agent
    )
  }

  static func subagentID(_ thread: String) -> String { "agent-" + thread }

  static func command(_ item: JSONObject, id: String, completed: Bool) -> AgentActivity {
    let actions = item.array("commandActions") + item.array("parsed_cmd")
    let raw = item.string("command").map(ShellScript.unwrapped) ?? item.strings("command").last ?? ""
    let shown = actions.count == 1 ? actions[0].string("command") ?? raw : raw
    let exit = item.int("exitCode") ?? item.int("exit_code")
    var activity = AgentActivity(
      id: id,
      name: "shell",
      summary: shown.isEmpty ? nil : shown,
      state: state(item.string("status"), completed: completed),
      detail: item.string("aggregatedOutput") ?? item.string("aggregated_output"),
      startedAt: Date(),
      kind: kind(of: actions),
      input: shown,
      exitCode: exit
    )
    if let exit, exit != 0 { activity.state = .failed }
    if completed {
      activity.endedAt = Date()
      if let seconds = duration(item) { activity.startedAt = activity.endedAt?.addingTimeInterval(-seconds) }
    }
    return activity
  }

  private static func kind(of actions: [JSONObject]) -> AgentActivity.Kind {
    let kinds = Set(actions.map { action -> AgentActivity.Kind in
      switch action.string("type") {
      case "read", "listFiles", "list_files": .read
      case "search": .search
      default: .command
      }
    })
    return kinds.count == 1 ? kinds.first! : .command
  }

  private static func duration(_ item: JSONObject) -> TimeInterval? {
    if let milliseconds = item.int("durationMs") { return TimeInterval(milliseconds) / 1000 }
    guard let span = item.object("duration") else { return nil }
    return TimeInterval(span.int("secs") ?? 0) + TimeInterval(span.int("nanos") ?? 0) / 1e9
  }

  static func rolloutItem(_ item: JSONObject) -> ConversationPart? {
    var fields = item.raw
    switch item.string("type") {
    case "CommandExecution": fields["type"] = "commandExecution"
    case "McpToolCall": fields["type"] = "mcpToolCall"
    case "ImageView":
      fields["type"] = "imageView"
      if let path = item.string("path"), let url = URL(string: path), url.isFileURL { fields["path"] = url.path }
    case "Extension" where item.string("kind") == "web.search":
      fields["type"] = "webSearch"
    case "ImageGeneration":
      fields["type"] = "imageGeneration"
      fields["savedPath"] = item.string("savedPath") ?? item.string("saved_path")
      fields["revisedPrompt"] = item.string("revisedPrompt") ?? item.string("revised_prompt")
    case "SubAgentActivity":
      fields["type"] = "subAgentActivity"
      fields["agentThreadId"] = item.string("agent_thread_id")
      fields["agentPath"] = item.string("agent_path")
    default:
      return nil
    }
    return part(from: JSONObject(fields), completed: true)
  }

  private static func state(_ raw: String?, completed: Bool) -> AgentActivity.State {
    switch raw {
    case "completed", "success": return .completed
    case "failed", "error": return .failed
    case "inProgress", "running": return .running
    default: return completed ? .completed : .running
    }
  }
}

enum ShellScript {
  static func unwrapped(_ command: String) -> String {
    let pattern = #"^\s*(?:\S*/)?(?:zsh|bash|sh)\s+-l?c\s+"#
    guard let range = command.range(of: pattern, options: .regularExpression),
          let script = word(String(command[range.upperBound...]))
    else { return command }
    return script
  }

  static func word(_ text: String) -> String? {
    var result = ""
    var chars = Array(text.trimmingCharacters(in: .whitespacesAndNewlines))[...]
    guard !chars.isEmpty else { return nil }
    while let char = chars.popFirst() {
      switch char {
      case "'":
        guard let end = chars.firstIndex(of: "'") else { return nil }
        result += String(chars[..<end])
        chars = chars[(end + 1)...]
      case "\"":
        var closed = false
        while let inner = chars.popFirst() {
          if inner == "\"" { closed = true; break }
          if inner == "\\", let next = chars.first, "$`\"\\\n".contains(next) {
            result.append(next)
            chars = chars.dropFirst()
          } else {
            result.append(inner)
          }
        }
        if !closed { return nil }
      case "\\":
        guard let next = chars.popFirst() else { return nil }
        result.append(next)
      case _ where char.isWhitespace:
        return nil
      default:
        result.append(char)
      }
    }
    return result
  }
}
