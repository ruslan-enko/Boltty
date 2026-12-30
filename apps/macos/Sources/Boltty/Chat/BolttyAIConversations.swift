import Combine
import Foundation

struct ChatOffers: Equatable {
  var forks = false
  var forkAgents: [AgentId] = []
  var checkers: [AgentId] = []
  var branches = false
  var steers = false
  var isPinned = false
  var pins = false
  var deletes = false
  var compacts = false
  var movesFolder = false
  var members = GroupMembers()
}

@MainActor
protocol BolttyAIConversations: AnyObject {
  func switcherItems() -> [BolttyAISessionItem]

  func sessionTranscripts() -> [UUID: ConversationTranscript]

  func transcriptForSearch(_ id: UUID) -> ConversationTranscript?

  func earlierRequests() -> [String]
  func rememberSentRequest(_ words: String)

  func panelDidHide()

  var conversationsChanged: AnyPublisher<Void, Never> { get }

  func conversation(id: UUID) -> Conversation?
  func offers(_ id: UUID) -> ChatOffers

  func startConversation(
    prompt: String, id: UUID, workingDirectory: String, providerID: String?,
    pictures: [ConversationAttachment]
  ) -> UUID?

  func launchableProviderIDs() -> [String]

  @discardableResult
  func setMember(_ agent: AgentId, _ isIn: Bool, in id: UUID) -> Bool
  func openGroup(workingDirectory: String) -> UUID?
  func letGoOfUntouchedGroup(_ id: UUID)
  func toggleMember(_ agent: AgentId, in id: UUID) -> Bool
  func stopMember(_ agent: AgentId, in id: UUID)
  /// Gives the ones named with @ their errands. False when nobody is named: the words are the chat's.
  func giveErrands(
    _ prompt: String, words: String, pictures: [ConversationAttachment], steering: Bool, in id: UUID) -> Bool

  func listedProviderIDs() -> [String]

  func defaultWorkingDirectory() -> String

  func setWorkingDirectory(_ path: String, for id: UUID)


  func recentWorkingDirectories() -> [String]


  func acceptsAttachments(providerID: String) -> Bool

  func routingFallback() -> AgentRoutingFallback?

  func plannedProviderID() -> String?


  func commands(providerID: String, chat: UUID?, folder: String) async -> [AgentCommand]

  func fork(_ id: UUID, after messageID: String?) -> UUID?
  func fork(_ id: UUID, after messageID: String?, into providerID: String) -> UUID?
  func switchAgent(_ id: UUID, to providerID: String) -> PromptDraft?
  func resume(_ id: UUID, at date: Date?)
  func branch(_ id: UUID, before questionID: String) -> UUID?
  func sideChat(_ id: UUID, after messageID: String, quoting quote: String) -> UUID?
  func check(_ id: UUID, with providerID: String) -> UUID?
  func fixChecked(_ checkID: UUID) -> UUID?

  func previewUndo(_ id: UUID, from questionID: String) async -> Result<FileUndo, Error>
  func undoChanges(_ id: UUID, from questionID: String) async -> String?

  func recordSentFiles(_ files: [SentFile], in id: UUID)

  func sendFollowUp(_ prompt: String, pictures: [ConversationAttachment], to id: UUID) -> Bool

  @discardableResult
  func queueFollowUp(
    _ prompt: String, pictures: [ConversationAttachment], draft: PromptDraft?, to id: UUID
  ) -> BolttyAIFollowUp.QueuedSend

  @discardableResult
  func steerFollowUp(
    _ prompt: String, pictures: [ConversationAttachment], draft: PromptDraft?, to id: UUID
  ) -> BolttyAIFollowUp.QueuedSend


  func setPermissionMode(_ mode: String?, for id: UUID)

  func cyclePermissionMode(for id: UUID)

  func modelMenu(for id: UUID) -> BolttyAIModelMenu?

  func chooseModel(_ option: AgentModelOption, for id: UUID)

  func chooseEffort(_ effort: String?, for id: UUID)

  @discardableResult
  func cancelQueuedFollowUp(for id: UUID) -> PromptDraft?

  func setPinned(_ pinned: Bool, _ id: UUID)

