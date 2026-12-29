import Foundation

enum StatusBarIconState: Equatable, Sendable {
  case idle
  case attention
}

struct StatusBarSnapshot: Equatable, Sendable {
  let iconState: StatusBarIconState
  let accessibilityLabel: String

  static let idle = StatusBarSnapshot(
    iconState: .idle,
    accessibilityLabel: "Boltty"
  )
}

struct BolttyAISessionItem: Equatable, Identifiable, Sendable {
  let id: UUID
  let title: String
  var subtitle: String
  let agent: AgentId
  let isCurrent: Bool
  var updatedAt: Date
  var state: AgentReportedState? = nil
  var hasUnread: Bool = false
  var isAskBoltty = false
  var askedRegionPath: String? = nil
  var automationID: UUID? = nil
  var repeats = false
  var stands = false
  var isTicked = false
  var pinnedAt: Date? = nil
  var workingDirectory: String? = nil
  var progress = ChatProgress()
  var members: [GroupRoom.Member] = []

  var isGroup: Bool { members.count > 1 }
  var isLive: Bool { state == .running || state == .blocked }
  var isOnCard: Bool { isLive || isNews }
  var isNews: Bool { hasUnread || stands }
}

struct ToDoMarks: Equatable {
  var repeating: Set<UUID> = []
  var standing: Set<UUID> = []
  var ticked: Set<UUID> = []
}

enum BolttyAISessionList {
  static func items(
    conversations: [Conversation],
    transcripts: [UUID: ConversationTranscript] = [:],
    damagedIDs: Set<UUID> = [],
    selectedID: UUID?,
    query: String = "",
    toDos: ToDoMarks = ToDoMarks()
  ) -> [BolttyAISessionItem] {
    let rows = conversations.filter {
      !$0.isAskBoltty || transcripts[$0.id]?.messages.isEmpty == false
        || $0.sentFiles.contains { $0.asked != nil }
    }.map { conversation in
      let agent = AgentId(rawValue: conversation.providerID) ?? .custom
      let transcript = transcripts[conversation.id] ?? ConversationTranscript()
      let stands = toDos.standing.contains(conversation.id)
      return BolttyAISessionItem(
        id: conversation.id,
        title: ChatTitle.forRow(conversation, transcript: transcript),
        subtitle: subtitle(
          for: conversation,
          transcript: transcript,
          damaged: damagedIDs.contains(conversation.id),
          previewLimit: rowPreviewLimit
        ),
        agent: agent,
        isCurrent: conversation.id == selectedID,
        updatedAt: conversation.updatedAt,
        state: conversation.lastKnownState.reportedState,
        hasUnread: conversation.hasUnread,
        isAskBoltty: conversation.isAskBoltty,
        askedRegionPath: conversation.isAskBoltty
          ? conversation.sentFiles.last { $0.asked != nil }?.path : nil,
        automationID: conversation.automationID,
        repeats: conversation.automationID.map(toDos.repeating.contains) ?? false,
        stands: stands,
        isTicked: conversation.lastKnownState.blocksSending && toDos.ticked.contains(conversation.id),
        pinnedAt: conversation.pinnedAt,
        workingDirectory: conversation.workingDirectory,
        progress: ChatProgress.of(conversation, transcript, stands: stands)
      )
    }
    let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    return filter(searching ? rows : latestRunOnly(rows), transcripts: transcripts, query: query)
  }

  static func latestRunOnly(_ rows: [BolttyAISessionItem]) -> [BolttyAISessionItem] {
    let newest = Dictionary(
      rows.compactMap { row in row.automationID.map { ($0, row) } },
      uniquingKeysWith: { $0.updatedAt >= $1.updatedAt ? $0 : $1 })
    return rows.filter { row in
      guard let automation = row.automationID else { return true }
      return newest[automation]?.id == row.id || row.isCurrent
        || row.state == .running || row.state == .blocked || row.hasUnread
    }
  }

