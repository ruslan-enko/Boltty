import AppKit
import Combine
import Foundation

@MainActor
final class ChatWorkspaceCoordinator {
  let store: ConversationStore
  let engine: ConversationEngine
  let automations: AutomationStore
  var onRunAutomationNow: ((UUID) -> Void)?
  var settled: Set<UUID> = []
  var readByTick: Set<UUID> = []
  private(set) lazy var outbox = makeOutbox()
  private(set) lazy var groups = GroupChats(
    store: store, engine: engine, outbox: outbox,
    settings: { [unowned self] providerID in newChatSettings(for: providerID) })
  private(set) lazy var cards = PendingCards(store: store, engine: engine, outbox: outbox)

  private var cancellables: Set<AnyCancellable> = []
  private var resumeWatch: Task<Void, Never>?
  static let resumeWords = "Continue where you left off."
  private let attention: Attention
  private var knownIDs: Set<UUID>

  var onStatusSnapshotChange: ((StatusBarSnapshot) -> Void)?
  var notificationDelivery: ((Attention.Notice) -> Void)?
  var notificationWithdrawal: ((Set<UUID>) -> Void)?
  var onTurnFinished: ((Conversation) -> Void)?

  var routing: NewChatRouting { engine.routing }
  var attachmentStore: PromptAttachmentStoring = PromptAttachmentStore.shared
  var agentPreferences: (String) -> AgentPreferences = { _ in AgentPreferences() }

  init(
    store: ConversationStore,
    engine: ConversationEngine
  ) {
    self.store = store
    self.engine = engine
    automations = AutomationStore(conversations: store)
    attention = Attention(store.conversations)
    knownIDs = Set(store.conversations.map(\.id))
    engine.onStopRequested = { [unowned self] id in attention.stopRequested(id) }
    groups.onNews = { [unowned self] id, event, member in tell(event, of: id, by: member) }
    store.standing = { [automations] in Set(automations.automations.compactMap(\.standing)) }
    observe()
    watchResumes()
  }

  func resume(_ id: UUID, at date: Date?) {
    guard let conversation = store.conversation(id: id), !conversation.isAskBoltty else { return }
    store.setResumesAt(date, for: id)
    watchResumes()
  }

  func watchResumes(now: Date = Date()) {
    resumeWatch?.cancel()
    for conversation in store.conversations where (conversation.resumesAt ?? .distantFuture) <= now {
      resumeNow(conversation.id)
    }
    guard let next = store.conversations.compactMap(\.resumesAt).min() else { return }
    resumeWatch = Task { [weak self] in
      try? await Task.sleep(for: .seconds(min(max(next.timeIntervalSinceNow, 0) + 1, 60)))
      guard !Task.isCancelled else { return }
      self?.watchResumes()
    }
  }

  private func resumeNow(_ id: UUID) {
    guard let conversation = store.conversation(id: id) else { return }
    store.setResumesAt(nil, for: id)
    guard !conversation.lastKnownState.blocksSending, engine.hasProbed else {
      return store.setResumesAt(Date().addingTimeInterval(30), for: id)
    }
    let words = outbox.failedPrompt(id)
      ?? (conversation.remoteSessionID == nil
        ? store.transcript(id: id).messages.last { $0.role == .user }?.plainText
        : Self.resumeWords)
    guard let words, !words.isEmpty else { return }
    _ = outbox.sendFollowUp(words, to: id)
  }

  private func makeOutbox() -> ChatOutbox {
    let outbox = ChatOutbox(
      store: store, engine: engine,
      settings: { [unowned self] providerID in newChatSettings(for: providerID) })
    outbox.onHandOver = { [unowned self] id in attention.handedOver(id) }
    return outbox
  }

  var statusSnapshot: StatusBarSnapshot {
    let conversations = store.orderedConversations.filter { !$0.isAskBoltty }
    let unread = conversations.first { $0.hasUnread }
    return StatusBarSnapshot(
      iconState: unread == nil ? .idle : .attention,
      accessibilityLabel: unread == nil ? "Boltty" : String(localized: "Boltty — unread chats")
    )
  }

