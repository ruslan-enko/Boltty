import Combine
import Foundation

@MainActor
final class ConversationStore: ObservableObject {
  @Published private(set) var conversations: [Conversation] = []
  private var warmTranscripts: [UUID: ConversationTranscript] = [:]
  private var coldTranscripts: [UUID: ConversationTranscript] = [:]
  static let warmAge: TimeInterval = 3 * 24 * 60 * 60

  var transcripts: [UUID: ConversationTranscript] { warmTranscripts }
  @Published var selectedConversationID: UUID?
  var groupState: (UUID) -> ConversationExecutionState? = { _ in nil }
  @Published private(set) var damagedConversationIDs: Set<UUID> = []
  private(set) var sentRequests: [String] = []
  static let sentRequestLimit = 100

  private let persistence: ConversationPersistence
  private let clock: () -> Date

  private var seenEventIDs: [String] = []
  private var seenEventIDSet: Set<String> = []
  private static let seenEventLimit = 4096

  private var appliedSequence: [String: Int] = [:]

  private var pendingSaves: Set<UUID> = []
  private var saveTimer: Timer?
  private static let saveDebounce: TimeInterval = 0.75

  init(
    persistence: ConversationPersistence = ConversationPersistence(),
    clock: @escaping () -> Date = Date.init
  ) {
    self.persistence = persistence
    self.clock = clock
    let loaded = persistence.load(warmSince: clock().addingTimeInterval(-Self.warmAge))
    conversations = loaded.conversations
    warmTranscripts = loaded.transcripts
    selectedConversationID = loaded.selectedConversationID
    damagedConversationIDs = Set(loaded.damaged)
    sentRequests = persistence.loadSentRequests()
    for index in conversations.indices where conversations[index].lastKnownState.blocksSending {
      conversations[index].lastKnownState = .interrupted
      let id = conversations[index].id
      guard var transcript = transcripts[id] else { continue }
      for asked in transcript.interactions.indices where transcript.interactions[asked].isOpen {
        transcript.interactions[asked].resolution = transcript.interactions[asked].goneResolution
        transcript.interactions[asked].isSubmitting = false
      }
      setTranscript(transcript, for: id)
    }
  }

  func conversation(id: UUID) -> Conversation? {
    conversations.first { $0.id == id }
  }

  func conversation(remoteSessionID: String, providerID: String? = nil) -> Conversation? {
    conversations.first {
      $0.remoteSessionID == remoteSessionID
        && (providerID == nil || $0.providerID == providerID)
    }
  }

  func transcript(id: UUID) -> ConversationTranscript {
    if let warm = warmTranscripts[id] { return warm }
    if let cold = coldTranscripts[id] { return cold }
    guard conversation(id: id) != nil else { return ConversationTranscript() }
    switch persistence.loadTranscript(id) {
    case let .read(transcript):
      coldTranscripts[id] = transcript
      return transcript
    case .damaged:
      DispatchQueue.main.async { [weak self] in self?.damagedConversationIDs.insert(id) }
      coldTranscripts[id] = ConversationTranscript()
      return ConversationTranscript()
    case .absent:
      return ConversationTranscript()
    }
  }

  var selectedConversation: Conversation? {
    selectedConversationID.flatMap(conversation(id:))
  }

  var orderedConversations: [Conversation] {
    conversations.filter { !$0.isGroupHelper }.map(asListed).sorted { $0.updatedAt > $1.updatedAt }
  }

  func asListed(_ conversation: Conversation) -> Conversation {
    guard conversation.groupID != nil, let state = groupState(conversation.id) else { return conversation }
    var conversation = conversation
    conversation.lastKnownState = state
    return conversation
  }

  func helpers(of id: UUID) -> [Conversation] {
    conversations.filter { $0.groupID == id && $0.isGroupHelper }
  }

  func conversations(matching query: String) -> [Conversation] {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !needle.isEmpty else { return orderedConversations }
    return orderedConversations.filter { conversation in
      if conversation.title.range(of: needle, options: [.caseInsensitive]) != nil { return true }
      return transcript(id: conversation.id).messages.reversed().contains {
        $0.containsText(needle)
      }
    }
  }

  func subtitle(for id: UUID) -> String {
    guard let conversation = conversation(id: id) else { return "" }
    return BolttyAISessionList.subtitle(
      for: conversation,
      transcript: transcript(id: id),
      damaged: damagedConversationIDs.contains(id)
    )
  }

