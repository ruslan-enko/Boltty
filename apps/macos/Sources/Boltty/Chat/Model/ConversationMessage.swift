import Foundation

struct ConversationMessage: Identifiable, Codable, Equatable, Sendable {
  enum Role: String, Codable, Equatable, Sendable {
    case user
    case agent
  }

  let id: String
  var role: Role
  var createdAt: Date
  var completedAt: Date?
  var parts: [ConversationPart]
  var failure: MessageFailure?
  var carriedFrom: String?
  /// In a group: who a request is to, who a reply is by. Worked out as it is shown, never stored.
  var member: String?

  init(
    id: String,
    role: Role,
    createdAt: Date,
    completedAt: Date? = nil,
    parts: [ConversationPart] = [],
    failure: MessageFailure? = nil
  ) {
    self.id = id
    self.role = role
    self.createdAt = createdAt
    self.completedAt = completedAt
    self.parts = parts
    self.failure = failure
  }

  var plainText: String {
    parts.compactMap { part -> String? in
      if case let .text(text) = part { return text.text }
      return nil
    }
    .joined(separator: "\n\n")
  }

  func containsText(_ needle: String) -> Bool {
    parts.contains { part in
      guard case let .text(text) = part else { return false }
      return text.text.range(of: needle, options: [.caseInsensitive]) != nil
    }
  }

  mutating func upsert(_ part: ConversationPart) {
    guard let index = parts.firstIndex(where: { $0.id == part.id }) else {
      parts.append(part)
      return
    }
    parts[index] = ConversationPart.merged(existing: parts[index], incoming: part)
  }

  mutating func appendDelta(_ delta: String, toPart partID: String, kind: ConversationPart.TextKind) {
    if let index = parts.lastIndex(where: { $0.id == partID }) {
      // The part is taken out before it grows, so its text is not copied on every delta.
      guard case var .text(existing) = parts[index], existing.kind == kind else {
        if case var .reasoning(existing) = parts[index], kind == .reasoning,
           existing.text.count < Self.keptReasoning {
          existing.text += delta
          parts[index] = .reasoning(existing)
        }
        return
      }
      parts[index] = .text(TextPart(id: partID, kind: kind, text: ""))
      existing.text += delta
      parts[index] = .text(existing)
      return
    }
    let part = TextPart(id: partID, kind: kind, text: delta)
    parts.append(kind == .reasoning ? .reasoning(part) : .text(part))
  }

  static let keptReasoning = 4_000

  static func precedes(_ first: ConversationMessage, _ second: ConversationMessage) -> Bool {
    switch (first.carriedFrom != nil, second.carriedFrom != nil) {
    case (false, true): return false
    case (true, false): return true
    case (true, true), (false, false): return first.createdAt < second.createdAt
    }
  }

  mutating func keepOnlyWhatIsShown() {
    if role == .user { leaveOutCarriedHistory() }
    for index in parts.indices { keepOnlyWhatIsShown(at: index) }
  }

  mutating func keepOnlyWhatIsShown(ofPart partID: String) {
    if role == .user { leaveOutCarriedHistory() }
    guard let index = parts.lastIndex(where: { $0.id == partID }) else { return }
    keepOnlyWhatIsShown(at: index)
  }

  private mutating func keepOnlyWhatIsShown(at index: Int) {
    switch parts[index] {
    case var .reasoning(part) where part.text.count > Self.keptReasoning:
      part.text = String(part.text.prefix(Self.keptReasoning))
      parts[index] = .reasoning(part)
    case var .activity(activity) where activity.detailIsLong:
      activity.keepOnlyShownDetail()
      parts[index] = .activity(activity)
    default:
      break
    }
  }

  mutating func removePart(id partID: String) {
    parts.removeAll { $0.id == partID }
  }

