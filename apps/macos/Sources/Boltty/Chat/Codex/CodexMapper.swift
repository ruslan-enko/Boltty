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
      let command = item.string("command") ?? ""
      var activity = AgentActivity(
        id: id,
        name: "shell",
        summary: command.isEmpty ? nil : command,
        state: state(item.string("status"), completed: completed),
        detail: item.string("aggregatedOutput"),
        startedAt: Date()
      )
      if let exit = item.int("exitCode"), exit != 0 { activity.state = .failed }
      if completed { activity.endedAt = Date() }
      return .activity(activity)

    case "fileChange":
      let files = (item["changes"] as? [String: Any]).map { Array($0.keys) }
        ?? item.array("changes").compactMap { $0.string("path") }
      let diff = FileDiff.joined(item.array("changes").compactMap { change in
        change.string("diff").flatMap {
          FileDiff.unified($0, isNewFile: change.object("kind")?.string("type") == "add")
        }
      })
      return .activity(AgentActivity(
        id: id,
        name: "edit",
        summary: files.count == 1
          ? String(localized: "Edited \((files[0] as NSString).lastPathComponent)")
          : String(localized: "Edited \(files.count) files"),
        state: state(item.string("status"), completed: completed),
        files: files,
        endedAt: completed ? Date() : nil,
        diff: diff
      ))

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
        endedAt: completed ? Date() : nil
      ))

    case "imageView":
      return .activity(AgentActivity(
        id: id,
        name: "image",
        summary: item.string("path").map { String(localized: "Viewed \(($0 as NSString).lastPathComponent)") },
        state: .completed,
        files: [item.string("path")].compactMap { $0 }
      ))

    case "plan":
      return .text(TextPart(id: id, kind: .text, text: item.string("text") ?? ""))

    default:
      return nil
    }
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