  @discardableResult
  func createConversation(
    id: UUID = UUID(),
    title: String = "New conversation",
    workingDirectory: String,
    providerID: String = AgentId.opencode.rawValue,
    model: ModelSelection? = nil,
    reasoningEffort: String? = nil,
    permissionMode: String? = nil,
    readOnly: Bool = false,
    isAskBoltty: Bool = false
  ) -> Conversation {
    if let existing = conversation(id: id) { return existing }
    var conversation = Conversation(
      id: id,
      providerID: providerID,
      title: title,
      workingDirectory: workingDirectory,
      model: model,
      reasoningEffort: reasoningEffort,
      permissionMode: permissionMode,
      createdAt: clock(),
      updatedAt: clock()
    )
    conversation.readOnly = readOnly
    conversation.isAskBoltty = isAskBoltty
    conversations.append(conversation)
    setTranscript(ConversationTranscript(), for: conversation.id)
    saveIndexNow()
    return conversation
  }

  func defaultWorkingDirectory() -> String {
    WorkingDirectoryResolver.homeDirectoryPath
  }

  @discardableResult
  func setWorkingDirectory(_ path: String, for id: UUID, movingSession: Bool = false) -> Bool {
    guard let index = conversations.firstIndex(where: { $0.id == id }),
          conversations[index].canChangeWorkingDirectory || movingSession
    else { return false }
    guard conversations[index].workingDirectory != path else { return true }
    conversations[index].workingDirectory = path
    conversations[index].updatedAt = clock()
    saveIndexNow()
    objectWillChange.send()
    return true
  }

  func keepAskBolttyChat(id: UUID) {
    guard let index = conversations.firstIndex(where: { $0.id == id }),
          conversations[index].isAskBoltty
    else { return }
    conversations[index].isAskBoltty = false
    conversations[index].readOnly = false
    saveIndexNow()
    objectWillChange.send()
  }

  func deleteConversation(id: UUID) {
    conversations.removeAll { $0.id == id }
    forgetTranscript(id)
    damagedConversationIDs.remove(id)
    if selectedConversationID == id {
      selectedConversationID = orderedConversations.first?.id
    }
    persistence.deleteConversation(id)
    saveIndexNow()
  }

  func trashConversation(id: UUID) {
    guard let conversation = conversations.first(where: { $0.id == id }) else { return }
    flushPendingSaves()
    let helpers = helpers(of: id)
    for gone in [conversation] + helpers {
      conversations.removeAll { $0.id == gone.id }
      forgetTranscript(gone.id)
      damagedConversationIDs.remove(gone.id)
    }
    if selectedConversationID == id {
      selectedConversationID = orderedConversations.first?.id
    }
    let title = conversation.title.trimmingCharacters(in: .whitespacesAndNewlines)
    persistence.trashConversations(
      [conversation] + helpers,
      named: String(localized: "Boltty Chat – \(title.isEmpty ? String(localized: "Untitled") : String(title.prefix(60)))")
    )
    saveIndexNow()
  }

  func folder(of id: UUID) -> URL? {
    persistence.existingDirectory(of: id)
  }

  func rememberSentRequest(_ words: String) {
    let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !words.isEmpty else { return }
    sentRequests = Array(([words] + sentRequests.filter { $0 != words }).prefix(Self.sentRequestLimit))
    persistence.saveSentRequests(sentRequests)
  }

  func storedPlanRefusals() -> [String: PlanRefusal] { persistence.loadPlanRefusals() }

  func savePlanRefusals(_ refusals: [String: PlanRefusal]) { persistence.savePlanRefusals(refusals) }

  func storedAutomations() -> [Automation] { persistence.loadAutomations() }

  func saveAutomations(_ automations: [Automation]) { persistence.saveAutomations(automations) }

  func setAutomation(_ automationID: UUID?, for id: UUID) {
    updateWithoutTouching(id) { $0.automationID = automationID }
    saveIndexNow()
  }

  func storedGroups() -> [GroupChat] { persistence.loadGroups() }

  func saveGroups(_ groups: [GroupChat]) { persistence.saveGroups(groups) }

  func setGroup(_ group: UUID, for id: UUID) {
    updateWithoutTouching(id) { $0.groupID = group }
    saveIndexNow()
  }

  func setCheck(_ check: WorkCheck, for id: UUID) {
    updateWithoutTouching(id) { $0.check = check }
    saveIndexNow()
  }

  func forgetSentRequests() {
    guard !sentRequests.isEmpty else { return }
    sentRequests = []
    persistence.saveSentRequests([])
  }

