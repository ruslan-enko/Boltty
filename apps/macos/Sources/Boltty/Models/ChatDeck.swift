import Foundation

struct ChatDeck: Equatable {
  struct Edge: Equatable {
    let leadsWithThought: Bool
    let kind: AgentActivity.Kind
    let text: String
  }

  enum Now: Equatable {
    case thinking(id: String?, title: String?, prose: String?)
    case working(AgentActivity)
    case failed(AgentActivity)
  }

  let past: [AgentActivity]
  let now: Now
  let edges: [Edge]

  init(work: [AgentActivity]) {
    let steps = work.filter { $0.plan == nil }
    var past = steps
    let now: Now
    if let last = steps.last {
      if last.isThought {
        past.removeLast()
        let title = last.summary == String(localized: "Thought") ? nil : last.summary
        now = .thinking(id: last.id, title: title, prose: last.detail)
      } else if last.state == .running || last.state == .pending {
        past.removeLast()
        now = .working(last)
      } else if last.state == .failed {
        past.removeLast()
        now = .failed(last)
      } else {
        now = .thinking(id: nil, title: nil, prose: nil)
      }
    } else {
      now = .thinking(id: nil, title: nil, prose: nil)
    }
    self.past = past
    self.now = now
    edges = Self.edges(past)
  }

  var nowID: String {
    switch now {
    case let .thinking(id, _, _): id ?? "thinking"
    case let .working(step), let .failed(step): step.id
    }
  }

  static func edges(_ past: [AgentActivity]) -> [Edge] {
    let phrases = phrases(past)
    guard phrases.count > 2, let first = phrases.first, let last = phrases.last else { return phrases }
    let older = phrases.dropLast()
    return [
      Edge(
        leadsWithThought: first.leadsWithThought, kind: first.kind,
        text: older.map(\.text).joined(separator: " · ")),
      last,
    ]
  }

  static func phrases(_ past: [AgentActivity]) -> [Edge] {
    var phrases: [Edge] = []
    var stretch: [AgentActivity] = []
    func key(_ step: AgentActivity) -> String {
      step.isThought ? "thought" : AgentActivityGroup.kind(of: step).rawValue
    }
    func close() {
      defer { stretch = [] }
      guard let first = stretch.first else { return }
      let kind = AgentActivityGroup.kind(of: first)
      phrases.append(Edge(leadsWithThought: first.isThought, kind: kind, text: phrase(for: stretch)))
    }
    for step in past {
      if let first = stretch.first, key(first) != key(step) { close() }
      stretch.append(step)
    }
    close()
    return phrases
  }

  static func phrase(for stretch: [AgentActivity]) -> String {
    guard let first = stretch.first else { return "" }
    if first.isThought {
      let seconds = stretch.compactMap(seconds(of:)).reduce(0, +)
      return seconds > 0
        ? String(localized: "Thought \(PaletteTurnWork.duration(seconds))")
        : String(localized: "Thought")
    }
    let kind = AgentActivityGroup.kind(of: first)
    var text = stretch.count == 1 ? AgentActivityGroup.sentence(for: first) : kind.counted(stretch.count)
    let diffs = stretch.compactMap(\.diff)
    let added = diffs.reduce(0) { $0 + $1.added }
    let removed = diffs.reduce(0) { $0 + $1.removed }
    if added + removed > 0 {
      text += " " + [added > 0 ? "+\(added)" : nil, removed > 0 ? "\u{2212}\(removed)" : nil]
        .compactMap { $0 }.joined(separator: " ")
    }
    return text
  }

  static func seconds(of step: AgentActivity) -> Int? {
    guard let start = step.startedAt, let end = step.endedAt else { return nil }
    let seconds = Int(end.timeIntervalSince(start).rounded())
    return seconds >= 1 && seconds < 24 * 3600 ? seconds : nil
  }

  static func title(of step: AgentActivity) -> String {
    if step.state == .failed { return AgentActivityGroup.sentence(for: step) }
    return AgentActivityGroup.progress(for: step)
  }

  static func verbAndObject(_ step: AgentActivity) -> (verb: String, object: String) {
    if step.isThought {
      let title = step.summary == String(localized: "Thought") ? "" : step.summary ?? ""
      return (String(localized: "Thought"), title)
    }
    let kind = AgentActivityGroup.kind(of: step)
    let verb: String = switch kind {
    case .read: String(localized: "step.read", defaultValue: "Read", comment: "A step's verb: a file was read")
    case .search: String(localized: "Searched")
    case .command: String(localized: "Ran")
    case .edit: String(localized: "Edited")
    case .browse: String(localized: "Visited")
    case .agent: String(localized: "Asked an agent")
    case .other: ""
    }
    if let file = step.files.first { return (verb, (file as NSString).lastPathComponent) }
    if let input = step.input?.split(whereSeparator: \.isNewline).first, kind != .agent {
      return (verb, String(input))
    }
    let said = AgentActivityGroup.sentence(for: step)
    return verb.isEmpty || !said.hasPrefix(verb + " ") ? (kind == .other ? "" : verb, said) : (verb, String(said.dropFirst(verb.count + 1)))
  }

