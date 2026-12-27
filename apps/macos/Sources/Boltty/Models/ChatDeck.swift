import Foundation

enum ChatDeck {
  static func seconds(of step: AgentActivity) -> Int? {
    guard let start = step.startedAt, let end = step.endedAt else { return nil }
    let seconds = Int(end.timeIntervalSince(start).rounded())
    return seconds >= 1 && seconds < 24 * 3600 ? seconds : nil
  }

  static func words(of step: AgentActivity, isOpen: Bool = false) -> String {
    if step.isThought || !AgentActivityGroup.isGroupable(step) { return step.headline }
    if step.state == .running || step.state == .pending { return AgentActivityGroup.progress(for: step) }
    let kind = AgentActivityGroup.runsInShell(step) ? .command : AgentActivityGroup.kind(of: step)
    let name = step.files.first.map { ($0 as NSString).lastPathComponent }
    let input = step.input?.split(whereSeparator: \.isNewline).first
      .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "  ", with: ", ") }
    switch kind {
    case .edit:
      guard let name else { break }
      let isNew = step.diff?.isNewFile == true
      if isOpen, showsDiff(step) { return isNew ? String(localized: "Created file") : String(localized: "Edited file") }
      return isNew ? String(localized: "Created \(name)") : String(localized: "Edited \(name)")
    case .read:
      guard let name = name ?? (step.headline.contains(" ") ? nil : step.summary) else { break }
      return String(localized: "step.readFile", defaultValue: "Read \(name)", comment: "A step: the agent read this file")
    case .search:
      guard let input else { break }
      return String(localized: "Searched \(input)")
    case .browse:
      guard let input else { break }
      return String(localized: "Visited \(place(of: input))")
    case .command:
      let summary = step.summary ?? ""
      if let first = summary.first, first.isUppercase, summary != step.input { return step.headline }
      return String(localized: "Ran \(input ?? step.headline)")
    case .agent, .other:
      break
    }
    return AgentActivityGroup.sentence(for: step)
  }

  static func place(of address: String) -> String {
    guard let scheme = address.range(of: "://") else { return address }
    var place = address[scheme.upperBound...]
    if place.hasPrefix("www.") { place = place.dropFirst(4) }
    if place.hasSuffix("/") { place = place.dropLast() }
    return String(place)
  }

  static func showsDiff(_ step: AgentActivity) -> Bool {
    guard let diff = step.diff, !diff.lines.isEmpty, step.plan == nil else { return false }
    return step.state != .failed
  }

  static func copyText(of step: AgentActivity) -> String? {
    if showsDiff(step), let diff = step.diff {
      guard diff.removed == 0, diff.hunks == [FileDiff.Hunk(old: 0, new: 1)] else { return diff.lines }
      return diff.lines.split(separator: "\n", omittingEmptySubsequences: false)
        .map { $0.dropFirst() }.joined(separator: "\n")
    }
    var pieces: [String] = []
    if let input = step.input { pieces.append(AgentActivityGroup.runsInShell(step) ? "$ " + input : input) }
    if let detail = step.detail?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty {
      pieces.append(TerminalText.clean(detail))
    }
    return pieces.isEmpty ? nil : pieces.joined(separator: "\n")
  }

  static func quote(of step: AgentActivity) -> String {
    let title = words(of: step)
    guard let body = copyText(of: step) else { return title }
    let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
    guard step.showsItsEnd, let command = lines.first, lines.count > 40 || step.hiddenBefore != nil else {
      return title + "\n" + lines.prefix(40).joined(separator: "\n")
    }
    return title + "\n" + ([command, "…"] + lines.dropFirst().suffix(38)).joined(separator: "\n")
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

  func neighbour(of step: String, by delta: Int) -> String? {
    let steps = shown.filter { !dropped.contains($0) }
    guard let place = steps.firstIndex(of: step), steps.indices.contains(place + delta) else { return nil }
    return steps[place + delta]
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
