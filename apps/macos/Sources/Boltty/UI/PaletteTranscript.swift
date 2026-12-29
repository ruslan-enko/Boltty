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
    let kind = declaredKind(of: activity)
    guard kind == .browse, let input = activity.input, !isAddress(input) else { return kind }
    return .search
  }

  private static func declaredKind(of activity: AgentActivity) -> Kind {
    if let kind = activity.kind { return kind }
    let named = kind(ofName: activity.name)
    if named != .other { return named }
    return activity.summary.map(kind(ofName:)) ?? .other
  }

  static func runsInShell(_ activity: AgentActivity) -> Bool {
    let kind = kind(of: activity)
    return kind == .command
      || (kind == .read || kind == .search) && activity.input != nil && self.kind(ofName: activity.name) == .command
  }

  private static func isAddress(_ input: String) -> Bool {
    input.contains("://") || input.hasPrefix("www.") || (!input.contains(" ") && input.contains("."))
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
    let calls = activities.filter { !$0.isThought }
    if calls.isEmpty { return activities.first?.headline ?? "" }
    if calls.count == 1 { return ChatDeck.words(of: calls[0]) }
    var order: [Kind] = []
    var counts: [Kind: Int] = [:]
    var files: [Kind: Set<String>] = [:]
    for call in calls {
      let kind = kind(of: call)
      if counts[kind] == nil { order.append(kind) }
      let isSeen = kind == .edit || kind == .read
        ? call.files.first.map { !files[kind, default: []].insert($0).inserted } ?? false : false
      counts[kind, default: 0] += isSeen ? 0 : 1
    }
    return order.enumerated().reduce("") { said, next in
      let phrase = next.element.counted(counts[next.element] ?? 1)
      guard next.offset > 0 else { return phrase }
      let rest = phrase.prefix(1).lowercased() + phrase.dropFirst()
      return String(localized: "run.joined", defaultValue: "\(said), \(rest)",
                    comment: "What a run of work did, one phrase after another: Edited 2 files, ran 2 commands")
    }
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
    if runsInShell(activity) {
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

  var subagentDiffs: [FileDiff] { subagent == nil ? [] : fileDiffs.map { Array($0.values) } ?? [] }

  var perFile: [AgentActivity] {
    guard let fileDiffs, files.count > 1, state != .failed, subagent == nil else { return [self] }
    return files.map { path in
      AgentActivity(
        id: "\(id)#\(path)", name: name, state: state, files: [path],
        startedAt: startedAt, endedAt: endedAt, diff: fileDiffs[path], kind: .edit)
    }
  }
}

struct PaletteTurnWork: Equatable {
  let id: String
  let startedAt: Date
  let endedAt: Date
  let steps: [AgentActivity]
  let isOpen: Bool
  /// In a group: whose turn it is and how it stands.
  var turn: GroupRoom.Turn?

  var opens: Bool { turn == nil || !steps.isEmpty }

  var text: String {
    if let turn {
      switch turn.state {
      case .works: return Self.running(turn.doing)
      case .waits: return Self.running(String(localized: "Comes next"))
      case .broke: return String(localized: "didn't finish")
      case .stopped: return Self.running(String(localized: "Stopped"))
      case .over where steps.isEmpty: return ""
      case .over: break
      }
      let seconds = max(1, Int(endedAt.timeIntervalSince(startedAt).rounded()))
      return String(
        localized: "group.turn.worked", defaultValue: "worked for \(Self.duration(seconds))",
        comment: "After an agent's name in a group chat: Claude worked for 1m 12s")
    }
    let seconds = max(1, Int(endedAt.timeIntervalSince(startedAt).rounded()))
    return String(localized: "Worked for \(Self.duration(seconds))")
  }

  private static func running(_ words: String) -> String {
    guard let first = words.first, !words.dropFirst().prefix(1).contains(where: \.isUppercase) else { return words }
    return first.lowercased() + words.dropFirst()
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
      message.parts.flatMap { part -> [AgentActivity] in
        switch part {
        case let .activity(activity) where activity.plan == nil: return activity.perFile
        case let .reasoning(reasoning) where !part.isEmpty:
          return [AgentActivityGroup.thought(id: reasoning.id, text: reasoning.text)]
        case .activity, .reasoning, .text, .attachment: return []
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

  static func answer(of work: [ConversationMessage]) -> ConversationMessage? {
    let said = work.compactMap(words(of:))
    guard var answer = said.last(where: { !$0.copyableText.isEmpty }) ?? said.last else { return nil }
    if let whole = work.first(where: { $0.id == answer.id }) {
      let isText = { (part: ConversationPart) in if case .text = part { !part.isEmpty } else { false } }
      let isWork = { (part: ConversationPart) in
        switch part {
        case .activity, .reasoning: true
        case .text, .attachment: false
        }
      }
      if let last = whole.parts.lastIndex(where: isText),
         let before = whole.parts[..<last].lastIndex(where: isWork) {
        let earlier = Set(whole.parts[..<before].filter(isText).map(\.id))
        answer.parts.removeAll { isText($0) && earlier.contains($0.id) }
      }
    }
    var seen = Set(answer.fileCards)
    let made = said.filter { $0.id != answer.id }.flatMap(\.parts).filter { part in
      guard case let .attachment(attachment) = part, let path = attachment.url?.path else { return false }
      return seen.insert(path).inserted
    }
    answer.parts += made
    answer.failure = work.last?.failure ?? answer.failure
    return answer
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
    agent: String? = nil,
    room: GroupRoom? = nil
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
      let steps = PaletteTurnWork.steps(of: work)
      if let turn = room?.turns[request.id] {
        let isOpen = openTurns.contains(request.id)
        items.append(.turnWork(PaletteTurnWork(
          id: request.id, startedAt: request.createdAt, endedAt: turn.isLive ? request.createdAt : ended ?? request.createdAt,
          steps: steps, isOpen: isOpen, turn: turn)))
        let shown = isOpen ? work
          : turn.isLive ? work.compactMap(PaletteTurnWork.words(of:)) : [PaletteTurnWork.answer(of: work)].compactMap { $0 }
        items += shown.map { .message($0, folded: false) }
        return
      }
      guard !(isLast && isBusy), !steps.isEmpty else {
        items += work.compactMap(PaletteTurnWork.words(of:)).map { .message($0, folded: false) }
        return
      }
      let isOpen = openTurns.contains(request.id)
      items.append(.turnWork(PaletteTurnWork(
        id: request.id,
        startedAt: request.createdAt,
        endedAt: ended ?? request.createdAt,
        steps: steps,
        isOpen: isOpen
      )))
      items += (isOpen ? work : [PaletteTurnWork.answer(of: work)].compactMap { $0 }).map { .message($0, folded: false) }
    }

    for message in messages {
      let speaker = room == nil ? message.carriedFrom ?? agent : nil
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
