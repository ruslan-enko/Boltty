import Foundation

@MainActor
struct ChatTimeline {
  let preview: BolttyAISessionPreview
  let visibleMessages: [ConversationMessage]
  let drawn: [ConversationMessage]
  let liveMessages: [ConversationMessage]
  let liveWork: [AgentActivity]
  let body: ConversationMessage?

  init(_ preview: BolttyAISessionPreview) {
    self.preview = preview
    visibleMessages = preview.visibleMessages
    drawn = visibleMessages.filter(PaletteChatMessageView.draws)
    (liveMessages, liveWork) = Self.splitLiveWork(
      drawn, holdsWork: preview.isBusy && preview.question == nil)
    body = Self.bodyMessage(for: preview, visible: visibleMessages)
  }

  var isTranscript: Bool { !visibleMessages.isEmpty || body != nil }

  var requestCount: Int { visibleMessages.lazy.filter { $0.role == .user }.count }

  var workingWords: String {
    let words = Self.liveWords(liveWork)
    guard let note = preview.note else { return words }
    switch note.kind {
    case .retry: return String(localized: "Retrying · \(note.text)")
    case .status, .warning: return liveWork.contains { $0.state == .running && !$0.isThought } ? words : note.text
    }
  }

  var briefWorkingWords: String {
    if let note = preview.note, note.kind == .retry { return workingWords }
    return Self.briefWords(liveWork)
  }

  nonisolated static func briefWords(_ work: [AgentActivity]) -> String {
    guard let last = work.last, !last.isThought, last.state == .running || last.state == .pending
    else { return String(localized: "Thinking") }
    return String(localized: "Working")
  }

  func turns(mentioning query: String) -> Set<String> {
    guard !query.isEmpty else { return [] }
    var turns = Set<String>()
    var request: String?
    for message in drawn {
      if message.role == .user {
        request = message.id
      } else if let request, !turns.contains(request), ChatFind.mentions(query, in: message.copyableText) {
        turns.insert(request)
      }
    }
    return turns
  }

  var planProgress: PlanProgress? {
    let turn = drawn.reversed().prefix { $0.role != .user }
    for message in turn {
      for part in message.parts.reversed() {
        guard case let .activity(row) = part, let steps = row.plan else { continue }
        return PlanProgress(steps)
      }
    }
    return nil
  }

  var workingOutput: String? {
    guard let running = liveWork.last(where: { $0.state == .running && !$0.isThought }),
          let detail = running.detail
    else { return nil }
    let lines = TerminalText.clean(detail).split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
      .suffix(AgentPaletteMetrics.workingOutputLines)
    return lines.isEmpty ? nil : lines.joined(separator: "\n")
  }

  var streamedRowID: String? {
    preview.messages.last { $0.role == .agent && $0.completedAt == nil }
      .map { PaletteTranscript.rowID(of: $0.id, in: drawn) }
  }

  func items(expandedTurns: Set<String>, foldedTurns: Set<String> = []) -> [PaletteTranscriptItem] {
    if let body { return [.message(body, folded: false)] }
    return PaletteTranscript.items(
      for: liveMessages, isBusy: preview.isBusy, expandedTurns: expandedTurns, foldedTurns: foldedTurns,
      agent: preview.agent.rawValue)
  }

  func changes(in items: [PaletteTranscriptItem], undoes: Bool) -> [String: TurnChanges] {
    var changes = TurnChanges.byRow(items: items, messages: liveMessages, isBusy: preview.isBusy)
    guard undoes, !preview.isBusy, preview.question == nil,
          let last = liveMessages.last(where: { $0.role == .user }),
          last.carriedFrom == nil, !last.id.hasPrefix("pending-"),
          let row = changes.first(where: { $0.value.id == last.id })?.key
    else { return changes }
    changes[row]?.undoFrom = last
    return changes
  }

