import Foundation

extension ChatWorkspaceCoordinator {
  func automationRows(now: Date) -> [AutomationListRow] {
    guard !store.isReadOnly else { return [] }
    var newest: [UUID: Conversation] = [:]
    for chat in store.conversations {
      guard let automation = chat.automationID, newest[automation].map({ $0.updatedAt < chat.updatedAt }) ?? true
      else { continue }
      newest[automation] = chat
    }
    let runs = automations.automations.compactMap { $0.lastRun?.conversationID }.compactMap { store.conversation(id: $0) }
    let items = BolttyAISessionList.items(conversations: runs, transcripts: store.transcripts, selectedID: nil)
    let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    return AutomationListRow.rows(automations.automations, now: now) { automation in
      let run = automation.lastRun?.conversationID.flatMap { byID[$0] }
      return AutomationListRow.Chat(
        run: run, asks: run.flatMap { NowFeed.waits($0) ? preview(for: $0.id)?.question?.prompt : nil },
        latest: run?.id ?? newest[automation.id]?.id)
    }
  }

  /// Off pauses it; on goes on from now, so nothing missed meanwhile runs (`reschedule`).
  func setAutomation(_ id: UUID, isOn: Bool) {
    guard !store.isReadOnly, let automation = automations.automation(id: id) else { return }
    if isOn {
      automations.reschedule(id, to: automation.schedule)
    } else {
      automations.pause(id, because: .byPerson)
    }
  }

  func recordAutomationOutcome(_ notice: Attention.Notice) {
    let id = notice.conversationID
    guard !store.isReadOnly, let automation = store.conversation(id: id)?.automationID else { return }
    let messages = store.transcript(id: id).messages
    switch notice.event {
    case .finished:
      let said = AnswerReading.reply(in: messages)
        .map { BolttyAISessionList.plainPreview($0.plainText, limit: AutomationListRow.saidLimit) }
      automations.update(automation) { $0.finish(chat: id, said: said, failed: false) }
    case .failed, .limited:
      let why = messages.last { $0.failure != nil }?.failure.flatMap(AgentFailureReport.brief)
      automations.update(automation) { $0.finish(chat: id, said: nil, failed: true, why: why) }
    case .needsApproval, .needsAnswer: break
    }
  }
}