  @discardableResult
  func deleteAllConversations() -> Int {
    let cleared = conversations
    guard !cleared.isEmpty else { return 0 }
    flushPendingSaves()
    conversations.removeAll()
    objectWillChange.send()
    warmTranscripts.removeAll()
    coldTranscripts.removeAll()
    damagedConversationIDs.removeAll()
    selectedConversationID = nil
    persistence.trashConversations(cleared)
    saveIndexNow()
    return cleared.count
  }

  func chats(untouchedSince cutoff: Date) -> [Conversation] {
    let standing = standing()
    return orderedConversations.filter {
      $0.updatedAt < cutoff && $0.pinnedAt == nil && !$0.lastKnownState.blocksSending
        && $0.id != selectedConversationID && !standing.contains($0.id)
    }
  }

  @discardableResult
  func trashChats(untouchedSince cutoff: Date) -> Int {
    guard persistence.isPrimary else { return 0 }
    let old = chats(untouchedSince: cutoff)
    guard !old.isEmpty else { return 0 }
    flushPendingSaves()
    let gone = old + old.flatMap { helpers(of: $0.id) }
    let ids = Set(gone.map(\.id))
    conversations.removeAll { ids.contains($0.id) }
    for id in ids {
      forgetTranscript(id)
      damagedConversationIDs.remove(id)
    }
    if let selected = selectedConversationID, ids.contains(selected) { selectedConversationID = nil }
    persistence.trashConversations(gone, named: String(localized: "Boltty History, older chats"))
    saveIndexNow()
    return old.count
  }

  var filesInUse: Set<String> {
    Set(conversations.flatMap { conversation in
      conversation.sentFiles.map(\.path) + conversation.sentFiles.compactMap(\.asked?.screenPath)
        + conversation.draftAttachments.compactMap(\.url?.path)
    })
  }

  func rename(id: UUID, to title: String) {
    update(id) { $0.title = title }
  }

  func setPinned(_ pinned: Bool, _ id: UUID, now: Date = Date()) {
    guard (conversation(id: id)?.pinnedAt != nil) != pinned else { return }
    updateWithoutTouching(id) { $0.pinnedAt = pinned ? now : nil }
    scheduleIndexSave()
  }

  var pinnedCount: Int { conversations.count { $0.pinnedAt != nil } }

  func giveName(_ name: String, to id: UUID) {
    updateWithoutTouching(id) {
      $0.title = name
      $0.hasOwnName = true
    }
    scheduleIndexSave()
  }

  func setModel(_ model: ModelSelection?, for id: UUID) {
    update(id) {
      $0.model = model
      $0.reasoningEffort = nil
    }
  }

  func setModel(_ model: ModelSelection?, effort: String?, for id: UUID) {
    update(id) {
      $0.model = model
      $0.reasoningEffort = effort
    }
  }

  func setReasoningEffort(_ effort: String?, for id: UUID) {
    update(id) { $0.reasoningEffort = effort }
  }

  func setPermissionMode(_ mode: String?, for id: UUID) {
    update(id) { $0.permissionMode = mode }
  }

  func setForkedFrom(_ point: ForkPoint?, for id: UUID) {
    update(id) { $0.forkedFrom = point }
  }

  func setCarriesHistory(_ carries: Bool, for id: UUID) {
    guard let conversation = conversation(id: id), conversation.carriesHistory != carries else { return }
    update(id) { $0.carriesHistory = carries }
  }

  func setPlanMode(_ enabled: Bool, for id: UUID) {
    update(id) { $0.planMode = enabled }
  }

  func isRunning(_ id: UUID) -> Bool {
    conversation(id: id)?.lastKnownState.blocksSending == true
  }

  func setReadOnly(_ readOnly: Bool, for id: UUID) {
    update(id) { $0.readOnly = readOnly }
  }

  func setProvider(_ providerID: String, for id: UUID) {
    guard let conversation = conversation(id: id), conversation.remoteSessionID == nil else {
      return
    }
    guard conversation.providerID != providerID else { return }
    update(id) {
      $0.providerID = providerID
      $0.model = nil
    }
  }

  func moveToProvider(
    _ providerID: String, model: ModelSelection?, effort: String?, permissionMode: String?, for id: UUID
  ) {
    guard conversation(id: id) != nil else { return }
    update(id) {
      $0.providerID = providerID
      $0.remoteSessionID = nil
      $0.model = model
      $0.reasoningEffort = effort
      $0.permissionMode = permissionMode
      $0.lastKnownState = .idle
    }
    setTranscript(ConversationTranscript(), for: id)
    saveTranscriptNow(id)
  }