  func trayMenu(now: Date = Date()) -> TrayMenu {
    let marks = toDoMarks
    let said = TrayMenu.chats(among: store.orderedConversations, toDos: marks)
    let shown = said.prefix(TrayMenu.mostChats).compactMap { store.conversation(id: $0.id).map(store.asListed) }
    let transcripts = Dictionary(uniqueKeysWithValues: shown.map {
      ($0.id, groups.transcript(of: $0.id) ?? store.transcript(id: $0.id))
    })
    let items = BolttyAISessionList.items(conversations: shown, transcripts: transcripts, selectedID: nil, toDos: marks)
    let waiting = automationRows(now: now)
    return TrayMenu(
      chats: NowFeed.rows(items).compactMap { TrayMenu.Chat($0, asks: preview(for: $0.id)?.question?.prompt, now: now) },
      more: max(0, said.count - TrayMenu.mostChats),
      hasUpNext: !waiting.isEmpty, next: waiting.compactMap(\.next).min())
  }

  func usageGlanceRow(for agent: AgentId) -> UsageGlanceRow {
    if engine.registry.installation(for: agent)?.availability.isSignedOut == true {
      return UsageGlanceRow(agent: agent, content: .signedOut(command: engine.registry.client(for: agent)?.signInCommand ?? agent.program))
    }
    if let usage = engine.usageByProvider[agent.rawValue], !usage.windows.isEmpty || !usage.notes.isEmpty {
      return UsageGlanceRow(
        agent: agent, content: .limits(usage),
        readAt: engine.usageReadAtByProvider[agent.rawValue],
        isStale: engine.usageMissed.contains(agent.rawValue))
    }
    let reports = engine.registry.capabilities(forProviderID: agent.rawValue).contains(.usageLimits)
    return UsageGlanceRow(
      agent: agent, content: reports ? .waiting : .noPlanLimit)
  }

  func resolvedDefaultModel(for providerID: String) -> ModelSelection? {
    guard let stored = agentPreferences(providerID).model, !stored.isEmpty else { return nil }
    let listed = engine.modelsByProvider[providerID] ?? []
    if let option = listed.option(stored: stored) { return option.selection }
    return listed.isEmpty ? Self.unlistedSelection(stored: stored, agent: providerID) : nil
  }

  private static func unlistedSelection(stored: String, agent: String) -> ModelSelection? {
    if let slash = stored.firstIndex(of: "/") {
      return ModelSelection(
        providerID: String(stored[..<slash]), modelID: String(stored[stored.index(after: slash)...]))
    }
    return agent == AgentId.opencode.rawValue ? nil : ModelSelection(providerID: agent, modelID: stored)
  }

  func resolvedDefaultEffort(for providerID: String, model: ModelSelection?) -> String? {
    guard let effort = agentPreferences(providerID).effort, !effort.isEmpty,
          let match = modelOption(for: providerID, model: model),
          match.effortOptions.contains(where: { $0.value == effort })
    else { return nil }
    return effort
  }

  private func modelOption(for providerID: String, model: ModelSelection?) -> AgentModelOption? {
    let options = engine.modelsByProvider[providerID] ?? []
    return options.option(for: model) ?? options.agentDefault
  }

  func defaultProviderID() -> String {
    if let next = routing.next() { return next }
    let previous = store.selectedConversation?.providerID
      ?? store.orderedConversations.first { !$0.isAskBoltty }?.providerID
    if let previous, engine.registry.installation(forProviderID: previous)?.isReady == true {
      return previous
    }
    return engine.registry.defaultProvider?.rawValue ?? AgentId.opencode.rawValue
  }

  func newChatSettings(for provider: String) -> ChatOutbox.ChatStart {
    var model = resolvedDefaultModel(for: provider)
    let effort = resolvedDefaultEffort(for: provider, model: model)
    if model == nil, effort != nil { model = modelOption(for: provider, model: nil)?.selection }
    return ChatOutbox.ChatStart(model: model, effort: effort, permissionMode: agentPreferences(provider).permissionMode)
  }

