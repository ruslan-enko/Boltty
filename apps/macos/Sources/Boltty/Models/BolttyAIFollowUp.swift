import Foundation

enum BolttyAIFollowUp {
  enum Action: Equatable, Sendable {
    case launchNew
    case send(UUID)
    case open(UUID)
    case nothing
  }

  static func confirmPrompt(
    promptIsEmpty: Bool,
    addressedConversation: Conversation?
  ) -> Action {
    guard let addressed = addressedConversation else { return promptIsEmpty ? .nothing : .launchNew }
    return promptIsEmpty ? .open(addressed.id) : .send(addressed.id)
  }

  static func isBusy(reported: AgentReportedState?) -> Bool {
    reported == .running
  }

  enum QueuedSend: Equatable, Sendable {
    case queued
    case added
    case steered
  }

  static func queuedMessage(_ outcome: QueuedSend, agent: AgentId) -> String {
    switch outcome {
    case .queued:
      return String(localized: "Sends after this turn.")
    case .added:
      return String(localized: "Added to the waiting message.")
    case .steered:
      return String(localized: "Added to this turn.")
    }
  }

  static func busyMessage(agent: AgentId) -> String {
    String(localized: "Answer the question above first.")
  }

  static func statusLabel(reported: AgentReportedState?) -> String {
    switch reported {
    case .blocked: String(localized: "Waiting for you")
    case .running: String(localized: "Working")
    case .finished: RowFigure.done
    case .failed: RowFigure.failed
    case nil: String(localized: "Running")
    }
  }
}

struct BolttyAIModelChip: Equatable, Sendable {
  let name: String
  var effort: String? = nil
  var mode: String? = nil
  var isGone = false
  var help: String

  var title: String { [name, effort, mode].compactMap { $0 }.joined(separator: ", ") }
}

struct BolttyAIModelMenu: Equatable, Sendable {
  let agent: AgentId
  let models: [AgentModelOption]
  let current: AgentModelOption?
  let goneName: String?
  let efforts: [AgentEffortOption]
  let effort: String?
  var canResetEffort = true
  var permissionModes: [PermissionMode] = []
  var permissionMode: PermissionMode? = nil

  var modelName: String? { goneName ?? current?.selection.displayName }
  var effortName: String? {
    effort.map { level in efforts.first { $0.value == level }?.label ?? AgentEffortOption.title(for: level) }
  }
}

struct BolttyAISessionPreview: Equatable, Sendable {
  let id: UUID
  let title: String
  let agent: AgentId
  let state: AgentReportedState?
  let body: String
  var question: AgentQuestion? = nil

  var messages: [ConversationMessage] = []
  var canStop = false
  var stopIsAbrupt = false
  var canSteer = false
  var modelChip: BolttyAIModelChip? = nil
  var notice: String? = nil
  var folderIsGone = false
  var cutOffByQuit = false
  var canChooseFolder = false
  var handOverNote: String? = nil
  var retryPrompt: String? = nil
  var queuedPrompt: String? = nil
  var canFork = false
  var forkAgents: [AgentId] = []
  var nextAgent: AgentId? = nil
  var signInCommand: String? = nil
  var canResume = false
  var resumesAt: Date? = nil
  /// How long the spent window lasts, so what is left of it can be drawn.
  var limitWindow: TimeInterval? = nil
  var repetition: AutomationRepetition? = nil
  var canUndo = false
  var canBranch = false
  var folder: String? = nil
  var note: AgentNote? = nil
  var backgroundWork: [BackgroundTask] = []
  var canStopBackgroundWork = false
  var checkers: [AgentId] = []
  var check: WorkCheckReport? = nil
  var group: GroupRoom? = nil
  var statusLabel: String { BolttyAIFollowUp.statusLabel(reported: state) }
  var isBusy: Bool { BolttyAIFollowUp.isBusy(reported: state) }

  var withholdsAnswer: Bool {
    guard isBusy, question == nil, notice == nil, retryPrompt == nil,
          queuedPrompt == nil
    else { return false }
    return !messages.contains { $0.failure != nil }
  }

  var visibleMessages: [ConversationMessage] {
    guard isBusy else { return messages }
    return messages.map { $0.role == .user || $0.completedAt != nil ? $0 : $0.growingForm }
  }

  var displayBody: String {
    guard let question, !body.contains(question.prompt) else { return body }
    return body.isEmpty ? question.prompt : body + "\n\n" + question.prompt
  }
}

extension ConversationMessage {
  var growingForm: ConversationMessage {
    guard let index = parts.lastIndex(where: { if case .text = $0 { return true }; return false }),
          !parts[(index + 1)...].contains(where: { if case .activity = $0 { return true }; return false }),
          case var .text(part) = parts[index]
    else { return self }
    part.text = StreamingProse.shown(part.text)
    var growing = self
    growing.parts[index] = .text(part)
    return growing
  }
}

