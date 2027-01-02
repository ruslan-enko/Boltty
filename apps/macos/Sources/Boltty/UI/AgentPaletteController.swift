import AppKit
import QuartzCore
import Combine

@MainActor
enum PickerPanelPresentation {
  private static var originalHostLevels: [ObjectIdentifier: NSWindow.Level] = [:]

  static func attach(_ picker: NSWindow, above host: NSWindow?) {
    guard let host else { return }
    originalHostLevels[ObjectIdentifier(host)] = host.level
    host.level = .normal
    picker.level = .modalPanel
  }

  static func detach(_ picker: NSWindow, from host: NSWindow?) {
    guard let host else { return }
    let key = ObjectIdentifier(host)
    if let original = originalHostLevels.removeValue(forKey: key) {
      host.level = original
    }
  }
}

@MainActor
final class AgentPaletteController: NSWindowController, NSWindowDelegate {
  private let model: AppModel
  private weak var conversations: BolttyAIConversations?
  private let panelView: AgentPaletteView
  private let voiceDictation: VoiceDictationService
  private let sendAnswer: @MainActor (AgentQuestion, CardAnswer) async throws -> Bool
  private var answerTask: Task<Void, Never>?
  private(set) var isShowing = false
  private var suppressResignHide = false
  private var suppressResignHideWorkItem: DispatchWorkItem?
  private var panelDismissWorkItem: DispatchWorkItem?
  var resumeWindow: TimeInterval = 60
  private var leftChat: (sessionID: UUID, at: Date)?
  var dripsEnabled = !AppDelegate.isHostingUnitTests
  private var previouslyActiveApplication: NSRunningApplication?
  private(set) var applicationPendingRestoreForTesting: NSRunningApplication?
  var activatePreviousApplicationForTesting: ((NSRunningApplication) -> Void)?
  private var visibilityGeneration = 0
  private var isSending = false
  private var isSubmitting: Bool { isSending || region.isAsking || answerTask != nil }
  private var cancellables = Set<AnyCancellable>()

  var onOpenSettings: (() -> Void)?
  var onPromptSent: ((_ conversation: UUID, _ byVoice: Bool) -> Void)?
  var onListeningStarted: (() -> Void)?
  private var draftIsDictated = false
  var onSpeakMessage: ((ConversationMessage) -> Void)?
  var onHide: (() -> Void)?

  func setSpeakingMessage(_ id: String?) { panelView.setSpeakingMessage(id) }
  var onPromptRefused: (() -> Void)?

  private let region = RegionSession()
  var regionAsker: RegionAsking? {
    get { region.asker }
    set { region.asker = newValue }
  }

  var onVisibilityChange: ((_ visible: Bool, _ screen: NSScreen?, _ conversationID: UUID?) -> Void)?
  private var observingPreviewID: UUID?
  private var newPromptDraft = PromptDraft()
  private var startingAutomation: (schedule: AutomationSchedule, chat: UUID?)? {
    didSet { showStartingAutomation() }
  }
  private var pendingWorkingDirectory: String?
  private var finderFolder: String?
  var directoryPicker: (@MainActor (_ current: String) -> String?)?
  var attachmentPicker: (@MainActor (_ current: String) -> [URL])?
  var finderSelection = FinderSelectionService()
  var frontmostBundleIDForTesting: String?