  func switchProvider(
    _ providerID: String, model: ModelSelection?, effort: String?, permissionMode: String?,
    dropping dropped: Set<String>, for id: UUID
  ) {
    guard let conversation = conversation(id: id) else { return }
    var transcript = transcript(id: id)
    transcript.messages.removeAll { dropped.contains($0.id) }
    Self.carry(&transcript, from: conversation.providerID)
    update(id) {
      $0.providerID = providerID
      $0.remoteSessionID = nil
      $0.forkedFrom = nil
      $0.model = model
      $0.reasoningEffort = effort
      $0.permissionMode = permissionMode
      $0.planMode = false
      $0.lastKnownState = .idle
      $0.resumesAt = nil
      $0.carriesHistory = !transcript.messages.isEmpty
    }
    setTranscript(transcript, for: id)
    saveTranscriptNow(id)
  }

  private static func carry(_ transcript: inout ConversationTranscript, from providerID: String) {
    for index in transcript.messages.indices where transcript.messages[index].carriedFrom == nil {
      transcript.messages[index].carriedFrom = providerID
    }
  }

  func setPanelDraft(_ draft: PromptDraft, for id: UUID) {
    guard conversation(id: id)?.panelDraft != draft else { return }
    let oldAttachments = conversation(id: id)?.panelDraft?.attachments ?? []
    var durable = draft
    durable.elements = draft.elements.map { element in
      guard case var .attachment(attachment) = element,
            case let .file(source) = attachment.payload else { return element }
      if let old = oldAttachments.first(where: { $0.id == attachment.id }),
         case let .file(saved) = old.payload, FileManager.default.fileExists(atPath: saved.path) {
        attachment.payload = .file(saved)
      } else if let copy = try? persistence.importAttachment(from: source, into: id) {
        attachment.payload = .file(copy)
      }
      return .attachment(attachment)
    }
    updateWithoutTouching(id) { $0.panelDraft = durable }
    scheduleIndexSave()
  }

  nonisolated static func attachedName(of url: URL, in conversationID: UUID) -> String {
    let name = url.lastPathComponent
    let folder = url.deletingLastPathComponent()
    guard folder.lastPathComponent == "attachments",
          folder.deletingLastPathComponent().lastPathComponent == conversationID.uuidString
    else { return name }
    let prefix = name.prefix(9)
    guard name.count > 9, prefix.last == "-",
          prefix.dropLast().allSatisfy({ $0.isHexDigit && !$0.isLowercase })
    else { return name }
    return String(name.dropFirst(9))
  }

  func recordSentFiles(_ files: [SentFile], for id: UUID) {
    guard let known = conversation(id: id)?.sentFiles else { return }
    let new = files.filter { file in !known.contains { $0.path == file.path } }
    guard !new.isEmpty else { return }
    updateWithoutTouching(id) { $0.sentFiles += new }
    saveIndexNow()
  }

  func setDraft(_ text: String, for id: UUID) {
    guard conversation(id: id)?.draft != text else { return }
    updateWithoutTouching(id) { $0.draft = text }
    scheduleIndexSave()
  }

  func addDraftAttachment(_ attachment: ConversationAttachment, to id: UUID) {
    guard conversation(id: id) != nil else { return }
    updateWithoutTouching(id) { $0.draftAttachments.append(attachment) }
    saveIndexNow()
  }

  func markRead(_ id: UUID) {
    guard conversation(id: id)?.hasUnread == true else { return }
    updateWithoutTouching(id) { $0.hasUnread = false }
    saveIndexNow()
  }

  func select(_ id: UUID?) {
    selectedConversationID = id
    if let id { markRead(id) }
    saveIndexNow()
  }

  func attachRemoteSession(_ remoteID: String, to id: UUID, model: ModelSelection?) {
    update(id) {
      $0.remoteSessionID = remoteID
      if $0.model == nil, let model { $0.model = model }
    }
  }

  func setResumesAt(_ date: Date?, for id: UUID) {
    guard conversation(id: id) != nil, conversation(id: id)?.resumesAt != date else { return }
    update(id) { $0.resumesAt = date }
  }

  func setExecutionState(_ state: ConversationExecutionState, for id: UUID) {
    guard conversation(id: id)?.lastKnownState != state else { return }
    update(id) { $0.lastKnownState = state }
  }

  func appendUserMessage(
    id messageID: String,
    text: String,
    attachments: [ConversationAttachment],
    to conversationID: UUID
  ) {
    var message = ConversationMessage(
      id: messageID,
      role: .user,
      createdAt: clock(),
      completedAt: clock()
    )
    if !text.isEmpty {
      message.parts.append(.text(TextPart(id: "\(messageID)-text", kind: .text, text: text)))
    }
    message.parts.append(contentsOf: attachments.map { ConversationPart.attachment($0) })
    upsert(message, in: conversationID)
    let sent = Set(attachments.map(\.id))
    update(conversationID) {
      $0.draft = ""
      $0.draftAttachments.removeAll { sent.contains($0.id) }
      $0.resumesAt = nil
    }
    saveTranscriptNow(conversationID)
  }

