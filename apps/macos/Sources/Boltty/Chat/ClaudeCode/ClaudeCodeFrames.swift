import Foundation

enum ClaudeCodeFrames {
  static func toolUse(_ block: JSONObject, state: AgentActivity.State, at date: Date, planAsText: Bool) -> ConversationPart? {
    guard let toolID = block.string("id"), let name = block.string("name") else { return nil }
    let input = block.object("input") ?? JSONObject([:])
    if planAsText, name == ClaudeCodeClient.planTool, let plan = input.string("plan"), !plan.isEmpty {
      return .text(TextPart(id: "\(toolID)-plan", kind: .text, text: plan))
    }
    return .activity(AgentActivity(
      id: toolID,
      name: name,
      summary: ClaudeCodeClient.summary(forTool: name, input: input),
      state: state,
      files: ClaudeCodeClient.files(forTool: name, input: input),
      startedAt: date,
      diff: FileDiff.forTool(name, input: input.raw),
      kind: kind(ofTool: name),
      input: self.input(ofTool: name, input: input)
    ))
  }

  static func toolResult(_ block: JSONObject, meta: JSONObject?, at date: Date) -> AgentActivity? {
    guard let toolID = block.string("tool_use_id") else { return nil }
    // A background agent's result is the CLI's own note to the model, not what the agent found.
    if meta?.string("status") == "async_launched" {
      return AgentActivity(id: toolID, name: "", state: .running)
    }
    return AgentActivity(
      id: toolID,
      name: "",
      state: (block.bool("is_error") ?? false) ? .failed : .completed,
      detail: block.toolOutput("content"),
      endedAt: date
    )
  }

  static func kind(ofTool tool: String) -> AgentActivity.Kind? {
    switch tool {
    case "Bash", "BashOutput", "KillShell", "Monitor": .command
    case "Read", "NotebookRead", "LS": .read
    case "Write", "Edit", "MultiEdit", "NotebookEdit": .edit
    case "Glob", "Grep", "ToolSearch": .search
    case "WebFetch", "WebSearch": .browse
    case "Agent", "Task": .agent
    case "TodoWrite", "TaskCreate", "TaskUpdate", "Skill", "AskUserQuestion", "ExitPlanMode": .other
    default: nil
    }
  }

  static func input(ofTool tool: String, input: JSONObject) -> String? {
    switch tool {
    case "Bash": input.string("command")
    case "Grep", "Glob": [input.string("pattern"), input.string("path")].compactMap { $0 }.joined(separator: "  ")
    case "WebFetch": input.string("url")
    case "WebSearch": input.string("query")
    case "Agent", "Task": input.string("prompt")
    default: nil
    }
  }

  static func step(of block: JSONObject) -> String? {
    guard case let .activity(activity)? = toolUse(block, state: .completed, at: .distantPast, planAsText: false)
    else { return nil }
    return activity.headline
  }

  static func words(of message: JSONObject) -> String? {
    let text = message.array("content").filter { $0.string("type") == "text" }
      .compactMap { $0.string("text") }.joined(separator: "\n\n")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
  }

  static func subagent(_ agentID: String, of sessionFile: URL) -> (run: SubagentRun, finished: Bool)? {
    let folder = sessionFile.deletingPathExtension().appendingPathComponent("subagents")
    let file = folder.appendingPathComponent("agent-\(agentID).jsonl")
    guard FileManager.default.fileExists(atPath: file.path) else { return nil }
    var run = SubagentRun()
    try? FileHead.forEachLine(of: file, maxLines: .max, maxBytes: ClaudeCodeTranscript.readLimit) { line in
      guard let record = JSONObject(line: line), record.string("type") == "assistant",
            let message = record.object("message")
      else { return true }
      for block in message.array("content") where block.string("type") == "tool_use" {
        if let step = step(of: block) { run.steps.append(step) }
      }
      if let words = words(of: message) { run.result = words }
      return true
    }
    let meta = (try? Data(contentsOf: folder.appendingPathComponent("agent-\(agentID).meta.json")))
      .flatMap { JSONObject(line: String(decoding: $0, as: UTF8.self)) }
    return (run, meta?.bool("finished") ?? false)
  }

  static func output(ofTool toolID: String, in sessionFile: URL) -> String? {
    var found: String?
    _ = try? FileTail.forEachLine(of: sessionFile, maxBytes: ClaudeCodeTranscript.readLimit) { line in
      guard let record = JSONObject(line: line), record.string("type") == "user" else { return true }
      for block in record.object("message")?.array("content") ?? []
      where block.string("type") == "tool_result" && block.string("tool_use_id") == toolID {
        found = block.toolOutput("content")
      }
      return true
    }
    return found
  }

  static func taskEnd(_ status: String?) -> AgentActivity.State {
    switch status {
    case "completed": .completed
    case "failed": .failed
    default: .interrupted
    }
  }
}

final class ClaudeCodeBlockIndex {
  private var counts: [String: Int] = [:]

  func next(in messageID: String) -> Int {
    let index = counts[messageID, default: 0]
    counts[messageID] = index + 1
    return index
  }
}