  static func subtitle(
    for conversation: Conversation,
    transcript: ConversationTranscript,
    damaged: Bool,
    previewLimit: Int = .max
  ) -> String {
    if damaged {
      return String(localized: "History couldn't be read")
    }
    switch conversation.lastKnownState {
    case .working: return liveStep(in: transcript) ?? String(localized: "Working…")
    case .waiting: return String(localized: "Waiting for you")
    case .failed: return RowFigure.failed
    case .interrupted: return String(localized: "Interrupted when Boltty quit")
    case .rateLimited: return String(localized: "Limit used up")
    case .idle: break
    }
    if conversation.isAskBoltty {
      let answer = transcript.messages.last { $0.role == .agent && !$0.plainText.isEmpty }
      return plainPreview(AskBolttyMark.stripped(answer?.plainText ?? ""), limit: previewLimit)
    }
    guard let message = transcript.messages.last(where: { !$0.plainText.isEmpty }) else {
      return conversation.draft.isEmpty ? String(localized: "No messages yet") : conversation.draft
    }
    return plainPreview(message.plainText, limit: previewLimit)
  }

  static func liveTrail(in transcript: ConversationTranscript, limit: Int = 2) -> [String] {
    guard let asked = transcript.messages.lastIndex(where: { $0.role == .user }) else { return [] }
    var done: [String] = []
    for message in transcript.messages[(asked + 1)...] where message.role == .agent {
      for part in message.parts {
        switch part {
        case let .reasoning(reasoning):
          if let title = AgentActivityGroup.reasoning(reasoning.text)?.title { done.append(title) }
        case let .activity(activity)
          where activity.state != .running && activity.state != .pending && activity.plan == nil:
          done.append(AgentActivityGroup.sentence(for: activity))
        default:
          continue
        }
      }
    }
    let now = liveStep(in: transcript)
    if let now, done.last == now { done.removeLast() }
    var shown: [String] = []
    for line in done.reversed() where !shown.contains(line) && line != now {
      shown.append(line)
      if shown.count == limit { break }
    }
    return shown
  }

  static func liveStep(in transcript: ConversationTranscript) -> String? {
    guard let reply = transcript.messages.last, reply.role == .agent,
          reply.completedAt == nil, let part = reply.parts.last
    else { return nil }
    switch part {
    case let .reasoning(reasoning):
      return AgentActivityGroup.reasoning(reasoning.text)?.title ?? String(localized: "Thinking…")
    case let .activity(activity) where activity.state == .running || activity.state == .pending:
      return AgentActivityGroup.progress(for: activity)
    default:
      return nil
    }
  }

  static let rowPreviewLimit = 400