  func rename(_ id: UUID, to title: String)
  func markUnread(_ id: UUID)
  func chatMarkdown(_ id: UUID) -> String?
  func stopBackgroundWork(_ id: UUID, tasks: [String]) async -> Bool

  func deleteChat(id: UUID) async

  func setAddressedConversation(_ id: UUID?)

  func keepChat(_ id: UUID)

  func preview(for id: UUID) -> BolttyAISessionPreview?

  func observePreview(of id: UUID, _ handler: (@Sendable () -> Void)?)

  @discardableResult
  func answer(_ question: AgentQuestion, with answer: CardAnswer) async throws -> Bool

  var providerAvailability: AgentAvailability? { get }
  var hasInstalledAgent: Bool { get }

  func saveDraft(_ draft: PromptDraft, for id: UUID)
  func takeUnsentDraft(for id: UUID) -> PromptDraft?
  func stopConversation(id: UUID) async

  func usage(providerID: String) -> AgentUsage?
  func usage(for id: UUID) -> AgentUsage?
  func awaitsUsage(providerID: String) -> Bool
  func refreshUsage()
  func refreshModelsIfStale()
  func contextUsage(for id: UUID) -> AgentContextUsage?
  func refreshContext(for id: UUID)
  func compact(_ id: UUID)
  var usageChanged: AnyPublisher<Void, Never> { get }

  func repetition(of id: UUID) -> AutomationRepetition?
  func setRepeat(_ id: UUID, question messageID: String?, to schedule: AutomationSchedule?)
  func repeatSentRequest(_ id: UUID, request: String, on schedule: AutomationSchedule)
  func runAutomationNow(chat id: UUID)

  func automationRows(now: Date) -> [AutomationListRow]
  var toDos: [Automation] { get }
  func toDo(_ id: UUID) -> Automation?
  func toDoReturns(_ chat: UUID, now: Date) -> Date?
  func tick(chat id: UUID, _ isTicked: Bool)
  func tick(toDo id: UUID, _ isTicked: Bool, now: Date)
  func letTickedGo()
  func save(_ draft: ToDoDraft, now: Date) -> HistoryPage?
  @discardableResult
  func startToDo(_ id: UUID) -> HistoryPage
  func setPaused(_ isPaused: Bool, toDo id: UUID)
  func move(toDo id: UUID, to folder: String, now: Date)
  func deleteToDo(_ id: UUID)
}

extension BolttyAIConversations {
  func startConversation(prompt: String, id: UUID, workingDirectory: String) -> UUID? {
    startConversation(
      prompt: prompt, id: id, workingDirectory: workingDirectory, providerID: nil, pictures: [])
  }
}

extension ChatWorkspaceCoordinator: BolttyAIConversations {
  func setMember(_ agent: AgentId, _ isIn: Bool, in id: UUID) -> Bool {
    isIn ? groups.add(agent.rawValue, to: id) : groups.remove(agent.rawValue, from: id)
  }

  func openGroup(workingDirectory: String) -> UUID? { groups.open(workingDirectory: workingDirectory) }
  func letGoOfUntouchedGroup(_ id: UUID) { groups.letGoIfUntouched(id) }
  func toggleMember(_ agent: AgentId, in id: UUID) -> Bool { groups.toggle(agent.rawValue, in: id) }
  func stopMember(_ agent: AgentId, in id: UUID) { groups.stop(member: agent.rawValue, in: id) }

  func giveErrands(
    _ prompt: String, words: String, pictures: [ConversationAttachment], steering: Bool, in id: UUID
  ) -> Bool {
    let around = prompt.range(of: words).map { (before: prompt[..<$0.lowerBound], after: prompt[$0.upperBound...]) }
    let errands = groups.errands(in: around == nil ? prompt : words, for: id).map { errand in
      var errand = errand
      if let around { errand.words = around.before + errand.words + around.after }
      return errand
    }
    guard !errands.isEmpty else { return false }
    return steering ? groups.steer(errands, pictures: pictures, in: id) : groups.give(errands, pictures: pictures, in: id)
  }