  private mutating func leaveOutCarriedHistory() {
    guard parts.contains(where: { part in
      if case let .text(text) = part { return CarriedHistory.isIn(text.text) }
      return false
    }) else { return }
    parts = parts.compactMap { part in
      guard case var .text(text) = part, CarriedHistory.isIn(text.text) else { return part }
      text.text = CarriedHistory.without(text.text)
      return text.text.isEmpty ? nil : .text(text)
    }
  }
}

struct MessageFailure: Codable, Equatable, Sendable {
  var name: String
  var message: String
  var rateLimit: RateLimitHit?
  var isAbort: Bool { name == "MessageAbortedError" || name == "aborted" }
}

enum ConversationPart: Identifiable, Codable, Equatable, Sendable {
  case text(TextPart)
  case reasoning(TextPart)
  case activity(AgentActivity)
  case attachment(ConversationAttachment)

  enum TextKind: String, Codable, Equatable, Sendable {
    case text
    case reasoning
  }

  var id: String {
    switch self {
    case let .text(part), let .reasoning(part): return part.id
    case let .activity(activity): return activity.id
    case let .attachment(attachment): return attachment.id
    }
  }

  var isEmpty: Bool {
    switch self {
    case let .text(part), let .reasoning(part):
      return part.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    case .activity, .attachment:
      return false
    }
  }

  static func merged(existing: ConversationPart, incoming: ConversationPart) -> ConversationPart {
    guard case let .activity(old) = existing, case var .activity(new) = incoming else {
      return incoming
    }
    if new.name.isEmpty { new.name = old.name }
    if new.summary == nil { new.summary = old.summary }
    if new.detail == nil {
      new.detail = old.detail
      new.hiddenLines = old.hiddenLines
      new.hiddenBefore = old.hiddenBefore
    }
    if new.files.isEmpty { new.files = old.files }
    if new.startedAt == nil { new.startedAt = old.startedAt }
    if new.endedAt == nil { new.endedAt = old.endedAt }
    if new.plan == nil { new.plan = old.plan }
    if new.diff == nil { new.diff = old.diff }
    if new.kind == nil { new.kind = old.kind }
    if new.input == nil { new.input = old.input }
    if new.exitCode == nil { new.exitCode = old.exitCode }
    if new.subagent == nil { new.subagent = old.subagent }
    return .activity(new)
  }
}

extension ConversationMessage {
  static func keepingEditPlaces(
    _ read: [ConversationMessage], seenIn known: [ConversationMessage]
  ) -> [ConversationMessage] {
    let placed = known.flatMap(\.parts).compactMap { part -> (id: String, diff: FileDiff)? in
      guard case let .activity(step) = part, let diff = step.diff, diff.hunks != nil else { return nil }
      return (step.id, diff)
    }
    guard !placed.isEmpty else { return read }
    return read.map { message in
      var message = message
      message.parts = message.parts.map { part in
        guard case var .activity(step) = part, let diff = step.diff, diff.hunks == nil,
              let seen = placed.first(where: {
                ($0.id == step.id || $0.id.hasSuffix("-" + step.id)) && $0.diff.lines == diff.lines
              }) else { return part }
        step.diff = seen.diff
        return .activity(step)
      }
      return message
    }
  }
}

struct TextPart: Identifiable, Codable, Equatable, Sendable {
  let id: String
  var kind: ConversationPart.TextKind
  var text: String
}

struct AgentActivity: Identifiable, Codable, Equatable, Sendable {
  enum State: String, Codable, Equatable, Sendable {
    case pending
    case running
    case completed
    case failed
    case interrupted
  }

  enum Kind: String, Codable, Equatable, Sendable, CaseIterable {
    case edit, browse, read, search, command, agent, other
  }

  let id: String
  var name: String
  var kind: Kind?
  var input: String?
  var exitCode: Int?
  var subagent: SubagentRun?
  var summary: String?
  var state: State
  var detail: String?
  var files: [String]
  var startedAt: Date?
  var endedAt: Date?
  var plan: [PlanStep]?
  var hiddenLines: Int?
  var hiddenBefore: Int?
  var diff: FileDiff?
  var fileDiffs: [String: FileDiff]?
  var made: [String]?