  func revertUserMessage(
    id messageID: String,
    restoringDraft text: String,
    attachments: [ConversationAttachment],
    in conversationID: UUID
  ) {
    var transcript = transcript(id: conversationID)
    transcript.messages.removeAll { $0.id == messageID }
    setTranscript(transcript, for: conversationID)
    update(conversationID) { conversation in
      conversation.draft = conversation.draft.isEmpty ? text : text + "\n" + conversation.draft
      let staged = Set(conversation.draftAttachments.map(\.id))
      conversation.draftAttachments.insert(
        contentsOf: attachments.filter { !staged.contains($0.id) }, at: 0
      )
    }
    saveTranscriptNow(conversationID)
  }

  func upsert(_ message: ConversationMessage, in conversationID: UUID) {
    var transcript = transcript(id: conversationID)
    var message = message
    message.keepOnlyWhatIsShown()
    if let index = transcript.messages.firstIndex(where: { $0.id == message.id }) {
      var merged = message
      if merged.parts.isEmpty { merged.parts = transcript.messages[index].parts }
      transcript.messages[index] = merged
    } else {
      transcript.messages.append(message)
      transcript.messages.sort(by: ConversationMessage.precedes)
    }
    setTranscript(transcript, for: conversationID)
    touch(conversationID)
  }

  func replaceMessages(
    _ messages: [ConversationMessage],
    in conversationID: UUID,
    openInteractions: [PendingInteraction]
  ) {
    let read = messages.map { message -> ConversationMessage in
      var kept = message
      kept.keepOnlyWhatIsShown()
      return kept
    }
    var transcript = transcript(id: conversationID)
    let messages = ConversationMessage.keepingEditPlaces(read, seenIn: transcript.messages)
    let carrying = messages.filter { $0.carriedFrom != nil }
    let carried = carrying.isEmpty ? transcript.messages.filter { $0.carriedFrom != nil } : carrying
    var byID = Dictionary(
      transcript.messages.lazy.filter { $0.carriedFrom == nil }.map { ($0.id, $0) },
      uniquingKeysWith: { first, _ in first })
    var merged: [ConversationMessage] = []
    for message in messages where message.carriedFrom == nil {
      if var existing = byID.removeValue(forKey: message.id) {
        existing.role = message.role
        existing.completedAt = message.completedAt
        existing.failure = message.failure ?? existing.failure
        if !message.parts.isEmpty { existing.parts = message.parts }
        merged.append(existing)
      } else {
        merged.append(message)
      }
    }
    let latest = merged.map(\.createdAt).max() ?? .distantPast
    let straggling = byID.values.filter {
      $0.completedAt == nil || ($0.failure != nil && $0.parts.isEmpty && $0.createdAt >= latest)
    }
    merged.append(contentsOf: straggling)
    merged.sort { $0.createdAt < $1.createdAt }
    transcript.messages = carried + merged

    let openIDs = Set(openInteractions.map(\.id))
    for index in transcript.interactions.indices where transcript.interactions[index].isOpen {
      let id = transcript.interactions[index].id
      if !openIDs.contains(id) {
        transcript.interactions[index].resolution = .resolvedElsewhere
        transcript.interactions[index].isSubmitting = false
      }
    }
    for interaction in openInteractions {
      if let known = transcript.interactions.firstIndex(where: { $0.id == interaction.id }) {
        if transcript.interactions[known].isLate { transcript.interactions[known].resolution = nil }
      } else {
        transcript.interactions.append(interaction)
      }
    }
    setTranscript(transcript, for: conversationID)
    damagedConversationIDs.remove(conversationID)
    saveTranscriptNow(conversationID)
  }

  func recordInteraction(_ interaction: PendingInteraction) {
    var transcript = transcript(id: interaction.conversationID)
    if let index = transcript.interactions.firstIndex(where: { $0.id == interaction.id }) {
      guard transcript.interactions[index].isOpen else { return }
      transcript.interactions[index].kind = interaction.kind
    } else {
      transcript.interactions.append(interaction)
    }
    setTranscript(transcript, for: interaction.conversationID)
    if interaction.isLate || interaction.kind.isAnsweredByMessage {
      saveTranscriptNow(interaction.conversationID)
      return
    }
    setExecutionState(.waiting, for: interaction.conversationID)
    saveTranscriptNow(interaction.conversationID)
  }

