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
        ? String(localized: "Thought \(PaletteTurnHeader.duration(seconds))")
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
