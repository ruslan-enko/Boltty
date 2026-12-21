import Foundation

extension AgentActivity.Kind {
  func counted(_ count: Int) -> String {
    switch self {
    case .edit: String(localized: "Edited \(count) files")
    case .browse: String(localized: "Visited \(count) pages")
    case .read: String(localized: "Read \(count) files")
    case .search: String(localized: "Ran \(count) searches")
    case .command: String(localized: "Ran \(count) commands")
    case .agent: String(localized: "Ran \(count) agents")
    case .other: String(localized: "Used \(count) tools")
    }
  }

  var progressive: String {
    switch self {
    case .edit: String(localized: "Editing…")
    case .browse: String(localized: "Browsing…")
    case .read: String(localized: "Reading…")
    case .search: String(localized: "Searching…")
    case .command: String(localized: "Running a command…")
    case .agent: String(localized: "Running an agent…")
    case .other: String(localized: "Using a tool…")
    }
  }

  func progressive(on name: String) -> String {
    switch self {
    case .edit: String(localized: "Editing \(name)")
    case .browse: String(localized: "Browsing \(name)")
    case .read: String(localized: "Reading \(name)")
    case .search: String(localized: "Searching \(name)")
    case .command: String(localized: "Running a command \(name)")
    case .agent: String(localized: "Running an agent \(name)")
    case .other: String(localized: "Using a tool \(name)")
    }
  }
}

enum AgentActivityGroup {
  typealias Kind = AgentActivity.Kind

  static let thoughtName = "boltty.thought"

  static func thought(id: String, text: String = "") -> AgentActivity {
    guard let read = reasoning(text) else {
      return AgentActivity(id: id, name: thoughtName, summary: String(localized: "Thought"), state: .completed)
    }
    return AgentActivity(id: id, name: thoughtName, summary: read.title, state: .completed, detail: read.rest)
  }

  static func reasoning(_ text: String) -> (title: String, rest: String?)? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if trimmed.hasPrefix("**"),
       let close = trimmed.range(of: "**", range: trimmed.index(trimmed.startIndex, offsetBy: 2)..<trimmed.endIndex) {
      let title = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<close.lowerBound]
        .trimmingCharacters(in: .whitespaces)
      let rest = plain(trimmed[close.upperBound...])
      if !title.isEmpty, !title.contains(where: \.isNewline) { return (title, rest.isEmpty ? nil : rest) }
    }
    let whole = plain(trimmed[...])
    let line = whole.prefix { !$0.isNewline }
      .drop { "#>-* ".contains($0) }
      .trimmingCharacters(in: .whitespaces)
    guard !line.isEmpty else { return nil }
    let saysMore = whole.contains(where: \.isNewline) || line.count > reasoningTitleLength
    return (line, saysMore ? whole : nil)
  }

  private static let reasoningTitleLength = 60

  private static func plain(_ text: Substring) -> String {
    text.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func isGroupable(_ activity: AgentActivity) -> Bool {
    activity.plan == nil && activity.name != AgentCompaction.toolName
  }

  static func kind(of activity: AgentActivity) -> Kind {
    if let kind = activity.kind { return kind }
    let named = kind(ofName: activity.name)
    if named != .other { return named }
    return activity.summary.map(kind(ofName:)) ?? .other
  }

  static func kind(ofName raw: String) -> Kind {
    let whole = raw.lowercased()
    if let known = knownNames[whole] { return known }
    let words = Set(Self.words(in: raw))
    func has(_ list: [String]) -> Bool { list.contains(where: words.contains) }
    if has(["todo", "todos", "task", "tasks"]) { return .other }
    if has(["agent", "subagent"]) { return .agent }
    if has(["web", "browser", "fetch", "navigate", "playwright", "chrome", "url", "browse"]) { return .browse }
    if has(["edit", "write", "patch", "delete", "move", "notebook", "replace", "create", "rename", "remove"]) { return .edit }
    if has(["grep", "glob", "search", "find", "query"]) { return .search }
    if has(["read", "view", "image", "list", "open", "cat", "ls"]) { return .read }
    if has(["bash", "shell", "exec", "execute", "command", "terminal", "run"]) { return .command }
    return .other
  }

  private static let knownNames: [String: Kind] = [
    "websearch": .browse, "webfetch": .browse, "web_search": .browse, "multiedit": .edit,
    "notebookedit": .edit, "apply_patch": .edit, "str_replace": .edit, "todowrite": .other,
    "bashoutput": .command, "killshell": .command,
  ]

  static func words(in name: String) -> [String] {
    var words: [String] = []
    var word = ""
    var previous: Character?
    for character in name {
      if !character.isLetter && !character.isNumber {
        if !word.isEmpty { words.append(word) }
        word = ""
      } else {
        if character.isUppercase, let previous, previous.isLowercase, !word.isEmpty {
          words.append(word)
          word = ""
        }
        word.append(character)
      }
      previous = character
    }
    if !word.isEmpty { words.append(word) }
    return words.map { $0.lowercased() }
  }

  static func summary(of activities: [AgentActivity]) -> String {
    var phrases: [String] = activities.contains(where: \.isThought) ? [String(localized: "Thought")] : []
    var stretch: [AgentActivity] = []
    func close() {
      defer { stretch = [] }
      guard let first = stretch.first else { return }
      phrases.append(stretch.count == 1 ? sentence(for: first) : kind(of: first).counted(stretch.count))
    }
    for activity in activities where !activity.isThought {
      if let first = stretch.first, kind(of: first) != kind(of: activity) { close() }
      stretch.append(activity)
    }
    close()
    return phrases.joined(separator: " • ")
  }

  static func sentence(for activity: AgentActivity) -> String {
    let kind = kind(of: activity)
    if activity.saysOnlyItsName, kind != .other { return kind.counted(1) }
    let headline = activity.headline
    guard let first = headline.first, first.isLowercase else { return headline }
    guard kind == .command else { return first.uppercased() + headline.dropFirst() }
    return headline.contains(where: { $0 == " " || $0 == "/" }) ? String(localized: "Ran \(headline)") : headline
  }

  static func progress(for activity: AgentActivity) -> String {
    if let doing = activity.subagent?.doing { return doing }
    let kind = kind(of: activity)
    if kind == .command {
      let line = activity.headline
      if let first = line.first, first.isUppercase { return line }
      if line.contains(where: { $0 == " " || $0 == "/" }) { return String(localized: "Running \(line)") }
    }
    if let file = activity.files.first {
      return kind.progressive(on: (file as NSString).lastPathComponent)
    }
    let said = activity.headline
    return said.isEmpty || said.caseInsensitiveCompare(activity.name) == .orderedSame ? kind.progressive : said
  }

  static func id(of activities: [AgentActivity]) -> String {
    "group:" + ((activities.first { !$0.isThought } ?? activities.first)?.id ?? "")
  }
}

