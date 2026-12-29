import Foundation

enum GroupWork {
  static func step(_ part: GroupPart, messages: ArraySlice<ConversationMessage>) -> AgentActivity {
    let work = messages.filter { $0.role == .agent }
    let steps = PaletteTurnWork.steps(of: work).filter { !$0.isThought }
    let isOver = part.state.isOver
    var step = AgentActivity(
      id: part.key, name: "Agent",
      summary: String(localized: "\(name(part.to)): \(part.title)"),
      state: state(part.state), startedAt: part.startedAt, endedAt: part.endedAt, kind: .agent,
      subagent: SubagentRun(
        steps: steps.filter { $0.state != .running && $0.state != .pending }.map { ChatDeck.words(of: $0) },
        doing: isOver ? nil : "\(name(part.to)): \(ChatTimeline.liveWords(steps))",
        result: isOver ? part.report : nil, toolUses: steps.count, agent: part.to))
    if let changes = TurnChanges(id: part.key, messages: Array(work)) {
      step.files = changes.files.map(\.path)
      step.fileDiffs = Dictionary(uniqueKeysWithValues: changes.files.compactMap { file in
        file.diff.map { (file.path, $0) }
      })
    }
    return step
  }

  static func placed(
    _ steps: [(part: GroupPart, step: AgentActivity)], in messages: [ConversationMessage]
  ) -> [ConversationMessage] {
    var messages = messages
    for (part, step) in steps {
      let at = place(of: part, in: messages)
      let time = part.endedAt ?? part.startedAt ?? Date()
      messages.insert(ConversationMessage(
        id: step.id, role: .agent, createdAt: time, completedAt: part.state.isOver ? time : nil,
        parts: [.activity(step)]), at: at)
    }
    return messages
  }

  private static func place(of part: GroupPart, in messages: [ConversationMessage]) -> Int {
    let tag = "\n" + part.brief
    let given = messages.lastIndex { message in
      message.role == .agent && message.containsText("<task") && message.plainText.contains(tag)
    }.map { $0 + 1 } ?? messages.startIndex
    let told = messages[given...].firstIndex { $0.role == .user && GroupProtocol.isResults($0.plainText) }
      ?? messages.endIndex
    guard let ended = part.endedAt else { return told }
    return messages[given..<told].firstIndex { $0.createdAt > ended } ?? told
  }

  private static func state(_ state: GroupPart.State) -> AgentActivity.State {
    switch state {
    case .waiting: .pending
    case .working: .running
    case .done: .completed
    case .failed: .failed
    case .stopped, .skipped, .interrupted: .interrupted
    }
  }

  static func name(_ member: String) -> String { AgentId(rawValue: member)?.shortDisplayName ?? member }
}