  func forkAgents(for id: UUID) -> [AgentId] {
    guard let conversation = store.conversation(id: id), engine.canCarry(id) else { return [] }
    return launchableProviderIDs()
      .filter { $0 != conversation.providerID }
      .compactMap(AgentId.init(rawValue:))
  }

  func fork(_ id: UUID, after messageID: String?, into providerID: String) -> UUID? {
    guard forkAgents(for: id).contains(where: { $0.rawValue == providerID }) else { return nil }
    let start = newChatSettings(for: providerID)
    guard let forked = engine.fork(
      id, after: messageID, into: providerID, model: start.model, effort: start.effort,
      permissionMode: start.permissionMode)
    else { return nil }
    if let request = forked.request {
      let files = store.conversation(id: id)?.sentFiles ?? []
      store.setPanelDraft(Self.draft(asking: request, files: files), for: forked.id)
    }
    return forked.id
  }

  func switchAgent(_ id: UUID, to providerID: String) -> PromptDraft? {
    guard forkAgents(for: id).contains(where: { $0.rawValue == providerID }),
          engine.canSwitchAgent(id, to: providerID)
    else { return nil }
    let files = store.conversation(id: id)?.sentFiles ?? []
    let start = newChatSettings(for: providerID)
    let request = engine.switchAgent(
      id, to: providerID, model: start.model, effort: start.effort, permissionMode: start.permissionMode)
    groups.leadChanged(id, to: providerID)
    return request.flatMap { GroupProtocol.shown([$0]).first }.map { Self.draft(asking: $0, files: files) } ?? PromptDraft()
  }

  private static func draft(of prompt: String, files: [SentFile]) -> PromptDraft {
    draft(
      asking: ConversationMessage(
        id: "unsent", role: .user, createdAt: Date(),
        parts: [.text(TextPart(id: "unsent-text", kind: .text, text: prompt))]),
      files: files)
  }

  static func draft(asking request: ConversationMessage, files: [SentFile]) -> PromptDraft {
    let lifted = SentFile.lift(request, files: files)
    var draft = PromptDraft()
    for part in lifted.parts {
      guard case let .attachment(attachment) = part, let url = attachment.url,
            FileManager.default.fileExists(atPath: url.path)
      else { continue }
      draft.append(.file(url, label: draft.nextGeneratedLabel(for: PromptAttachmentKind.resolve(for: url))))
    }
    draft.append(text: lifted.plainText)
    return draft
  }

  func prepareAskBolttyConversation(
    providerID: String, model: ModelSelection?, effort: String?, workingDirectory: String? = nil
  ) -> Conversation {
    let model = model ?? resolvedDefaultModel(for: providerID)
    let conversation = store.createConversation(
      title: ConversationEngine.untitled,
      workingDirectory: workingDirectory ?? store.defaultWorkingDirectory(),
      providerID: providerID,
      model: model,
      reasoningEffort: effort ?? AskBolttyConfiguration.fastestEffort(
        modelOption(for: providerID, model: model)?.effortOptions ?? []),
      permissionMode: agentPreferences(providerID).permissionMode,
      isAskBoltty: true
    )
    Task { [engine] in _ = try? await engine.ensureRemoteSession(for: conversation.id) }
    return conversation
  }

  func discardAskBolttyConversation(_ id: UUID) {
    guard store.transcript(id: id).messages.isEmpty, !outbox.isSending(id) else { return }
    forgetAskBolttyChat(id)
  }

  func settleAskBolttyChats(except kept: UUID? = nil) {
    for conversation in store.conversations
    where conversation.id != kept && Self.isAskBoltty(conversation)
      && !conversation.lastKnownState.blocksSending {
      if !conversation.isAskBoltty || store.transcript(id: conversation.id).messages.isEmpty
        && !outbox.isSending(conversation.id) && conversation.sentFiles.isEmpty {
        forgetAskBolttyChat(conversation.id)
      } else {
        engine.releaseSession(of: conversation.id)
      }
    }
  }

  static func isAskBoltty(_ conversation: Conversation) -> Bool {
    conversation.isAskBoltty || conversation.title.hasPrefix("[Talk: the person asked")
  }