  func beginSubmitting(interactionID: String, in conversationID: UUID) -> Bool {
    var transcript = transcript(id: conversationID)
    guard let index = transcript.interactions.firstIndex(where: { $0.id == interactionID }),
          transcript.interactions[index].acceptsInput
    else { return false }
    transcript.interactions[index].isSubmitting = true
    setTranscript(transcript, for: conversationID)
    return true
  }

  func resolveInteraction(
    id interactionID: String,
    in conversationID: UUID,
    with resolution: PendingInteraction.Resolution
  ) {
    var transcript = transcript(id: conversationID)
    guard let index = transcript.interactions.firstIndex(where: { $0.id == interactionID }) else {
      return
    }
    transcript.interactions[index].isSubmitting = false
    if transcript.interactions[index].resolution == nil {
      transcript.interactions[index].resolution = resolution == .expired
        ? transcript.interactions[index].goneResolution
        : resolution
    }
    setTranscript(transcript, for: conversationID)
    if transcript.openInteraction == nil,
       conversation(id: conversationID)?.lastKnownState == .waiting {
      setExecutionState(.working, for: conversationID)
    }
    saveTranscriptNow(conversationID)
  }

  func expireInteraction(id interactionID: String, in conversationID: UUID) {
    var transcript = transcript(id: conversationID)
    guard let index = transcript.interactions.firstIndex(where: { $0.id == interactionID }),
          transcript.interactions[index].isOpen
    else { return }
    transcript.interactions[index].isSubmitting = false
    transcript.interactions[index].resolution = transcript.interactions[index].goneResolution
    setTranscript(transcript, for: conversationID)
    saveTranscriptNow(conversationID)
  }

  func markQuestionsGone(in conversationID: UUID, except kept: Set<String> = []) {
    var transcript = transcript(id: conversationID)
    for index in transcript.interactions.indices
    where transcript.interactions[index].isOpen && !kept.contains(transcript.interactions[index].id) {
      guard case .question = transcript.interactions[index].kind else { continue }
      transcript.interactions[index].resolution = .askGone
      transcript.interactions[index].isSubmitting = false
    }
    setTranscript(transcript, for: conversationID)
    saveTranscriptNow(conversationID)
  }

  func answerLateQuestion(
    id interactionID: String,
    in conversationID: UUID,
    answers: [[String]]
  ) -> Bool {
    var transcript = transcript(id: conversationID)
    guard let index = transcript.interactions.firstIndex(where: { $0.id == interactionID }),
          transcript.interactions[index].isLate
    else { return false }
    transcript.interactions[index].resolution = .answered(answers)
    setTranscript(transcript, for: conversationID)
    saveTranscriptNow(conversationID)
    return true
  }

  func letGoOfQuestions(in conversationID: UUID, includingOpen: Bool = false) {
    var transcript = transcript(id: conversationID)
    var changed = false
    for index in transcript.interactions.indices {
      let asked = transcript.interactions[index]
      if case let .plan(plan) = asked.kind, plan.isAnsweredByMessage, asked.isOpen, !asked.isSubmitting {
        transcript.interactions[index].resolution = .expired
        changed = true
        continue
      }
      guard case .question = asked.kind, asked.isLate || (includingOpen && asked.isOpen) else { continue }
      transcript.interactions[index].resolution = .expired
      transcript.interactions[index].isSubmitting = false
      changed = true
    }
    guard changed else { return }
    setTranscript(transcript, for: conversationID)
    saveTranscriptNow(conversationID)
  }

  func cancelSubmitting(interactionID: String, in conversationID: UUID) {
    var transcript = transcript(id: conversationID)
    guard let index = transcript.interactions.firstIndex(where: { $0.id == interactionID }) else {
      return
    }
    transcript.interactions[index].isSubmitting = false
    setTranscript(transcript, for: conversationID)
  }

