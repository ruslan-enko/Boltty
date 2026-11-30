import Combine
import Foundation

@MainActor
protocol BolttyAIConversations: AnyObject {
  func switcherItems() -> [BolttyAISessionItem]

  func sessionTranscripts() -> [UUID: ConversationTranscript]

  func transcriptForSearch(_ id: UUID) -> ConversationTranscript?

  func earlierRequests(limit: Int, skipping: UUID?) -> [String]

  func panelDidHide()

  var conversationsChanged: AnyPublisher<Void, Never> { get }

  func conversation(id: UUID) -> Conversation?

  func startConversation(
    prompt: String, id: UUID, workingDirectory: String, providerID: String?,
    pictures: [ConversationAttachment]
  ) -> UUID?

  func launchableProviderIDs() -> [String]

  func listedProviderIDs() -> [String]

  func defaultWorkingDirectory() -> String

  func setWorkingDirectory(_ path: String, for id: UUID)

  func canChangeWorkingDirectory(of id: UUID) -> Bool

  func recentWorkingDirectories() -> [String]


  func acceptsAttachments(providerID: String) -> Bool
  func usesComputer(providerID: String?) -> Bool

  func routingFallback() -> AgentRoutingFallback?

  func plannedProviderID() -> String?

  func commands(providerID: String, folder: String) async -> [AgentCommand]

  func canFork(_ id: UUID) -> Bool
  func fork(_ id: UUID, after messageID: String?) -> UUID?
  func forkAgents(for id: UUID) -> [AgentId]
  func fork(_ id: UUID, after messageID: String?, into providerID: String) -> UUID?

  func previewUndo(_ id: UUID, from questionID: String) async -> Result<FileUndo, Error>
  func undoChanges(_ id: UUID, from questionID: String) async -> String?

  func recordSentFiles(_ files: [SentFile], in id: UUID)

  func sendFollowUp(_ prompt: String, pictures: [ConversationAttachment], to id: UUID) -> Bool

  @discardableResult
  func queueFollowUp(
    _ prompt: String, pictures: [ConversationAttachment], to id: UUID
  ) -> BolttyAIFollowUp.QueuedSend

  @discardableResult
  func steerFollowUp(
    _ prompt: String, pictures: [ConversationAttachment], to id: UUID
  ) -> BolttyAIFollowUp.QueuedSend

  func canSteer(_ id: UUID) -> Bool

  func setPermissionMode(_ mode: String?, for id: UUID)

  func cyclePermissionMode(for id: UUID)

  func modelMenu(for id: UUID) -> BolttyAIModelMenu?

  func chooseModel(_ option: AgentModelOption, for id: UUID)

  func chooseEffort(_ effort: String?, for id: UUID)

  @discardableResult
  func cancelQueuedFollowUp(for id: UUID) -> String?

  func finderLocation(forRow id: UUID) -> URL?

  func canDeleteChat(_ id: UUID) -> Bool

  func deleteChat(id: UUID) async

  func setAddressedConversation(_ id: UUID?)

  func keepChat(_ id: UUID)

  func preview(for id: UUID) -> BolttyAISessionPreview?

  func observePreview(of id: UUID, _ handler: (@Sendable () -> Void)?)

  @discardableResult
  func answer(_ question: AgentQuestion, with values: [String]) async throws -> Bool

  var providerAvailability: AgentAvailability? { get }
  var hasInstalledAgent: Bool { get }

  func saveDraft(_ draft: PromptDraft, for id: UUID)
  func stopConversation(id: UUID) async

  func usage(providerID: String) -> AgentUsage?
  func awaitsUsage(providerID: String) -> Bool
  func refreshUsage()
  func refreshModelsIfStale()
  func contextUsage(for id: UUID) -> AgentContextUsage?
  func canCompact(_ id: UUID) -> Bool
  func refreshContext(for id: UUID)
  func compact(_ id: UUID)
  var usageChanged: AnyPublisher<Void, Never> { get }
}

extension BolttyAIConversations {
  func usesComputer(providerID: String?) -> Bool { false }