  private func forgetAskBolttyChat(_ id: UUID) {
    let pictures = (store.conversation(id: id)?.sentFiles ?? [])
      .map { URL(fileURLWithPath: $0.path) }
      .filter { $0.lastPathComponent.hasPrefix("talk-") }
    outbox.forget(id)
    engine.forgetConversation(id: id)
    Task.detached(priority: .utility) {
      for picture in pictures { try? FileManager.default.removeItem(at: picture) }
    }
  }

  @discardableResult
  func startConversationInBackground(
    prompt: String,
    id: UUID = UUID(),
    providerID: String? = nil,
    workingDirectory: String? = nil,
    pictures: [ConversationAttachment] = [],
    handsOver: Bool = false
  ) -> Conversation {
    let provider = providerID ?? defaultProviderID()
    let start = newChatSettings(for: provider)
    let conversation = store.createConversation(
      id: id,
      title: ConversationEngine.title(from: prompt),
      workingDirectory: workingDirectory ?? store.defaultWorkingDirectory(),
      providerID: provider,
      model: start.model,
      reasoningEffort: start.effort,
      permissionMode: start.permissionMode
    )
    outbox.start(prompt, pictures: pictures, in: conversation.id, routedFrom: handsOver ? provider : nil)
    return conversation
  }

  func sendFollowUp(
    _ prompt: String, pictures: [ConversationAttachment] = [], to conversationID: UUID
  ) -> Bool {
    if prompt == AgentFailureReport.continueRequest, groups.resume(conversationID) { return true }
    if giveErrands(prompt, words: prompt, pictures: pictures, steering: false, in: conversationID) { return true }
    let isRetry = outbox.failedPrompt(conversationID) == prompt
    guard outbox.sendFollowUp(prompt, pictures: pictures, to: conversationID) else { return false }
    if isRetry { letDraftGo(ifItHoldsOnly: prompt, in: conversationID) }
    return true
  }

  func takeUnsentDraft(for id: UUID) -> PromptDraft? {
    guard let conversation = store.conversation(id: id), !conversation.isAskBoltty, !conversation.draft.isEmpty,
          !GroupProtocol.isOwn(conversation.draft),
          engine.notices[id] != nil, outbox.failedPrompt(id) != nil,
          !outbox.isSending(id), !outbox.isRoutedAutomatically(id)
    else { return nil }
    store.setDraft("", for: id)
    return Self.draft(of: conversation.draft, files: conversation.sentFiles)
  }

  private func letDraftGo(ifItHoldsOnly prompt: String, in id: UUID) {
    guard let conversation = store.conversation(id: id), let draft = conversation.panelDraft else { return }
    let sent = Self.draft(of: prompt, files: conversation.sentFiles)
    let words = { (draft: PromptDraft) in draft.typedText.trimmingCharacters(in: .whitespacesAndNewlines) }
    guard words(draft) == words(sent), draft.attachments.count == sent.attachments.count else { return }
    store.setPanelDraft(PromptDraft(), for: id)
  }

  @discardableResult
  func queueFollowUp(
    _ prompt: String, pictures: [ConversationAttachment] = [], draft: PromptDraft? = nil, to id: UUID
  ) -> BolttyAIFollowUp.QueuedSend {
    outbox.queue(prompt, pictures: pictures, draft: draft, to: id)
  }

  @discardableResult
  func steerFollowUp(
    _ prompt: String, pictures: [ConversationAttachment] = [], draft: PromptDraft? = nil, to id: UUID
  ) -> BolttyAIFollowUp.QueuedSend {
    outbox.steer(prompt, pictures: pictures, draft: draft, to: id)
  }

  func canSteer(_ id: UUID) -> Bool { engine.canSteer(id) }

  @discardableResult
  func cancelQueuedFollowUp(for id: UUID) -> PromptDraft? { outbox.cancelQueued(id) }

  @discardableResult
  func refuse(permissionID: String, in id: UUID, saying words: String) async -> Bool {
    await cards.answer(permissionID: permissionID, in: id, refusingWith: words)
  }

