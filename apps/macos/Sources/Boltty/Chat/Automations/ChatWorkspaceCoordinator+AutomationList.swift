import Foundation

extension ChatWorkspaceCoordinator {
  var toDoMarks: ToDoMarks {
    ToDoMarks(
      repeating: automations.repeating, standing: Set(automations.automations.compactMap(\.standing)), ticked: settled)
  }

  func automationRows(now: Date) -> [AutomationListRow] {
    guard !store.isReadOnly else { return [] }
    var newest: [UUID: Conversation] = [:]
    for chat in store.conversations {
      guard let automation = chat.automationID, newest[automation].map({ $0.updatedAt < chat.updatedAt }) ?? true
      else { continue }
      newest[automation] = chat
    }
    let waiting = automations.automations.filter { !isOnActive($0) }
    return AutomationListRow.rows(
      waiting, planned: routing.next().flatMap(AgentId.init(rawValue:)), now: now,
      comesBack: { self.routing.comesBack($0.providerID, now: now) }, latest: { newest[$0.id]?.id })
  }

  var toDos: [Automation] { automations.automations }

  private func isOnActive(_ automation: Automation) -> Bool {
    guard let chat = automation.lastRun?.conversationID.flatMap({ store.conversation(id: $0) }).map(store.asListed)
    else { return false }
    let isDone = automation.tickedAt != nil
    return isDone || automation.standing != nil || chat.hasUnread || chat.lastKnownState.blocksSending
  }

  func toDoReturns(_ chat: UUID, now: Date) -> Date? { automation(forChat: chat)?.next(after: now) }

  func tick(chat id: UUID, _ isTicked: Bool) {
    guard !store.isReadOnly, let chat = store.conversation(id: id).map(store.asListed) else { return }
    guard !chat.lastKnownState.blocksSending else {
      if isTicked { settled.insert(id) } else { settled.remove(id) }
      return store.objectWillChange.send()
    }
    let wasUnread = chat.hasUnread
    if isTicked { store.markRead(id) }
    guard let automation = automation(forChat: id), automation.lastRun?.conversationID == id else {
      if !isTicked { store.markUnread(id) }
      return
    }
    automations.update(automation.id) {
      $0.stand(!isTicked, chat: id)
      if !$0.repeats { $0.tickedAt = isTicked ? Date() : nil }
    }
    if isTicked {
      if wasUnread { readByTick.insert(id) }
    } else if readByTick.remove(id) != nil {
      store.markUnread(id)
    }
  }

  func tick(toDo id: UUID, _ isTicked: Bool, now: Date = Date()) {
    guard !store.isReadOnly else { return }
    automations.update(id) { $0.tickOff(isTicked, now: now) }
  }

  func letTickedGo() {
    readByTick = []
    guard !store.isReadOnly else { return }
    automations.delete { $0.tickedAt != nil }
  }

  func toDo(_ id: UUID) -> Automation? { automations.automation(id: id) }

  func save(_ draft: ToDoDraft, now: Date = Date()) -> HistoryPage? {
    guard !store.isReadOnly, !draft.isEmpty else { return nil }
    let words = draft.words.trimmingCharacters(in: .whitespacesAndNewlines)
    var schedule = draft.when.schedule, startsNow = draft.when == .now
    if case let .once(at)? = schedule, at <= now { (schedule, startsNow) = (nil, true) }
    let id: UUID
    if let old = draft.id.flatMap({ automations.automation(id: $0) }) {
      id = old.id
      automations.update(id) {
        if $0.request != words, $0.name == ChatTitle.clean($0.request) { $0.name = "" }
        $0.request = words
        if $0.providerID != draft.agent?.rawValue {
          ($0.providerID, $0.model, $0.reasoningEffort, $0.permissionMode) = (draft.agent?.rawValue, nil, nil, nil)
        }
      }
      if draft.folder != old.workingDirectory { move(toDo: id, to: draft.folder, now: now) }
      if schedule != old.schedule { automations.reschedule(id, to: schedule, now: now) }
    } else {
      id = automations.add(Automation(
        name: draft.name, request: words, providerID: draft.agent?.rawValue,
        workingDirectory: draft.folder, schedule: schedule, createdAt: now)).id
    }
    return startsNow ? startToDo(id) : .upNext
  }

  @discardableResult
  func startToDo(_ id: UUID) -> HistoryPage {
    onRunAutomationNow?(id)
    return automations.automation(id: id).map(isOnActive) == true ? .active : .upNext
  }

  /// Resumed, it goes on from now, so nothing missed meanwhile runs (`reschedule`).
  func setPaused(_ isPaused: Bool, toDo id: UUID) {
    guard !store.isReadOnly, let automation = automations.automation(id: id) else { return }
    if isPaused {
      automations.pause(id, because: .byPerson)
    } else if automation.repeats {
      automations.reschedule(id, to: automation.schedule)
    } else {
      automations.update(id) { $0.pausedBecause = nil }
    }
  }

  func move(toDo id: UUID, to folder: String, now: Date = Date()) {
    guard !store.isReadOnly, let automation = automations.automation(id: id) else { return }
    automations.update(id) { $0.move(to: folder) }
    if automation.repeats, automation.pausedBecause == .folderGone {
      automations.reschedule(id, to: automation.schedule, now: now)
    }
  }

  func deleteToDo(_ id: UUID) {
    guard !store.isReadOnly else { return }
    automations.delete(id)
  }

  func letOneOffsGo(withChats gone: Set<UUID>) {
    automations.delete { !$0.repeats && $0.hasRunAsScheduled && $0.lastRun?.conversationID.map(gone.contains) == true }
  }

  func settle(_ notice: Attention.Notice) -> Bool {
    guard notice.event == .finished || notice.event == .failed || notice.event == .limited,
          settled.remove(notice.conversationID) != nil, notice.event == .finished
    else { return false }
    tick(chat: notice.conversationID, true)
    return true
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