  func finderLocation(forRow id: UUID) -> URL? { nil }
  func canDeleteChat(_ id: UUID) -> Bool { false }
  func deleteChat(id: UUID) async {}
  func usage(providerID: String) -> AgentUsage? { nil }
  func awaitsUsage(providerID: String) -> Bool { false }
  func commands(providerID: String, folder: String) async -> [AgentCommand] { [] }
  func canFork(_ id: UUID) -> Bool { false }
  func fork(_ id: UUID, after messageID: String?) -> UUID? { nil }
  func forkAgents(for id: UUID) -> [AgentId] { [] }
  func fork(_ id: UUID, after messageID: String?, into providerID: String) -> UUID? { nil }
  func previewUndo(_ id: UUID, from questionID: String) async -> Result<FileUndo, Error> {
    .failure(AgentClientError.sessionNotFound)
  }
  func undoChanges(_ id: UUID, from questionID: String) async -> String? { nil }
  func contextUsage(for id: UUID) -> AgentContextUsage? { nil }
  func canCompact(_ id: UUID) -> Bool { false }
  func refreshContext(for id: UUID) {}
  func compact(_ id: UUID) {}
  func refreshUsage() {}
  func refreshModelsIfStale() {}
  var usageChanged: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }

  func sessionTranscripts() -> [UUID: ConversationTranscript] { [:] }
  func transcriptForSearch(_ id: UUID) -> ConversationTranscript? { nil }
  func earlierRequests(limit: Int, skipping: UUID?) -> [String] { [] }
  func panelDidHide() {}

  func listedProviderIDs() -> [String] { [] }

  func keepChat(_ id: UUID) {}

  func recentWorkingDirectories() -> [String] { [] }

  @discardableResult
  func steerFollowUp(
    _ prompt: String, pictures: [ConversationAttachment], to id: UUID
  ) -> BolttyAIFollowUp.QueuedSend {
    queueFollowUp(prompt, pictures: pictures, to: id)
  }
  func canSteer(_ id: UUID) -> Bool { false }
  func setPermissionMode(_ mode: String?, for id: UUID) {}
  func cyclePermissionMode(for id: UUID) {}
  func modelMenu(for id: UUID) -> BolttyAIModelMenu? { nil }
  func chooseModel(_ option: AgentModelOption, for id: UUID) {}
  func chooseEffort(_ effort: String?, for id: UUID) {}

  func startConversation(prompt: String, id: UUID, workingDirectory: String) -> UUID? {
    startConversation(
      prompt: prompt, id: id, workingDirectory: workingDirectory, providerID: nil, pictures: [])
  }
}

extension ChatWorkspaceCoordinator: BolttyAIConversations {
  var conversationsChanged: AnyPublisher<Void, Never> {
    store.objectWillChange
      .map { _ in () }
      .eraseToAnyPublisher()
  }

  var providerAvailability: AgentAvailability? {
    guard engine.hasProbed else { return nil }
    return automaticProviderID() == nil ? .notInstalled : .available(version: nil)
  }

  var hasInstalledAgent: Bool { engine.registry.installations.contains(where: \.isInstalled) }

  func switcherItems() -> [BolttyAISessionItem] {
    BolttyAISessionList.items(
      conversations: store.orderedConversations,
      transcripts: store.transcripts,
      damagedIDs: store.damagedConversationIDs,
      selectedID: store.selectedConversationID
    )
  }

  func finderLocation(forRow id: UUID) -> URL? {
    store.conversation(id: id) == nil ? nil : store.folder(of: id)
  }

  func canDeleteChat(_ id: UUID) -> Bool { store.conversation(id: id) != nil }

  func deleteChat(id: UUID) async {
    await engine.deleteConversation(id: id)
  }

  func sessionTranscripts() -> [UUID: ConversationTranscript] {
    store.transcripts
  }

  func transcriptForSearch(_ id: UUID) -> ConversationTranscript? {
    store.transcript(id: id)
  }