  func offers(_ id: UUID) -> ChatOffers {
    guard store.conversation(id: id) != nil else { return ChatOffers() }
    return ChatOffers(
      forks: canFork(id), forkAgents: forkAgents(for: id), checkers: checkers(for: id), branches: engine.canBranch(id),
      steers: canSteer(id), isPinned: isPinned(id), pins: canPin(id), deletes: true,
      compacts: canCompact(id), movesFolder: canChangeWorkingDirectory(of: id),
      members: GroupMembers(
        with: groups.members(of: id).dropFirst().compactMap(AgentId.init(rawValue:)),
        addable: groups.addable(to: id).compactMap(AgentId.init(rawValue:)),
        isAtWork: groups.group(id)?.isAtWork == true))
  }

  var conversationsChanged: AnyPublisher<Void, Never> {
    store.objectWillChange
      .merge(with: automations.objectWillChange)
      .map { _ in () }
      .eraseToAnyPublisher()
  }

  var providerAvailability: AgentAvailability? {
    guard engine.hasProbed else { return nil }
    return routing.next() == nil ? .notInstalled : .available(version: nil)
  }

  var hasInstalledAgent: Bool { engine.registry.installations.contains(where: \.isInstalled) }

  func switcherItems() -> [BolttyAISessionItem] {
    BolttyAISessionList.items(
      conversations: store.orderedConversations,
      transcripts: transcripts,
      damagedIDs: store.damagedConversationIDs,
      selectedID: store.selectedConversationID,
      toDos: toDoMarks
    ).compactMap { groups.group($0.id) == nil ? $0 : groups.isUntouched($0.id) ? nil : $0.gathering(groups.crowd(of: $0.id)) }
  }

  func isPinned(_ id: UUID) -> Bool { store.conversation(id: id)?.pinnedAt != nil }

  func canPin(_ id: UUID) -> Bool {
    store.conversation(id: id) != nil && !store.isReadOnly && store.pinnedCount < AgentHistory.pinLimit
  }

  func setPinned(_ pinned: Bool, _ id: UUID) {
    guard !store.isReadOnly else { return }
    store.setPinned(pinned, id)
  }

  func stopBackgroundWork(_ id: UUID, tasks: [String]) async -> Bool {
    await engine.stopBackgroundWork(id, tasks: tasks)
  }

  func rename(_ id: UUID, to title: String) {
    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, !store.isReadOnly, store.conversation(id: id) != nil else { return }
    store.giveName(name, to: id)
  }

  func deleteChat(id: UUID) async {
    await engine.deleteConversation(id: id)
  }

  func markUnread(_ id: UUID) {
    guard !store.isReadOnly else { return }
    store.markUnread(id)
  }

  func chatMarkdown(_ id: UUID) -> String? {
    guard let conversation = store.conversation(id: id) else { return nil }
    let transcript = store.transcript(id: id)
    let agent = AgentId(rawValue: conversation.providerID)?.displayName ?? conversation.providerID
    return ChatMarkdown.text(
      title: ChatTitle.forRow(conversation, transcript: transcript), agent: agent, messages: WorkCheckVerdict.without(transcript.messages))
  }

  func sessionTranscripts() -> [UUID: ConversationTranscript] { transcripts }

  func transcriptForSearch(_ id: UUID) -> ConversationTranscript? {
    groups.transcript(of: id) ?? store.transcript(id: id)
  }

  private var transcripts: [UUID: ConversationTranscript] {
    var transcripts = store.transcripts
    for group in groups.groups where transcripts[group.id] != nil { transcripts[group.id] = groups.transcript(of: group.id) ?? transcripts[group.id] }
    return transcripts
  }

  func earlierRequests() -> [String] { store.sentRequests }

  func rememberSentRequest(_ words: String) { store.rememberSentRequest(words) }

  func panelDidHide() {
    letTickedGo()
    store.letColdTranscriptsGo()
  }

  func conversation(id: UUID) -> Conversation? {
    store.conversation(id: id)
  }

  func saveDraft(_ draft: PromptDraft, for id: UUID) { store.setPanelDraft(draft, for: id) }

  func stopConversation(id: UUID) async {
    groups.stop(id)
    outbox.stop(id)
    await engine.stop(conversationID: id)
  }