  var saidNothing: Bool {
    body == nil && !preview.messages.reversed().prefix { $0.role != .user }.contains { message in
      message.role == .agent
        && !message.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
  }

  func question(before answerID: String) -> ConversationMessage? {
    guard let index = preview.messages.firstIndex(where: { $0.id == answerID }) else { return nil }
    return preview.messages[..<index].last { $0.role == .user }
  }

  func edits(_ message: ConversationMessage) -> Bool {
    preview.canBranch && !preview.isBusy && preview.question == nil && message.role == .user
      && message.id != body?.id && !message.copyableText.isEmpty
  }

  func regenerates(_ message: ConversationMessage, offersCopy: Bool) -> Bool {
    preview.canBranch && !preview.isBusy && offersCopy && message.role == .agent
      && question(before: message.id).map(edits) == true
  }

  nonisolated static func liveWords(_ work: [AgentActivity]) -> String {
    let thought = work.lastIndex(where: \.isThought)
    if let thought, !work[(thought + 1)...].contains(where: { !$0.isThought }) {
      return work[thought].headline
    }
    guard let doing = work.last(where: { ($0.state == .running || $0.state == .pending) && !$0.isThought })
    else { return String(localized: "Thinking") }
    return AgentActivityGroup.progress(for: doing)
  }

  nonisolated static func answeredQuestions(in items: [PaletteTranscriptItem]) -> Set<String> {
    var answered = Set<String>()
    var waiting: [String] = []
    for item in items {
      guard case let .message(message, _) = item else { continue }
      if message.role == .user {
        waiting.append(message.id)
      } else {
        answered.formUnion(waiting)
        waiting = []
      }
    }
    return answered
  }

  nonisolated static func copyOffers(in items: [PaletteTranscriptItem], isBusy: Bool) -> Set<String> {
    let messages = items.compactMap { item -> ConversationMessage? in
      if case let .message(message, _) = item { return message }
      return nil
    }
    var offers = Set<String>()
    for (index, message) in messages.enumerated()
    where message.role == .agent && message.completedAt != nil && !message.copyableText.isEmpty {
      let next = index + 1 < messages.count ? messages[index + 1] : nil
      if next?.role == .user || (next == nil && !isBusy) { offers.insert(message.id) }
    }
    return offers
  }

  private static func splitLiveWork(
    _ drawn: [ConversationMessage], holdsWork: Bool
  ) -> ([ConversationMessage], [AgentActivity]) {
    var messages = drawn
    guard holdsWork else { return (messages, []) }
    var work: [AgentActivity] = []
    while let last = messages.last, last.role == .agent {
      let words = last.parts.lastIndex { part in
        switch part {
        case let .text(text): !text.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .attachment: true
        case .reasoning, .activity: false
        }
      }
      work = last.parts[(words.map { $0 + 1 } ?? 0)...].compactMap { part in
        switch part {
        case let .activity(activity): return activity
        case let .reasoning(reasoning) where !part.isEmpty:
          return AgentActivityGroup.thought(id: reasoning.id, text: reasoning.text)
        case .reasoning, .text, .attachment: return nil
        }
      } + work
      guard let words else {
        messages.removeLast()
        continue
      }
      var kept = last
      kept.parts = Array(last.parts[...words])
      if PaletteChatMessageView.draws(kept) { messages[messages.count - 1] = kept } else { messages.removeLast() }
      break
    }
    return (messages, work)
  }

  private static func bodyMessage(
    for preview: BolttyAISessionPreview, visible: [ConversationMessage]
  ) -> ConversationMessage? {
    guard visible.isEmpty, preview.question == nil, !preview.withholdsAnswer else { return nil }
    let body = preview.displayBody.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !body.isEmpty else { return nil }
    let isRequest = [preview.retryPrompt, preview.title].contains {
      $0?.trimmingCharacters(in: .whitespacesAndNewlines) == body
    }
    return ConversationMessage(
      id: "body-\(preview.id)", role: isRequest ? .user : .agent,
      createdAt: .distantPast, completedAt: .distantPast,
      parts: [.text(TextPart(id: "body", kind: .text, text: body))])
  }
}

struct PlanProgress: Equatable {
  let done: Int
  let total: Int
  let current: String?

  init?(_ steps: [PlanStep]) {
    let done = steps.filter { $0.status == .completed }.count
    guard steps.count > 1, done < steps.count else { return nil }
    self.done = done
    total = steps.count
    current = (steps.first { $0.status == .inProgress } ?? steps.first { $0.status != .completed })?.text
  }

  var fraction: Double { Double(done) / Double(total) }

  func saying(_ words: String) -> String {
    String(localized: "\(done) of \(total) · \(words)")
  }
}