  static func plainPreview(_ markdown: String, limit: Int = .max) -> String {
    var lines: [String] = []
    var length = 0
    var rest = markdown[...]
    while !rest.isEmpty, length <= limit {
      let end = rest.firstIndex(where: \.isNewline) ?? rest.endIndex
      let raw = rest[..<end]
      rest = end == rest.endIndex ? rest[end...] : rest[rest.index(after: end)...]
      guard !raw.isEmpty else { continue }
      var line = raw.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix("```") || line.hasPrefix("~~~") { continue }
      if PreviewMarkup.rule.hasMatch(in: line) { continue }
      if line.hasPrefix("|") {
        line = line.split(separator: "|")
          .map { $0.trimmingCharacters(in: .whitespaces) }
          .filter { !$0.isEmpty }
          .joined(separator: ", ")
      }
      line = PreviewMarkup.leadingMarker.replacing(in: line, with: "")
      line = PreviewMarkup.link.replacing(in: line, with: "$1")
      line = line.replacingOccurrences(of: "**", with: "")
      line = line.replacingOccurrences(of: "`", with: "")
      line = PreviewMarkup.emphasis.replacing(in: line, with: "$1")
      if !line.isEmpty {
        lines.append(line)
        length += line.count + 1
      }
    }
    return lines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private enum PreviewMarkup {
    static let leadingMarker = compile(#"^(#{1,6}\s+|>\s?|[-*+]\s+(\[[ xX]\]\s+)?|\d+[.)]\s+)"#)
    static let link = compile(#"!?\[([^\]]*)\]\([^)]*\)"#)
    static let emphasis = compile(#"(?<![\w*])\*(?=\S)([^*\n]+?)(?<=\S)\*(?![\w*])"#)
    static let rule = compile(
      #"^\|?(?:\s*:?-{3,}:?\s*\|)*\s*:?-{3,}:?\s*\|?$|^(?:[*_]\s*){3,}$"#
    )

    private static func compile(_ pattern: String) -> NSRegularExpression {
      try! NSRegularExpression(pattern: pattern)
    }
  }

  static func holding(_ items: [BolttyAISessionItem], to held: [BolttyAISessionItem]) -> [BolttyAISessionItem] {
    let position = Dictionary(held.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    let heldDay = Dictionary(held.map { ($0.id, $0.updatedAt) }, uniquingKeysWith: { first, _ in first })
    let fresh = items.filter { position[$0.id] == nil }
    let kept = items.filter { position[$0.id] != nil }
      .sorted { position[$0.id]! < position[$1.id]! }
      .map { item -> BolttyAISessionItem in
        var item = item
        if let day = heldDay[item.id] { item.updatedAt = day }
        return item
      }
    return fresh + kept
  }

  static func filter(
    _ rows: [BolttyAISessionItem],
    transcripts: [UUID: ConversationTranscript] = [:],
    query: String
  ) -> [BolttyAISessionItem] {
    filter(rows, transcript: { transcripts[$0] }, query: query)
  }

  static func filter(
    _ rows: [BolttyAISessionItem],
    transcript: (UUID) -> ConversationTranscript?,
    query: String
  ) -> [BolttyAISessionItem] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return rows }
    return rows.filter { row in
      if row.title.localizedCaseInsensitiveContains(trimmed) { return true }
      if let transcript = transcript(row.id) {
        return transcript.messages.reversed().contains { $0.containsText(trimmed) }
      }
      return row.subtitle.localizedCaseInsensitiveContains(trimmed)
    }
  }

  static func namedFirst(_ rows: [BolttyAISessionItem], query: String) -> [BolttyAISessionItem] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return rows }
    let isNamed = { (row: BolttyAISessionItem) in row.title.localizedCaseInsensitiveContains(trimmed) }
    return rows.filter(isNamed) + rows.filter { !isNamed($0) }
  }

  static let snippetLead = 24

  static func snippet(of query: String, in text: String) -> String? {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, let found = text.range(of: trimmed, options: .caseInsensitive) else { return nil }
    let plain = plainPreview(String(text[text.lineRange(for: found)]), limit: rowPreviewLimit)
    guard let place = plain.range(of: trimmed, options: .caseInsensitive) else { return nil }
    let before = plain[..<place.lowerBound]
    guard before.count > snippetLead else { return plain }
    let cut = before.suffix(snippetLead)
    let start = cut.firstIndex(of: " ").map { cut.index(after: $0) } ?? cut.startIndex
    return "…" + plain[start...]
  }

  static func displayPath(_ absolute: String) -> String {
    let trimmed = absolute.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "~" }
    let home = WorkingDirectoryResolver.homeDirectoryPath
    if trimmed == home { return "~" }
    if trimmed.hasPrefix(home + "/") {
      return String(trimmed.dropFirst(home.count + 1))
    }
    if trimmed == "/" { return "/" }
    return (trimmed as NSString).abbreviatingWithTildeInPath
  }
}

extension ConversationExecutionState {
  var reportedState: AgentReportedState {
    switch self {
    case .idle: .finished
    case .working: .running
    case .waiting: .blocked
    case .failed, .interrupted, .rateLimited: .failed
    }
  }
}

enum ChatTitle {
  static func forRow(_ conversation: Conversation, transcript: ConversationTranscript) -> String {
    let files = conversation.sentFiles
    let stored = clean(conversation.title, files: files)
    if conversation.hasOwnName, !stored.isEmpty { return stored }
    let untitled = conversation.title == ConversationEngine.untitled
    if let request = firstRequest(in: transcript) {
      let whole = clean(request, files: files)
      if !whole.isEmpty, untitled || stored.isEmpty || isCut(stored, of: whole) {
        return whole
      }
    }
    if !stored.isEmpty, !untitled { return stored }
    return files.first?.name ?? conversation.title
  }

  static func clean(_ text: String, files: [SentFile] = []) -> String {
    var text = String(liftingFiles(in: text, files: files).prefix(rawLimit))
    if text.contains(where: { "[<\"/~".contains($0) }) {
      for removal in Pattern.removals {
        text = removal.replacing(in: text, with: "")
      }
      text = shorteningPaths(in: text)
    }
    let words = text.split(whereSeparator: \.isWhitespace)
    var title = ""
    for word in words {
      if title.count + word.count + 1 > displayLimit {
        return title.isEmpty ? String(word.prefix(displayLimit)) + "…" : title + "…"
      }
      title += title.isEmpty ? String(word) : " " + word
    }
    return title
  }

