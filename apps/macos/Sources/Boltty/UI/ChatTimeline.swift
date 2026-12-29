import Foundation

@MainActor
struct ChatTimeline {
  let preview: BolttyAISessionPreview
  let visibleMessages: [ConversationMessage]
  let drawn: [ConversationMessage]
  let liveWork: [AgentActivity]
  let holdsTurn: Bool
  let body: ConversationMessage?

  init(_ preview: BolttyAISessionPreview) {
    self.preview = preview
    visibleMessages = preview.visibleMessages
    drawn = visibleMessages.filter(PaletteChatMessageView.draws)
    holdsTurn = preview.isBusy || preview.question.map { !$0.isLate } == true
    liveWork = holdsTurn ? PaletteTurnWork.steps(of: Array(drawn.reversed().prefix { $0.role != .user }.reversed())) : []
    body = Self.bodyMessage(for: preview, visible: visibleMessages)
  }

  var isTranscript: Bool { !visibleMessages.isEmpty || body != nil }

  var requestCount: Int { visibleMessages.lazy.filter { $0.role == .user }.count }

  var workingWords: String {
    let words = Self.liveWords(liveWork)
    guard let note = preview.note else { return words }
    switch note.kind {
    case .retry: return String(localized: "Retrying: \(note.text)")
    case .status, .warning: return liveWork.contains { $0.state == .running && !$0.isThought } ? words : note.text
    }
  }

  var livePlan: [PlanStep]? {
    let turn = drawn.reversed().prefix { $0.role != .user }
    for message in turn {
      for part in message.parts.reversed() {
        guard case let .activity(row) = part, let steps = row.plan, !steps.isEmpty else { continue }
        return steps
      }
    }
    return nil
  }

  var streamedRowID: String? {
    preview.messages.last { $0.role == .agent && $0.completedAt == nil }
      .map { PaletteTranscript.rowID(of: $0.id, in: drawn) }
  }

  func items(openTurns: Set<String> = []) -> [PaletteTranscriptItem] {
    if let body { return [.message(body, folded: false)] }
    return PaletteTranscript.items(
      for: drawn, isBusy: holdsTurn, openTurns: openTurns, agent: preview.agent.rawValue, room: preview.group)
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

  func onlyRun(in turn: String) -> String? {
    guard let start = drawn.firstIndex(where: { $0.id == turn }) else { return nil }
    let work = drawn[(start + 1)...].prefix { $0.role != .user }
    let runs = PaletteTranscript.joined(AgentPlan.fold(Array(work))).flatMap(\.paletteSegments)
      .compactMap { segment -> [AgentActivity]? in
        guard case let .group(activities) = segment, PaletteActivityGroupView.hasHead(activities) else { return nil }
        return activities
      }
    return runs.count == 1 ? runs.first.map(AgentActivityGroup.id(of:)) : nil
  }

  func changes(in items: [PaletteTranscriptItem], undoes: Bool) -> [String: TurnChanges] {
    var changes = TurnChanges.byRow(
      items: items, messages: drawn, isBusy: preview.isBusy, live: preview.group?.live)
    guard undoes, !preview.isBusy, preview.question == nil,
          let last = drawn.last(where: { $0.role == .user }),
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
    if let thought = work.last, thought.isThought { return thought.headline }
    return liveStep(work).map(AgentActivityGroup.progress(for:)) ?? String(localized: "Thinking")
  }

  private nonisolated static func liveStep(_ work: [AgentActivity]) -> AgentActivity? {
    guard work.last?.isThought != true else { return nil }
    return work.last { ($0.state == .running || $0.state == .pending) && !$0.isThought }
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

  nonisolated static func copyOffers(
    in items: [PaletteTranscriptItem], isBusy: Bool, live: Set<String>? = nil
  ) -> Set<String> {
    var request: String?
    let messages = items.compactMap { item -> ConversationMessage? in
      if case let .message(message, _) = item { return message }
      return nil
    }
    var offers = Set<String>()
    for (index, message) in messages.enumerated() {
      if message.role == .user { request = message.id }
      guard message.role == .agent, message.completedAt != nil, !message.copyableText.isEmpty else { continue }
      if let live {
        let isLast = index + 1 == messages.count || messages[index + 1].role == .user
        if isLast, request.map(live.contains) != true { offers.insert(message.id) }
        continue
      }
      let next = index + 1 < messages.count ? messages[index + 1] : nil
      if next?.role == .user || (next == nil && !isBusy) { offers.insert(message.id) }
    }
    return offers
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