  init(
    id: String,
    name: String,
    summary: String? = nil,
    state: State = .pending,
    detail: String? = nil,
    files: [String] = [],
    startedAt: Date? = nil,
    endedAt: Date? = nil,
    plan: [PlanStep]? = nil,
    diff: FileDiff? = nil,
    kind: Kind? = nil,
    input: String? = nil,
    exitCode: Int? = nil,
    subagent: SubagentRun? = nil
  ) {
    self.id = id
    self.name = name
    self.kind = kind
    self.input = input.flatMap { $0.isEmpty ? nil : $0 }
    self.exitCode = exitCode
    self.subagent = subagent
    self.summary = summary
    self.state = state
    self.detail = detail
    self.files = files
    self.startedAt = startedAt
    self.endedAt = endedAt
    self.plan = plan
    self.diff = diff
  }

  static let keptDetailLines = 40
  static let keptDetailCharacters = 16_000

  var detailIsLong: Bool {
    guard let detail else { return false }
    return detail.utf8.count > Self.keptDetailCharacters
      || detail.utf8.lazy.filter { $0 == 0x0A }.count >= Self.keptDetailLines
  }

  var showsItsEnd: Bool { AgentActivityGroup.runsInShell(self) && hiddenLines == nil }

  mutating func keepOnlyShownDetail() {
    guard let whole = detail?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
    let lines = whole.split(separator: "\n", omittingEmptySubsequences: false)
    let hidden = max(0, lines.count - Self.keptDetailLines)
    if showsItsEnd {
      detail = String(lines.suffix(Self.keptDetailLines).joined(separator: "\n").suffix(Self.keptDetailCharacters))
      if hidden > 0 { hiddenBefore = (hiddenBefore ?? 0) + hidden }
    } else {
      detail = String(lines.prefix(Self.keptDetailLines).joined(separator: "\n").prefix(Self.keptDetailCharacters))
      if hidden > 0 { hiddenLines = (hiddenLines ?? 0) + hidden }
    }
  }

  var headline: String {
    if let line = summary?.split(whereSeparator: \.isNewline)
      .first(where: { !$0.allSatisfy(\.isWhitespace) }) {
      return line.trimmingCharacters(in: .whitespaces)
    }
    if let file = files.first { return "\(spokenName) \((file as NSString).lastPathComponent)" }
    return spokenName
  }

  private var spokenName: String {
    guard name.contains("_"), !name.contains("__"), !name.contains(" ") else { return name }
    let words = name.replacingOccurrences(of: "_", with: " ")
    return words.prefix(1).uppercased() + words.dropFirst()
  }
}

struct SubagentRun: Codable, Equatable, Sendable {
  var steps: [String] = []
  var doing: String?
  var result: String?
  var toolUses: Int?
  var agent: String?
}

struct PlanStep: Codable, Equatable, Sendable {
  enum Status: String, Codable, Equatable, Sendable {
    case pending, inProgress, completed
  }

  var text: String
  var status: Status
}

struct ConversationAttachment: Identifiable, Codable, Equatable, Sendable {
  let id: String
  var displayName: String
  var url: URL?
  var mimeType: String?
  var byteCount: Int?
  var isAnalysable: Bool
  var asked: AskedRegion? = nil

  init(
    id: String,
    displayName: String,
    url: URL? = nil,
    mimeType: String? = nil,
    byteCount: Int? = nil,
    isAnalysable: Bool = true,
    asked: AskedRegion? = nil
  ) {
    self.id = id
    self.displayName = displayName
    self.url = url
    self.mimeType = mimeType
    self.byteCount = byteCount
    self.isAnalysable = isAnalysable
    self.asked = asked
  }
}