  @discardableResult
  func abandonPanelSend(for id: UUID) -> Bool { outbox.abandon(id) }

  func observePreview(
    of conversationID: UUID,
    _ handler: (@Sendable () -> Void)?
  ) {
    previewObservers[conversationID]?.cancel()
    guard let handler else {
      previewObservers[conversationID] = nil
      return
    }
    previewObservers[conversationID] = store.objectWillChange.merge(with: engine.objectWillChange)
      .sink { [weak self] _ in self?.schedulePreviewRefresh(of: conversationID, handler) }
  }

  private var previewObservers: [UUID: AnyCancellable] = [:]
  private var previewRefreshesScheduled: Set<UUID> = []

  private func schedulePreviewRefresh(
    of conversationID: UUID,
    _ handler: @escaping @Sendable () -> Void
  ) {
    guard previewRefreshesScheduled.insert(conversationID).inserted else { return }
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated { _ = self?.previewRefreshesScheduled.remove(conversationID) }
      handler()
    }
  }

  private func observe() {
    store.$conversations
      .receive(on: RunLoop.main)
      .sink { [weak self] conversations in
        guard let self else { return }
        outbox.flush()
        announce(conversations)
        onStatusSnapshotChange?(statusSnapshot)
      }
      .store(in: &cancellables)
  }

  private func announce(_ conversations: [Conversation]) {
    let known = Set(conversations.map(\.id))
    let notices = attention.notices(
      in: conversations,
      selected: store.selectedConversationID,
      transcript: { [store] in store.transcript(id: $0) },
      handsOver: { [outbox] conversation, old in outbox.stateChanged(conversation, from: old) },
      speaker: { [groups] conversation, event in groups.speaker(for: conversation, event) })
    notices.forEach(tell)
    let gone = knownIDs.subtracting(known)
    knownIDs = known
    settled = settled.filter { store.conversation(id: $0).map(store.asListed)?.lastKnownState.blocksSending == true }
    if !gone.isEmpty {
      notificationWithdrawal?(gone)
      letOneOffsGo(withChats: gone)
    }
    let present = Set(store.conversations.map(\.id))
    outbox.keepOnly(present)
    groups.keepOnly(present)
  }

  private func tell(_ notice: Attention.Notice) {
    recordAutomationOutcome(notice)
    guard !settle(notice) else { return }
    if notice.marksUnread { store.markUnread(notice.conversationID) }
    if notice.readsAloud, let conversation = store.conversation(id: notice.conversationID) {
      onTurnFinished?(conversation)
    }
    if notice.rings { notificationDelivery?(notice) }
  }

  private func tell(_ event: Attention.Event, of id: UUID, by member: String) {
    guard let chat = store.conversation(id: id) else { return }
    tell(Attention.notice(
      of: event, in: chat, by: member, selected: store.selectedConversationID,
      transcript: store.transcript(id: id)))
  }

  func spokenReply(of id: UUID) -> (messageID: String, text: String)? {
    guard let reply = AnswerReading.reply(in: (groups.transcript(of: id) ?? store.transcript(id: id)).messages),
          let text = AnswerReading.excerpt(of: reply.copyableText)
    else { return nil }
    return (reply.id, text)
  }

  @discardableResult
  func replyFromNotification(_ text: String, to id: UUID) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, let conversation = store.conversation(id: id) else { return false }
    guard store.transcript(id: id).openInteraction == nil else {
      let kept = conversation.panelDraft?.typedText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if !kept.contains(trimmed) {
        var draft = conversation.panelDraft ?? PromptDraft()
        draft.elements.append(.text(kept.isEmpty ? trimmed : "\n\n" + trimmed))
        store.setPanelDraft(draft, for: id)
      }
      return false
    }
    if giveErrands(trimmed, words: trimmed, pictures: [], steering: false, in: id) { return true }
    outbox.sendOrQueue(trimmed, to: id)
    return true
  }

  func prepareForTermination() async {
    groups.close()
    await engine.requestStopForAll()
    await engine.shutdown()
    store.close()
  }
}