  func setAddressedConversation(_ id: UUID?) {
    store.select(id)
    if let id { notificationWithdrawal?([id]) }
  }

  func keepChat(_ id: UUID) {
    engine.keepAskBolttyChat(id: id)
  }

  func startConversation(
    prompt: String, id: UUID, workingDirectory: String, providerID requested: String?,
    pictures: [ConversationAttachment]
  ) -> UUID? {
    let automatic = requested == nil && routing.isAutomatic()
    let providerID = requested.map { routing.ready.contains($0) ? $0 : nil }
      ?? routing.next(forPictures: !pictures.isEmpty)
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

  func recordSentFiles(_ files: [SentFile], in id: UUID) {
    store.recordSentFiles(files, for: id)
  }

  func plannedProviderID() -> String? { routing.next() }

  func commands(providerID: String, chat: UUID?, folder: String) async -> [AgentCommand] {
    let capabilities = engine.registry.capabilities(forProviderID: providerID)
    guard capabilities.contains(.commands),
          let client = chat.flatMap(engine.clientServing) ?? engine.registry.client(forProviderID: providerID)
    else { return [] }
    return await client.commands(folder: folder)
  }

  func usage(providerID: String) -> AgentUsage? { engine.usageByProvider[providerID] }
  func usage(for id: UUID) -> AgentUsage? { engine.usage(for: id) }
  func awaitsUsage(providerID: String) -> Bool { engine.awaitsUsage(providerID: providerID) }

  func refreshModelsIfStale() {
    engine.refreshModelsIfStale()
  }

  func refreshUsage() {
    Task { @MainActor [engine] in await engine.refreshUsage() }
  }

  func refreshUsage(for id: UUID) {
    guard let providerID = store.conversation(id: id)?.providerID else { return }
    Task { @MainActor [engine] in await engine.refreshUsage(of: providerID) }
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
    let current = isGone ? nil : models.option(for: conversation.model) ?? models.agentDefault
    return BolttyAIModelMenu(
      agent: agent,
      models: models,
      current: current,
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
      ? String(localized: "Model")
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
    let enabled = Set(AgentHistory.tabOrder.map(\.rawValue).filter(routing.isEnabled))
    let installed = engine.hasProbed
      ? Set(engine.registry.installations.filter(\.availability.isInstalled).map(\.provider.rawValue))
      : nil
    return AgentHistory.listed(enabled: enabled, installed: installed).map(\.rawValue)
  }

  func launchableProviderIDs() -> [String] { routing.ready }

  func routingFallback() -> AgentRoutingFallback? { routing.fallback }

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
    let pending = outbox.pending(id)
    let capabilities = engine.registry.capabilities(forProviderID: conversation.providerID)
    var messages = transcript.messages
    if let pending, messages.count == pending.messageCount, !GroupProtocol.isJob(pending.text) {
      messages.append(ConversationMessage(id: "pending-\(id)", role: .user, createdAt: pending.sentAt, parts: [.text(TextPart(id: "prompt", kind: .text, text: pending.text))]))
    }
    if conversation.groupID != nil { messages = groups.shown(messages, in: id) }
    let lastAgentText = messages.last { $0.role == .agent && !$0.plainText.isEmpty }?.plainText
    let room = conversation.groupID == nil ? nil : groups.room(of: id, messages: messages)
    let broken = groups.group(id)?.brokenJob
    messages = LiftedRequests.lift(messages, files: conversation.sentFiles, in: id)
    if conversation.isAskBoltty { messages = Self.withAnswers(messages) }
    if conversation.check != nil { messages = WorkCheckVerdict.without(messages) }
    if let open = transcript.openInteraction, case let .plan(plan) = open.kind,
       let bubble = Self.planBubble(plan, id: open.id, unless: messages) {
      messages.append(bubble)
    }
    return BolttyAISessionPreview(
      id: conversation.id,
      title: conversation.title,
      agent: AgentId(rawValue: conversation.providerID) ?? .custom,
      state: pending != nil && conversation.lastKnownState != .waiting ? .running : store.asListed(conversation).lastKnownState.reportedState,
      body: lastAgentText ?? store.subtitle(for: id),
      question: (transcript.openInteraction
        ?? (pending != nil || conversation.lastKnownState.blocksSending ? nil : transcript.lateQuestion))
        .flatMap { cards.card(for: $0, in: id) } ?? helpersCard(in: id),
      messages: messages,
      canStop: pending != nil || groups.group(id)?.isAtWork == true
        || (conversation.remoteSessionID != nil && capabilities.canEndTurn),
      stopIsAbrupt: capabilities.endingTurnIsAbrupt,
      canSteer: pending == nil && engine.canSteer(id),
      modelChip: modelChip(for: conversation),
      notice: engine.notices[id]?.text ?? broken?.why,
      folderIsGone: engine.notices[id]?.folderIsGone == true,
      cutOffByQuit: pending == nil && (conversation.lastKnownState == .interrupted || broken?.state == .interrupted),
      canChooseFolder: canChangeWorkingDirectory(of: id),
      handOverNote: outbox.handOver(id)?.sentence,
      retryPrompt: groups.retry(broken) ?? outbox.failedPrompt(id)
        ?? (pending == nil && !conversation.draft.isEmpty ? conversation.draft : nil)
        ?? requestToRetryOnAnotherModel(in: id),
      queuedPrompt: outbox.queuedPrompt(id),
      canFork: room == nil && canFork(id),
      forkAgents: room == nil ? forkAgents(for: id) : [],
      nextAgent: room == nil && (conversation.lastKnownState == .rateLimited || conversation.lastKnownState == .failed)
        ? routing.nextWithPlanLeft(among: forkAgents(for: id).map(\.rawValue)).flatMap(AgentId.init(rawValue:))
        : nil,
      signInCommand: broken == nil ? engine.clientServing(id)?.signInCommand : nil,
      canResume: !conversation.isAskBoltty && broken == nil,
      resumesAt: conversation.resumesAt,
      limitWindow: conversation.lastKnownState == .rateLimited || broken != nil
        ? AgentUsageWindow.length(
          resettingAt: messages.last { $0.failure != nil }?.failure?.rateLimit?.resetsAt,
          in: (broken.map { usage(providerID: $0.to) } ?? usage(for: id))?.windows ?? [])
        : nil,
      repetition: repetition(of: id),
      canUndo: room == nil && engine.canUndoChanges(id) && groups.group(id)?.helpers.isEmpty != false,
      canBranch: room == nil && engine.canBranch(id),
      folder: conversation.workingDirectory,
      note: engine.notes[id],
      backgroundWork: engine.backgroundWork[id] ?? [],
      canStopBackgroundWork: engine.canStopBackgroundWork(id),
      checkers: room == nil ? checkers(for: id) : [],
      check: checkReport(of: id),
      group: room
    )
  }

  private func helpersCard(in id: UUID) -> AgentQuestion? {
    groups.asking(in: id).lazy.compactMap { [store, cards] helper in
      store.transcript(id: helper).openInteraction.flatMap { cards.card(for: $0, in: helper) }
    }.first
  }

  func previewUndo(_ id: UUID, from questionID: String) async -> Result<FileUndo, Error> {
    await engine.previewUndo(id, from: questionID)
  }

  func undoChanges(_ id: UUID, from questionID: String) async -> String? {
    await engine.undoChanges(id, from: questionID)
  }

  func canFork(_ id: UUID) -> Bool { engine.canFork(id) || engine.canCarry(id) }

  func fork(_ id: UUID, after messageID: String?) -> UUID? {
    engine.canFork(id) ? engine.fork(id, after: messageID) : engine.carry(id, after: messageID)
  }


  func branch(_ id: UUID, before questionID: String) -> UUID? { engine.branch(id, before: questionID) }

  func sideChat(_ id: UUID, after messageID: String, quoting quote: String) -> UUID? {
    guard let side = fork(id, after: messageID) else { return nil }
    var draft = PromptDraft()
    draft.append(PromptAttachment.quote(quote, label: draft.nextGeneratedLabel(for: .quote)))
    store.setPanelDraft(draft, for: side)
    return side
  }

  @discardableResult
  func answer(_ question: AgentQuestion, with answer: CardAnswer) async throws -> Bool {
    await cards.answer(question, with: answer)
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