extension AgentActivity {
  var isThought: Bool { name == AgentActivityGroup.thoughtName }

  var saysOnlyItsName: Bool { (summary ?? "").isEmpty && files.isEmpty }
}

struct PaletteTurnWork: Equatable {
  let id: String
  let startedAt: Date
  let endedAt: Date
  let steps: [AgentActivity]
  let isOpen: Bool
  var liveWords: String? = nil

  var text: String {
    let seconds = max(1, Int(endedAt.timeIntervalSince(startedAt).rounded()))
    if let liveWords {
      return String(localized: "turn.live", defaultValue: "\(liveWords) \(Self.duration(seconds))",
                    comment: "A running turn's line: what the agent does now and for how long")
    }
    let count = String(localized: "\(steps.count) steps", comment: "How many steps a turn took")
    return String(localized: "Worked \(Self.duration(seconds)) · \(count)")
  }

  var kinds: [AgentActivity.Kind?] {
    var seen: [AgentActivity.Kind?] = []
    for step in steps {
      let kind: AgentActivity.Kind? = step.isThought ? nil : AgentActivityGroup.kind(of: step)
      if !seen.contains(kind) { seen.append(kind) }
    }
    return Array(seen.prefix(5))
  }

  static func duration(_ seconds: Int) -> String {
    let hours = seconds / 3600
    let minutes = seconds % 3600 / 60
    let rest = seconds % 60
    if hours > 0 { return String(localized: "\(hours)h \(minutes)m") }
    if minutes > 0 { return String(localized: "\(minutes)m \(rest)s") }
    return String(localized: "\(rest)s")
  }

  static func steps(of messages: [ConversationMessage]) -> [AgentActivity] {
    messages.flatMap { message in
      message.parts.compactMap { part -> AgentActivity? in
        switch part {
        case let .activity(activity) where activity.plan == nil: return activity
        case let .reasoning(reasoning) where !part.isEmpty:
          return AgentActivityGroup.thought(id: reasoning.id, text: reasoning.text)
        case .activity, .reasoning, .text, .attachment: return nil
        }
      }
    }
  }

  static func words(of message: ConversationMessage) -> ConversationMessage? {
    guard message.role == .agent else { return message }
    var kept = message
    kept.parts = message.parts.filter { part in
      switch part {
      case .activity, .reasoning: false
      case .text, .attachment: true
      }
    }
    let attached = Set(kept.fileCards)
    for path in message.fileCards where !attached.contains(path) {
      let url = URL(fileURLWithPath: path)
      kept.parts.append(.attachment(ConversationAttachment(
        id: "made-\(path)", displayName: url.lastPathComponent, url: url, isAnalysable: false)))
    }
    return PaletteChatMessageView.draws(kept) ? kept : nil
  }
}

enum PaletteTranscriptItem: Equatable {
  case message(ConversationMessage, folded: Bool)
  case turnWork(PaletteTurnWork)
  case agentChange(PaletteAgentChange)
  case time(PaletteTimeCaption)
}