  init(
    model: AppModel,
    conversations: BolttyAIConversations? = nil,
    voiceDictation: VoiceDictationService = VoiceDictationService(),
    sendAnswer: (@MainActor (AgentQuestion, CardAnswer) async throws -> Bool)? = nil
  ) {
    self.model = model
    self.conversations = conversations
    self.sendAnswer = sendAnswer ?? { [weak conversations] (question: AgentQuestion, answer: CardAnswer) in
      guard let conversations else { return false }
      return try await conversations.answer(question, with: answer)
    }
    self.voiceDictation = voiceDictation
    self.panelView = AgentPaletteView()
    panelView.setAccessibilityElement(false)
    panelView.setAccessibilityIdentifier("boltty.ask.panel")

    let panel = KeyablePanel(
      contentRect: NSRect(origin: .zero, size: AgentPaletteMetrics.panelSize()),
      styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    panel.isFloatingPanel = true
    panel.level = .popUpMenu
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.ignoresMouseEvents = false
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.becomesKeyOnlyIfNeeded = false
    panel.worksWhenModal = true
    panel.isMovableByWindowBackground = false
    panel.animationBehavior = .none
    panel.identifier = NSUserInterfaceItemIdentifier("boltty.ask.panel")
    panel.setAccessibilityElement(false)
    panel.setAccessibilityIdentifier("boltty.ask.panel")

    super.init(window: panel)

    panel.delegate = self
    panel.contentView = panelView
    panel.onKeyDown = { [weak panelView] in panelView?.routeKeyFromReadingText($0) ?? false }
    panel.onModifiers = { [weak panelView] in panelView?.modifiersChanged($0) }
    panel.onPressEnded = { [weak panelView] in panelView?.returnFocusAfterReadingPress() }
    panelView.chatList.picker.searchTranscript = { [weak self] in self?.conversations?.transcriptForSearch($0) }
    panelView.earlierRequests = { [weak self] in self?.conversations?.earlierRequests() ?? [] }
    Motion.applyTimeScale(to: panel)
    BackgroundCursor.enable()

    panelView.onAgentChoiceChange = { [weak self] in
      self?.syncWorkingDirectoryToPanel()
      self?.syncUsageToPanel()
    }
    panelView.onSubmit = { [weak self] prompt in
      self?.submit(prompt)
    }
    panelView.onSubmitSteering = { [weak self] prompt in
      self?.submit(prompt, steering: true)
    }
    panelView.onCancel = { [weak self] in
      self?.hide()
    }
    panelView.onRefused = { [weak self] in self?.onPromptRefused?() }
    region.hasChat = { [weak self] in self?.conversations?.conversation(id: $0) != nil }
    region.onEvent = { [weak self] in self?.handle($0) }
    panelView.onRegionChatResize = { [weak self] in self?.region.resize(to: $0) }
    panelView.onRegionChatAgent = { [weak self] in self?.switchRegionChat(to: $0) }
    panelView.onListEvent = { [weak self] in self?.handle($0) }
    panelView.onAnswerQuestion = { [weak self] sessionID, question, answers in
      self?.answer(question, with: answers, in: sessionID)
    }
    panelView.chatList.reads = ChatListReads(
      question: { [weak self] in self?.conversations?.preview(for: $0)?.question },
      automations: { [weak self] in
        let deleting = self?.pendingDeletion?.id
        return (self?.conversations?.automationRows(now: Date()) ?? []).filter { $0.id != deleting }
      },
      toDos: { [weak self] in
        let deleting = self?.pendingDeletion?.id
        return (self?.conversations?.toDos ?? []).filter { $0.id != deleting }
      },
      draft: { [weak self] in self?.toDoDraft($0) },
      planned: { [weak self] in self?.panelView.plannedAgent },
      returns: { [weak self] in self?.conversations?.toDoReturns($0, now: Date()) },
      toDoMenu: { [weak self] in self?.toDoMenu(for: $0) },
      usage: { [weak self] in self?.conversations?.usage(providerID: $0.rawValue) },
      canRetry: { [weak self] in self?.retryPrompt(for: $0) != nil })
    panelView.onCancelQueuedPrompt = { [weak self] sessionID in
      guard let self else { return nil }
      let draft = self.conversations?.cancelQueuedFollowUp(for: sessionID)
      self.refreshAddressedPreview(sessionID)
      return draft
    }
    panelView.onOpenSettings = { [weak self] in
      self?.yieldToAppWindow()
      self?.onOpenSettings?()
    }
    panelView.onContentSizeChange = { [weak self] in
      self?.panelView.layoutSubtreeIfNeeded()
    }
    panelView.onVoiceToggle = { [weak self] in
      self?.cancelPendingVoiceSubmit()
      self?.voiceDictation.toggle()
    }
    panelView.onVoiceCancel = { [weak self] in
      guard let self else { return }
      self.cancelPendingVoiceSubmit()
      self.silenceWatcher.reset()
      self.voiceDictation.cancel()
      self.panelView.setVoiceListening(false, ending: .cancelled)
      self.panelView.discardVoiceTranscript()
    }
    panelView.onVoiceConfirm = { [weak self] in
      self?.confirmDictation()
    }
    panelView.onVoiceEditingInterrupted = { [weak self] in
      self?.cancelPendingVoiceSubmit()
      self?.voiceDictation.cancel()
      self?.panelView.setVoiceGlowPhase(.cancelled)
    }
    panelView.onDraftChange = { [weak self] in
      self?.saveCurrentDraft()
      self?.letStartingAutomationGoIfEmptied()
    }
    panelView.commandSource = { [weak self] folder in
      guard let self, let conversations = self.conversations,
            let providerID = self.panelView.addressedSessionID
              .flatMap({ conversations.conversation(id: $0)?.providerID })
              ?? self.panelView.agentForNewPrompt?.rawValue
              ?? conversations.plannedProviderID(),
            let agent = AgentId(rawValue: providerID)
      else { return nil }
      let commands = await conversations.commands(
        providerID: providerID, chat: panelView.addressedSessionID, folder: folder)
      return commands.isEmpty ? nil : (agent, commands)
    }
    panelView.onChatAction = { [weak self] in self?.perform($0) }
    panelView.chatMenu = { [weak self] id in self?.sessionMenu(for: id, inChat: true) }
    panelView.onChatChord = { [weak self] chord, id in self?.pressChatChord(chord, on: id) ?? false }
    panelView.chatHistory = { [weak self] id in
      guard let preview = self?.conversations?.preview(for: id),
            let history = CarriedHistory.reference(to: preview.messages, titled: preview.title)
      else { return nil }
      return (preview.title, history)
    }
    panelView.groupMembers = { [weak self] in self?.conversations?.offers($0).members ?? GroupMembers() }
    panelView.offersRepeat = { [weak self] in
      guard let self else { return false }
      guard let id = self.panelView.addressedSessionID else { return true }
      return self.region.chat?.sessionID != id && self.conversations?.repetition(of: id) != nil
    }
    panelView.onRepeatChosen = { [weak self] schedule in self?.chooseRepeat(schedule) }
    panelView.onRepeatChip = { [weak self] in self?.showRepeatMenu() }
    panelView.repeatMenu = { [weak self] question in
      guard let self, let id = self.panelView.addressedSessionID else { return nil }
      return self.repeatItem(for: id, question: question)
    }
    panelView.offersSideChat = { [weak self] in
      guard let self, let id = self.panelView.addressedSessionID else { return false }
      return self.conversations?.offers(id).forks == true
    }
    panelView.onStop = { [weak self] in
      guard let self, let id = self.panelView.addressedSessionID else { return }
      Task { await self.conversations?.stopConversation(id: id) }
    }
    panelView.onLeaveAddressing = { [weak self] left in
      if let self { self.conversations?.saveDraft(self.panelView.currentDraft, for: left) }
      self?.panelView.setChatDraft(self?.newPromptDraft ?? PromptDraft())
      self?.showStartingAutomation()
      self?.conversations?.setAddressedConversation(nil)
      self?.conversations?.letGoOfUntouchedGroup(left)
      self?.stopObservingPreview()
      self?.answerTask?.cancel()
      self?.answerTask = nil
      self?.syncWorkingDirectoryToPanel()
    }
    panelView.onModelMenu = { [weak self] in
      self?.showModelMenu()
    }
    panelView.onCyclePermissionMode = { [weak self] in
      guard let self, let id = self.panelView.addressedSessionID else { return }
      self.conversations?.cyclePermissionMode(for: id)
    }
    panelView.onCompact = { [weak self] in
      guard let self, let id = self.panelView.addressedSessionID else { return }
      self.conversations?.compact(id)
    }
    panelView.onChooseWorkingDirectory = { [weak self] in
      self?.chooseWorkingDirectory()
    }
    panelView.onWorkingDirectoryMenu = { [weak self] in
      self?.showWorkingDirectoryMenu()
    }
    panelView.onBranchMenu = { [weak self] in
      self?.showBranchMenu()
    }
    panelView.onChooseAttachments = { [weak self] in
      self?.chooseAttachments()
    }
    panelView.onPointing = { [weak self] in self?.startPointing() }
    panelView.onRegionEvent = { [weak self] in self?.regionEvent($0) }
    panelView.onDeleteChat = { [weak self] id in
      guard let self, conversations?.offers(id).deletes == true else { return false }
      perform(.delete, on: id)
      return true
    }
    panelView.onDeleteToDo = { [weak self] in self?.delete($0, isToDo: true) }
    panelView.onSurfaceSizesChange = { sizes in
      sizes.save()
    }
    panelView.surfaceSizes = BolttyAISurfaceSizes.load()
    voiceDictation.onFinalTranscript = { [weak self] in
      self?.submitDictatedPromptIfPending()
    }

    voiceDictation.onAudioLevel = { [weak self] level in
      guard let self else { return }
      self.panelView.applyVoiceLevel(level)
      let sends = self.silenceWatcher.accept(level: level, now: CACurrentMediaTime())
      guard sends, !self.panelView.isDictatingInChat || self.region.chat != nil else { return }
      guard !self.panelView.currentDraft.isEffectivelyEmpty else { return }
      self.silenceWatcher.reset()
      self.confirmDictation()
    }
    voiceDictation.onTranscript = { [weak self] transcript in
      self?.draftIsDictated = true
      self?.panelView.applyVoiceTranscript(transcript)
    }
    voiceDictation.onStateChange = { [weak self] state in
      guard let self else { return }
      if state != .requestingPermission, self.isShowing, self.window?.isKeyWindow == false {
        self.window?.makeKeyAndOrderFront(nil)
      }
      guard state != .listening else {
        self.silenceWatcher.reset()
        self.onListeningStarted?()
        self.panelView.setVoiceListening(true)
        return
      }
      self.panelView.setVoiceListening(
        false,
        ending: self.pendingVoiceSubmit == nil ? .completed : .processing
      )
    }
    voiceDictation.onError = { [weak self] message in
      guard let self else { return }
      self.cancelPendingVoiceSubmit()
      self.panelView.setVoiceListening(false, ending: .failed)
      self.panelView.showError(message)
    }

    applyDictationLanguage()
    syncAgentChoicesToPanel()
    panelView.onWillShowSessions = { [weak self] in self?.syncSessionsToPanel() }

    model.$settings
      .sink { [weak self] settings in
        self?.applyDictationLanguage(settings)
      }
      .store(in: &cancellables)

    conversations?.conversationsChanged
      .sink { [weak self] in self?.scheduleConversationsSync() }
      .store(in: &cancellables)

    conversations?.usageChanged
      .sink { [weak self] in
        guard let self, self.isShowing else { return }
        self.syncUsageToPanel()
        self.syncContextToPanel()
        self.panelView.chatList.syncLimits()
      }
      .store(in: &cancellables)

    model.agentCatalog.$installedAgents
      .combineLatest(model.agentCatalog.$isScanning)
      .receive(on: RunLoop.main)
      .sink { [weak self] _, _ in
        guard let self else { return }
        self.syncCatalogStateToPanel()
        guard self.isShowing else { return }
        self.panelView.revealInstallHintsIfNeeded()
        self.panelView.layoutSubtreeIfNeeded()
      }
      .store(in: &cancellables)
  }

  private func confirmDictation() {
    guard isShowing, pendingVoiceSubmit == nil, !isSubmitting else { return }
    if panelView.isDictatingInChat, panelView.currentDraft.isEffectivelyEmpty {
      onPromptRefused?()
      return
    }
    let generation = visibilityGeneration
    let work = DispatchWorkItem { [weak self] in
      guard self?.visibilityGeneration == generation else { return }
      self?.submitDictatedPromptIfPending()
    }
    pendingVoiceSubmit = work
    voiceDictation.stop()
    panelView.setVoiceListening(false, ending: .processing)
    DispatchQueue.main.asyncAfter(
      deadline: .now() + AgentPaletteMetrics.voiceConfirmGraceInterval,
      execute: work
    )
  }

  private func submitDictatedPromptIfPending() {
    guard let work = pendingVoiceSubmit else { return }
    work.cancel()
    pendingVoiceSubmit = nil
    panelView.setVoiceGlowPhase(.completed)
    guard isShowing else { return }
    voiceDictation.cancel()
    let draft = panelView.currentDraft
    guard !draft.isEffectivelyEmpty else { return }
    panelView.confirmCurrentDraft()
  }

  private func cancelPendingVoiceSubmit() {
    pendingVoiceSubmit?.cancel()
    pendingVoiceSubmit = nil
    silenceWatcher.reset()
  }

  private func applyDictationLanguage(_ settings: AppSettings? = nil) {
    let settings = settings ?? model.settings
    voiceDictation.localeIdentifier = settings.dictationLocaleIdentifier
    voiceDictation.secondLocaleIdentifier = settings.dictationSecondLocaleIdentifier
    voiceDictation.invalidateLanguageCache()
  }

  private func syncAgentChoicesToPanel() {
    let launchable = conversations?.launchableProviderIDs().compactMap(AgentId.init(rawValue:)) ?? []
    let planned = conversations?.plannedProviderID().flatMap(AgentId.init(rawValue:))
    panelView.setAgentChoices(launchable, planned: planned)
    panelView.setListedAgents(conversations?.listedProviderIDs().compactMap(AgentId.init(rawValue:)) ?? [])
  }

  private func syncSessionsToPanel() {
    let deleting = pendingDeletion?.id
    panelView.setSessions(
      (conversations?.switcherItems() ?? []).filter { $0.id != deleting },
      transcripts: conversations?.sessionTranscripts() ?? [:]
    )
  }

  private var isConversationsSyncScheduled = false

  private func scheduleConversationsSync() {
    guard isShowing, !isConversationsSyncScheduled else { return }
    isConversationsSyncScheduled = true
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.isConversationsSyncScheduled = false
        guard self.isShowing else { return }
        self.syncAgentChoicesToPanel()
        if self.panelView.isShowingSessions { self.syncSessionsToPanel() }
      }
    }
  }

  private func syncCatalogStateToPanel() {
    let catalog = model.agentCatalog
    syncAgentChoicesToPanel()
    let availability = conversations?.providerAvailability
    let showHints = availability.map { !$0.isAvailable } ?? false
    let enabledAdapters = AgentId.adapterCases.filter {
      model.settings.isProviderEnabled($0.rawValue)
    }
    panelView.setInstallHints(
      showHints ? (enabledAdapters.isEmpty ? AgentHistory.tabOrder : enabledAdapters) : [],
      areInstalled: conversations?.hasInstalledAgent ?? false)
    panelView.setCatalogScanning(catalog.isScanning && catalog.launchableAgents.isEmpty)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func toggle() {
    if isShowing { hide() } else { show() }
  }

  static let voiceScreenshotFlag = "--ui-testing-voice"
  static let voiceProcessingScreenshotFlag = "--ui-testing-voice-processing"
  static let voiceTranscriptScreenshotFlag = "--ui-testing-voice-transcript"

  private var silenceWatcher = VoiceSilenceWatcher()
  private var voiceScreenshotTimer: Timer?
  private var pendingVoiceSubmit: DispatchWorkItem?
  private var voiceScreenshotPhase: CGFloat = 0

  private func startVoiceScreenshotPreviewIfRequested() {
    guard ProcessInfo.processInfo.arguments.contains(Self.voiceScreenshotFlag),
          voiceScreenshotTimer == nil
    else { return }
    if ProcessInfo.processInfo.arguments.contains("--ui-testing-voice-long") {
      panelView.field.setDraft(
        PromptDraft(
          String(repeating: "Review the voice input in Boltty AI. Keep the recording controls "
            + "at the top right while this long draft scrolls underneath. ", count: 3)
        )
      )
    }
    panelView.setVoiceListening(true)
    if ProcessInfo.processInfo.arguments.contains(Self.voiceTranscriptScreenshotFlag) {
      panelView.applyVoiceTranscript("polish the listening capsule")
    }
    if ProcessInfo.processInfo.arguments.contains(Self.voiceProcessingScreenshotFlag) {
      panelView.setVoiceListening(false, ending: .processing)
      return
    }
    voiceScreenshotTimer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) {
      [weak self] _ in
      Task { @MainActor [weak self] in
        guard let self else { return }
        self.voiceScreenshotPhase += 0.2
        self.panelView.applyVoiceLevel(0.55 + 0.35 * sin(self.voiceScreenshotPhase))
      }
    }
  }

  func show() {
    guard !isShowing else { return }
    visibilityGeneration += 1
    let generation = visibilityGeneration
    panelDismissWorkItem?.cancel()
    panelDismissWorkItem = nil

    let frontmost = NSWorkspace.shared.frontmostApplication
    previouslyActiveApplication = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier
      ? nil
      : frontmost

    isShowing = true
    suppressResignHide = true

    guard let window else { return }

    panelView.cancelAllAnimationsAndSettle()

    syncCatalogStateToPanel()
    syncWorkingDirectoryToPanel()
    syncUsageToPanel()
    conversations?.refreshUsage()
    conversations?.refreshModelsIfStale()
    panelView.hideRoutingFallback()
    showStartingAutomation()
    startVoiceScreenshotPreviewIfRequested()
    let resumed = resumableChat()
    panelView.prepareForPresentation(resumingChat: resumed != nil)
    if let resumed { resumeAddressing(resumed) }
    adoptFinderSelectionIfAppropriate(generation: generation)
    panelView.revealInstallHintsIfNeeded()
    #if DEBUG
    if ProcessInfo.processInfo.arguments.contains("--ui-testing"),
       ProcessInfo.processInfo.arguments.contains("--ui-testing-reply") {
      let question = AgentQuestion(
        kind: .question, requestID: "screenshot",
        header: "Approach", prompt: "Which approach should I use?",
        options: [
          .init(label: "Keep the native interface", detail: "Polish spacing, keyboard access and transitions."),
          .init(label: "Review the changes first", detail: nil),
          .init(label: "Show more detail", detail: nil),
        ], allowsMultiple: false, allowsCustom: true
      )
      panelView.enterAddressing(.init(
        id: UUID(), title: "Review Boltty AI", agent: .opencode, state: .blocked,
        body: "I reviewed the prompt, voice input and reply card.\n\nThe changes preserve your draft, keep the reply readable while it updates, and make each confirmation send once.\n\nWhich approach should I use?",
        question: question
      ))
    }
    if ProcessInfo.processInfo.arguments.contains("--ui-testing"),
       ProcessInfo.processInfo.arguments.contains("--ui-testing-chat") {
      let working = ProcessInfo.processInfo.arguments.contains("--ui-testing-thinking")
      let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
      func message(
        _ id: String, _ role: ConversationMessage.Role, _ text: String,
        _ tools: [AgentActivity] = []
      ) -> ConversationMessage {
        ConversationMessage(
          id: id, role: role, createdAt: Date(),
          completedAt: role == .agent ? Date() : nil,
          parts: [.text(TextPart(id: id + "-text", kind: .text, text: text))]
            + tools.map { ConversationPart.activity($0) }
        )
      }
      let tools = [
        AgentActivity(id: "t1", name: "read", summary: "Upscayl.app/Contents/MacOS",
                      state: .completed, files: ["/Applications/Upscayl.app"]),
        AgentActivity(id: "t2", name: "bash", summary: "upscayl-bin --help",
                      state: .completed,
                      detail: "Usage: upscayl-bin -i infile -o outfile [options]...\n\n  -s scale\n  -m model-path\n  -n model-name"),
        AgentActivity(id: "t3", name: "bash", summary: "sips -g pixelWidth shot.png",
                      state: .failed, detail: "sips: shot.png: No such file or directory"),
      ]
      let initial = message("user-1", .user, "Which image upscaler works well on a Mac?")
      let history = [initial,
        message("agent-1", .agent, "For a CLI-comfortable developer on Apple Silicon, the free CLI route covers most needs. Upscayl offers a free GUI and an underlying CLI, and Real-ESRGAN runs well enough on the neural engine to batch a folder without heating the machine."),
        message("user-2", .user, "Can I use the CLI for a folder of images?"),
        message("agent-2", .agent, "Yes. Start with one image to check the output, then process the folder. Keep the originals and write the results into a separate directory.", tools),
        message("user-3", .user, "А українською теж розбереш?"),
        message("agent-3", .agent, "Звісно. Перевірю диски, SMART і знос SSD — зараз зберу системні дані. Диск живий і в хорошому стані, це внутрішній Apple SSD, не зовнішній."),
        message("user-4", .user, "Which one would you pick?"),
        message("agent-4", .agent, "Upscayl, unless the batch is large. Its defaults are the ones you would have chosen by hand, and the CLI underneath it is the same binary, so nothing is lost by starting in the window and moving to the terminal later.")]
      panelView.enterAddressing(.init(id: id, title: "Image upscaling", agent: .opencode,
        state: working ? .running : .finished, body: "", messages: working ? [initial] : history))
    }
    if ProcessInfo.processInfo.arguments.contains("--ui-testing-service-cards") {
      let permission = AgentQuestion(
        kind: .permission, requestID: "visual-fixture", header: "Approval",
        prompt: "May I update the files in this project?",
        detail: "swift build --configuration debug",
        options: [.init(label: "Allow Once", detail: nil, value: "once"),
                  .init(label: "Always Allow", detail: "to this chat", value: "always"),
                  .init(label: "Reject", detail: nil, value: "reject")],
        allowsMultiple: false, allowsCustom: false)
      let queued = ProcessInfo.processInfo.arguments.contains("--ui-testing-queue")
      let failed = ProcessInfo.processInfo.arguments.contains("--ui-testing-error")
      var preview = BolttyAISessionPreview(
        id: UUID(), title: "Service cards", agent: .codex,
        state: failed ? .failed : queued ? .running : .blocked,
        body: failed ? "Connection refused by the local agent process." : queued ? "Working" : permission.prompt,
        question: queued || failed ? nil : permission)
      if queued {
        preview.queuedPrompt = "Then review the changes and check that the long queued message stays readable inside its card."
      }
      if failed {
        preview.notice = preview.body
        preview.retryPrompt = "Review the changes"
      }
      panelView.enterAddressing(preview)
      panelView.setUsage(AgentUsage(windows: [
        .init(kind: .session, usedPercent: 18, resetsAt: Date().addingTimeInterval(3600)),
        .init(kind: .weekly, usedPercent: 52, resetsAt: Date().addingTimeInterval(86400))]), agent: .codex)
      panelView.setContext(.init(usedTokens: 160_000, limitTokens: 200_000), canCompact: false)
    }
    #endif
    panelView.surfaceSizes = BolttyAISurfaceSizes.load()
    coverActiveScreen()
    onVisibilityChange?(true, window.screen, panelView.addressedSessionID)

    guard let layer = panelView.preparePresentationLayer() else { return }
    layer.removeAllAnimations()
    panelView.prepareCapsuleForEntrance()
    let drips = willDrip
    if drips { setOpacity(of: layer, to: 0) }

    window.orderFrontRegardless()
    window.makeKeyAndOrderFront(nil)

    coverActiveScreen()

    panelView.layoutForPresentation()
    _ = panelView.focusField(caretAtEnd: true)
    if drips { dripIn(layer: layer, generation: generation) }

    DispatchQueue.main.async { [weak self] in
      guard let self,
            self.visibilityGeneration == generation,
            self.isShowing,
            let window = self.window else { return }

      window.orderFrontRegardless()
      window.makeKeyAndOrderFront(nil)
      self.panelView.focusWriting()

      DispatchQueue.main.async {
        guard self.visibilityGeneration == generation, self.isShowing else { return }
        self.panelView.focusWriting()
      }

      self.suppressResignHideWorkItem?.cancel()
      let workItem = DispatchWorkItem { [weak self] in
        guard let self, self.visibilityGeneration == generation else { return }
        self.suppressResignHide = false
      }
      self.suppressResignHideWorkItem = workItem
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: workItem)
    }
  }

  func yieldToAppWindow() {
    previouslyActiveApplication = nil
    hide()
  }

  func setPreviousApplicationForTesting(_ application: NSRunningApplication?) {
    previouslyActiveApplication = application
  }

  func hide() {
    PaletteHelpPresenter.shared.dismiss()
    guard isShowing else { return }
    commitPendingDeletion()
    let wasDrawing = panelView.screenSelectionPhase != .idle
    if !wasDrawing { region.end() }
    onHide?()
    panelView.letGoOfPointing()
    panelView.releasePointerCursor()
    if wasDrawing {
      if panelView.addressedSessionID == nil {
        panelView.setChatDraft(region.draftBefore)
        draftIsDictated = false
      }
      panelView.endScreenSelection()
      finishScreenSelection()
      region.end()
    }
    leftChat = panelView.addressedSessionID.map { (sessionID: $0, at: Date()) }
    saveCurrentDraft()
    panelView.closeLightbox(animated: false)
    panelView.suspendChatAnimations()
    conversations?.setAddressedConversation(nil)
    conversations?.panelDidHide()
    stopObservingPreview()
    cancelPendingVoiceSubmit()
    answerTask?.cancel()
    answerTask = nil
    voiceScreenshotTimer?.invalidate()
    voiceScreenshotTimer = nil

    visibilityGeneration += 1
    let generation = visibilityGeneration
    isShowing = false
    onVisibilityChange?(false, window?.screen, panelView.addressedSessionID)
    suppressResignHide = true
    suppressResignHideWorkItem?.cancel()
    voiceDictation.cancel()
    panelView.setVoiceListening(false, ending: .cancelled)

    let appToRestore = previouslyActiveApplication
    previouslyActiveApplication = nil
    applicationPendingRestoreForTesting = appToRestore

    guard let layer = panelView.presentationLayer else {
      panelView.cancelAllAnimationsAndSettle()
      window?.orderOut(nil)
      DispatchQueue.main.async { [weak self] in
        self?.handBack(appToRestore)
      }
      return
    }

    layer.removeAllAnimations()

    panelDismissWorkItem?.cancel()
    let workItem = DispatchWorkItem { [weak self] in
      guard let self,
            self.visibilityGeneration == generation,
            let layer = self.panelView.presentationLayer else { return }

      let finish: @MainActor @Sendable () -> Void = { [weak self] in
        guard let self, self.visibilityGeneration == generation else { return }
        self.window?.orderOut(nil)
        self.panelView.cancelAllAnimationsAndSettle()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = 1
        layer.transform = CATransform3DIdentity
        CATransaction.commit()
        layer.removeAllAnimations()

        self.handBack(appToRestore)
      }
      if self.dripOut() {
        DispatchQueue.main.asyncAfter(
          deadline: .now() + Motion.scaled(AgentPaletteMetrics.dripOutDuration)
        ) { MainActor.assumeIsolated { finish() } }
      } else {
        self.animatePanelDismissal(on: layer, generation: generation, completion: finish)
      }
    }
    panelDismissWorkItem = workItem
    DispatchQueue.main.async(execute: workItem)
  }

  private func handBack(_ application: NSRunningApplication?) {
    guard let application else { return }
    if let frontmost = NSWorkspace.shared.frontmostApplication,
       frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier,
       frontmost.processIdentifier != application.processIdentifier { return }
    if let activatePreviousApplicationForTesting {
      activatePreviousApplicationForTesting(application)
    } else {
      application.activate()
    }
  }

  private func animatePanelDismissal(
    on layer: CALayer,
    generation: Int,
    completion: @escaping @MainActor @Sendable () -> Void
  ) {
    let opacity = CABasicAnimation(keyPath: "opacity")
    opacity.fromValue = layer.presentation()?.opacity ?? layer.opacity
    opacity.toValue = 0

    let group = CAAnimationGroup()
    group.animations = [opacity]
    group.duration = AgentPaletteMetrics.panelFadeOutDuration
    group.timingFunction = Motion.emphasizedCurve
    group.preferringHighFrameRate()

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.opacity = 0
    layer.transform = CATransform3DIdentity

    CATransaction.setCompletionBlock {
      Task { @MainActor in
        guard self.visibilityGeneration == generation else { return }
        completion()
      }
    }
    layer.add(group, forKey: "boltty.panel.dismiss")
    CATransaction.commit()
  }

  private func dripSource() -> CGRect? {
    guard let window, let screen = window.screen else { return nil }
    let shell = panelView.surfaceFrameInView
    guard !shell.isEmpty else { return nil }
    let midX = window.convertToScreen(panelView.convert(shell, to: nil)).midX
    let source = PaletteDrip.source(on: screen, around: midX)
    return panelView.convert(window.convertFromScreen(source), from: nil)
  }

  private var willDrip: Bool {
    dripsEnabled && !MotionPreferences.reduceMotion
  }

  private func setOpacity(of layer: CALayer, to opacity: Float) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.opacity = opacity
    CATransaction.commit()
  }

  private func dripIn(layer: CALayer, generation: Int) {
    if let source = dripSource() {
      panelView.beginDrip(from: source)
    }
    setOpacity(of: layer, to: 1)
  }

  private func dripOut() -> Bool {
    guard willDrip, window?.isVisible == true, let source = dripSource() else { return false }
    panelView.beginDripOut(into: source)
    return panelView.isDripping
  }

  private func currentWorkingDirectory() -> String {
    if let id = panelView.addressedSessionID,
       let conversation = conversations?.conversation(id: id) {
      return conversation.workingDirectory
    }
    return pendingWorkingDirectory
      ?? finderFolder
      ?? conversations?.defaultWorkingDirectory()
      ?? WorkingDirectoryResolver.homeDirectoryPath
  }

  private func syncContextToPanel() {
    guard let id = panelView.addressedSessionID, let conversations else {
      panelView.setContext(nil, canCompact: false)
      return
    }
    let conversation = conversations.conversation(id: id)
    let cacheIsCold = conversation.map {
      $0.providerID == AgentId.claude.rawValue && !$0.lastKnownState.blocksSending
        && Date().timeIntervalSince($0.updatedAt) > AgentContextUsage.promptCacheLifetime
    } ?? false
    panelView.setContext(
      conversations.contextUsage(for: id), canCompact: conversations.offers(id).compacts, cacheIsCold: cacheIsCold)
  }

  private func syncWorkingDirectoryToPanel() {
    syncContextToPanel()
    syncUsageToPanel()
    guard let conversations else {
      panelView.setWorkingDirectory(nil)
      panelView.setAcceptsAttachments(false)
      return
    }
    let routedProviderID = routedProviderID(in: conversations)
    panelView.setAcceptsAttachments(
      routedProviderID.map(conversations.acceptsAttachments) ?? false
    )
    if let id = panelView.addressedSessionID,
       let conversation = conversations.conversation(id: id) {
      panelView.setWorkingDirectory(
        WorkingDirectoryChip.forConversation(
          conversation,
          canChange: conversations.offers(id).movesFolder
        ).withBranch(GitRepository.read(at: conversation.workingDirectory)?.branch)
      )
      return
    }
    let path = currentWorkingDirectory()
    panelView.setWorkingDirectory(
      WorkingDirectoryChip.forNewPrompt(path: path)
        .withBranch(GitRepository.read(at: path)?.branch)
    )
  }

  private func adoptFinderSelectionIfAppropriate(generation: Int) {
    if finderFolder != nil {
      finderFolder = nil
      syncWorkingDirectoryToPanel()
    }
    guard model.settings.attachesFinderSelection else { return }
    let frontmost = frontmostBundleIDForTesting
      ?? previouslyActiveApplication?.bundleIdentifier
    guard frontmost == FinderSelectionService.finderBundleID else { return }
    guard panelView.addressedSessionID == nil else { return }
    let takesFiles = panelView.currentDraft.isEffectivelyEmpty
    let service = finderSelection
    Task { @MainActor [weak self] in
      let folder = await service.frontFolder()
      if let self, let folder, self.visibilityGeneration == generation, self.isShowing,
         self.panelView.addressedSessionID == nil {
        self.finderFolder = folder
        self.syncWorkingDirectoryToPanel()
      }
      guard takesFiles else { return }
      let urls = await service.selection()
      guard let self, !urls.isEmpty,
            self.visibilityGeneration == generation,
            self.isShowing,
            self.panelView.addressedSessionID == nil,
            self.panelView.currentDraft.isEffectivelyEmpty,
            !self.region.isDrawing
      else { return }
      self.panelView.appendAttachments(urls)
    }
  }

  private func routedProviderID(in conversations: BolttyAIConversations) -> String? {
    panelView.addressedSessionID
      .flatMap { conversations.conversation(id: $0)?.providerID }
      ?? panelView.agentForNewPrompt?.rawValue
      ?? conversations.plannedProviderID()
  }

  private func beginScreenSelection() {
    panelView.letRecallGo()
    let inChat = panelView.addressedSessionID != nil
    let isFirstRegion = region.begin(over: panelView.currentDraft, inChat: inChat)
    guard screenRecordingAccess() else {
      panelView.cancelScreenSelection()
      showScreenRecordingNeeded()
      return
    }
    guard let window, let screen = window.screen ?? NSScreen.main, let displayID = screen.displayID else {
      panelView.cancelScreenSelection()
      return
    }
    if isFirstRegion, !inChat, !region.draftBefore.elements.isEmpty {
      panelView.setChatDraft(PromptDraft())
    }
    isProgrammaticMove = true
    window.setFrame(screen.frame, display: true)
    isProgrammaticMove = false
    panelView.layoutSubtreeIfNeeded()

    region.freeze(
      display: displayID, screenHeight: screen.frame.height, inChat: inChat,
      onFrozen: { [weak self] frozen, frame in
        self?.panelView.showFrozenScreen(frozen.image, frame: frame)
      },
      onFailure: { [weak self] error in
        guard let self else { return }
        self.panelView.cancelScreenSelection()
        if error as? ScreenRegionCapture.Failure == .notAllowed {
          self.showScreenRecordingNeeded()
        } else {
          self.panelView.showError(String(localized: "Couldn't capture the screen."))
        }
      })
  }

  private var pointingRun = 0
  var screenWindows: () -> [FrozenScreen.Window] = { ScreenRegionCapture.windowList() }
  var canReadScreen: () -> Bool = { CGPreflightScreenCaptureAccess() }

  /// The windows are known at once; what stands in them comes with the picture, if macOS lets Boltty take one.
  private func startPointing() -> ScreenPointing? {
    guard let screen = window?.screen, let id = screen.displayID, let primary = NSScreen.screens.first else { return nil }
    let display = ScreenRegionCapture.flipped(screen.frame, primaryScreenHeight: primary.frame.height)
    pointingRun += 1
    let run = pointingRun, freeze = region.freeze
    if canReadScreen() {
      Task { [weak self] in
        guard let frozen = try? await freeze(id) else { return }
        let blocks = await Task.detached(priority: .userInitiated) {
          ScreenBlocks(frozen.image, size: frozen.displayFrame.size)
        }.value
        guard let self, let blocks, run == self.pointingRun else { return }
        self.panelView.showBlocks(blocks)
      }
    }
    return ScreenPointing(display: display, windows: screenWindows())
  }

  private func readRegionAhead() {
    guard panelView.addressedSessionID == nil, let drawn = panelView.screenSelectionFrame else { return }
    region.readAhead(drawn)
  }

  private func putScreenRegionInChat(_ drawn: CGRect) {
    region.card(of: drawn) { [weak self] selection, isLatest in
      guard let self, self.isShowing else { return }
      if let selection {
        self.panelView.insertScreenSelection(selection)
      } else {
        self.panelView.showError(String(localized: "Couldn't capture that part of the screen."))
      }
      guard isLatest else { return }
      self.panelView.endScreenSelection()
      self.finishScreenSelection()
    }
  }

  private func finishScreenSelection() {
    region.doneDrawing()
    guard isShowing else { return }
    coverActiveScreen()
  }

  static let screenRecordingNeeded = String(localized: "Boltty needs Screen Recording to see the screen.")

  private func showScreenRecordingNeeded() {
    panelView.showError(Self.screenRecordingNeeded, look: .waiting(.solidLock), action: String(localized: "Open System Settings")) {
      guard let pane = AccessKind.screen.settingsPane else { return }
      NSWorkspace.shared.open(pane)
    }
  }

  var attachmentStore: PromptAttachmentStoring = PromptAttachmentStore.shared
  var screenRecordingAccess: () -> Bool = { ScreenRegionCapture.ensureAccess() }
  var screenFreeze: (CGDirectDisplayID) async throws -> FrozenScreen {
    get { region.freeze }
    set { region.freeze = newValue }
  }

  private func chooseAttachments() {
    let pick = attachmentPicker ?? { [weak self] current in
      self?.runAttachmentPanel(startingAt: current) ?? []
    }
    let chosen = pick(currentWorkingDirectory())
    guard !chosen.isEmpty else { return }
    panelView.appendAttachments(chosen)
    _ = panelView.focusField()
  }

  private func runAttachmentPanel(startingAt current: String) -> [URL] {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.canCreateDirectories = false
    panel.allowsMultipleSelection = true
    panel.prompt = String(localized: "Attach")
    panel.message = String(localized: "Choose files to send with this prompt")
    panel.directoryURL = URL(fileURLWithPath: current)

    suppressResignHideWorkItem?.cancel()
    suppressResignHide = true
    NSApp.activate(ignoringOtherApps: true)
    PickerPanelPresentation.attach(panel, above: window)
    let response = panel.runModal()
    PickerPanelPresentation.detach(panel, from: window)
    suppressResignHide = false
    window?.makeKeyAndOrderFront(nil)
    guard response == .OK else { return [] }
    return panel.urls
  }

  private func chooseWorkingDirectory() {
    guard let conversations else { return }
    if let id = panelView.addressedSessionID {
      guard conversations.offers(id).movesFolder else { return }
    }
    let pick = directoryPicker ?? { [weak self] current in
      self?.runOpenPanel(startingAt: current)
    }
    guard let chosen = pick(currentWorkingDirectory()) else { return }
    useWorkingDirectory(chosen)
  }

  private func useWorkingDirectory(_ path: String) {
    guard let conversations else { return }
    if let id = panelView.addressedSessionID {
      guard conversations.offers(id).movesFolder else { return }
      conversations.setWorkingDirectory(path, for: id)
    } else {
      pendingWorkingDirectory = path
    }
    syncWorkingDirectoryToPanel()
    _ = panelView.focusField()
  }

  static let openChatTitle = String(localized: "Open")
  static let forkChatTitle = String(localized: "Fork")
  static let renameChatTitle = String(localized: "rename.chat", defaultValue: "Rename", comment: "A chat row's menu item: edit the chat's name in place")
  static let deleteChatTitle = String(localized: "Delete")
  static let pinChatTitle = String(localized: "Pin")
  static let unpinChatTitle = String(localized: "Unpin")

  private func showSessionMenu(for id: UUID, with event: NSEvent, from row: NSView) {
    guard let menu = sessionMenu(for: id) else { return }
    popUp { panelView.showSessionMenu(menu, with: event, for: row) }
  }

  static let markUnreadTitle = String(localized: "Mark as Unread")
  static let copyChatTitle = String(localized: "Copy Chat")

  func sessionMenu(for id: UUID, inChat: Bool = false) -> NSMenu? {
    guard let conversations else { return nil }
    let menu = NSMenu(title: "Chat")
    menu.autoenablesItems = false
    let offers = conversations.offers(id)
    var group: [NSMenuItem] = []
    func close() {
      guard !group.isEmpty else { return }
      if !menu.items.isEmpty { menu.addItem(.separator()) }
      group.forEach(menu.addItem)
      group = []
    }
    if !inChat {
      group.append(WorkingDirectoryMenuItem(title: Self.openChatTitle) { [weak self] in
        self?.panelView.openResult(withID: id)
      })
      close()
    }
    if offers.deletes {
      group.append(Self.keyed(WorkingDirectoryMenuItem(title: Self.renameChatTitle) { [weak self] in
        self?.perform(.rename, on: id)
      }, ChatChord.rename))
    }
    if offers.isPinned {
      group.append(Self.keyed(WorkingDirectoryMenuItem(title: Self.unpinChatTitle) { [weak self] in
        self?.perform(.pin, on: id)
      }, ChatChord.pin))
    } else if offers.pins {
      group.append(Self.keyed(WorkingDirectoryMenuItem(title: Self.pinChatTitle) { [weak self] in
        self?.perform(.pin, on: id)
      }, ChatChord.pin))
    }
    close()
    if let members = ForkInMenu.members(offers.members, set: { [weak self] agent, isIn in
      if self?.conversations?.setMember(agent, isIn, in: id) != true { NSSound.beep() }
    }) {
      group.append(members)
      close()
    }
    if offers.forks {
      group.append(WorkingDirectoryMenuItem(title: Self.forkChatTitle) { [weak self] in
        self?.fork(id, after: nil)
      })
    }
    if let forkIn = ForkInMenu.item(fromHere: false, agents: offers.forkAgents, choose: {
      [weak self] agent in self?.fork(id, after: nil, into: agent)
    }) {
      group.append(forkIn)
    }
    if let repeatItem = repeatItem(for: id, question: nil) {
      group.append(repeatItem)
    }
    if !inChat, let check = ForkInMenu.check(by: offers.checkers, choose: { [weak self] in self?.check(id, with: $0) }) {
      group.append(check)
    }
    close()
    if conversations.conversation(id: id)?.hasUnread == false {
      group.append(Self.keyed(WorkingDirectoryMenuItem(title: Self.markUnreadTitle) { [weak self] in
        self?.perform(.markUnread, on: id)
      }, ChatChord.markUnread))
    }
    group.append(Self.keyed(WorkingDirectoryMenuItem(title: Self.copyChatTitle) { [weak self] in
      self?.perform(.copyChat, on: id)
    }, ChatChord.copyChat))
    close()
    if offers.deletes {
      let delete = WorkingDirectoryMenuItem(title: Self.deleteChatTitle) { [weak self] in
        self?.perform(.delete, on: id)
      }
      if !inChat {
        delete.keyEquivalent = "\u{8}"
        delete.keyEquivalentModifierMask = [.command]
      }
      group.append(delete)
      close()
    }
    return menu
  }

  private func pressChatChord(_ chord: ChatChord, on id: UUID?) -> Bool {
    if chord == .actions { return showActions(for: id) }
    guard let id, let conversations, conversations.conversation(id: id) != nil else { return false }
    switch chord {
    case .rename: perform(.rename, on: id)
    case .pin: perform(.pin, on: id)
    case .markUnread: perform(.markUnread, on: id)
    case .copyChat: perform(.copyChat, on: id)
    case .copyAnswer: return id == panelView.addressedSessionID && panelView.copyLastAnswer()
    case .actions: break
    }
    return true
  }

  func showActions(for id: UUID?) -> Bool {
    guard let conversations else { return false }
    if panelView.isActionPaletteOpen {
      panelView.closeActionPalette()
      return true
    }
    let inChat = id != nil && id == panelView.addressedSessionID
    var actions: [PaletteAction] = []
    if let (title, menu) = panelView.keyStopMenu {
      actions += MenuActions.actions(from: menu, section: title, icon: Self.icon(of:))
    }
    if inChat, let (isQuestion, menu) = panelView.messageMenu {
      actions += MenuActions.actions(
        from: menu, section: isQuestion ? Self.thisQuestionSection : Self.thisAnswerSection, icon: Self.icon(of:))
    }
    if let id, conversations.conversation(id: id) != nil, let menu = sessionMenu(for: id, inChat: inChat) {
      actions += MenuActions.actions(from: menu, section: Self.thisChatSection, icon: Self.icon(of:))
    }
    if !panelView.isShowingList { actions += composerActions() }
    actions += panelActions()
    panelView.showActionPalette(actions, placeholder: Self.actionsPlaceholder)
    return true
  }

  static let thisChatSection = String(localized: "actions.thisChat", defaultValue: "This Chat", comment: "Heading over a chat's own actions in the ⌘K list")
  static let thisAnswerSection = String(localized: "actions.thisAnswer", defaultValue: "This Answer", comment: "Heading over an answer's own actions in the ⌘K list")
  static let thisQuestionSection = String(localized: "actions.thisQuestion", defaultValue: "This Question", comment: "Heading over a question's own actions in the ⌘K list")
  static let composerSection = String(localized: "actions.composer", defaultValue: "Composer", comment: "Heading over the composer's actions in the ⌘K list")
  static let panelSection = String(localized: "actions.panel", defaultValue: "Boltty AI", comment: "Heading over the panel's own actions in the ⌘K list")
  static let actionsPlaceholder = String(localized: "Search for actions…")

  private static func icon(of item: NSMenuItem) -> BolttyIcon {
    switch item.title {
    case openChatTitle: .chevronRight
    case renameChatTitle: .pencil
    case pinChatTitle, unpinChatTitle: .pin
    case forkChatTitle, ForkInMenu.chatTitle, ForkInMenu.hereTitle, PaletteChatMessageView.forkTitle: .gitBranch
    case ForkInMenu.checkTitle: .magnifier
    case ForkInMenu.membersTitle: .agent
    case PaletteChatMessageView.copyTitle, PaletteChatMessageView.copyLinkTitle: .copy
    case PaletteChatMessageView.editTitle: .pencil
    case PaletteChatMessageView.tryAgainTitle: .reload
    case PaletteChatMessageView.undoTitle: .undoCircle
    case PaletteChatMessageView.readTitle: .speaker
    case PaletteChatMessageView.stopReadingTitle: .stop
    case DeckPlanRow.moveUpTitle: .chevronUp
    case DeckPlanRow.moveDownTitle: .chevronDown
    case DeckPlanRow.dropTitle: .xmark
    case markUnreadTitle: .circle
    case copyChatTitle: .copy
    case deleteChatTitle: .xmark
    case AutomationWords.repeatTitle: .clock
    case ModelMenu.continueInTitle: .sync
    default: item.submenu == nil ? .circleDotted : .chevronRight
    }
  }

  private func composerActions() -> [PaletteAction] {
    let offers = panelView.composerOffers
    let section = Self.composerSection
    var actions: [PaletteAction] = []
    if offers.contains(.attach) {
      actions.append(PaletteAction(
        String(localized: "actions.files", defaultValue: "Files…", comment: "Row of the composer's actions in the ⌘K list; opens a page or the file picker"), icon: .plus, section: section, keys: ComposerChord.attach.display
      ) { [weak self] in self?.chooseAttachments() })
    }
    if offers.contains(.model), let models = modelMenu() {
      actions.append(PaletteAction(
        ModelMenu.searchTitle, icon: .brain, section: section, keys: ComposerChord.model.display,
        page: { models.searchable.flatMap { MenuActions.actions(from: $0.menu, section: $0.title, wearsImages: true, icon: Self.icon(of:)) } }))
    }
    if offers.contains(.folder), let menu = workingDirectoryMenu() {
      actions.append(PaletteAction(
        String(localized: "actions.folder", defaultValue: "Folder…", comment: "Row of the composer's actions in the ⌘K list; opens a page or the file picker"), icon: .folder, section: section, keys: ComposerChord.folder.display,
        page: { MenuActions.actions(from: menu, section: String(localized: "Folder"), icon: { _ in .folder }) }))
    }
    if let menu = branchMenu() {
      actions.append(PaletteAction(
        String(localized: "Branch…"), icon: .gitBranch, section: section,
        page: { MenuActions.actions(from: menu, section: String(localized: "Branch"), icon: { _ in .gitBranch }) }))
    }
    if offers.contains(.dictate) {
      actions.append(PaletteAction(
        String(localized: "Dictate"), icon: .mic, section: section, keys: ComposerChord.dictate.display
      ) { [weak self] in _ = self?.panelView.press(.dictate) })
    }
    if panelView.canAskAboutScreen {
      actions.append(PaletteAction(
        Self.askScreenTitle, icon: .region, section: section, page: { [weak self] in self?.screenActions() ?? [] }))
    }
    if panelView.addressedSessionID != nil {
      actions.append(PaletteAction(
        String(localized: "Find in Chat"), icon: .magnifier, section: section, keys: PanelChord.find.display
      ) { [weak self] in _ = self?.panelView.findFromActions() })
    }
    return actions
  }

  static let askScreenTitle = String(localized: "Ask About the Screen…")

  private func screenActions() -> [PaletteAction] {
    guard let screen = window?.screen ?? NSScreen.main, let primary = NSScreen.screens.first else { return [] }
    let section = String(localized: "Ask Boltty")
    let display = ScreenRegionCapture.flipped(screen.frame, primaryScreenHeight: primary.frame.height)
    let whole = PaletteAction(String(localized: "Whole Screen"), icon: .expand, section: section) { [weak self] in
      self?.panelView.askAbout(screen.frame)
    }
    return [whole] + ScreenRegionCapture.askableWindows(onDisplay: display).map { window in
      var action = PaletteAction(window.app ?? "", icon: .region, section: section, detail: window.title ?? "") {
        [weak self] in
        self?.panelView.askAbout(ScreenRegionCapture.flipped(window.frame, primaryScreenHeight: primary.frame.height))
      }
      action.image = NSRunningApplication(processIdentifier: window.pid)?.icon.flatMap(MenuActions.small)
      return action
    }
  }

  private func panelActions() -> [PaletteAction] {
    let section = Self.panelSection
    let addsToDos = panelView.isShowingList && panelView.chatList.addsToDos
    return [
      PaletteAction(
        String(localized: "New Chat"), icon: .plus, section: section, keys: addsToDos ? nil : PanelChord.newChat.display
      ) { [weak self] in
        self?.panelView.newChatFromActions()
      },
      PaletteAction(
        HistoryToDoEditor.placeholder, icon: .checkCircle, section: section, keys: addsToDos ? PanelChord.newChat.display : nil
      ) { [weak self] in
        self?.panelView.newToDo()
      },
    ] + (panelView.chatList.canStartGroup ? [
      PaletteAction(
        ChatListView.newGroupTitle, icon: .agents, section: section,
        keys: panelView.isShowingList && panelView.chatList.isOnGroups ? PanelChord.newChat.display : nil
      ) { [weak self] in
        self?.startGroup()
      },
    ] : []) + [
      PaletteAction(String(localized: "Settings…"), icon: .settings, section: section, keys: "⌘,") { [weak self] in
        self?.onOpenSettings?()
      },
    ]
  }

  private static func keyed(_ item: NSMenuItem, _ chord: ChatChord) -> NSMenuItem {
    item.keyEquivalent = chord.key
    item.keyEquivalentModifierMask = chord.modifiers
    return item
  }

  enum ChatCommand { case rename, pin, markUnread, copyChat, delete }

  func perform(_ action: ChatCommand, on id: UUID) {
    guard let conversations else { return }
    switch action {
    case .rename:
      panelView.renameResult(withID: id)
    case .pin:
      let offers = conversations.offers(id)
      if offers.isPinned {
        conversations.setPinned(false, id)
      } else if offers.pins {
        conversations.setPinned(true, id)
      }
    case .markUnread:
      if panelView.addressedSessionID == id { panelView.leaveChatForList() }
      conversations.markUnread(id)
    case .copyChat:
      guard let words = conversations.chatMarkdown(id) else { return }
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(words, forType: .string)
    case .delete:
      guard conversations.offers(id).deletes else { return }
      if panelView.addressedSessionID == id { panelView.leaveChatForList() }
      delete(id)
    }
  }

  func repeatItem(for id: UUID, question messageID: String?) -> NSMenuItem? {
    guard let conversations, let repetition = conversations.repetition(of: id) else { return nil }
    return RepeatMenu.item(repetition) { [weak conversations] schedule in
      conversations?.setRepeat(id, question: messageID, to: schedule)
    } runNow: { [weak conversations] in
      conversations?.runAutomationNow(chat: id)
    }
  }

  private func fork(_ id: UUID, after messageID: String?, into agent: AgentId? = nil) {
    guard let conversations else { return }
    let forked = if let agent {
      conversations.fork(id, after: messageID, into: agent.rawValue)
    } else {
      conversations.fork(id, after: messageID)
    }
    if let forked { open(forked) }
  }



  private func perform(_ action: ChatAction) {
    if case let .message(message) = action { return perform(message) }
    if case let .rename(id, title) = action {
      conversations?.rename(id, to: title)
      return
    }
    guard let id = panelView.addressedSessionID else { return }
    switch action {
    case .message, .rename:
      break
    case let .retry(prompt):
      guard isShowing, !isSubmitting else { return }
      saveCurrentDraft()
      sendFollowUp(prompt, to: id, isRetry: true)
    case let .resume(at):
      conversations?.resume(id, at: at)
      refreshAddressedPreview(id)
    case let .handOver(agent):
      guard isShowing, !isSubmitting else { return }
      continueIn(id, with: agent)
    case .chooseModel:
      showModels()
    case let .showMenu(menu, source):
      show(menu, under: source)
    case .chooseFolder:
      chooseWorkingDirectory()
    case let .stopBackgroundWork(tasks):
      guard let conversations else { return }
      Task { @MainActor in
        if await !conversations.stopBackgroundWork(id, tasks: tasks) { NSSound.beep() }
      }
    case .stopTurn:
      Task { await conversations?.stopConversation(id: id) }
    case .skipStep:
      skipStep(in: id)
    case let .steer(words):
      steer(words, in: id)
    case .expand:
      region.end(.expanded)
    case let .toggleMember(agent):
      if conversations?.toggleMember(agent, in: id) == true { refreshAddressedPreview(id) } else { NSSound.beep() }
    case let .stopMember(agent):
      conversations?.stopMember(agent, in: id)
      refreshAddressedPreview(id)
    case let .check(agent):
      check(id, with: agent)
    case let .stopCheck(check):
      Task { await conversations?.stopConversation(id: check) }
    case let .fixChecked(check):
      guard let source = conversations?.fixChecked(check) else { return NSSound.beep() }
      if source == id { refreshAddressedPreview(id) } else { open(source) }
    case let .openChat(chat):
      open(chat)
    }
  }

  private func check(_ id: UUID, with agent: AgentId) {
    guard conversations?.check(id, with: agent.rawValue) != nil else { return NSSound.beep() }
    if panelView.addressedSessionID == id { refreshAddressedPreview(id) }
  }

  private func open(_ id: UUID) {
    guard conversations?.conversation(id: id) != nil else { return NSSound.beep() }
    if panelView.addressedSessionID != nil { panelView.leaveAddressing(animated: false) }
    beginAddressing(id)
  }

  private func steer(_ words: String, in id: UUID) {
    guard let conversations, let preview = conversations.preview(for: id), preview.isBusy || preview.question != nil
    else { return }
    if preview.canSteer {
      conversations.steerFollowUp(words, pictures: [], draft: nil, to: id)
    } else {
      conversations.queueFollowUp(words, pictures: [], draft: nil, to: id)
    }
    refreshAddressedPreview(id)
  }

  private func skipStep(in id: UUID) {
    guard let conversations, let preview = conversations.preview(for: id), preview.isBusy else { return }
    let words = "Skip the step you are on now and go on with the next one."
    if preview.canSteer {
      conversations.steerFollowUp(words, pictures: [], draft: nil, to: id)
    } else {
      conversations.queueFollowUp(words, pictures: [], draft: nil, to: id)
      Task { await conversations.stopConversation(id: id) }
    }
    refreshAddressedPreview(id)
  }

  private func perform(_ action: ChatMessageAction) {
    let id = panelView.addressedSessionID
    switch action {
    case let .speak(message):
      onSpeakMessage?(message)
    case let .edit(question):
      branch(before: question, sending: false)
    case let .regenerate(question):
      branch(before: question, sending: true)
    case let .fork(message):
      if let id { fork(id, after: message.id) }
    case let .forkInto(message, agent):
      if let id { fork(id, after: message.id, into: agent) }
    case let .undo(question):
      if let id { confirmUndo(in: id, from: question) }
    case let .sideChat(message, quote):
      guard let id, let side = conversations?.sideChat(id, after: message.id, quoting: quote) else { return }
      panelView.leaveAddressing(animated: false)
      beginAddressing(side)
      panelView.focusField(caretAtEnd: true)
    }
  }

  private func branch(before question: ConversationMessage, sending: Bool) {
    guard let conversations, let id = panelView.addressedSessionID,
          let branch = conversations.branch(id, before: question.id)
    else { return NSSound.beep() }
    let words = ChatWorkspaceCoordinator.draft(
      asking: question, files: conversations.conversation(id: id)?.sentFiles ?? [])
    if !sending { conversations.saveDraft(words, for: branch) }
    panelView.leaveAddressing(animated: false)
    beginAddressing(branch)
    if sending { submit(words) } else { _ = panelView.focusField(caretAtEnd: true) }
  }

  private func confirmUndo(in id: UUID, from question: ConversationMessage) {
    guard let conversations, let conversation = conversations.conversation(id: id) else { return }
    Task { @MainActor [weak self] in
      let preview = await conversations.previewUndo(id, from: question.id)
      guard let self, self.panelView.addressedSessionID == id else { return }
      let agent = AgentId(rawValue: conversation.providerID)?.displayName ?? String(localized: "The agent")
      let alert = NSAlert()
      alert.alertStyle = .warning
      let asked = ConversationEngine.title(from: question.plainText)
      switch preview {
      case let .failure(error):
        alert.messageText = String(localized: "\(agent) can't undo its changes here.")
        alert.informativeText = (error as? LocalizedError)?.errorDescription ?? ""
        alert.addButton(withTitle: String(localized: "OK"))
        self.runAlert(alert)
        return
      case let .success(undo) where undo.files.isEmpty && !undo.cutsHistory:
        alert.messageText = String(localized: "No file changed after “\(asked)”.")
        alert.addButton(withTitle: String(localized: "OK"))
        self.runAlert(alert)
        return
      case let .success(undo):
        alert.messageText = String(localized: "Undo the changes since “\(asked)”?")
        alert.informativeText = Self.undoDescription(undo, agent: agent, folder: conversation.workingDirectory)
      }
      alert.addButton(withTitle: String(localized: "Undo"))
      alert.addButton(withTitle: String(localized: "Cancel"))
      alert.buttons.first?.hasDestructiveAction = true
      guard self.runAlert(alert) == .alertFirstButtonReturn else { return }
      if let words = await conversations.undoChanges(id, from: question.id), !words.isEmpty,
         self.panelView.addressedSessionID == id {
        self.panelView.setChatDraft(PromptDraft(words))
        _ = self.panelView.focusField()
      }
    }
  }

  static func undoDescription(_ undo: FileUndo, agent: String, folder: String) -> String {
    var lines: [String] = []
    if !undo.files.isEmpty {
      let shown = undo.files.prefix(8).map { path -> String in
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count))
          : (path as NSString).abbreviatingWithTildeInPath
      }
      lines.append(shown.joined(separator: "\n"))
      if undo.files.count > shown.count { lines.append(String(localized: "and \(undo.files.count - shown.count) more")) }
    }
    lines.append(undo.cutsHistory
      ? String(localized: "\(agent) puts its changes to files back as they were, and this request and all after it leave the chat.")
      : String(localized: "\(agent) puts the files back as they were; the chat stays as it is."))
    return lines.joined(separator: "\n\n")
  }

  @discardableResult
  private func runAlert(_ alert: NSAlert) -> NSApplication.ModalResponse {
    suppressResignHideWorkItem?.cancel()
    suppressResignHide = true
    NSApp.activate(ignoringOtherApps: true)
    PickerPanelPresentation.attach(alert.window, above: window)
    let response = alert.runModal()
    PickerPanelPresentation.detach(alert.window, from: window)
    suppressResignHide = false
    window?.makeKeyAndOrderFront(nil)
    return response
  }

  private var pendingDeletion: (id: UUID, isToDo: Bool, commit: DispatchWorkItem)?
  static let undoDeleteDelay: TimeInterval = 6

  private func delete(_ id: UUID, isToDo: Bool = false) {
    commitPendingDeletion()
    let commit = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated { self?.commitPendingDeletion(timedOut: true) }
    }
    pendingDeletion = (id, isToDo, commit)
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.undoDeleteDelay, execute: commit)
    syncSessionsToPanel()
    panelView.chatList.showUndoDelete(
      saying: isToDo
        ? String(localized: "todo.deleted", defaultValue: "To-do deleted", comment: "VoiceOver: a to-do was deleted; Undo Delete is shown")
        : String(localized: "Chat moved to the Trash")
    ) { [weak self] in self?.undoDeletion() }
  }

  private func commitPendingDeletion(timedOut: Bool = false) {
    guard let pending = pendingDeletion else { return }
    pendingDeletion = nil
    pending.commit.cancel()
    panelView.chatList.hideUndoDelete(fading: timedOut)
    guard !pending.isToDo else {
      conversations?.deleteToDo(pending.id)
      return
    }
    Task { [weak conversations] in await conversations?.deleteChat(id: pending.id) }
  }

  private func undoDeletion() {
    guard let pending = pendingDeletion else { return }
    pendingDeletion = nil
    pending.commit.cancel()
    panelView.chatList.hideUndoDelete()
    syncSessionsToPanel()
  }

  private func showWorkingDirectoryMenu() {
    guard let menu = workingDirectoryMenu() else { return }
    popUp { panelView.showWorkingDirectoryMenu(menu) }
  }

  private func showBranchMenu() {
    guard let menu = branchMenu() else { return }
    popUp { panelView.showBranchMenu(menu) }
  }

  private func showModelMenu() {
    guard let models = modelMenu() else { return }
    conversations?.refreshModelsIfStale()
    popUp { panelView.showModelMenu(models.menu()) }
  }

  private func showModels() {
    guard let list = modelMenu()?.model else { return showModelMenu() }
    conversations?.refreshModelsIfStale()
    popUp { panelView.showModelMenu(list.menu) }
  }

  private func show(_ menu: NSMenu, under source: NSView) {
    popUp { panelView.showMenu(menu, under: source) }
  }

  func modelMenu() -> ModelMenu? {
    guard let conversations, let id = panelView.addressedSessionID,
          let content = conversations.modelMenu(for: id)
    else { return nil }
    return ModelMenu(
      content,
      chooseModel: { [weak self] option in self?.conversations?.chooseModel(option, for: id) },
      chooseEffort: { [weak self] effort in self?.conversations?.chooseEffort(effort, for: id) },
      setPermissionMode: { [weak self] mode in self?.conversations?.setPermissionMode(mode, for: id) },
      continueIn: conversations.conversation(id: id)?.lastKnownState.blocksSending == false
        ? conversations.offers(id).forkAgents : [],
      choose: { [weak self] agent in self?.continueIn(id, with: agent) }
    )
  }

  private func continueIn(_ id: UUID, with agent: AgentId) {
    guard let conversations, panelView.addressedSessionID == id else { return }
    let typed = panelView.currentDraft
    guard var draft = conversations.switchAgent(id, to: agent.rawValue) else { return NSSound.beep() }
    refreshAddressedPreview(id)
    guard !typed.isEffectivelyEmpty else {
      if !draft.isEffectivelyEmpty { submit(draft) }
      return
    }
    draft.append(typed)
    panelView.setChatDraft(draft)
    saveCurrentDraft()
    _ = panelView.focusField(caretAtEnd: true)
  }

  func workingDirectoryMenu() -> NSMenu? {
    guard let conversations else { return nil }
    let chatID = panelView.addressedSessionID
    let canChoose = chatID.map { conversations.offers($0).movesFolder } ?? true
    let home = conversations.defaultWorkingDirectory()
    let current = currentWorkingDirectory()
    return WorkingDirectoryMenu.make(
      current: current,
      home: home,
      recent: RecentFolders.offered(
        recent: conversations.recentWorkingDirectories(), current: current, home: home),
      canChoose: canChoose,
      actions: folderActions(for: current),
      choose: { [weak self] path in self?.useWorkingDirectory(path) },
      openFolder: { [weak self] in self?.chooseWorkingDirectory() }
    )
  }

  func branchMenu() -> NSMenu? {
    let folder = currentWorkingDirectory()
    guard let current = GitRepository.read(at: folder)?.branch else { return nil }
    return BranchMenu.make(
      current: current,
      branches: GitRepository.localBranches(at: folder),
      asks: branchAsks(),
      switchTo: { [weak self] name in self?.askToSwitchBranch(to: name) },
      copyName: {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(current, forType: .string)
      }
    )
  }

  private func branchAsks() -> String? {
    guard let id = panelView.addressedSessionID else { return panelView.agentForNewPrompt?.displayName }
    guard let conversation = conversations?.conversation(id: id), !conversation.readOnly else { return nil }
    return AgentId(rawValue: conversation.providerID)?.displayName
  }

  private func askToSwitchBranch(to name: String) {
    let request = PromptDraft("Switch to the git branch `\(name)`.")
    let typed = panelView.currentDraft
    guard typed.isEffectivelyEmpty else {
      var draft = typed
      draft.append(request)
      panelView.setChatDraft(draft)
      saveCurrentDraft()
      _ = panelView.focusField(caretAtEnd: true)
      return
    }
    submit(request)
  }

  private func folderActions(for folder: String) -> WorkingDirectoryMenu.FolderActions {
    let gitHub = GitRepository.read(at: folder)?.gitHubURL
    let folderURL = URL(fileURLWithPath: folder, isDirectory: true)
    return WorkingDirectoryMenu.FolderActions(
      gitHubURL: gitHub,
      showInFinder: { NSWorkspace.shared.activateFileViewerSelecting([folderURL]) },
      copyPath: {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(folder, forType: .string)
      },
      openGitHub: { if let gitHub { NSWorkspace.shared.open(gitHub) } }
    )
  }

  private func syncUsageToPanel() {
    guard let conversations else {
      panelView.setUsage(nil, agent: nil)
      return
    }
    let providerID = panelView.addressedSessionID
      .flatMap { conversations.conversation(id: $0)?.providerID }
      ?? panelView.agentForNewPrompt?.rawValue
      ?? conversations.plannedProviderID()
    let agent = providerID.flatMap(AgentId.init(rawValue:))
    panelView.setUsage(
      panelView.addressedSessionID.map(conversations.usage(for:)) ?? providerID.flatMap(conversations.usage(providerID:)),
      agent: agent,
      awaiting: providerID.map(conversations.awaitsUsage(providerID:)) ?? false)
  }

  private func runOpenPanel(startingAt current: String) -> String? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = false
    panel.allowsMultipleSelection = false
    panel.prompt = String(localized: "Choose")
    panel.message = String(localized: "Choose the folder this chat works in")
    panel.directoryURL = URL(fileURLWithPath: current)

    suppressResignHideWorkItem?.cancel()
    suppressResignHide = true
    NSApp.activate(ignoringOtherApps: true)
    PickerPanelPresentation.attach(panel, above: window)
    let response = panel.runModal()
    PickerPanelPresentation.detach(panel, from: window)
    suppressResignHide = false
    window?.makeKeyAndOrderFront(nil)
    guard response == .OK, let url = panel.url else { return nil }
    return url.path
  }

  private func submit(_ draft: PromptDraft, steering: Bool = false) {
    guard isShowing, !isSubmitting else { return }
    guard panelView.addressedSessionID == nil, panelView.screenSelectionFrame != nil else {
      send(draft, steering: steering)
      return
    }
    onPromptRefused?()
  }

  private func regionEvent(_ event: RegionQuestion.Event) {
    switch event {
    case .began:
      beginScreenSelection()
    case .ready:
      regionReady()
    case .redrawn:
      readRegionAhead()
    case .edited:
      readRegionAhead()
    case let .card(region):
      putScreenRegionInChat(region)
    case .letGo:
      letGoOfRegion()
    case .cancelled:
      regionCancelled()
    }
  }

  private func regionCancelled() {
    guard panelView.addressedSessionID == nil else {
      finishScreenSelection()
      return
    }
    dropRegionWords()
    panelView.setVoiceListening(false, ending: .cancelled)
    finishScreenSelection()
    region.end()
  }

  private func regionReady() {
    guard panelView.addressedSessionID == nil, let drawn = panelView.screenSelectionFrame else { return }
    guard let id = region.answeringChat(for: panelView.agentForNewPrompt) else {
      panelView.cancelScreenSelection()
      panelView.showError(
        String(localized: "No agent that can see the screen is ready. Turn one on in Settings › Agents."),
        look: .waiting(.solidPower))
      return
    }
    readRegionAhead()
    panelView.opensRegionChat = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      guard self.isShowing, self.region.chat == nil,
            self.panelView.screenSelectionFrame == drawn
      else {
        self.panelView.opensRegionChat = false
        return
      }
      self.draftIsDictated = false
      self.newPromptDraft = self.region.draftBefore
      self.openRegionChat(id, beside: drawn)
      self.listenInRegionChat()
    }
  }

  private func handle(_ event: RegionSession.Event) {
    switch event {
    case .changed(let chat):
      panelView.show(chat)
      syncScreenGate()
    case .answeredIn(let id):
      if isShowing { beginAddressing(id) }
    case let .notice(message, isFailure):
      if isShowing { panelView.showError(message, look: isFailure ? .failure : .waiting(.solidClock)) }
    }
  }

  private func listenInRegionChat() {
    guard region.chat != nil, voiceDictation.state == .idle, panelView.currentDraft.isEffectivelyEmpty
    else { return }
    cancelPendingVoiceSubmit()
    voiceDictation.toggle()
  }

  private func openRegionChat(_ id: UUID, beside drawn: CGRect) {
    panelView.endScreenSelection()
    finishScreenSelection()
    panelView.setChatDraft(region.draftBefore)
    region.open(id, beside: drawn)
    beginAddressing(id)
  }

  private var screenGateReady = false

  private func syncScreenGate() {
    let tap = ScreenEventTap.shared
    if !screenGateReady {
      screenGateReady = true
      tap.setIgnoresMouse = { [weak self] ignore in
        MainActor.assumeIsolated {
          guard let window = self?.window, window.ignoresMouseEvents != ignore else { return }
          window.ignoresMouseEvents = ignore
        }
      }
      tap.chromeFrames = { [weak self] in
        MainActor.assumeIsolated { self?.panelView.screenChromeFrames() ?? [] }
      }
      tap.bolttyIsKey = { [weak self] in
        MainActor.assumeIsolated { self?.window?.isKeyWindow == true || NSApp.keyWindow != nil }
      }
      tap.standsAside = { [weak self] in
        MainActor.assumeIsolated {
          NSApp.modalWindow != nil || self?.voiceDictation.state == .requestingPermission
        }
      }
    }
    if let chat = region.chat {
      tap.hold(zone: chat.screenZone(allScreens: Self.allScreens))
    } else {
      tap.stop()
    }
  }

  private static var allScreens: CGRect {
    NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
  }

  private func switchRegionChat(to agent: AgentId) {
    guard let chat = region.chat, !isSubmitting,
          conversations?.preview(for: chat.sessionID)?.isBusy != true
    else {
      NSSound.beep()
      return
    }
    region.switchAgent(to: agent)
  }

  private func askAgainInRegionChat(_ words: String, draft: PromptDraft?) {
    guard let chat = region.chat else { return }
    let middle = CGPoint(x: chat.region.midX, y: chat.region.midY)
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(middle) }) ?? window?.screen,
          let display = screen.displayID
    else { return }
    let agent = conversations?.conversation(id: chat.sessionID).flatMap { AgentId(rawValue: $0.providerID) }
    let byVoice = draftIsDictated
    draftIsDictated = false
    panelView.setChatDraft(PromptDraft())
    region.ask(
      words, display: display, screenHeight: screen.frame.height, agent: agent, byVoice: byVoice
    ) { [weak self] in
      self?.panelView.setChatDraft(draft ?? PromptDraft(words))
      self?.panelView.showError(String(localized: "Couldn't capture that part of the screen."))
    }
  }

  private func letGoOfRegion() {
    guard isShowing else { return }
    stopRegionVoice()
    hide()
  }

  private func stopRegionVoice() {
    cancelPendingVoiceSubmit()
    silenceWatcher.reset()
    voiceDictation.cancel()
    draftIsDictated = false
  }

  private func dropRegionWords() {
    stopRegionVoice()
    panelView.discardVoiceTranscript()
    newPromptDraft = region.draftBefore
    panelView.setChatDraft(region.draftBefore)
  }

  private func send(_ draft: PromptDraft, steering: Bool = false) {
    guard isShowing, !isSubmitting else { return }
    isSending = true
    defer { isSending = false }
    do {
      var sendingDraft = draft
      if let id = panelView.addressedSessionID {
        conversations?.saveDraft(draft, for: id)
        sendingDraft = conversations?.conversation(id: id)?.panelDraft ?? draft
      }
      let chat = panelView.addressedSessionID
      let names = draft.attachments.reduce(into: [UUID: String]()) { names, attachment in
        guard case let .file(url) = attachment.payload else { return }
        names[attachment.id] = chat.map { ConversationStore.attachedName(of: url, in: $0) }
          ?? url.lastPathComponent
      }
      let (prompt, files) = try PromptExpansion.expandRecordingFiles(
        sendingDraft, names: names, store: attachmentStore)
      var addressed: Conversation?
      if let addressedID = panelView.addressedSessionID {
        guard let conversation = conversations?.conversation(id: addressedID) else {
          panelView.showError(String(localized: "This chat is gone. Choose another one."))
          return
        }
        addressed = conversation
      }
      switch BolttyAIFollowUp.confirmPrompt(
        promptIsEmpty: prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        addressedConversation: addressed
      ) {
      case .open:
        return
      case .nothing:
        onPromptRefused?()
        return
      case let .send(addressedID):
        sendFollowUp(prompt, files: files, draft: sendingDraft, to: addressedID, steering: steering)
        return
      case .launchNew:
        break
      }
      guard let conversations else {
        return
      }
      let chosen = panelView.chosenAgent
      let fallback = chosen == nil ? conversations.routingFallback() : nil
      guard let conversationID = conversations.startConversation(
        prompt: prompt,
        id: panelView.pendingConversationID,
        workingDirectory: currentWorkingDirectory(),
        providerID: chosen?.rawValue,
        pictures: files.compactMap(\.file.picture)
      ) else {
        let others = !conversations.launchableProviderIDs().isEmpty
        panelView.showError(chosen.map {
          others
            ? String(localized: "\($0.displayName) isn't ready. Press ⇥ for another agent.")
            : String(localized: "\($0.displayName) isn't ready. Check Agents in Settings.")
        } ?? String(localized: "No enabled agent is available. Check Agents in Settings."), look: .waiting(.solidPower))
        _ = panelView.focusField()
        return
      }
      conversations.recordSentFiles(files.map(\.file), in: conversationID)
      conversations.rememberSentRequest(sendingDraft.separated.words)
      if let starting = startingAutomation, starting.chat == nil {
        conversations.repeatSentRequest(conversationID, request: prompt, on: starting.schedule)
        startingAutomation = nil
      }
      promptSent(to: conversationID)
      newPromptDraft = PromptDraft()
      panelView.setChatDraft(PromptDraft())
      if let fallback {
        panelView.showRoutingFallback(fallback)
      } else {
        panelView.hideRoutingFallback()
      }
      pendingWorkingDirectory = nil
      finderFolder = nil
      beginAddressing(conversationID)

    } catch {
      panelView.showError(
        (error as? LocalizedError)?.errorDescription ?? String(localized: "Couldn't start this chat."))
      panelView.layoutSubtreeIfNeeded()
      _ = panelView.focusField()
    }
  }

  func write(_ suggestion: AutomationSuggestion) {
    showList(on: .upNext)
    panelView.chatList.write(suggestion)
  }

  private func toDoDraft(_ id: UUID?) -> ToDoDraft? {
    guard let conversations else { return nil }
    if let id { return conversations.toDo(id).map { ToDoDraft($0) } }
    return ToDoDraft(
      agent: panelView.chosenAgent, folder: pendingWorkingDirectory ?? conversations.defaultWorkingDirectory(), when: .later)
  }

  private func toDoMenu(for id: UUID) -> NSMenu? {
    guard let toDo = conversations?.toDo(id) else { return nil }
    let chat = panelView.chatList.picker.automations.first { $0.id == id }?.latestChat
    return ToDoMenu.toDo(toDo, ToDoMenu.Actions(
      openChat: chat.map { chat in { [weak self] in self?.confirmSession(chat) } },
      start: { [weak self] in self?.start(toDo: id) },
      edit: { [weak self] in self?.toDoDraft(id).map { self?.panelView.chatList.write($0) } },
      delete: { [weak self] in self?.delete(id, isToDo: true) },
      setPaused: { [weak self] in self?.setPaused($0, toDo: id) }))
  }

  private func start(toDo id: UUID) {
    guard let page = conversations?.startToDo(id) else { return }
    turnList(to: page)
  }

  private func setPaused(_ isPaused: Bool, toDo id: UUID) {
    conversations?.setPaused(isPaused, toDo: id)
    syncSessionsToPanel()
  }

  private func chooseFolder(toDo id: UUID) {
    guard let conversations, let folder = pickFolder(from: conversations.defaultWorkingDirectory()) else { return }
    conversations.move(toDo: id, to: folder, now: Date())
    syncSessionsToPanel()
  }

  private func pickFolder(from current: String) -> String? {
    (directoryPicker ?? { self.runOpenPanel(startingAt: $0) })(current)
  }

  private func save(_ draft: ToDoDraft) {
    guard let page = conversations?.save(draft, now: Date()) else { return NSSound.beep() }
    panelView.chatList.endWriting(isSaved: true)
    turnList(to: page)
  }

  private func turnList(to page: HistoryPage) {
    syncSessionsToPanel()
    panelView.chatList.pages.onSelect?(page)
  }

  private func showEditorMenu(_ choice: HistoryToDoEditor.Choice, for editor: HistoryToDoEditor, under source: NSView) {
    guard let conversations else { return }
    let menu: NSMenu
    switch choice {
    case .now, .later, .scheduled: return
    case .time:
      menu = ToDoMenu.when(editor.draft.when.schedule) { [weak editor] in editor?.choose(.at($0)) }
    case .agent:
      menu = ToDoMenu.agents(
        conversations.launchableProviderIDs().compactMap(AgentId.init(rawValue:)), chosen: editor.draft.agent
      ) { [weak editor] in editor?.choose(agent: $0) }
    case .folder:
      let home = conversations.defaultWorkingDirectory(), current = editor.draft.folder
      menu = WorkingDirectoryMenu.make(
        current: current, home: home,
        recent: RecentFolders.offered(recent: conversations.recentWorkingDirectories(), current: current, home: home),
        choose: { [weak editor] in editor?.choose(folder: $0) },
        openFolder: { [weak self, weak editor] in
          guard let self, let chosen = pickFolder(from: current) else { return }
          editor?.choose(folder: chosen)
          editor?.focus()
        })
    }
    let before = editor.draft.when
    show(menu, under: source)
    // The chosen item's action can come after the menu has closed.
    DispatchQueue.main.async { [weak editor] in
      if let editor, editor.window != nil, editor.draft.when != before { editor.save() }
    }
  }

  private func popUp(_ show: () -> Void) {
    PaletteHelpPresenter.shared.dismiss()
    suppressResignHideWorkItem?.cancel()
    suppressResignHide = true
    show()
    suppressResignHide = false
  }

  private func chooseRepeat(_ schedule: AutomationSchedule) {
    startingAutomation = (schedule, panelView.addressedSessionID)
  }

  private func showRepeatMenu() {
    let here = panelView.addressedSessionID
    let menu: NSMenu?
    if let starting = startingAutomation, starting.chat == here {
      let repetition = AutomationRepetition(schedule: starting.schedule, anchor: Date(), pausedBecause: nil)
      menu = RepeatMenu.menu(repetition, choose: { [weak self] schedule in
        self?.startingAutomation = schedule.map { ($0, starting.chat) }
      }, runNow: nil)
    } else if let here {
      menu = repeatItem(for: here, question: nil)?.submenu
    } else {
      menu = nil
    }
    guard let menu else { return }
    panelView.showRepeatMenu(menu)
  }

  private func repeatIfChosen(_ prompt: String, in sessionID: UUID) {
    guard let starting = startingAutomation, starting.chat == sessionID else { return }
    startingAutomation = nil
    conversations?.repeatSentRequest(sessionID, request: prompt, on: starting.schedule)
  }

  private func showStartingAutomation() {
    let starting = startingAutomation.flatMap { $0.chat == panelView.addressedSessionID ? $0 : nil }
    panelView.pendingRepeat = starting?.schedule
  }

  private func letStartingAutomationGoIfEmptied() {
    guard let starting = startingAutomation, panelView.addressedSessionID == starting.chat,
          panelView.currentDraft.isEffectivelyEmpty
    else { return }
    startingAutomation = nil
  }

  func showList(on page: HistoryPage) {
    if !isShowing { show() }
    panelView.openList(on: page)
  }

  func addressConversation(_ sessionID: UUID) {
    guard conversations?.conversation(id: sessionID) != nil else { return }
    if !isShowing { show() }
    beginAddressing(sessionID)
  }

  private func confirmSession(_ sessionID: UUID) {
    guard isShowing, !isSubmitting else { return }
    guard let conversation = conversations?.conversation(id: sessionID) else { return }
    beginAddressing(conversation.id)
  }

  private func beginAddressing(_ sessionID: UUID) {
    panelView.letRecallGo()
    saveCurrentDraft()
    guard let preview = conversations?.preview(for: sessionID) else { return }
    if panelView.addressedSessionID == nil { newPromptDraft = panelView.currentDraft }
    conversations?.setAddressedConversation(sessionID)
    panelView.setChatDraft(conversations?.conversation(id: sessionID)?.panelDraft ?? PromptDraft())
    takeBackUnsentWords(in: sessionID)
    stopObservingPreview()
    observingPreviewID = sessionID
    panelView.enterAddressing(preview)
    showStartingAutomation()
    syncWorkingDirectoryToPanel()
    conversations?.refreshContext(for: sessionID)
    observePreviewChanges(of: sessionID)
    _ = panelView.focusField()
  }

  private func resumableChat() -> UUID? {
    defer { leftChat = nil }
    guard let left = leftChat else { return nil }
    let elapsed = Date().timeIntervalSince(left.at)
    guard elapsed >= 0, elapsed < resumeWindow,
          panelView.addressedSessionID == left.sessionID,
          conversations?.conversation(id: left.sessionID) != nil
    else { return nil }
    return left.sessionID
  }

  private func resumeAddressing(_ sessionID: UUID) {
    guard let preview = conversations?.preview(for: sessionID) else {
      panelView.leaveAddressing(animated: false)
      return
    }
    conversations?.setAddressedConversation(sessionID)
    stopObservingPreview()
    observingPreviewID = sessionID
    panelView.updateAddressing(preview)
    takeBackUnsentWords(in: sessionID)
    panelView.resumeChatAnimations()
    syncWorkingDirectoryToPanel()
    conversations?.refreshContext(for: sessionID)
    observePreviewChanges(of: sessionID)
  }

  private func observePreviewChanges(of sessionID: UUID) {
    conversations?.observePreview(of: sessionID) { [weak self] in
      Task { @MainActor in
        guard let self, self.isShowing, self.observingPreviewID == sessionID else { return }
        guard let updated = self.conversations?.preview(for: sessionID) else {
          self.panelView.leaveAddressing(animated: false)
          self.panelView.showError(String(localized: "This chat is gone. Choose another one."))
          return
        }
        self.panelView.updateAddressing(updated)
        if self.panelView.addressedSessionID == sessionID { self.takeBackUnsentWords(in: sessionID) }
        self.syncWorkingDirectoryToPanel()
      }
    }
  }

  private func takeBackUnsentWords(in id: UUID) {
    guard !panelView.isDictatingInChat, var draft = conversations?.takeUnsentDraft(for: id) else { return }
    draft.append(panelView.keptDraft)
    conversations?.saveDraft(draft, for: id)
    panelView.setChatDraft(draft)
  }

  private func sendFollowUp(
    _ prompt: String, files: [(attachment: UUID, file: SentFile)] = [], draft: PromptDraft? = nil,
    to sessionID: UUID, steering: Bool = false, isRetry: Bool = false
  ) {
    let preview = conversations?.preview(for: sessionID)
    if region.chat?.sessionID != sessionID, let conversations, conversations.giveErrands(
      prompt, words: draft?.separated.words ?? prompt, pictures: files.compactMap(\.file.picture), steering: steering,
      in: sessionID) {
      if !files.isEmpty { conversations.recordSentFiles(files.map(\.file), in: sessionID) }
      promptSent(to: sessionID)
      if !isRetry {
        conversations.saveDraft(PromptDraft(), for: sessionID)
        panelView.setChatDraft(PromptDraft())
      }
      refreshAddressedPreview(sessionID)
      _ = panelView.focusField()
      return
    }
    if let preview, let question = preview.question, !question.isLate {
      panelView.showError(BolttyAIFollowUp.busyMessage(agent: preview.agent), look: .info(.solidArrowUp))
      panelView.layoutSubtreeIfNeeded()
      _ = panelView.focusField()
      return
    }
    if let chat = region.chat, chat.sessionID == sessionID {
      if files.isEmpty, !steering, preview?.isBusy != true {
        askAgainInRegionChat(prompt, draft: draft)
        return
      }
    } else {
      conversations?.keepChat(sessionID)
    }
    if !files.isEmpty { conversations?.recordSentFiles(files.map(\.file), in: sessionID) }
    if let preview, preview.isBusy, preview.group?.leadIsFree != true, let conversations {
      let pictures = files.compactMap(\.file.picture)
      let prompt = panelView.notePlanStep(prompt, delivered: preview.canSteer) ?? prompt
      let steering = steering || (preview.canSteer && panelView.chosenPlanStep != nil)
      let outcome = steering
        ? conversations.steerFollowUp(prompt, pictures: pictures, draft: draft, to: sessionID)
        : conversations.queueFollowUp(prompt, pictures: pictures, draft: draft, to: sessionID)
      repeatIfChosen(prompt, in: sessionID)
      promptSent(to: sessionID)
      conversations.saveDraft(PromptDraft(), for: sessionID)
      panelView.setChatDraft(PromptDraft())
      panelView.announceQueued(
        BolttyAIFollowUp.queuedMessage(outcome, agent: preview.agent)
      )
      refreshAddressedPreview(sessionID)
      _ = panelView.focusField()
      return
    }
    panelView.prepareFileFlights(files)
    guard conversations?.sendFollowUp(
      prompt, pictures: files.compactMap(\.file.picture), to: sessionID) == true else {
      panelView.showError(String(localized: "Couldn't send to this chat. Your message is still here."))
      return
    }
    repeatIfChosen(prompt, in: sessionID)
    promptSent(to: sessionID)
    if !isRetry { conversations?.saveDraft(PromptDraft(), for: sessionID) }
    panelView.setChatDraft(conversations?.conversation(id: sessionID)?.panelDraft ?? PromptDraft())
    beginAddressing(sessionID)
  }

  private func promptSent(to conversation: UUID) {
    let byVoice = draftIsDictated
    draftIsDictated = false
    onPromptSent?(conversation, byVoice)
  }

  private func refreshAddressedPreview(_ sessionID: UUID) {
    guard panelView.addressedSessionID == sessionID,
          let updated = conversations?.preview(for: sessionID)
    else { return }
    panelView.updateAddressing(updated)
  }

  private func saveCurrentDraft() {
    if let id = panelView.addressedSessionID {
      conversations?.saveDraft(panelView.keptDraft, for: id)
    } else {
      newPromptDraft = panelView.isSearchingChats ? PromptDraft("") : panelView.keptDraft
    }
  }

  private func stopObservingPreview() {
    if let id = observingPreviewID {
      conversations?.observePreview(of: id, nil)
      observingPreviewID = nil
    }
  }

  private func retryPrompt(for id: UUID) -> String? {
    conversations?.preview(for: id).flatMap(AgentFailureReport.make)?.retryPrompt
  }

  private func retryFromList(_ id: UUID) {
    guard let prompt = retryPrompt(for: id),
          conversations?.sendFollowUp(prompt, pictures: [], to: id) == true else {
      return panelView.showError(String(localized: "Couldn't send to this chat."))
    }
    syncSessionsToPanel()
  }

  /// A Now card's answer: the same path as the chat's card, without opening the chat.
  private func answerFromList(_ question: AgentQuestion, with answers: CardAnswer) {
    let send = sendAnswer
    Task { @MainActor [weak self] in
      let delivered = (try? await send(question, answers)) ?? false
      guard let self, self.isShowing else { return }
      if !delivered {
        self.panelView.showError(String(localized: "This question is no longer waiting for an answer."))
      }
      self.syncSessionsToPanel()
    }
  }

  private func handle(_ event: ChatListEvent) {
    switch event {
    case .open(let id): confirmSession(id)
    case let .menu(id, event, row): showSessionMenu(for: id, with: event, from: row)
    case let .answer(question, answer): answerFromList(question, with: answer)
    case .retry(let id): retryFromList(id)
    case let .tick(stop, isTicked):
      switch stop {
      case .chat(let id): conversations?.tick(chat: id, isTicked)
      case .automation(let id): conversations?.tick(toDo: id, isTicked, now: Date())
      case .folder, .suggestion: break
      }
      syncSessionsToPanel()
    case .start(let id): start(toDo: id)
    case .resume(let id): setPaused(false, toDo: id)
    case let .toDoMenu(id, event, row):
      if let menu = toDoMenu(for: id) { popUp { panelView.showSessionMenu(menu, with: event, for: row) } }
    case .chooseFolder(let id): chooseFolder(toDo: id)
    case .save(let draft): save(draft)
    case let .editorMenu(choice, editor, source): showEditorMenu(choice, for: editor, under: source)
    case .closed: conversations?.letTickedGo()
    case .newChat(let folder): folder.map { useWorkingDirectory($0) }
    case .newGroup: newGroup()
    case .changed, .choiceChanged, .announce, .openSettings, .endedWriting: break
    }
  }

  private func startGroup() {
    if panelView.addressedSessionID != nil { panelView.leaveAddressing(animated: false) }
    if panelView.isShowingList { panelView.closeSwitcher() }
    newGroup()
  }

  private func newGroup() {
    let folder = pendingWorkingDirectory ?? conversations?.defaultWorkingDirectory() ?? NSHomeDirectory()
    guard let id = conversations?.openGroup(workingDirectory: folder) else {
      return panelView.showError(String(localized: "A group needs two agents that are ready."))
    }
    beginAddressing(id)
  }

  private func answer(_ question: AgentQuestion, with answers: CardAnswer, in sessionID: UUID) {
    guard isShowing, !isSubmitting, panelView.addressedSessionID == sessionID else {
      return panelView.settleCardAnswer()
    }
    guard let current = conversations?.preview(for: sessionID), current.question == question, !current.isBusy else {
      panelView.settleCardAnswer()
      panelView.showError(String(localized: "This question is no longer waiting for an answer."))
      return
    }
    let generation = visibilityGeneration
    let send = sendAnswer
    let submittedDraft = panelView.currentDraft
    answerTask = Task { @MainActor [weak self] in
      defer { self?.panelView.settleCardAnswer() }
      do {
        let shown = self?.conversations?.preview(for: sessionID)
        var delivered = false
        if shown == nil || shown?.question == question {
          delivered = try await send(question, answers)
        }
        guard let self, !Task.isCancelled, self.isShowing,
              self.visibilityGeneration == generation else { return }
        self.answerTask = nil
        guard self.panelView.addressedSessionID == sessionID else { return }
        if let preview = self.conversations?.preview(for: sessionID) {
          if preview.question == question, let notice = preview.notice {
            self.panelView.showError(notice)
          } else if !delivered {
            self.panelView.showError(
              preview.question == question
                ? String(localized: "That reply wasn't delivered. Try again.")
                : String(localized: "This question is no longer waiting for an answer.")
            )
          } else if self.panelView.currentDraft == submittedDraft,
                    answers.carries(submittedDraft.typedText) {
            self.panelView.setChatDraft(PromptDraft())
            self.conversations?.saveDraft(PromptDraft(), for: sessionID)
          }
          self.panelView.updateAddressing(preview)
        }
      } catch {
        guard let self, !Task.isCancelled, self.isShowing,
              self.visibilityGeneration == generation else { return }
        self.answerTask = nil
        guard self.panelView.addressedSessionID == sessionID,
              self.panelView.addressedQuestion == question else { return }
        self.panelView.showError(String(localized: "Couldn't reach the agent."))
      }
    }
  }

  private func coverActiveScreen() {
    guard let window else { return }
    let screen = Self.presentationScreen(
      main: NSScreen.main,
      pointer: NSEvent.mouseLocation,
      screens: NSScreen.screens
    )
    guard let screen else { return }
    let visible = screen.visibleFrame
    let frame = CGRect(x: visible.minX, y: visible.minY, width: visible.width,
                       height: screen.frame.maxY - visible.minY)
    isProgrammaticMove = true
    window.setFrame(frame, display: true)
    isProgrammaticMove = false
    panelView.topReserve = frame.maxY - visible.maxY
    panelView.layoutSubtreeIfNeeded()
  }

  static func presentationScreen(
    main: NSScreen?,
    pointer: NSPoint,
    screens: [NSScreen]
  ) -> NSScreen? {
    if let main, screens.contains(where: { $0 === main }) { return main }
    return screens.first { $0.frame.contains(pointer) } ?? screens.first
  }

  private var isProgrammaticMove = false

  func windowDidMove(_ notification: Notification) {
    guard isShowing, !isProgrammaticMove else { return }
    coverActiveScreen()
  }

  func windowDidResignKey(_ notification: Notification) {
    guard isShowing, !suppressResignHide, region.chat == nil,
          voiceDictation.state != .requestingPermission else { return }

    DispatchQueue.main.async { [weak self] in
      guard let self, self.isShowing, !self.suppressResignHide,
            self.voiceDictation.state != .requestingPermission else { return }
      guard self.window?.isKeyWindow != true else { return }
      self.hide()
    }
  }
}