enum StreamingProse {
  static func shown(_ text: String) -> String {
    let cut = split(text)
    let open = closingOpenMarks(steady(cut.open))
    if cut.closed.isEmpty { return open }
    return open.isEmpty ? cut.closed : cut.closed + "\n\n" + open
  }

  static func closingOpenMarks(_ shown: String) -> String {
    guard shown.components(separatedBy: "```").count % 2 == 1 else { return shown }
    var text = shown
    if text.hasSuffix("*"), !text.hasSuffix("**") { text.removeLast() }
    if text.filter({ $0 == "`" }).count % 2 == 1 {
      return text.hasSuffix("`") ? String(text.dropLast()) : text + "`"
    }
    if (text.components(separatedBy: "**").count - 1) % 2 == 1 {
      return text.hasSuffix("**") ? String(text.dropLast(2)) : text + "**"
    }
    return text
  }

  static func steady(_ shown: String) -> String {
    let lines = shown.components(separatedBy: "\n")
    func trimmed(_ line: String) -> Substring { line.drop { $0 == " " || $0 == "\t" } }
    var kept = lines.count
    for (index, line) in lines.enumerated() {
      let start = trimmed(line)
      let isLast = index == lines.count - 1
      if start.hasPrefix("```") || start.hasPrefix("~~~") {
        kept = index
        break
      }
      if start.hasPrefix("|") {
        let opensTable = index == 0 || !trimmed(lines[index - 1]).hasPrefix("|")
        if opensTable ? !(index + 2 < lines.count && isTableRule(lines[index + 1])) : isLast {
          kept = index
          break
        }
      }
      if isLast, opensBlock(start) {
        kept = index
        break
      }
    }
    return withoutOpenLink(lines[..<kept].joined(separator: "\n"))
  }

  private static func isTableRule(_ line: String) -> Bool {
    line.contains("-") && line.allSatisfy { "|-: \t".contains($0) }
  }

  private static func opensBlock(_ line: Substring) -> Bool {
    guard !line.isEmpty else { return false }
    if line.allSatisfy({ "#".contains($0) }) || line.allSatisfy({ "-*+=_> ".contains($0) }) { return true }
    let digits = line.prefix { $0.isASCII && $0.isNumber }
    guard !digits.isEmpty, digits.count <= 9 else { return false }
    let rest = line.dropFirst(digits.count)
    return rest.isEmpty || rest == "." || rest == ")" || rest == ". " || rest == ") "
  }

  private static func withoutOpenLink(_ text: String) -> String {
    enum Link { case none, label(Int), labelled, target(Int) }
    var link = Link.none
    var start = text.startIndex
    var code: Int?
    var index = text.startIndex
    while index < text.endIndex {
      let character = text[index]
      if case .labelled = link, character != "(" { link = .none }
      if character == "`" {
        var end = index
        while end < text.endIndex, text[end] == "`" { end = text.index(after: end) }
        let run = text.distance(from: index, to: end)
        if code == nil { code = run } else if code == run { code = nil }
        index = end
        continue
      }
      if code == nil {
        switch (link, character) {
        case (_, "\n"): link = .none
        case (.none, "["):
          let before = index > text.startIndex ? text.index(before: index) : index
          start = text[before] == "!" ? before : index
          link = .label(1)
        case let (.label(depth), "["): link = .label(depth + 1)
        case let (.label(depth), "]"): link = depth == 1 ? .labelled : .label(depth - 1)
        case (.labelled, "("): link = .target(1)
        case let (.target(depth), "("): link = .target(depth + 1)
        case let (.target(depth), ")"): link = depth == 1 ? .none : .target(depth - 1)
        default: break
        }
      }
      index = text.index(after: index)
    }
    if case .none = link { return text }
    guard text.distance(from: start, to: text.endIndex) < 600 else { return text }
    return String(text[..<start])
  }

  static func split(_ text: String) -> (closed: String, open: String) {
    let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
      .split(separator: "\n", omittingEmptySubsequences: false)
    var fence: Character?
    var sawContent = false
    var boundary: Int?
    for (index, line) in lines.enumerated() {
      let trimmed = line.drop { $0 == " " || $0 == "\t" }
      if let open = fence {
        if trimmed.hasPrefix(String(repeating: open, count: 3)),
           trimmed.drop(while: { $0 == open }).allSatisfy(\.isWhitespace) {
          fence = nil
          if index + 1 < lines.count { boundary = index + 1 }
        }
        continue
      }
      if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
        fence = trimmed.first
        sawContent = true
        continue
      }
      if trimmed.isEmpty {
        if sawContent { boundary = index }
        continue
      }
      sawContent = true
    }
    guard let boundary else { return ("", text.replacingOccurrences(of: "\r\n", with: "\n")) }
    let closed = lines[..<boundary].joined(separator: "\n")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let open = lines[boundary...].joined(separator: "\n")
      .trimmingCharacters(in: .newlines)
    return (closed, open)
  }
}