  @discardableResult
  func apply(_ envelope: AgentEventEnvelope) -> Bool {
    if let id = envelope.id, seenEventIDSet.contains(id) { return false }

    if case let .connection(state) = envelope.event {
      remember(envelope.id)
      connectionStates[envelope.providerID ?? ""] = state
      return true
    }

    guard let remoteID = envelope.event.sessionID else { return false }
    let watermarkKey = "\(envelope.providerID ?? "")/\(remoteID)"

    if let sequence = envelope.sequence,
       let applied = appliedSequence[watermarkKey],
       sequence <= applied {
      return false
    }

    guard let conversation = conversation(
      remoteSessionID: remoteID,
      providerID: envelope.providerID
    ) else { return false }

    remember(envelope.id)
    if let sequence = envelope.sequence {
      appliedSequence[watermarkKey] = max(appliedSequence[watermarkKey] ?? Int.min, sequence)
    }

    let id = conversation.id
    switch envelope.event {
    case .connection, .modelsChanged:
      break

    case let .messageUpdated(_, message):
      upsert(message, in: id)

    case let .messageRemoved(_, messageID):
      var transcript = transcript(id: id)
      transcript.messages.removeAll { $0.id == messageID }
      setTranscript(transcript, for: id)
      touch(id)

    case let .partUpdated(_, messageID, part):
      mutateMessage(messageID, in: id) {
        $0.upsert(part)
        $0.keepOnlyWhatIsShown(ofPart: part.id)
      }

    case let .partDelta(_, messageID, partID, kind, delta):
      mutateMessage(messageID, in: id) { $0.appendDelta(delta, toPart: partID, kind: kind) }

    case let .partRemoved(_, messageID, partID):
      mutateMessage(messageID, in: id) { $0.removePart(id: partID) }

    case let .executionStateChanged(_, state):
      setExecutionState(state, for: id)
      if state == .idle || state == .rateLimited {
        finishReplyInProgress(in: id)
      }

    case let .sessionFailed(_, failure):
      setExecutionState(
        failure.isAbort ? .idle : failure.rateLimit != nil ? .rateLimited : .failed, for: id)
      if var last = transcript(id: id).messages.last, last.role == .agent {
        last.failure = failure
        last.completedAt = last.completedAt ?? clock()
        upsert(last, in: id)
      } else if !failure.isAbort {
        var empty = ConversationMessage(
          id: "failure-\(UUID().uuidString)", role: .agent, createdAt: clock(), completedAt: clock())
        empty.failure = failure
        upsert(empty, in: id)
      }
      saveTranscriptNow(id)

    case let .interactionAsked(interaction):
      recordInteraction(interaction)

    case let .interactionResolved(_, requestID, resolution):
      resolveInteraction(id: requestID, in: id, with: resolution)

    case .fileChanged, .note, .backgroundWork:
      touch(id)

    case .sessionDeleted:
      var transcript = transcript(id: id)
      Self.carry(&transcript, from: conversation.providerID)
      if !transcript.messages.isEmpty { update(id) { $0.carriesHistory = true } }
      for index in transcript.interactions.indices
      where transcript.interactions[index].isOpen || transcript.interactions[index].isLate {
        transcript.interactions[index].resolution = .expired
        transcript.interactions[index].isSubmitting = false
      }
      setTranscript(transcript, for: id)
      setExecutionState(.idle, for: id)
      update(id) { $0.remoteSessionID = nil }
      saveTranscriptNow(id)
    }
    scheduleTranscriptSave(id)
    return true
  }

  @Published private(set) var connectionStates: [String: AgentConnectionState] = [:]

  func connectionState(forProviderID providerID: String) -> AgentConnectionState {
    connectionStates[providerID] ?? .offline
  }

  private func mutateMessage(
    _ messageID: String,
    in conversationID: UUID,
    _ body: (inout ConversationMessage) -> Void
  ) {
    if warmTranscripts[conversationID] == nil {
      setTranscript(transcript(id: conversationID), for: conversationID)
    } else {
      objectWillChange.send()
    }
    if let index = warmTranscripts[conversationID]!.messages.lastIndex(where: { $0.id == messageID }) {
      body(&warmTranscripts[conversationID]!.messages[index])
    } else {
      var message = ConversationMessage(id: messageID, role: .agent, createdAt: clock())
      body(&message)
      warmTranscripts[conversationID]!.messages.append(message)
      warmTranscripts[conversationID]!.messages.sort(by: ConversationMessage.precedes)
    }
    touchWhileStreaming(conversationID)
  }

  private func touchWhileStreaming(_ id: UUID) {
    guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
    let now = clock()
    // Every change to `conversations` reaches every subscriber, so not once a token.
    if abs(now.timeIntervalSince(conversations[index].updatedAt)) >= 1 { conversations[index].updatedAt = now }
    scheduleIndexSave()
  }

  private func remember(_ eventID: String?) {
    guard let eventID else { return }
    seenEventIDs.append(eventID)
    seenEventIDSet.insert(eventID)
    if seenEventIDs.count > Self.seenEventLimit {
      let excess = seenEventIDs.count - Self.seenEventLimit
      for id in seenEventIDs.prefix(excess) { seenEventIDSet.remove(id) }
      seenEventIDs.removeFirst(excess)
    }
  }