  func earlierRequests(limit: Int, skipping: UUID?) -> [String] {
    let listed = Set(listedProviderIDs())
    let hidden = listed.isEmpty ? [] : Set(AgentHistory.tabOrder.map(\.rawValue)).subtracting(listed)
    let chats = store.orderedConversations.compactMap { conversation -> EarlierRequests.Chat? in
      guard !conversation.isAskBoltty, conversation.id != skipping,
            !hidden.contains(conversation.providerID) else { return nil }
      return EarlierRequests.Chat(updatedAt: conversation.updatedAt) { [weak self] in
        self.map { EarlierRequests.requests(in: $0.requestsSent(in: conversation)) } ?? []
      }
    }
    return EarlierRequests.newestFirst(across: chats, limit: limit)
  }

  private func requestsSent(in conversation: Conversation) -> [ConversationMessage] {
    let messages = store.transcript(id: conversation.id).messages
    var sent = messages.filter { $0.role == .user && $0.carriedFrom == nil }
    if let pending = pendingPanelPrompts[conversation.id], messages.count == pending.messageCount {
      sent.append(ConversationMessage(
        id: "pending-\(conversation.id)", role: .user, createdAt: pending.sentAt,
        parts: [.text(TextPart(id: "prompt", kind: .text, text: pending.text))]))
    }
    return sent.map { SentFile.lift($0, files: conversation.sentFiles) }
  }

  func panelDidHide() {
    store.letColdTranscriptsGo()
  }

  func conversation(id: UUID) -> Conversation? {
    store.conversation(id: id)
  }

  func saveDraft(_ draft: PromptDraft, for id: UUID) { store.setPanelDraft(draft, for: id) }

  func stopConversation(id: UUID) async {
    if let queued = cancelQueuedFollowUp(for: id) {
      failedPanelPrompts[id] = queued
    }
    abandonPanelSend(for: id)
    await engine.stop(conversationID: id)
  }

  func setAddressedConversation(_ id: UUID?) {
    store.select(id)
  }

  func keepChat(_ id: UUID) {
    engine.keepAskBolttyChat(id: id)
  }

  func startConversation(
    prompt: String, id: UUID, workingDirectory: String, providerID requested: String?,
    pictures: [ConversationAttachment]
  ) -> UUID? {
    let automatic = requested == nil && routesAutomatically()
    let providerID = requested.map { launchableProviderIDs().contains($0) ? $0 : nil }
      ?? (automatic ? routingOrder(forPictures: !pictures.isEmpty).first : automaticProviderID())
    guard let providerID else { return nil }
    return startConversationInBackground(
      prompt: prompt,
      id: id,
      providerID: providerID,
      workingDirectory: workingDirectory,
      pictures: pictures,
      handsOver: automatic
    ).id
  }

  func defaultWorkingDirectory() -> String { store.defaultWorkingDirectory() }

  func setWorkingDirectory(_ path: String, for id: UUID) {
    guard canChangeWorkingDirectory(of: id) else { return }
    engine.moveToFolder(path, conversationID: id)
  }

  func canChangeWorkingDirectory(of id: UUID) -> Bool {
    guard let conversation = store.conversation(id: id) else { return false }
    if conversation.canChangeWorkingDirectory { return true }
    return !conversation.isAskBoltty
      && engine.registry.capabilities(forProviderID: conversation.providerID).contains(.folderMoving)
  }

  func recentWorkingDirectories() -> [String] {
    let places = store.conversations.map { (path: $0.workingDirectory, touched: $0.updatedAt) }
    return RecentFolders.list(places, home: WorkingDirectoryResolver.homeDirectoryPath) { path in
      var isDirectory: ObjCBool = false
      return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
        && isDirectory.boolValue
    }
  }

  func acceptsAttachments(providerID: String) -> Bool {
    engine.registry.capabilities(forProviderID: providerID).contains(.attachments)
  }

  func usesComputer(providerID: String?) -> Bool {
    let providers = providerID.map { [$0] } ?? engine.registry.ready.map(\.provider.rawValue)
    return providers.contains { engine.registry.capabilities(forProviderID: $0).contains(.computerUse) }
  }

  func recordSentFiles(_ files: [SentFile], in id: UUID) {
    store.recordSentFiles(files, for: id)
  }

  func plannedProviderID() -> String? { automaticProviderID() }