  static func meta(of step: AgentActivity) -> String {
    if let diff = step.diff, diff.added + diff.removed > 0 {
      return [diff.added > 0 ? "+\(diff.added)" : nil, diff.removed > 0 ? "\u{2212}\(diff.removed)" : nil]
        .compactMap { $0 }.joined(separator: " ")
    }
    return seconds(of: step).map(PaletteTurnWork.duration) ?? ""
  }

  static func facts(of step: AgentActivity, number: Int) -> String {
    var facts = [String(localized: "Step \(number)")]
    if let exit = step.exitCode { facts.append(String(localized: "Exit \(exit)")) }
    if let seconds = seconds(of: step) { facts.append(PaletteTurnWork.duration(seconds)) }
    return facts.joined(separator: " · ")
  }

  static func copyText(of step: AgentActivity) -> String? {
    var pieces: [String] = []
    if let input = step.input { pieces.append(AgentActivityGroup.kind(of: step) == .command ? "$ " + input : input) }
    if let detail = step.detail?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty {
      pieces.append(TerminalText.clean(detail))
    } else if let diff = step.diff {
      pieces.append(diff.lines)
    }
    return pieces.isEmpty ? nil : pieces.joined(separator: "\n")
  }

  static func quote(of step: AgentActivity, number: Int) -> String {
    let title = AgentActivityGroup.sentence(for: step)
    guard let body = copyText(of: step) else { return "Step \(number): \(title)" }
    let lines = body.split(separator: "\n", omittingEmptySubsequences: false).prefix(40)
    return "Step \(number): \(title)\n" + lines.joined(separator: "\n")
  }

  static func outputLines(of step: AgentActivity, count: Int) -> [String] {
    guard let detail = step.detail else { return [] }
    return TerminalText.clean(detail)
      .split(whereSeparator: \.isNewline)
      .map { String($0).trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
      .suffix(count)
      .map { $0 }
  }
}

struct DeckPlan: Equatable {
  struct Note: Equatable {
    let text: String
    let delivered: Bool
  }

  let steps: [PlanStep]
  var order: [String]
  var dropped: Set<String> = []
  var notes: [String: Note] = [:]

  static let shownSteps = 3

  init(steps: [PlanStep]) {
    self.steps = steps
    order = Self.upcoming(steps)
  }

  static func upcoming(_ steps: [PlanStep]) -> [String] {
    var seen = Set<String>()
    return steps.filter { $0.status == .pending }.map(\.text).filter { seen.insert($0).inserted }
  }

  var shown: [String] { Array(order.prefix(Self.shownSteps)) }

  var hiddenCount: Int { max(0, order.count - Self.shownSteps) }

  mutating func drop(_ step: String) -> String? {
    guard order.contains(step), !dropped.contains(step) else { return nil }
    dropped.insert(step)
    return Self.skipMessage(step)
  }

  mutating func forget(_ step: String) {
    guard dropped.contains(step) else { return }
    order.removeAll { $0 == step }
  }

  mutating func move(_ step: String, before next: String) -> String? {
    guard step != next, let from = order.firstIndex(of: step), order.contains(next) else { return nil }
    order.remove(at: from)
    order.insert(step, at: order.firstIndex(of: next) ?? order.endIndex)
    return Self.orderMessage(step, before: next)
  }

  mutating func move(_ step: String, after previous: String) -> String? {
    guard step != previous, let from = order.firstIndex(of: step), order.contains(previous) else { return nil }
    order.remove(at: from)
    let index = (order.firstIndex(of: previous) ?? order.endIndex - 1) + 1
    order.insert(step, at: index)
    return Self.orderMessage(step, after: previous)
  }

  mutating func note(_ words: String, on step: String, delivered: Bool) -> String? {
    let trimmed = words.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, order.contains(step) else { return nil }
    notes[step] = Note(text: trimmed, delivered: delivered)
    return Self.noteMessage(trimmed, on: step)
  }

  func carriedOver(to next: DeckPlan) -> DeckPlan {
    guard next.steps != steps else { return self }
    var carried = next
    carried.notes = notes.filter { carried.order.contains($0.key) }
    return carried
  }

  static func skipMessage(_ step: String) -> String { "Skip the step '\(step)'." }

  static func orderMessage(_ step: String, before next: String) -> String { "Do '\(step)' before '\(next)'." }

  static func orderMessage(_ step: String, after previous: String) -> String { "Do '\(step)' after '\(previous)'." }

  static func noteMessage(_ words: String, on step: String) -> String {
    let ends = words.last.map { ".!?".contains($0) } ?? false
    return "For the step '\(step)': \(words)\(ends ? "" : ".")"
  }
}