  private func update(_ id: UUID, _ body: (inout Conversation) -> Void) {
    guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
    body(&conversations[index])
    conversations[index].updatedAt = clock()
    saveIndexNow()
  }

  private func updateWithoutTouching(_ id: UUID, _ body: (inout Conversation) -> Void) {
    guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
    body(&conversations[index])
  }

  private func setTranscript(_ transcript: ConversationTranscript, for id: UUID) {
    objectWillChange.send()
    warmTranscripts[id] = transcript
    coldTranscripts[id] = nil
  }

  private func forgetTranscript(_ id: UUID) {
    objectWillChange.send()
    warmTranscripts[id] = nil
    coldTranscripts[id] = nil
  }

  func letColdTranscriptsGo() {
    coldTranscripts.removeAll()
  }

  func touchGroup(_ id: UUID) { touch(id) }

  private func touch(_ id: UUID) {
    updateWithoutTouching(id) { $0.updatedAt = clock() }
    scheduleIndexSave()
  }

  private func finishReplyInProgress(in id: UUID) {
    guard var last = transcript(id: id).messages.last,
          last.role == .agent, last.completedAt == nil
    else { return }
    last.completedAt = clock()
    upsert(last, in: id)
  }

  func markUnread(_ id: UUID) {
    guard conversation(id: id)?.hasUnread == false else { return }
    updateWithoutTouching(id) { $0.hasUnread = true }
    scheduleIndexSave()
  }

  private var indexSavePending = false

  private func saveIndexNow() {
    indexSavePending = false
    persistence.saveIndex(conversations, selected: selectedConversationID)
  }

  private func saveTranscriptNow(_ id: UUID) {
    pendingSaves.remove(id)
    persistence.saveTranscript(transcript(id: id), for: id)
  }

  private func scheduleIndexSave() {
    indexSavePending = true
    scheduleFlush()
  }

  private func scheduleTranscriptSave(_ id: UUID) {
    pendingSaves.insert(id)
    scheduleFlush()
  }

  private func scheduleFlush() {
    guard saveTimer == nil else { return }
    saveTimer = Timer.scheduledTimer(withTimeInterval: Self.saveDebounce, repeats: false) {
      [weak self] _ in
      Task { @MainActor in self?.flushPendingSaves() }
    }
  }

  private func flushPendingSaves() {
    saveTimer?.invalidate()
    saveTimer = nil
    for id in pendingSaves where conversation(id: id) != nil {
      persistence.saveTranscript(transcript(id: id), for: id)
    }
    pendingSaves.removeAll()
    if indexSavePending { saveIndexNow() }
  }

  var isReadOnly: Bool { !persistence.isPrimary }

  var standing: () -> Set<UUID> = { [] }

  func close() {
    flush()
    persistence.relinquish()
  }

  func flush() {
    flushPendingSaves()
    saveIndexNow()
    persistence.flush()
  }

  @discardableResult
  func importAttachment(from url: URL, into conversationID: UUID) -> ConversationAttachment? {
    guard let copied = try? persistence.importAttachment(from: url, into: conversationID) else {
      return nil
    }
    let values = try? copied.resourceValues(forKeys: [.fileSizeKey])
    let attachment = ConversationAttachment(
      id: UUID().uuidString,
      displayName: url.lastPathComponent,
      url: copied,
      mimeType: MIMEType.guess(for: copied),
      byteCount: values?.fileSize,
      isAnalysable: MIMEType.isAnalysable(copied)
    )
    addDraftAttachment(attachment, to: conversationID)
    return attachment
  }
}

enum MIMEType {
  static func guess(for url: URL) -> String? {
    switch url.pathExtension.lowercased() {
    case "png": return "image/png"
    case "jpg", "jpeg": return "image/jpeg"
    case "gif": return "image/gif"
    case "webp": return "image/webp"
    case "pdf": return "application/pdf"
    case "txt", "md", "markdown": return "text/plain"
    case "json": return "application/json"
    case "swift", "py", "js", "ts", "rs", "go", "c", "h", "cpp", "sh":
      return "text/plain"
    default: return nil
    }
  }

  private static let analysable: Set<String> = [
    "png", "jpg", "jpeg", "gif", "webp", "pdf", "txt", "md", "markdown", "json",
    "swift", "py", "js", "ts", "rs", "go", "c", "h", "cpp", "sh", "yml", "yaml",
    "html", "css", "toml", "csv"
  ]

  static func isAnalysable(_ url: URL) -> Bool {
    analysable.contains(url.pathExtension.lowercased())
  }
}