  func commands(providerID: String, folder: String) async -> [AgentCommand] {
    let capabilities = engine.registry.capabilities(forProviderID: providerID)
    guard capabilities.contains(.commands),
          let client = engine.registry.client(forProviderID: providerID)
    else { return [] }
    return await client.commands(folder: folder)
  }

  func usage(providerID: String) -> AgentUsage? { engine.usageByProvider[providerID] }
  func awaitsUsage(providerID: String) -> Bool { engine.awaitsUsage(providerID: providerID) }

  func refreshModelsIfStale() {
    engine.refreshModelsIfStale()
  }

  func refreshUsage() {
    Task { @MainActor [engine] in await engine.refreshUsage() }
  }

  func contextUsage(for id: UUID) -> AgentContextUsage? { engine.contextByConversation[id] }

  func canCompact(_ id: UUID) -> Bool {
    guard let conversation = store.conversation(id: id),
          conversation.remoteSessionID != nil,
          !conversation.lastKnownState.blocksSending
    else { return false }
    return engine.registry.capabilities(forProviderID: conversation.providerID)
      .contains(.compaction)
  }

  func refreshContext(for id: UUID) {
    Task { @MainActor [engine] in await engine.refreshContext(conversationID: id) }
  }

  func compact(_ id: UUID) {
    Task { @MainActor [engine] in await engine.compact(conversationID: id) }
  }

  func setPermissionMode(_ mode: String?, for id: UUID) {
    Task { @MainActor [engine] in await engine.setPermissionMode(mode, for: id) }
  }

  func cyclePermissionMode(for id: UUID) {
    let ladder = engine.permissionModes(for: id)
    guard ladder.count > 1, let current = engine.permissionMode(for: id),
          let index = ladder.firstIndex(of: current)
    else { return }
    setPermissionMode(ladder[(index + 1) % ladder.count].id, for: id)
  }

  func modelMenu(for id: UUID) -> BolttyAIModelMenu? {
    guard let conversation = store.conversation(id: id),
          let agent = AgentId(rawValue: conversation.providerID)
    else { return nil }
    let capabilities = engine.capabilities(for: id)
    let models = capabilities.contains(.modelSwitching) ? engine.models(for: id) : []
    let isGone = engine.modelIsGone(for: id)
    return BolttyAIModelMenu(
      agent: agent,
      models: models,
      current: isGone ? nil : models.option(for: conversation.model) ?? models.agentDefault,
      goneName: isGone ? conversation.model?.displayName : nil,
      efforts: capabilities.contains(.modelSwitching) ? engine.effortOptions(for: id) : [],
      effort: conversation.reasoningEffort,
      canResetEffort: capabilities.contains(.effortReset),
      permissionModes: engine.permissionModes(for: id),
      permissionMode: engine.permissionMode(for: id)
    )
  }

  func chooseModel(_ option: AgentModelOption, for id: UUID) {
    engine.chooseModel(option, for: id)
  }

  func chooseEffort(_ effort: String?, for id: UUID) {
    engine.chooseEffort(effort, for: id)
  }

  private func requestToRetryOnAnotherModel(in id: UUID) -> String? {
    let messages = store.transcript(id: id).messages
    guard store.conversation(id: id)?.lastKnownState == .failed,
          let failure = messages.last?.failure,
          AgentFailureReport.saysModelIsGone(failure) || AgentFailureReport.saysFreeLimitIsUsed(failure)
    else { return nil }
    return messages.last { $0.role == .user }?.plainText
  }

  private func modelChip(for conversation: Conversation) -> BolttyAIModelChip? {
    guard let menu = modelMenu(for: conversation.id),
          !menu.models.isEmpty || conversation.model != nil || !menu.permissionModes.isEmpty
    else { return nil }
    let name = menu.goneName ?? menu.current?.selection.displayName
      ?? conversation.model?.displayName ?? String(localized: "Default")
    let effort = conversation.reasoningEffort.map { level in
      menu.efforts.first { $0.value == level }?.label ?? AgentEffortOption.title(for: level)
    }
    var help = menu.goneName == nil
      ? String(localized: "Model and permissions for this chat")
      : String(localized: "\(menu.agent.shortDisplayName) no longer offers this model. Choose another.")
    let mode = menu.permissionMode.flatMap { $0 == menu.permissionModes.first ? nil : $0 }
    if let mode { help += "\n" + mode.summary }
    return BolttyAIModelChip(
      name: name,
      effort: effort,
      mode: mode?.title,
      isGone: menu.goneName != nil,
      help: help
    )
  }

