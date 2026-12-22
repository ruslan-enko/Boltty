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
  var hunks: [Hunk]?

  struct Hunk: Codable, Equatable, Sendable {
    var old: Int
    var new: Int
  }

  var isNewFile: Bool { hunks?.first?.old == 0 }

  static let hunkBreak = "@@"
  static let keptLines = 200
  static let context = 2

  static func forTool(_ name: String, input: [String: Any]) -> FileDiff? {
    if let edits = (input["edits"] ?? input["Edits"] ?? input["ReplacementChunks"]) as? [[String: Any]], !edits.isEmpty {
      return joined(edits.compactMap { edit in
        guard let new = newText(in: edit) else { return nil }
        return between(oldText(in: edit), new)
      })
    }
    if let new = newText(in: input), let old = oldText(in: input) { return between(old, new) }
    let lowered = name.lowercased()
    if lowered.contains("write") || lowered.contains("create"),
       let content = (input["content"] ?? input["contents"] ?? input["file_text"] ?? input["Content"] ?? input["CodeContent"])
         as? String {
      return between(nil, content)
    }
    return nil
  }

  private static func oldText(in input: [String: Any]) -> String? {
    (input["old_string"] ?? input["oldString"] ?? input["old_str"] ?? input["oldText"] ?? input["Target"]
      ?? input["TargetContent"]) as? String
  }

  private static func newText(in input: [String: Any]) -> String? {
    (input["new_string"] ?? input["newString"] ?? input["new_str"] ?? input["newText"] ?? input["Replacement"]
      ?? input["ReplacementContent"]) as? String
  }

  static func patched(_ hunks: [JSONObject]) -> FileDiff? {
    var shown: [String] = []
    var starts: [Hunk] = []
    for hunk in hunks {
      guard let old = hunk.int("oldStart"), let new = hunk.int("newStart") else { return nil }
      if !shown.isEmpty { shown.append(hunkBreak) }
      starts.append(Hunk(old: max(1, old), new: max(1, new)))
      shown += hunk.strings("lines").filter { !$0.hasPrefix("\\") }
    }
    return made(
      shown, added: shown.count { $0.hasPrefix("+") }, removed: shown.count { $0.hasPrefix("-") }, hunks: starts)
  }

  static func between(_ old: String?, _ new: String, isNewFile: Bool = false, at start: Hunk? = nil) -> FileDiff? {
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
    var places: [Hunk] = []
    var place = start ?? Hunk(old: 1, new: 1)
    var skipped = false
    for (index, line) in marked.enumerated() {
      if keep[index] {
        if skipped, !shown.isEmpty { shown.append(hunkBreak) }
        if skipped || places.isEmpty { places.append(place) }
        skipped = false
        shown.append(String(line.0) + line.1)
      } else {
        skipped = true
      }
      if line.0 != "+" { place.old += 1 }
      if line.0 != "-" { place.new += 1 }
    }
    return made(
      shown, added: inserted.count, removed: removed.count,
      hunks: old == nil ? [Hunk(old: isNewFile ? 0 : 1, new: 1)] : start == nil ? nil : places)
  }

  static func unified(_ text: String, isNewFile: Bool = false) -> FileDiff? {
    let all = lines(of: text)
    let marked = all.contains { $0.hasPrefix("@@") || $0.hasPrefix("+") || $0.hasPrefix("-") }
    guard marked || !isNewFile else { return between(nil, text, isNewFile: true) }
    var shown: [String] = []
    var starts: [Hunk?] = []
    var added = 0
    var removed = 0
    var left = (old: 0, new: 0)
    for line in all {
      let isInHunk = left.old > 0 || left.new > 0
      if !isInHunk && (line.hasPrefix("+++") || line.hasPrefix("---")) || line.hasPrefix("Index:")
        || line.hasPrefix("===") || line.hasPrefix("diff ") || line.hasPrefix("\\")
        || line.hasPrefix("***") { continue }
      if line.hasPrefix("@@") {
        if !shown.isEmpty { shown.append(hunkBreak) }
        starts.append(hunk(from: line))
        left = (length(of: "-", in: line), length(of: "+", in: line))
        continue
      }
      if shown.isEmpty, starts.isEmpty { starts.append(isNewFile ? Hunk(old: 0, new: 1) : nil) }
      if line.hasPrefix("+") { added += 1 } else if line.hasPrefix("-") { removed += 1 }
      if !line.hasPrefix("+") { left.old -= 1 }
      if !line.hasPrefix("-") { left.new -= 1 }
      shown.append(String(line))
    }
    guard added + removed > 0 else { return nil }
    let known = starts.compactMap { $0 }
    return made(shown, added: added, removed: removed, hunks: known.count == starts.count ? known : nil)
  }

  private static func hunk(from head: Substring) -> Hunk? {
    let marks = head.split(separator: " ")
    func start(_ mark: Character) -> Int? {
      marks.first { $0.first == mark }?.dropFirst().split(separator: ",").first.flatMap { Int($0) }
    }
    guard let old = start("-"), let new = start("+") else { return nil }
    return Hunk(old: old, new: new)
  }

  private static func length(of mark: Character, in head: Substring) -> Int {
    guard let range = head.split(separator: " ").first(where: { $0.first == mark }) else { return 0 }
    let parts = range.dropFirst().split(separator: ",")
    guard parts.first.flatMap({ Int($0) }) != nil else { return 0 }
    return parts.count > 1 ? Int(parts[1]) ?? 0 : 1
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
    let hunks = diffs.count == 1 ? diffs[0].hunks : diffs.reduce(into: [Hunk]?.some([])) { all, diff in
      all = diff.hunks.flatMap { found in all.map { $0 + found.map { Hunk(old: max(1, $0.old), new: $0.new) } } }
    }
    var joined = made(
      shown, added: diffs.reduce(0) { $0 + $1.added }, removed: diffs.reduce(0) { $0 + $1.removed }, hunks: hunks)
    joined?.hiddenLines += hidden
    return joined
  }

  private static func made(_ shown: [String], added: Int, removed: Int, hunks: [Hunk]? = nil) -> FileDiff? {
    guard added + removed > 0 else { return nil }
    return FileDiff(
      lines: shown.prefix(keptLines).joined(separator: "\n"),
      added: added, removed: removed,
      hiddenLines: max(0, shown.count - keptLines),
      hunks: hunks)
  }

  private static func lines(of text: String) -> [Substring] {
    var lines = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }
    if lines.last?.isEmpty == true { lines.removeLast() }
    return lines
  }
}
