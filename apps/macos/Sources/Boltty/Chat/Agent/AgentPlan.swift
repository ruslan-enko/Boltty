import Foundation

enum AgentPlan {
  static let codexToolName = "update_plan"
  static let activityName = "plan"

  static func activity(id: String, steps: [PlanStep], at date: Date = Date()) -> AgentActivity {
    let done = steps.filter { $0.status == .completed }.count
    return AgentActivity(
      id: id,
      name: activityName,
      summary: String(localized: "Plan · \(done) of \(steps.count) done"),
      state: done == steps.count ? .completed : .running,
      startedAt: date,
      plan: steps
    )
  }

  static func codexLive(_ params: JSONObject) -> [PlanStep] {
    params.array("plan").compactMap { step in
      guard let text = step.string("step"), !text.isEmpty else { return nil }
      return PlanStep(text: text, status: status(step.string("status")))
    }
  }

  static func codexArguments(_ arguments: String?) -> [PlanStep] {
    guard let arguments, let object = JSONObject(line: arguments) else { return [] }
    return codexLive(object)
  }

  static func status(_ raw: String?) -> PlanStep.Status {
    switch raw {
    case "completed": .completed
    case "inProgress", "in_progress": .inProgress
    default: .pending
    }
  }

  static func fold(_ messages: [ConversationMessage]) -> [ConversationMessage] {
    var result = messages
    var first: (message: Int, part: Int)?
    for index in result.indices {
      if result[index].role == .user {
        first = nil
        continue
      }
      var kept: [ConversationPart] = []
      for part in result[index].parts {
        guard case let .activity(row) = part, row.plan != nil else {
          kept.append(part)
          continue
        }
        if let first {
          if first.message == index {
            kept[first.part] = .activity(retitled(row, as: kept[first.part].id))
          } else {
            result[first.message].parts[first.part] = .activity(
              retitled(row, as: result[first.message].parts[first.part].id))
          }
        } else {
          first = (index, kept.count)
          kept.append(part)
        }
      }
      result[index].parts = kept
    }
    return result
  }

  private static func retitled(_ row: AgentActivity, as id: String) -> AgentActivity {
    activity(id: id, steps: row.plan ?? [], at: row.startedAt ?? Date())
  }
}

extension AgentPlan {
  static func todos(_ input: [String: Any]) -> [PlanStep]? {
    guard let todos = (input["todos"] ?? input["entries"]) as? [[String: Any]], !todos.isEmpty else { return nil }
    let steps = todos.compactMap { todo -> PlanStep? in
      guard let text = (todo["content"] ?? todo["text"] ?? todo["step"]) as? String, !text.isEmpty else { return nil }
      return PlanStep(text: text, status: todoStatus(todo["status"] as? String))
    }
    return steps.isEmpty ? nil : steps
  }

  private static func todoStatus(_ raw: String?) -> PlanStep.Status {
    switch raw {
    case "completed", "done", "cancelled": .completed
    default: status(raw)
    }
  }
}

struct FileDiff: Codable, Equatable, Sendable {
  var lines: String
  var added: Int
  var removed: Int
  var hiddenLines: Int = 0

  static let hunkBreak = "@@"
  static let keptLines = 200
  static let context = 2

  static func forTool(_ name: String, input: [String: Any]) -> FileDiff? {
    if let edits = input["edits"] as? [[String: Any]], !edits.isEmpty {
      return joined(edits.compactMap { edit in
        guard let new = newText(in: edit) else { return nil }
        return between(oldText(in: edit), new)
      })
    }
    if let new = newText(in: input), let old = oldText(in: input) { return between(old, new) }
    let lowered = name.lowercased()
    if lowered.contains("write") || lowered.contains("create"),
       let content = (input["content"] ?? input["contents"] ?? input["file_text"]) as? String {
      return between(nil, content)
    }
    return nil
  }

  private static func oldText(in input: [String: Any]) -> String? {
    (input["old_string"] ?? input["oldString"] ?? input["old_str"] ?? input["oldText"]) as? String
  }