  var usageChanged: AnyPublisher<Void, Never> {
    engine.$usageByProvider.map { _ in () }
      .merge(with: engine.$contextByConversation.map { _ in () }, engine.$usageAnswered.map { _ in () })
      .receive(on: RunLoop.main)
      .eraseToAnyPublisher()
  }

  func listedProviderIDs() -> [String] {
    let enabled = Set(AgentHistory.tabOrder.map(\.rawValue).filter(isProviderEnabled))
    let installed = engine.hasProbed
      ? Set(engine.registry.installations.filter(\.availability.isInstalled).map(\.provider.rawValue))
      : nil
    return AgentHistory.listed(enabled: enabled, installed: installed).map(\.rawValue)
  }

  func launchableProviderIDs() -> [String] {
    let ready = Set(engine.registry.ready.map(\.provider.rawValue)).filter(isProviderEnabled)
    return AgentHistory.tabOrder.map(\.rawValue).filter(ready.contains)
  }

  func routingFallback() -> AgentRoutingFallback? {
    guard !routesAutomatically(), let preferredID = preferredProviderID(),
          let preferred = AgentId(rawValue: preferredID),
          isProviderEnabled(preferredID),
          let usedID = automaticProviderID(),
          usedID != preferredID,
          let used = AgentId(rawValue: usedID),
          let installation = engine.registry.installation(for: preferred)
    else { return nil }
    return AgentRoutingFallback(
      preferred: preferred,
      used: used,
      reason: installation.statusText
    )
  }

  static func withAnswers(_ messages: [ConversationMessage]) -> [ConversationMessage] {
    var messages = messages
    for (index, message) in messages.enumerated() where message.role == .user {
      guard message.parts.contains(where: { part in
        if case let .attachment(attachment) = part { return attachment.asked != nil }
        return false
      }) else { continue }
      let answer = messages[(index + 1)...]
        .prefix { $0.role != .user }
        .map(\.plainText)
        .joined(separator: "\n\n")
      messages[index].parts = message.parts.map { part in
        guard case var .attachment(attachment) = part, attachment.asked != nil else { return part }
        attachment.asked?.answer = answer
        return .attachment(attachment)
      }
    }
    return messages
  }

  func preview(for id: UUID) -> BolttyAISessionPreview? {
    guard let conversation = store.conversation(id: id) else { return nil }
    let transcript = store.transcript(id: id)
    let lastAgentText = transcript.messages
      .last { $0.role == .agent && !$0.plainText.isEmpty }?
      .plainText
    let pending = pendingPanelPrompts[id]
    let capabilities = engine.registry.capabilities(forProviderID: conversation.providerID)
    var messages = transcript.messages
    if let pending, messages.count == pending.messageCount {
      messages.append(ConversationMessage(id: "pending-\(id)", role: .user, createdAt: pending.sentAt, parts: [.text(TextPart(id: "prompt", kind: .text, text: pending.text))]))
    }
    messages = LiftedRequests.lift(messages, files: conversation.sentFiles, in: id)
    if conversation.isAskBoltty { messages = Self.withAnswers(messages) }
    if let open = transcript.openInteraction, case let .plan(plan) = open.kind,
       let bubble = Self.planBubble(plan, id: open.id, unless: messages) {
      messages.append(bubble)
    }
    return BolttyAISessionPreview(
      id: conversation.id,
      title: conversation.title,
      agent: AgentId(rawValue: conversation.providerID) ?? .custom,
      state: pending != nil && conversation.lastKnownState != .waiting ? .running : conversation.lastKnownState.reportedState,
      body: lastAgentText ?? store.subtitle(for: id),
      question: (transcript.openInteraction
        ?? (pending != nil || conversation.lastKnownState.blocksSending ? nil : transcript.lateQuestion))
        .flatMap { question(from: $0, in: id) },
      messages: messages,
      canStop: pending != nil
        || (conversation.remoteSessionID != nil && capabilities.canEndTurn),
      stopIsAbrupt: capabilities.endingTurnIsAbrupt,
      canSteer: pending == nil && engine.canSteer(id),
      modelChip: modelChip(for: conversation),
      notice: engine.notices[id]?.text,
      folderIsGone: engine.notices[id]?.folderIsGone == true,
      canChooseFolder: canChangeWorkingDirectory(of: id),
      handOverNote: handOvers[id]?.sentence,
      retryPrompt: failedPanelPrompts[id]
        ?? (pending == nil && !conversation.draft.isEmpty ? conversation.draft : nil)
        ?? requestToRetryOnAnotherModel(in: id),
      queuedPrompt: queuedPanelPrompts[id],
      canFork: engine.canFork(id),
      forkAgents: forkAgents(for: id),
      canUndo: engine.canUndoChanges(id)
    )
  }

