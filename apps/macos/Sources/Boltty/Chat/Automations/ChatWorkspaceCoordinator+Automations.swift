import Foundation

extension ChatWorkspaceCoordinator {
  func startAutomationRun(_ automation: Automation, due: Date, now: Date = Date()) -> AutomationRun {
    var run = AutomationRun(due: due)
    if let previous = automation.lastRun?.conversationID,
       store.conversation(id: previous)?.lastKnownState.blocksSending == true || outbox.isSending(previous) {
      run.skipped = .stillWorking
      return run
    }
    if failuresInARow(of: automation) >= Automation.failuresBeforePause {
      run.skipped = .failedTooOften
      return run
    }
    var isFolder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: automation.workingDirectory, isDirectory: &isFolder),
          isFolder.boolValue
    else {
      run.skipped = .folderGone
      return run
    }
    let launchable = launchableProviderIDs()
    let providerID: String
    if let fixed = automation.providerID {
      guard launchable.contains(fixed) else {
        run.skipped = .noAgent
        return run
      }
      guard !isSpent(fixed, now: now) else {
        run.skipped = .agentSpent
        return run
      }
      providerID = fixed
    } else {
      let order = routingOrder()
      guard !order.isEmpty else {
        run.skipped = .noAgent
        return run
      }
      guard let fresh = order.first(where: { !isSpent($0, now: now) }) else {
        run.skipped = .agentSpent
        return run
      }
      providerID = fresh
    }
    let defaults = newChatSettings(for: providerID)
    let ownSettings = automation.providerID == providerID
    let conversation = store.createConversation(
      title: automation.shownName,
      workingDirectory: automation.workingDirectory,
      providerID: providerID,
      model: ownSettings ? automation.model ?? defaults.model : defaults.model,
      reasoningEffort: ownSettings ? automation.reasoningEffort ?? defaults.effort : defaults.effort,
      permissionMode: ownSettings ? automation.permissionMode ?? defaults.permissionMode : defaults.permissionMode,
      readOnly: automation.readOnly
    )
    store.giveName(automation.shownName, to: conversation.id)
    store.setAutomation(automation.id, for: conversation.id)
    outbox.start(
      automation.request, pictures: [], in: conversation.id,
      routedFrom: automation.providerID == nil ? providerID : nil)
    run.started = now
    run.conversationID = conversation.id
    run.providerID = providerID
    return run
  }

  func failuresInARow(of automation: Automation) -> Int {
    var failures = 0
    for run in automation.runs.reversed() {
      guard let id = run.conversationID else { continue }
      if let scheduled = automation.scheduledAt, run.due <= scheduled { break }
      guard let state = store.conversation(id: id)?.lastKnownState,
            state == .failed || state == .rateLimited
      else { break }
      failures += 1
    }
    return failures
  }

  func automation(forChat id: UUID) -> Automation? {
    store.conversation(id: id)?.automationID.flatMap { automations.automation(id: $0) }
  }

  func repetition(of id: UUID) -> AutomationRepetition? {
    guard !store.isReadOnly, let conversation = store.conversation(id: id), !conversation.isAskBoltty
    else { return nil }
    if let automation = automation(forChat: id) {
      return AutomationRepetition(schedule: automation.schedule, anchor: automation.createdAt,
                                  pausedBecause: automation.pausedBecause)
    }
    guard let request = request(in: id, question: nil) else { return nil }
    return AutomationRepetition(schedule: nil, anchor: request.createdAt, pausedBecause: nil)
  }

  func setRepeat(_ id: UUID, question messageID: String?, to schedule: AutomationSchedule?) {
    guard !store.isReadOnly, let conversation = store.conversation(id: id) else { return }
    if let automation = automation(forChat: id) {
      if let schedule {
        automations.reschedule(automation.id, to: schedule)
      } else {
        automations.delete(automation.id)
      }
      return
    }
    guard let schedule, let request = request(in: id, question: messageID) else { return }
    repeatChat(
      conversation,
      named: conversation.hasOwnName ? conversation.title : ChatTitle.clean(request.plainText),
      request: request.plainText, providerID: conversation.providerID, on: schedule)
  }

  func repeatSentRequest(_ id: UUID, named name: String?, request: String, on schedule: AutomationSchedule) {
    guard !store.isReadOnly, let conversation = store.conversation(id: id), !conversation.isAskBoltty else { return }
    if let automation = automation(forChat: id) {
      automations.reschedule(automation.id, to: schedule)
      return
    }
    if let name { store.giveName(name, to: id) }
    repeatChat(
      conversation,
      named: name ?? (conversation.hasOwnName ? conversation.title : ChatTitle.clean(request)),
      request: request,
      providerID: outbox.isRoutedAutomatically(id) ? nil : conversation.providerID, on: schedule)
  }

  private func repeatChat(
    _ conversation: Conversation, named name: String, request: String, providerID: String?,
    on schedule: AutomationSchedule
  ) {
    let made = automations.add(Automation(
      name: name,
      request: request,
      providerID: providerID,
      model: providerID == nil ? nil : conversation.model,
      reasoningEffort: providerID == nil ? nil : conversation.reasoningEffort,
      permissionMode: providerID == nil ? nil : conversation.permissionMode,
      readOnly: conversation.readOnly,
      workingDirectory: conversation.workingDirectory,
      schedule: schedule))
    store.setAutomation(made.id, for: conversation.id)
  }

  func runAutomationNow(chat id: UUID) {
    guard let automation = automation(forChat: id) else { return }
    onRunAutomationNow?(automation.id)
  }

  private func request(in id: UUID, question messageID: String?) -> ConversationMessage? {
    let questions = store.transcript(id: id).messages.filter {
      $0.role == .user && $0.carriedFrom == nil
        && !$0.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    if let messageID { return questions.first { $0.id == messageID } }
    return questions.last
  }
}

struct AutomationRepetition: Equatable {
  var schedule: AutomationSchedule?
  var anchor: Date
  var pausedBecause: AutomationRun.Skip?
}