  private static func newText(in input: [String: Any]) -> String? {
    (input["new_string"] ?? input["newString"] ?? input["new_str"] ?? input["newText"]) as? String
  }

  static func between(_ old: String?, _ new: String) -> FileDiff? {
    let before = old.map(lines(of:)) ?? []
    let after = lines(of: new)
    guard before != after else { return nil }
    let change = after.difference(from: before)
    var removed = Set<Int>()
    var inserted = Set<Int>()
    for step in change {
      switch step {
      case let .remove(offset, _, _): removed.insert(offset)
      case let .insert(offset, _, _): inserted.insert(offset)
      }
    }
    var marked: [(Character, Substring)] = []
    var i = 0
    var j = 0
    while i < before.count || j < after.count {
      if i < before.count, removed.contains(i) {
        marked.append(("-", before[i])); i += 1
      } else if j < after.count, inserted.contains(j) {
        marked.append(("+", after[j])); j += 1
      } else if i < before.count, j < after.count {
        marked.append((" ", before[i])); i += 1; j += 1
      } else {
        break
      }
    }
    var keep = Array(repeating: false, count: marked.count)
    for (index, line) in marked.enumerated() where line.0 != " " {
      for near in max(0, index - context)...min(marked.count - 1, index + context) { keep[near] = true }
    }
    var shown: [String] = []
    var skipped = false
    for (index, line) in marked.enumerated() {
      guard keep[index] else {
        skipped = true
        continue
      }
      if skipped, !shown.isEmpty { shown.append(hunkBreak) }
      skipped = false
      shown.append(String(line.0) + line.1)
    }
    return made(shown, added: inserted.count, removed: removed.count)
  }

  static func unified(_ text: String, isNewFile: Bool = false) -> FileDiff? {
    let all = lines(of: text)
    let marked = all.contains { $0.hasPrefix("@@") || $0.hasPrefix("+") || $0.hasPrefix("-") }
    guard marked || !isNewFile else { return between(nil, text) }
    var shown: [String] = []
    var added = 0
    var removed = 0
    for line in all {
      if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("Index:")
        || line.hasPrefix("===") || line.hasPrefix("diff ") || line.hasPrefix("\\")
        || line.hasPrefix("***") { continue }
      if line.hasPrefix("@@") {
        if !shown.isEmpty { shown.append(hunkBreak) }
        continue
      }
      if line.hasPrefix("+") { added += 1 } else if line.hasPrefix("-") { removed += 1 }
      shown.append(String(line))
    }
    guard added + removed > 0 else { return nil }
    return made(shown, added: added, removed: removed)
  }

  static func patchedFiles(in patch: String) -> [String] {
    let heads = ["*** Update File: ", "*** Add File: ", "*** Delete File: "]
    return lines(of: patch).compactMap { line in
      heads.first(where: { line.hasPrefix($0) }).map { String(line.dropFirst($0.count)) }
    }
  }

  static func joined(_ diffs: [FileDiff]) -> FileDiff? {
    guard !diffs.isEmpty else { return nil }
    var shown: [String] = []
    for diff in diffs {
      if !shown.isEmpty { shown.append(hunkBreak) }
      shown += diff.lines.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }
    let hidden = diffs.reduce(0) { $0 + $1.hiddenLines }
    var joined = made(shown, added: diffs.reduce(0) { $0 + $1.added }, removed: diffs.reduce(0) { $0 + $1.removed })
    joined?.hiddenLines += hidden
    return joined
  }

  private static func made(_ shown: [String], added: Int, removed: Int) -> FileDiff? {
    guard added + removed > 0 else { return nil }
    return FileDiff(
      lines: shown.prefix(keptLines).joined(separator: "\n"),
      added: added, removed: removed,
      hiddenLines: max(0, shown.count - keptLines))
  }

  private static func lines(of text: String) -> [Substring] {
    var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    if lines.last?.isEmpty == true { lines.removeLast() }
    return lines
  }
}