  func previewUndo(_ id: UUID, from questionID: String) async -> Result<FileUndo, Error> {
    await engine.previewUndo(id, from: questionID)
  }

  func undoChanges(_ id: UUID, from questionID: String) async -> String? {
    await engine.undoChanges(id, from: questionID)
  }

  func canFork(_ id: UUID) -> Bool { engine.canFork(id) }

  func fork(_ id: UUID, after messageID: String?) -> UUID? {
    engine.fork(id, after: messageID)
  }

  @discardableResult
  func answer(_ question: AgentQuestion, with values: [String]) async throws -> Bool {
    guard let conversationID = store.conversations
      .first(where: { conversation in
        store.transcript(id: conversation.id)
          .interactions.contains { $0.id == question.requestID }
      })?.id
    else { return false }

    switch question.kind {
    case .question:
      let transcript = store.transcript(id: conversationID)
      guard let interaction = transcript.openInteraction ?? transcript.lateQuestion,
            interaction.id == question.requestID,
            case let .question(prompt) = interaction.kind,
            self.question(from: interaction, in: conversationID) == question else { return false }
      var answers = questionAnswers[conversationID]?[question.requestID] ?? []
      answers.append(values)
      if answers.count < prompt.items.count {
        questionAnswers[conversationID, default: [:]][question.requestID] = answers
        store.objectWillChange.send()
        return true
      }
      if interaction.isLate {
        return deliverLateAnswer(answers, to: prompt, interactionID: question.requestID, in: conversationID)
      }
      let delivered = await engine.answer(
        interactionID: question.requestID,
        in: conversationID,
        answers: answers
      )
      if !delivered,
         store.transcript(id: conversationID).interactions
           .first(where: { $0.id == question.requestID })?.isLate == true {
        return deliverLateAnswer(answers, to: prompt, interactionID: question.requestID, in: conversationID)
      }
      if store.transcript(id: conversationID).openInteraction?.id != question.requestID {
        questionAnswers[conversationID]?[question.requestID] = nil
      }
      return delivered
    case .permission:
      guard let decision = values.first.flatMap(PermissionDecision.init(rawValue:)) else { return false }
      let words = values.dropFirst().first?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if decision == .reject, !words.isEmpty {
        return await refuse(permissionID: question.requestID, in: conversationID, saying: words)
      }
      return await engine.reply(
        permissionID: question.requestID,
        in: conversationID,
        decision: decision
      )
    case .plan:
      guard let answer = values.first.flatMap(PlanAnswer.init(rawValue:)) else { return false }
      return await engine.reply(
        planID: question.requestID,
        in: conversationID,
        answer: answer,
        feedback: values.dropFirst().first
      )
    }
  }

  private static func planBubble(
    _ plan: PlanPrompt,
    id: String,
    unless messages: [ConversationMessage]
  ) -> ConversationMessage? {
    let markdown = plan.markdown.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !markdown.isEmpty else { return nil }
    let written = messages.contains { message in
      message.parts.contains { part in
        guard case let .text(text) = part else { return false }
        return text.text.trimmingCharacters(in: .whitespacesAndNewlines) == markdown
      }
    }
    guard !written else { return nil }
    return ConversationMessage(
      id: "plan-\(id)", role: .agent, createdAt: Date(),
      parts: [.text(TextPart(id: "plan-\(id)-text", kind: .text, text: plan.markdown))]
    )
  }