  static let rawLimit = 600
  static let displayLimit = 240

  static func namingMaterial(
    _ conversation: Conversation,
    transcript: ConversationTranscript
  ) -> ChatNaming.Material? {
    let reply = transcript.messages.last { $0.role == .agent && !$0.plainText.isEmpty }
    guard let reply else { return nil }
    let request = firstRequest(in: transcript).map { clean($0, files: conversation.sentFiles) } ?? ""
    return ChatNaming.Material(request: request, reply: reply.plainText)
  }

  private static func firstRequest(in transcript: ConversationTranscript) -> String? {
    guard let message = transcript.messages.first(where: { $0.role == .user }) else { return nil }
    let text = message.parts.compactMap { part -> String? in
      guard case let .text(text) = part, text.kind == .text else { return nil }
      return text.text
    }.joined(separator: " ")
    return text.isEmpty ? nil : text
  }

  private static func isCut(_ stored: String, of whole: String) -> Bool {
    let opening = stored.hasSuffix("…") ? String(stored.dropLast()) : stored
    let trimmed = opening.trimmingCharacters(in: .whitespaces)
    return !trimmed.isEmpty && whole.hasPrefix(trimmed)
  }

  private static func liftingFiles(in text: String, files: [SentFile]) -> String {
    guard !files.isEmpty else { return text }
    let byPath = files.sorted { $0.path.count > $1.path.count }
    let spellings: [(text: String, file: SentFile)] =
      files.compactMap { file in file.expansion.map { ($0, file) } }
        .sorted { $0.text.count > $1.text.count }
      + byPath.flatMap { file in [("\"\(file.path)\"", file), (file.path, file)] }
    var text = text
    for (spelling, file) in spellings where text.contains(spelling) {
      text = text.replacingOccurrences(of: spelling, with: name(of: file))
    }
    return text
  }

  private static func name(of file: SentFile) -> String {
    let own = URL(fileURLWithPath: file.path).lastPathComponent
    return file.expansion == nil && own == file.name ? file.name : ""
  }

  private static func shorteningPaths(in text: String) -> String {
    let text = NSMutableString(string: text)
    for (pattern, quoted) in [(Pattern.quotedPath, true), (Pattern.barePath, false)] {
      let matches = pattern.matches(in: text as String, range: NSRange(location: 0, length: text.length))
      for match in matches.reversed() {
        let found = text.substring(with: match.range(at: 1))
        let ours = quoted && found.contains("/Application Support/Boltty/")
        let last = ours ? "" : (found as NSString).lastPathComponent
        text.replaceCharacters(in: match.range, with: last)
      }
    }
    return text as String
  }

  private enum Pattern {
    static let removals = [
      compile(#"\[Selected on screen[\s\S]*?(?:</screen-text>\]|\.png"?\])"#),
      compile(#"\[Selected on[^\]]*$"#),
      compile(#"<pasted-text>[\s\S]*?</pasted-text>"#),
      compile(#"<pasted-text>[\s\S]*$"#),
      compile(#"<screen-text>[\s\S]*?</screen-text>"#),
      compile(#"<screen-text>[\s\S]*$"#),
      compile(#"<screen-labels>[\s\S]*?</screen-labels>"#),
      compile(#"<screen-labels>[\s\S]*$"#),
      compile(#""(?:~|/)[^"\n]*$"#),
    ]
    static let quotedPath = compile(#""((?:~|/)[^"\n]+)""#)
    static let barePath = compile(#"(?<![\w/:."])((?:~/|/)(?:[^\s/"]+/)+[^\s/"]+)"#)

    private static func compile(_ pattern: String) -> NSRegularExpression {
      try! NSRegularExpression(pattern: pattern)
    }
  }
}

private extension NSRegularExpression {
  func replacing(in string: String, with template: String) -> String {
    stringByReplacingMatches(
      in: string, range: NSRange(string.startIndex..., in: string), withTemplate: template
    )
  }

  func hasMatch(in string: String) -> Bool {
    firstMatch(in: string, range: NSRange(string.startIndex..., in: string)) != nil
  }
}