struct PaletteTimeCaption: Equatable {
  let id: String
  let date: Date

  static let pause: TimeInterval = 60 * 60

  static func shows(_ date: Date, after earlier: Date?, calendar: Calendar = .current) -> Bool {
    guard let earlier else { return false }
    return date.timeIntervalSince(earlier) >= pause || !calendar.isDate(date, inSameDayAs: earlier)
  }

  @MainActor
  func text(now: Date = Date(), calendar: Calendar = .current) -> String {
    if calendar.isDate(date, inSameDayAs: now)
      || calendar.isDate(date, inSameDayAs: calendar.date(byAdding: .day, value: -1, to: now) ?? now) {
      return Self.relative.string(from: date)
    }
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    if days < 7 { return Self.formatter("EEEEjmm").string(from: date) }
    if calendar.isDate(date, equalTo: now, toGranularity: .year) { return Self.formatter("MMMdjmm").string(from: date) }
    return Self.formatter("yMMMdjmm").string(from: date)
  }

  @MainActor private static let relative: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    formatter.doesRelativeDateFormatting = true
    return formatter
  }()

  @MainActor private static var formatters: [String: DateFormatter] = [:]

  @MainActor private static func formatter(_ template: String) -> DateFormatter {
    if let made = formatters[template] { return made }
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate(template)
    formatters[template] = formatter
    return formatter
  }
}

struct PaletteAgentChange: Equatable {
  let id: String
  let agent: AgentId

  var text: String { String(localized: "Continued in \(agent.displayName)") }
}

enum PaletteTranscript {
  static func items(
    for messages: [ConversationMessage],
    isBusy: Bool,
    openTurns: Set<String> = [],
    agent: String? = nil
  ) -> [PaletteTranscriptItem] {
    var items: [PaletteTranscriptItem] = []
    var lastSpeaker: String?
    var lastAt: Date?
    var request: ConversationMessage?
    var work: [ConversationMessage] = []

    func flush(isLast: Bool) {
      defer { work = [] }
      let ended = work.compactMap { $0.completedAt ?? $0.createdAt }.max()
      work = joined(AgentPlan.fold(work))
      guard let request else {
        items += work.map { .message($0, folded: false) }
        return
      }
      let words = work.compactMap(PaletteTurnWork.words(of:)).map { PaletteTranscriptItem.message($0, folded: false) }
      let steps = PaletteTurnWork.steps(of: work)
      if !(isLast && isBusy), !steps.isEmpty {
        items.append(.turnWork(PaletteTurnWork(
          id: request.id,
          startedAt: request.createdAt,
          endedAt: ended ?? request.createdAt,
          steps: steps,
          isOpen: openTurns.contains(request.id)
        )))
      }
      items += words
    }

    for message in messages {
      let speaker = message.carriedFrom ?? agent
      defer {
        lastSpeaker = speaker
        lastAt = message.completedAt ?? message.createdAt
      }
      if message.role == .user {
        flush(isLast: false)
        if PaletteTimeCaption.shows(message.createdAt, after: lastAt) {
          items.append(.time(PaletteTimeCaption(id: "time-\(message.id)", date: message.createdAt)))
        }
        if let lastSpeaker, let speaker, lastSpeaker != speaker, let next = AgentId(rawValue: speaker) {
          items.append(.agentChange(PaletteAgentChange(id: "agent-\(message.id)", agent: next)))
        }
        items.append(.message(message, folded: false))
        request = message
      } else {
        work.append(message)
      }
    }
    flush(isLast: true)
    return items
  }

  private static func segments(of message: ConversationMessage) -> [PaletteSegment] {
    message.paletteSegments
  }

  static func joined(_ messages: [ConversationMessage]) -> [ConversationMessage] {
    var joined: [ConversationMessage] = []
    var carried: ConversationMessage?
    for message in messages {
      var next = message
      if var stretch = carried, stretch.role == message.role {
        stretch.parts += message.parts
        stretch.completedAt = message.completedAt
        stretch.failure = message.failure
        next = stretch
      } else if let stretch = carried {
        joined.append(stretch)
      }
      carried = nil
      if next.role == .agent, !hasWords(next) { carried = next } else { joined.append(next) }
    }
    if let carried { joined.append(carried) }
    return joined
  }

  static func rowID(of id: String, in messages: [ConversationMessage]) -> String {
    var start: String?
    for message in messages {
      guard message.role == .agent else {
        start = nil
        if message.id == id { return id }
        continue
      }
      let row = start ?? message.id
      if message.id == id { return row }
      start = hasWords(message) ? nil : row
    }
    return id
  }

  private static func hasWords(_ message: ConversationMessage) -> Bool {
    message.paletteSegments.contains(where: \.isText)
  }
}

extension PaletteSegment {
  var isText: Bool {
    if case .text = self { return true }
    return false
  }
}