  private func question(from interaction: PendingInteraction, in conversationID: UUID) -> AgentQuestion? {
    guard interaction.isOpen || interaction.isLate else { return nil }

    switch interaction.kind {
    case let .question(prompt):
      let index = questionAnswers[conversationID]?[interaction.id]?.count ?? 0
      guard prompt.items.indices.contains(index) else { return nil }
      let item = prompt.items[index]
      return AgentQuestion(
        kind: .question,
        requestID: interaction.id,
        header: prompt.items.count > 1 ? "\(index + 1)/\(prompt.items.count) · \(item.header)" : item.header,
        prompt: item.question,
        options: item.choices.map {
          AgentQuestion.Option(label: $0.label, detail: $0.detail, value: $0.value)
        },
        allowsMultiple: item.allowsMultiple,
        allowsCustom: item.allowsCustom,
        isLate: interaction.isLate
      )

    case let .permission(prompt):
      return AgentQuestion(
        kind: .permission,
        requestID: interaction.id,
        header: String(localized: "Permission"),
        prompt: PermissionSentence.sentence(
          action: prompt.action,
          resources: prompt.resources
        ),
        detail: PermissionSentence.detail(
          action: prompt.action,
          resources: prompt.resources
        ),
        options: [
          AgentQuestion.Option(
            label: String(localized: "Allow Once"),
            detail: nil,
            value: PermissionDecision.once.rawValue
          ),
          AgentQuestion.Option(
            label: String(localized: "Always Allow"),
            detail: prompt.alwaysReach ?? AgentQuestion.alwaysAllowScope(savePatterns: prompt.savePatterns),
            value: PermissionDecision.always.rawValue
          ),
          AgentQuestion.Option(
            label: String(localized: "Deny"),
            detail: nil,
            value: PermissionDecision.reject.rawValue
          ),
          AgentQuestion.Option(
            label: String(localized: "Never Allow"),
            detail: nil,
            value: PermissionDecision.rejectAlways.rawValue
          ),
        ].filter {
          ($0.value != PermissionDecision.always.rawValue || prompt.offersAlways != false)
            && ($0.value != PermissionDecision.rejectAlways.rawValue || prompt.offersRejectAlways == true)
        },
        allowsMultiple: false,
        allowsCustom: false
      )

    case let .plan(plan):
      let empty = plan.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      return AgentQuestion(
        kind: .plan,
        requestID: interaction.id,
        header: plan.title,
        prompt: empty ? PlanPrompt.emptyText : "",
        options: plan.offered.map { AgentQuestion.Option(label: $0.title, detail: nil, value: $0.rawValue) },
        allowsMultiple: false,
        allowsCustom: false,
        copyText: empty ? nil : plan.markdown
      )
    }
  }
}

@MainActor
private enum LiftedRequests {
  private typealias Request = (sent: ConversationMessage, lifted: ConversationMessage)

  private static var slot: (conversation: UUID, files: [SentFile], requests: [String: Request])?

  static func lift(
    _ messages: [ConversationMessage],
    files: [SentFile],
    in conversation: UUID
  ) -> [ConversationMessage] {
    guard !files.isEmpty else {
      slot = nil
      return messages
    }
    var known: [String: Request] = [:]
    if let last = slot, last.conversation == conversation, last.files == files {
      known = last.requests
    }
    var kept: [String: Request] = [:]
    let lifted = messages.map { message -> ConversationMessage in
      guard message.role == .user else { return message }
      if let request = known[message.id], request.sent == message {
        kept[message.id] = request
        return request.lifted
      }
      let request: Request = (sent: message, lifted: SentFile.lift(message, files: files))
      kept[message.id] = request
      return request.lifted
    }
    slot = (conversation: conversation, files: files, requests: kept)
    return lifted
  }
}
