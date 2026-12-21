import AppKit
import Carbon.HIToolbox
import CoreImage

final class AgentPaletteView: NSView, PaletteHelpRoomProviding, LightboxHosting, AnswerSelectionHost {
  var helpRoom: NSRect? { convert(surface.bounds, from: surface) }

  var onSubmit: ((PromptDraft) -> Void)?
  var onSubmitSteering: ((PromptDraft) -> Void)?
  var currentDraft: PromptDraft { field.draft }
  var isSearchingChats: Bool { mode == .search }
  var onCancel: (() -> Void)?
  var onDraftChange: (() -> Void)?
  private var isRestoringChatDraft = false
  var earlierRequests: (() -> [String])?
  private enum FieldUse {
    case words
    case recalling(Recall)
    case finding(Finding)
    case pickingChat
    case searchingChats
  }
  private var fieldUse = FieldUse.words {
    didSet { syncRecallLook() }
  }
  private var composerUse: ComposerUse {
    switch fieldUse {
    case .words: .words
    case .recalling: .recalling
    case .finding: .finding
    case .pickingChat: .pickingChat
    case .searchingChats: .searchingChats
    }
  }
  private var recall: Recall? {
    get {
      guard case .recalling(let walk) = fieldUse else { return nil }
      return walk
    }
    set {
      if let newValue { fieldUse = .recalling(newValue) } else if case .recalling = fieldUse { fieldUse = .words }
    }
  }
  private struct Recall {
    var requests: [String]
    var shown: Int?
    let draft: PromptDraft
  }
  private var finding: Finding? {
    get {
      guard case .finding(let walk) = fieldUse else { return nil }
      return walk
    }
    set {
      if let newValue { fieldUse = .finding(newValue) } else if case .finding = fieldUse { fieldUse = .words }
    }
  }
  private struct Finding {
    var find = ChatFind()
    let draft: PromptDraft
  }
  var onStop: (() -> Void)?
  var onChatAction: ((ChatAction) -> Void)?
  var chatMenu: ((UUID) -> NSMenu?)?
  var onChatChord: ((ChatChord, UUID?) -> Bool)?
  var repeatMenu: ((String?) -> NSMenuItem?)?
  var offersSideChat: (() -> Bool)?

  func setSpeakingMessage(_ id: String?) { previewCard.speakingMessageID = id }

  func setChatDraft(_ draft: PromptDraft) {
    recall = nil
    dropFind()
    putDraft(draft)
  }

  private func putDraft(_ draft: PromptDraft) {
    isRestoringChatDraft = true
    defer { isRestoringChatDraft = false }
    field.setDraft(draft)
    hintLabel.isHidden = !field.isEmptyPrompt
    hideNotice()
    syncPromptExpansion()
    syncPromptHeight()
  }

  func suspendChatAnimations() { previewCard.suspendAnimations() }
  func resumeChatAnimations() { previewCard.resumeAnimations() }

  func prepareFileFlights(_ files: [(attachment: UUID, file: SentFile)]) {
    previewCard.prepareWordsFlight(
      field.wordsSnapshot().map { .init(frameInWindow: $0.frameInWindow, image: $0.image) })
    guard !files.isEmpty else { return }
    let cards = attachmentStrip.cardSnapshots()
    var origins: [String: BolttyAIPreviewCard.FlightOrigin] = [:]
    for (attachment, file) in files {
      guard let snapshot = cards[attachment] else { continue }
      origins[file.path] = .init(frameInWindow: snapshot.frame, image: snapshot.image)
    }
    previewCard.prepareFileFlights(origins)
  }

  var onAnswerQuestion: ((UUID, AgentQuestion, CardAnswer) -> Void)?
  var onRefused: (() -> Void)?
  private var noticeQuestion: String?
  var onCancelQueuedPrompt: ((UUID) -> PromptDraft?)?
  var onOpenSettings: (() -> Void)?
  var onChooseAttachments: (() -> Void)?
  var onRegionEvent: ((RegionQuestion.Event) -> Void)?
  private let screenOutlines = ScreenSelectionOverlay()
  private let selectionPointerHint = ScreenSelectionPointerHint()
  private let hearingEnvelope = VoiceLevelEnvelope()
  private var selectionPointerHintTimer: Timer?
  var onWillShowSessions: (() -> Void)?
  var onOpenSession: ((UUID) -> Void)?
  var onSessionContextMenu: ((UUID, NSEvent, NSView) -> Void)?
  /// The open question of a chat that waits, for its card on the Now page.
  var questionForSession: ((UUID) -> AgentQuestion?)?
  /// An answer given on a Now card, without opening the chat.
  var onAnswerFromList: ((UUID, AgentQuestion, CardAnswer) -> Void)?
  var automationRowsProvider: (() -> [AutomationListRow])?
  var onAutomationToggle: ((UUID, Bool) -> Void)?
  var onStartSuggestion: ((AutomationSuggestion) -> Void)?
  var onContentSizeChange: (() -> Void)?
  var onVoiceToggle: (() -> Void)?
  var onVoiceCancel: (() -> Void)?
  var onVoiceConfirm: (() -> Void)?
  var onVoiceEditingInterrupted: (() -> Void)?
  var onLeaveAddressing: ((UUID) -> Void)?
  var onChooseWorkingDirectory: (() -> Void)?
  var onWorkingDirectoryMenu: (() -> Void)?
  var onBranchMenu: (() -> Void)?
  var topReserve: CGFloat = 0 {
    didSet { if topReserve != oldValue { applyPlacement() } }
  }
  var onSurfaceSizesChange: ((BolttyAISurfaceSizes) -> Void)?
  var surfaceSizes = BolttyAISurfaceSizes.default {
    didSet { if surfaceSizes != oldValue { applyPlacement() } }
  }

  let field: PromptTextView
  private let promptScroll: NSScrollView
  private let selectedAgentImage = BolttyAIMarkView()
  private let micButton = GlassCircleVoiceButton()
  private weak var heldSelection: NSTextView? {
    didSet { if heldSelection !== oldValue { syncSelectionBar() } }
  }
  private var selectionBar: PaletteSelectionBar?
  private var selectionMonitor: Any?
  private var selectionResign: NSObjectProtocol?
  private var selectionFollow: [NSObjectProtocol] = []
  private let attachRestDisc = GlassCircleButton(
    icon: .plus,
    accessibilityDescription: String(localized: "Attach a file"),
    diameter: AgentPaletteMetrics.voiceOrbDiameter,
    size: ComposerControlGroup.iconSize(chat: false),
    showsGlass: false
  )
  private let attachRestSlot = NSView()
  private lazy var attachRestWidth = attachRestSlot.widthAnchor.constraint(equalToConstant: 0)
  private let modelChipButton = ModelChipButton()
  private let modelChipSlot = NSView()
  private lazy var modelChipWidth: NSLayoutConstraint = {
    let width = modelChipSlot.widthAnchor.constraint(equalToConstant: 0)
    width.priority = .defaultHigh
    return width
  }()
  private var shownModelChip: BolttyAIModelChip?
  private let repeatChipButton = RepeatChipButton()
  private let repeatChipSlot = NSView()
  private lazy var repeatChipWidth = repeatChipSlot.widthAnchor.constraint(equalToConstant: 0)
  private var shownRepeatChip: String?
  var pendingRepeat: AutomationSchedule? {
    didSet { if pendingRepeat != oldValue { syncRepeatChip() } }
  }
  var onRepeatChip: ((NSView) -> Void)?
  var onModelMenu: (() -> Void)?
  var onAgentMenu: ((NSView) -> Void)?
  var onCyclePermissionMode: (() -> Void)?
  private lazy var latestPillConstraints: [NSLayoutConstraint] = [
    latestPill.centerXAnchor.constraint(equalTo: promptCapsule.centerXAnchor),
    latestPill.bottomAnchor.constraint(
      equalTo: promptCapsule.topAnchor,
      constant: -AgentPaletteMetrics.latestComposerSpacing
    ),
  ]
  private let latestPill: GlassCircleButton = {
    let disc = GlassCircleButton(
      icon: .arrowDown,
      accessibilityDescription: String(localized: "Latest"),
      diameter: AgentPaletteMetrics.previewCloseDiameter,
      size: AgentPaletteMetrics.discArrowGlyphPointSize
    )
    disc.button.toolTip = String(localized: "Jump to Latest")
    return disc
  }()
  private var offersLatest = false
  private let historyNewChatButton = GlassCircleButton(
    icon: .plus,
    accessibilityDescription: String(localized: "New Chat"),
    diameter: AgentPaletteMetrics.previewCloseDiameter,
    size: AgentPaletteMetrics.previewCloseGlyphPointSize
  )
  private let historySettingsButton = GlassCircleButton(
    icon: .settings,
    accessibilityDescription: String(localized: "Settings"),
    diameter: AgentPaletteMetrics.previewCloseDiameter,
    size: AgentPaletteMetrics.previewCloseGlyphPointSize
  )
  private let historyLimits = HistoryLimitsCapsule()
  private let undoDeleteButton = GlassPillButton.titled(String(localized: "Undo Delete"))
  private var onUndoDelete: (() -> Void)?
  var usageForAgent: ((AgentId) -> AgentUsage?)?
  private var showsHistoryFoot: Bool { !historyNewChatButton.isHidden }
  private var acceptsAttachments = false
  private var stopTooltip = String(localized: "Stop")

  private func submitSteeringFromKeyboard() -> Bool {
    guard mode == .prompt, let preview = addressedPreview, preview.isBusy,
          previewCard.pendingQuestion == nil, !field.draft.isEffectivelyEmpty
    else { return false }
    onSubmitSteering?(field.draft)
    return true
  }

  private func stopFromKeyboard() -> Bool {
    guard stopIsAvailable else { return false }
    requestStop()
    return true
  }

  private func requestStop() {
    guard !stopIsPending else { return }
    stopIsPending = true
    syncSendButton()
    onStop?()
    stopPendingExpiry?.cancel()
    let expiry = DispatchWorkItem { [weak self] in
      guard let self, self.stopIsPending else { return }
      self.stopIsPending = false
      self.syncSendButton()
    }
    stopPendingExpiry = expiry
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.stopPendingLimit, execute: expiry)
  }

  private func letStopPendingGo() {
    stopPendingExpiry?.cancel()
    stopPendingExpiry = nil
    stopIsPending = false
  }
  private let notice = PaletteNoticeView()
  private let bottomBar = NSStackView()
  private let directoryChip = WorkingDirectoryChipView()
  private let directorySlot = NSView()
  private lazy var directorySlotWidth = directorySlot.widthAnchor.constraint(equalToConstant: 0)
  private let branchChip = WorkingDirectoryChipView(part: .branch)
  private let branchSlot = NSView()
  private lazy var branchSlotWidth = branchSlot.widthAnchor.constraint(equalToConstant: 0)
  private var workingDirectory: WorkingDirectoryChip?
  private let planRing = PlanUsageRingView(frame: .zero)
  var onCompact: (() -> Void)?
  private let routingRow = NSStackView()
  private let routingLabel = NSTextField(labelWithString: "")
  private let routingButton = GlassPillButton.titled(String(localized: "Open Settings"))
  private let promptHost: PaletteGlassHost
  private let trailingControls = NSStackView()
  private let leadingControls = NSStackView()
  private let sendButton = GlassCircleButton(
    icon: .keyReturn, accessibilityDescription: String(localized: "Send message"),
    diameter: ComposerControlGroup.sendDisc,
    size: ComposerControlGroup.sendIconSize, showsGlass: false)
  private let sendSlot = NSView()
  private lazy var sendSlotWidth = sendSlot.widthAnchor.constraint(equalToConstant: 0)
  var sendButtonForTesting: PaletteIconButton { sendButton.button }
  var sendSlotStopsForTesting: Bool { sendSlotStops }
  @objc private func sendButtonPressed() {
    if dictatesInChat { onVoiceConfirm?(); return }
    if finding != nil { endFind() }
    if sendSlotStops { requestStop() } else { confirmSelectionOrSubmit() }
  }
  private var sendSlotStops = false
  private let returnGlyph = ComposerControlGroup.sendIcon(.keyReturn, description: String(localized: "Send message"))
  private let stopGlyph = ComposerControlGroup.sendIcon(.stop, description: String(localized: "Stop"))
  private var composerGlyphsAreChat = false
  private func applyComposerGlyphSize(chat: Bool) {
    guard chat != composerGlyphsAreChat else { return }
    composerGlyphsAreChat = chat
    let size = ComposerControlGroup.iconSize(chat: chat)
    directoryChip.setChatSized(chat)
    branchChip.setChatSized(chat)
    attachRestDisc.setPointSize(size)
    micButton.restingIconSize = size
    placeDirectorySlot(inChat: chat)
  }
  private func placeDirectorySlot(inChat chat: Bool) {
    placeRepeatSlot(inChat: chat)
    let from = chat ? trailingControls : leadingControls
    guard from.views.contains(directorySlot) else { return }
    from.removeView(directorySlot)
    from.removeView(branchSlot)
    if chat {
      let afterAttach = (leadingControls.views(in: .leading).firstIndex(of: attachRestSlot) ?? -1) + 1
      leadingControls.insertView(directorySlot, at: afterAttach, in: .leading)
      leadingControls.insertView(branchSlot, at: afterAttach + 1, in: .leading)
    } else {
      let afterRing = (trailingControls.views(in: .leading).firstIndex(of: planRing) ?? -1) + 1
      trailingControls.insertView(directorySlot, at: afterRing, in: .leading)
      trailingControls.insertView(branchSlot, at: afterRing + 1, in: .leading)
    }
  }
  private func placeRepeatSlot(inChat chat: Bool) {
    let from = chat ? trailingControls : leadingControls
    guard from.views.contains(repeatChipSlot) else { return }
    from.removeView(repeatChipSlot)
    if chat {
      let afterModel = (leadingControls.views(in: .leading).firstIndex(of: modelChipSlot) ?? -1) + 1
      leadingControls.insertView(repeatChipSlot, at: afterModel, in: .leading)
    } else {
      let ring = trailingControls.views(in: .leading).firstIndex(of: planRing) ?? 0
      trailingControls.insertView(repeatChipSlot, at: ring, in: .leading)
    }
  }

  private func syncRepeatChip() {
    let schedule = pendingRepeat ?? (regionChat == nil ? addressedPreview?.repetition?.schedule : nil)
    let text = composerIsUp && !asksAboutRegion ? schedule.map { AutomationWords.chip($0) } : nil
    let hidden = text == nil
    if repeatChipButton.isHidden != hidden { repeatChipButton.isHidden = hidden }
    let width = text.map(RepeatChipButton.width) ?? 0
    if repeatChipWidth.constant != width {
      repeatChipWidth.constant = width
      needsLayout = true
    }
    let stack = repeatChipSlot.superview as? NSStackView
    stack?.setCustomSpacing(hidden ? 0 : stack?.spacing ?? 0, after: repeatChipSlot)
    if stack === leadingControls, !modelChipButton.isHidden {
      leadingControls.setCustomSpacing(
        hidden ? leadingControls.spacing : AgentPaletteMetrics.modelChipLeadingGap, after: modelChipSlot)
    }
    guard text != shownRepeatChip else { return }
    shownRepeatChip = text
    guard let text, let schedule else { return }
    repeatChipButton.show(text)
    repeatChipButton.toolTip = AutomationWords.schedule(schedule)
    repeatChipButton.setAccessibilityLabel(AutomationWords.repeatTitle)
    repeatChipButton.setAccessibilityValue(AutomationWords.schedule(schedule))
  }

  @objc private func repeatChipPressed() { onRepeatChip?(repeatChipButton) }

  private func syncSendButton() {
    let glyphBefore = sendButton.button.image
    defer {
      if sendButton.button.image !== glyphBefore, glyphBefore != nil, NSApp.currentEvent?.type != .keyDown {
        MotionPreferences.crossfade(sendButton.button, over: 0.15)
      }
      syncTrailingHint()
    }
    let visible = composerIsUp && (!isVoiceListening || dictatesInChat) && composerGlyphsAreChat
    sendButton.isHidden = !visible
    sendSlotWidth.constant = visible ? ComposerControlGroup.sendDisc : 0
    trailingControls.setCustomSpacing(visible ? ComposerControlGroup.sendGap : 0, after: micButton)
    let answering = previewCard.pendingQuestion != nil
    let refusing = previewCard.pendingQuestion?.takesWordsAsRefusal == true && draftHasWords
    previewCard.setComposerHasWords(draftHasWords)
    if dictatesInChat {
      sendSlotStops = false
      sendButton.button.image = returnGlyph
      setSendDiscEnabled(!isVoiceProcessing && !field.draft.isEffectivelyEmpty)
      sendButton.button.toolTip = addressedPreview?.isBusy == true ? Self.queueHelp : Self.sendHelp
      sendButton.button.helpShortcut = "↵"
      sendButton.button.helpRows = []
      sendButton.button.setAccessibilityLabel(String(localized: "Send message"))
      return
    }
    sendSlotStops = stopIsAvailable && !answering && field.draft.isEffectivelyEmpty
    if sendSlotStops {
      sendButton.button.image = stopGlyph
      setSendDiscEnabled(!stopIsPending)
      sendButton.button.toolTip = stopIsPending ? String(localized: "Stopping…") : stopTooltip
      sendButton.button.helpShortcut = stopIsPending ? nil : PanelChord.stop.display
      sendButton.button.helpRows = []
      sendButton.button.setAccessibilityLabel(String(localized: "Stop"))
      return
    }
    sendButton.button.image = returnGlyph
    sendButton.button.setAccessibilityLabel(String(localized: "Send message"))
    setSendDiscEnabled(
      !isVoiceProcessing && (!field.draft.isEffectivelyEmpty || answering),
      prominent: !field.draft.isEffectivelyEmpty)
    let queues = !answering && addressedPreview?.isBusy == true
    sendButton.button.toolTip = refusing
      ? (previewCard.pendingQuestion?.kind == .plan ? Self.planChangesHelp : Self.refusalHelp)
      : answering ? String(localized: "Answer") : queues ? Self.queueHelp : Self.sendHelp
    sendButton.button.helpShortcut = "↵"
    var rows: [PaletteHelpRow] = []
    if queues, addressedPreview?.canSteer == true {
      rows.append(PaletteHelpRow(title: String(localized: "Send Now"), shortcut: PanelChord.steer.display))
    }
    if queues, stopIsAvailable {
      rows.append(PaletteHelpRow(title: String(localized: "Stop"), shortcut: PanelChord.stop.display))
    }
    sendButton.button.helpRows = rows
  }
  private func setSendDiscEnabled(_ enabled: Bool, prominent: Bool? = nil) {
    let button = sendButton.button
    button.isEnabled = enabled
    let lit = enabled && (prominent ?? true)
    let fill = lit ? ComposerControlGroup.sendFill : ComposerControlGroup.sendDisabledFill
    button.restingTint = lit ? ComposerControlGroup.sendInk : ComposerControlGroup.footInk
    button.hoverTint = lit ? ComposerControlGroup.sendInk : ComposerControlGroup.hoverInk
    button.hoverBackground = lit ? ComposerControlGroup.sendHoverFill : fill
    guard button.restingBackground != fill else { return }
    button.restingBackground = fill
    if button.isHovered {
      button.layer?.removeAnimation(forKey: "hoverBackground")
      button.layer?.backgroundColor = button.hoverBackground.cgColor
    }
  }
  private let recordingHoverSensor = HoverSensor()
  private var isRecordingControlsRevealed = false
  private var inlineControlConstraints: [NSLayoutConstraint] = []
  private var expandedPromptConstraints: [NSLayoutConstraint] = []
  private lazy var expandedPromptTop = promptScroll.topAnchor.constraint(
    equalTo: promptForeground.topAnchor)
  private var isPromptExpanded = false
  private var isDraftExpanded = false
  private var usesExpandedControlLayout: Bool { isVoiceListening && !dictatesInChat }
  private var composerControlDiameter: CGFloat { ComposerControlGroup.target(chat: composerGlyphsAreChat) }
  private let promptEdgeFadeMask = CAGradientLayer()
  private let recordingControls = VoiceRecordingControls(frame: .zero)
  private let chatDictation = ChatDictationBar(frame: .zero)
  private let voiceGlow = VoiceEdgeGlowView(frame: .zero)
  private let backdrop = AgentBackdropView(frame: .zero)
  private let listeningWordsHost = PassThroughView()
  private let listeningWords = ListeningWordsView(frame: .zero)
  private let listeningFace = MascotNSView(conversationID: UUID(), look: MascotLook.face(for: nil))
  private let regionChatFace = MascotNSView(conversationID: UUID(), look: MascotLook.face(for: nil))

  var opensRegionChat = false {
    didSet { if opensRegionChat != oldValue { needsLayout = true } }
  }

  var regionChat: RegionChat? {
    didSet {
      if regionChat != nil { opensRegionChat = false }
      guard regionChat != oldValue else { return }
      screenOutlines.isDimmed = regionChat?.dimsScreen == true
      guard regionChat?.region != oldValue?.region else { return }
      if regionChat != nil { placedPhase = .idle }
      if oldValue == nil, regionChat != nil { growsRegionChat = true }
      if regionChat == nil { growsRegionChat = false }
      if (oldValue == nil) != (regionChat == nil), addressedPreview != nil || regionChat != nil {
        fadeInChatContent()
      }
      previewCard.isMinimal = regionChat != nil
      screenOutlines.showsHandles = regionChat != nil
      applyAttachPlacement()
      syncDirectoryChipVisibility()
      syncSelectionOverlay()
      needsLayout = true
    }
  }

  private var showsRegionChat: Bool { surfaceState.shape == .regionChat }
  private var growsRegionChat = false
  private var isResizingRegionChat = false
  var onRegionChatResize: ((CGRect) -> Void)?
  var onRegionChatAgent: ((AgentId) -> Void)?

  private func fadeInChatContent() {
    guard window?.isVisible == true else { return }
    for content in [previewForeground, promptForeground] {
      let fade = CABasicAnimation(keyPath: "opacity")
      fade.fromValue = 0
      fade.toValue = 1
      fade.duration = MotionPreferences.reduceMotion ? 0.15 : AgentPaletteMetrics.surfaceContentDuration
      fade.timingFunction = MotionPreferences.reduceMotion ? Motion.standardCurve : Motion.emphasizedCurve
      content.layer?.add(fade, forKey: "surfaceContent")
    }
  }

  private var faceFlight: (from: CGRect, start: CFTimeInterval)?
  private var faceFlightTimer: Timer?
  private var listeningWordsWidth: CGFloat = 0
  private let promptForeground = BolttyAIChromeView()
  private let attachmentStrip = PromptAttachmentStrip()
  private lazy var promptForegroundTop = promptForeground.topAnchor.constraint(
    equalTo: promptCapsule.topAnchor)
  private lazy var attachmentStripHeight = attachmentStrip.heightAnchor.constraint(equalToConstant: 0)
  private var bandTravel: (from: CGFloat, to: CGFloat, fromHeight: CGFloat)?
  private let promptCapsule = NSView()
  private let surfaceContainer = NSView()
  private var dripTarget: CGRect?
  private var isDrippingIn = false
  private var dripRun = 0
  private let surface = PaletteGlassHost(content: NSView(), cornerRadius: 36, style: .bolttyAI)
  private lazy var noticeCenterX = notice.centerXAnchor.constraint(equalTo: promptCapsule.centerXAnchor)
  private lazy var noticeTopToPrompt = notice.topAnchor.constraint(
    equalTo: promptCapsule.bottomAnchor, constant: AgentPaletteMetrics.noticeShellSpacing)
  private lazy var noticeTopToResults = notice.topAnchor.constraint(
    equalTo: resultsCapsule.bottomAnchor, constant: AgentPaletteMetrics.noticeShellSpacing)
  private lazy var noticeAboveComposer = notice.bottomAnchor.constraint(
    equalTo: promptCapsule.topAnchor, constant: -AgentPaletteMetrics.latestComposerSpacing)
  private lazy var editorLeading = promptScroll.leadingAnchor.constraint(equalTo: promptForeground.leadingAnchor, constant: AgentPaletteMetrics.promptTextLeading)
  private lazy var controlsTop = trailingControls.centerYAnchor.constraint(equalTo: promptForeground.topAnchor, constant: AgentPaletteMetrics.promptSize.height / 2)
  private lazy var promptHostTrailing = promptHost.trailingAnchor.constraint(
    equalTo: promptCapsule.trailingAnchor
  )
  private lazy var editorTrailing: NSLayoutConstraint = {
    let constraint = promptScroll.trailingAnchor.constraint(
      equalTo: promptForeground.trailingAnchor,
      constant: -(AgentPaletteMetrics.restingControlsTrailingInset
        + AgentPaletteMetrics.voiceOrbDiameter + AgentPaletteMetrics.promptMicTextSpacing))
    constraint.priority = .defaultHigh + 49
    return constraint
  }()
  private lazy var editorClearOfControls: NSLayoutConstraint = {
    let constraint = promptScroll.trailingAnchor.constraint(
      lessThanOrEqualTo: trailingControls.leadingAnchor, constant: -AgentPaletteMetrics.promptMicTextSpacing)
    constraint.priority = .required - 1
    return constraint
  }()
  private lazy var controlsTrailing = trailingControls.trailingAnchor.constraint(
    equalTo: promptForeground.trailingAnchor,
    constant: -AgentPaletteMetrics.restingControlsTrailingInset
  )
  private lazy var micWidth = micButton.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.voiceOrbDiameter)
  private lazy var micHeight = micButton.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.voiceOrbDiameter)
  private lazy var hintBaseline = hintLabel.firstBaselineAnchor.constraint(equalTo: promptScroll.topAnchor, constant: PromptTextView.firstBaselineOffsetFromTop)
  private var stopIsAvailable = false
  private var stopIsPending = false
  private var stopPendingExpiry: DispatchWorkItem?
  private static let stopPendingLimit: TimeInterval = 8
  private var surfaceFrame: CGRect = .zero
  private var surfaceReady = false
  private lazy var surfaceMotion = PaletteSurfaceMotion { [weak self] rect in
    self?.drawSurface(at: rect)
  }
  private lazy var promptWidthConstraint = promptCapsule.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.promptSize.width)
  private var surfaceState: PaletteSurface {
    PaletteSurface(
      hasChat: addressedPreview != nil,
      listIsOpen: isResultsExpanded,
      use: composerUse,
      isListening: isVoiceListening,
      isProcessingVoice: isVoiceProcessing,
      glowFillsShell: voiceGlow.fillsShell,
      asksByVoice: asksByVoice,
      hasRegion: regionQuestion.isActive,
      showsNoAgents: showsNoAgentsState,
      takesRegions: onRegionEvent != nil,
      hasRegionChat: regionChat != nil)
  }

  private var showsCompactListening: Bool { surfaceState.showsCompactListening }
  private var dictatesInChat: Bool { surfaceState.dictatesInChat }

  private func syncChatDictation() {
    let on = dictatesInChat
    guard on != isShowingChatDictation else { return }
    isShowingChatDictation = on
    if let preview = addressedPreview { hintLabel.stringValue = chatPlaceholder(for: preview) }
    if on { chatDictation.isHidden = false }
    let rest: CGFloat = on ? 0 : 1
    let changes = { (animated: Bool) in
      let fade: (NSView) -> NSView = { animated ? $0.animator() : $0 }
      fade(self.chatDictation).alphaValue = on ? 1 : 0
      fade(self.leadingControls).alphaValue = rest
      fade(self.planRing).alphaValue = rest
      fade(self.directorySlot).alphaValue = rest
      fade(self.branchSlot).alphaValue = rest
      if on || !self.isRecordingControlsRevealed { fade(self.micButton).alphaValue = rest }
    }
    let finish: @Sendable () -> Void = { [weak self] in
      MainActor.assumeIsolated {
        guard let self, !self.isShowingChatDictation else { return }
        self.chatDictation.isHidden = true
      }
    }
    guard window?.isVisible == true, !MotionPreferences.reduceMotion else {
      changes(false)
      finish()
      return
    }
    NSAnimationContext.runAnimationGroup(
      { context in
        context.duration = Motion.quick
        context.timingFunction = Motion.standardCurve
        changes(true)
      },
      completionHandler: finish
    )
  }

  private var isShowingChatDictation = false
  private static let listeningPlaceholder = String(localized: "Listening…")

  private func chatPlaceholder(for preview: BolttyAISessionPreview) -> String {
    if finding != nil { return Self.findPlaceholder }
    if !dictatesInChat, previewCard.chosenPlanStep != nil { return Self.noteStepPlaceholder }
    if !dictatesInChat, !preview.isBusy, previewCard.hasOpenStep { return Self.askStepPlaceholder }
    return dictatesInChat ? Self.listeningPlaceholder : Self.composerPlaceholder(for: preview)
  }

  static let findPlaceholder = String(localized: "Find in Chat")
  static let noteStepPlaceholder = String(localized: "Add a note to this step…")
  static let steerPlaceholder = String(localized: "Steer the next step…")
  static let askStepPlaceholder = String(localized: "Ask about this step…")

  func quoteInComposer(_ words: String) {
    applyIngest(.attachments([
      PromptAttachment.quote(words, label: currentDraft.nextGeneratedLabel(for: .quote)),
    ]))
    onDraftChange?()
    focusField(caretAtEnd: true)
  }

  var chosenPlanStep: String? { previewCard.chosenPlanStep }

  func notePlanStep(_ words: String, delivered: Bool) -> String? {
    previewCard.notePlanStep(words, delivered: delivered)
  }
  private var regionQuestion = RegionQuestion() {
    didSet { if regionQuestion != oldValue { needsLayout = true } }
  }

  var isCompactListeningForTesting: Bool { showsCompactListening }
  var unifiedSurfaceFrameForTesting: CGRect { surfaceFrame }
  var surfaceFrameInView: CGRect { surfaceFrame }

  private let resultsForeground = ReadingOrderView()
  private let resultsCapsule = NSView()
  private let previewForeground = NSView()
  private let previewCapsule = NSView()
  private let previewCard = BolttyAIPreviewCard()
  private let resultsScroll = NSScrollView()
  private let resultsStack = ResultsListView()
  private let historyTabs = HistoryPageStripView()
  private var nowCards: [UUID: HistoryNowCardView] = [:]
  private var automationViews: [UUID: HistoryAutomationRowView] = [:]
  private var shownHistoryPage: HistoryPage?
  private var firstWaitingID: UUID?
  private var resultsScrollTop: NSLayoutConstraint!
  private let resultsTopEdge = CAGradientLayer()
  private var resultsOverlap: CGFloat = 0
  private let hintLabel: NSTextField = {
    let label = NSTextField(labelWithString: "")
    label.lineBreakMode = .byTruncatingTail
    return label
  }()
  private let viewObservers = NotificationTokenBag()
  /// Created on first access so `setup()` cannot trap on an IUO that was
  /// still nil when the first `activate` array mentioned it.
  private lazy var resultsHeightConstraint = resultsCapsule.heightAnchor.constraint(equalToConstant: 0)
  private lazy var resultsWidthConstraint = resultsCapsule.widthAnchor.constraint(
    equalToConstant: AgentPaletteMetrics.promptSize.width
  )
  private lazy var resultsTopConstraint = resultsCapsule.topAnchor.constraint(
    equalTo: promptCapsule.bottomAnchor,
    constant: 0
  )
  private lazy var previewHeightConstraint = previewCapsule.heightAnchor.constraint(equalToConstant: 0)
  private lazy var previewWidthConstraint = previewCapsule.widthAnchor.constraint(
    equalToConstant: AgentPaletteMetrics.promptSize.width
  )

  private var previewBandHeight: CGFloat = 0 {
    didSet { applyPreviewBandHeight() }
  }

  private var chatComposerBand: CGFloat {
    guard addressedPreview != nil else { return 0 }
    return AgentPaletteMetrics.surfaceStackSpacing
      + promptCapsuleHeightConstraint.constant
      + AgentPaletteMetrics.shellContentInset
  }

  private func applyPreviewBandHeight() {
    previewHeightConstraint.constant = previewBandHeight
      + (previewBandHeight > 0 ? chatComposerBand : 0)
  }
  private lazy var previewTopConstraint = previewCapsule.topAnchor.constraint(
    equalTo: promptCapsule.bottomAnchor,
    constant: 0
  )
  private lazy var promptCapsuleHeightConstraint = promptCapsule.heightAnchor.constraint(
    equalToConstant: AgentPaletteMetrics.promptSize.height
  )
  private lazy var promptTopConstraint = promptCapsule.topAnchor.constraint(
    equalTo: topAnchor,
    constant: AgentPaletteMetrics.safeAreaY
  )
  private lazy var promptCenterXConstraint = promptCapsule.centerXAnchor.constraint(
    equalTo: centerXAnchor
  )
  private var resizeDrag: (
    edges: SurfaceResizeEdges, shell: ResizableShell, start: NSPoint, size: CGSize
  )?
  private lazy var promptScrollHeightConstraint = promptScroll.heightAnchor.constraint(
    equalToConstant: PromptTextView.lineHeight
  )
  private lazy var errorTopToPromptConstraint = bottomBar.topAnchor.constraint(
    equalTo: promptCapsule.bottomAnchor,
    constant: AgentPaletteMetrics.errorTopSpacing
  )
  private lazy var errorTopToResultsConstraint = bottomBar.topAnchor.constraint(
    equalTo: resultsCapsule.bottomAnchor,
    constant: AgentPaletteMetrics.errorTopSpacing
  )
  private lazy var errorTopToPreviewConstraint = bottomBar.topAnchor.constraint(
    equalTo: previewCapsule.bottomAnchor,
    constant: AgentPaletteMetrics.errorTopSpacing
  )
  private var isVoiceListening = false
  private var isVoiceProcessing = false
  private var dictation: DictationTake?
  private var isApplyingVoiceTranscript = false
  private var promptRemeasureWorkItem: DispatchWorkItem?
  private var isPerformingLayout = false

  private var picker: ChatPicker = {
    var made = ChatPicker()
    let defaults = UserDefaults.standard
    made.sort(
      folders: defaults.string(forKey: AgentPaletteView.folderOrderKey).flatMap(AgentHistory.FolderOrder.init) ?? .mostChats,
      chats: defaults.string(forKey: AgentPaletteView.chatOrderKey).flatMap(AgentHistory.ChatOrder.init) ?? .recent)
    return made
  }()
  static let folderOrderKey = "boltty.history.folderOrder"
  static let chatOrderKey = "boltty.history.chatOrder"
  private var shownRows: [BolttyAISessionItem] = []
  private var shownSections: [AgentHistory.Section] = []
  var searchTranscript: ((UUID) -> ConversationTranscript?)? {
    get { picker.searchTranscript }
    set { picker.searchTranscript = newValue }
  }
  var activeHistoryAgent: AgentId? { picker.tab }
  var listedAgents: [AgentId] { picker.listed }
  private var isResultsExpanded: Bool { picker.isOpen }
  private var headersByDay: [String: AgentHistorySectionHeaderView] = [:]
  private var resultLines: [ResultLine] = []
  private var resultLineIndexByRow: [Int] = []
  private var rowsByConversation: [UUID: BolttyAISessionRowView] = [:]
  private var pointerLocation: NSPoint { NSEvent.mouseLocation }
  private var addressedPreview: BolttyAISessionPreview?

  private enum Mention {
    case chat(BolttyAISessionItem)
    case file(FileMention.Candidate)
    case repeating(RepeatMention)
  }

  var chatHistory: ((UUID) -> (title: String, history: String)?)?
  var offersRepeat: (() -> Bool)?
  var onRepeatChosen: ((AutomationSchedule) -> Void)?

  private lazy var mentionPicker: ComposerSuggestionPicker<Mention> = {
    let picker = ComposerSuggestionPicker<Mention>(
      host: self, field: field, label: String(localized: "Files"), token: ComposerToken.mention(in:caret:)
    ) { mention in
      switch mention {
      case let .chat(item):
        return ComposerSuggestion(
          icon: .link, title: item.title, detail: item.agent.shortDisplayName, detailKind: .note,
          section: String(localized: "suggestions.chats", defaultValue: "Chats", comment: "Heading over chats in the @ list"),
          face: item.agent)
      case let .repeating(choice):
        return ComposerSuggestion(
          icon: .clock, title: choice.title, detail: AutomationWords.schedule(choice.schedule), detailKind: .note,
          section: AutomationWords.repeatTitle)
      case let .file(candidate):
        let parent = (candidate.relativePath as NSString).deletingLastPathComponent
        return ComposerSuggestion(
          icon: .file(candidate.url, isDirectory: candidate.isDirectory),
          title: candidate.url.lastPathComponent,
          detail: parent.hasPrefix("/") ? (parent as NSString).abbreviatingWithTildeInPath : parent,
          section: String(localized: "suggestions.files", defaultValue: "Files", comment: "Heading over files in the @ list"))
      }
    }
    picker.shellFrame = { [weak self] in self?.surfaceFrame ?? .zero }
    picker.listFrame = { [weak self] in self?.suggestionFrame(height: $0) }
    picker.listWidth = { [weak self] in self?.suggestionWidth() }
    picker.previewFile = { mention in
      guard case let .file(candidate) = mention else { return nil }
      return candidate.url
    }
    picker.onPick = { [weak self] mention, range in
      self?.noteListUsed()
      switch mention {
      case let .chat(item): self?.attachChat(item, replacing: range)
      case let .file(candidate): self?.attachMentioned(candidate.url, replacing: range)
      case let .repeating(choice): self?.chooseRepeat(choice.schedule, replacing: range)
      }
    }
    picker.onOpenChange = { [weak self] in self?.syncTrailingHint() }
    return picker
  }()
  private let fileSearch = FileMentionSearch()

  private lazy var commandPicker: ComposerSuggestionPicker<AgentCommand> = {
    let picker = ComposerSuggestionPicker<AgentCommand>(
      host: self, field: field, label: String(localized: "Skills and commands"), token: ComposerToken.command(in:caret:)
    ) { command in
      ComposerSuggestion(icon: .sparkles, title: command.invocation, detail: command.summary,
                         detailKind: .leadingNote)
    }
    picker.shellFrame = { [weak self] in self?.surfaceFrame ?? .zero }
    picker.listFrame = { [weak self] in self?.suggestionFrame(height: $0) }
    picker.listWidth = { [weak self] in self?.suggestionWidth() }
    picker.onPick = { [weak self] command, range in
      self?.noteListUsed()
      self?.useCommand(command, replacing: range)
    }
    picker.onOpenChange = { [weak self] in self?.syncTrailingHint() }
    return picker
  }()

  var commandSource: ((_ folder: String) async -> (agent: AgentId, commands: [AgentCommand])?)?
  private var commandList: (key: String, agent: AgentId, commands: [AgentCommand])?
  private var commandRead: (key: String, task: Task<(agent: AgentId, commands: [AgentCommand])?, Never>)?

  enum Mode: Equatable {
    case prompt
    case picking
    case search
  }

  private(set) var mode: Mode {
    get {
      switch fieldUse {
      case .pickingChat: .picking
      case .searchingChats: .search
      default: .prompt
      }
    }
    set {
      switch newValue {
      case .picking: fieldUse = .pickingChat
      case .search: fieldUse = .searchingChats
      case .prompt: if composerUse.isList { fieldUse = .words }
      }
    }
  }

  var fieldIsQuery: Bool { mode == .search }

  private var resultsQuery: String { mode == .search ? field.searchQuery : "" }

  private var showsHistoryChrome: Bool { mode != .search }

  private(set) var pendingConversationID = UUID()

  private var agentChoices: [AgentId] = []
  private var plannedAgent: AgentId?
  private var newChatOrder: [AgentId] = []
  private(set) var chosenAgent: AgentId?
  var agentForNewPrompt: AgentId? { chosenAgent ?? plannedAgent }
  var onAgentChoiceChange: (() -> Void)?

  var mascotIdentityForTesting: UUID? { selectedAgentImage.mascotIdentity }
  var mascotEmotionForTesting: MascotEmotion? { selectedAgentImage.mascotEmotion }
  var mascotPaletteIDForTesting: String? { selectedAgentImage.mascotPaletteID }
  var mascotLookForTesting: MascotLook? { selectedAgentImage.mascotLook }

  private var showsNoAgentsState = false
  private var noAgentsAreInstalled = false
  private var isShowingInstallHints = false

  var presentationLayer: CALayer? { layer }

  static let promptTypingTextColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
  static let promptIconTintColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
  var previewCardForTesting: BolttyAIPreviewCard { previewCard }
  var addressedPreviewForTesting: BolttyAISessionPreview? { addressedPreview }
  var shellUsesGlassForTesting: Bool { surface.isUsingGlassForTesting }
  var isResultsExpandedForTesting: Bool { isResultsExpanded }
  var resultItemsForTesting: [BolttyAISessionItem] { picker.rows }
  var selectedResultIndexForTesting: Int { picker.selectedIndex ?? -1 }
  var emptyResultsTitleForTesting: String? {
    (resultsStack.arrangedSubviews.first as? BolttyAIEmptyResultsView)?.title
  }
  var commandModifierFlagsForTesting: NSEvent.ModifierFlags?
  var resultRowViewsForTesting: [BolttyAISessionRowView] {
    picker.rows.compactMap { rowsByConversation[$0.id] }
  }
  var promptPlaceholderForTesting: String { hintLabel.stringValue }
  var stopTooltipForTesting: String? { stopTooltip }
  var stopHelpShortcutForTesting: String? { sendButton.button.helpShortcut }
  var attachmentStripForTesting: PromptAttachmentStrip { attachmentStrip }
  var surfaceMotionForTesting: PaletteSurfaceMotion { surfaceMotion }
  var isVoiceListeningForTesting: Bool { isVoiceListening }
  var isVoiceListeningNow: Bool { isVoiceListening }
  var isDictatingInChat: Bool { dictatesInChat }
  var micButtonForTesting: GlassCircleVoiceButton { micButton }
  var voiceGlowForTesting: VoiceEdgeGlowView { voiceGlow }

  var isResultsCardVisibleForTesting: Bool {
    !resultsCapsule.isHidden && resultsCapsule.alphaValue > 0
  }
  var promptCapsuleFrameForTesting: CGRect { promptCapsule.frame }
  var isAddressingForTesting: Bool { addressedPreview != nil }
  var visibleErrorForTesting: String? { notice.isHidden ? nil : notice.message }
  var workingDirectoryChipForTesting: WorkingDirectoryChipView { directoryChip }
  var branchChipForTesting: WorkingDirectoryChipView { branchChip }
  var isWorkingDirectoryChipVisibleForTesting: Bool { !directoryChip.isHidden }
  var addressedSessionIDForTesting: UUID? { addressedPreview?.id }
  var isPreviewCardVisibleForTesting: Bool {
    !previewCapsule.isHidden
  }
  var previewBodyForTesting: String { previewCard.bodyForTesting }
  var previewCardHeightForTesting: CGFloat { previewBandHeight }
  var addressedSessionID: UUID? { addressedPreview?.id }
  var addressedQuestion: AgentQuestion? { addressedPreview?.question }

  @discardableResult
  func preparePresentationLayer() -> CALayer? {
    layoutSubtreeIfNeeded()
    return layer
  }

  override init(frame frameRect: NSRect) {
    // Start without a wash: content-hosting glass omits the initializer's, so the first same-style
    // apply would be skipped.
    promptHost = PaletteGlassHost(
      content: NSView(),
      cornerRadius: AgentPaletteMetrics.cornerRadius,
      style: .init(material: .regular, drawsOuterShadow: false),
      hostsContentInGlass: true
    )
    (promptScroll, field) = PromptTextView.makeInScrollView()
    super.init(frame: frameRect)
    setup()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func reset(error: String? = nil) {
    PaletteHelpPresenter.shared.dismiss()
    mentionPicker.reset()
    commandPicker.reset()
    actionPalette.close()
    endScreenSelection()
    leaveAddressing(animated: false)
    field.clearPrompt()
    hintLabel.isHidden = false
    hideNotice(animated: false)
    notice.message = ""
    setVoiceListening(false)
    collapseResults(animated: false)
    if let error {
      showError(error)
    }
    onContentSizeChange?()
  }

  func setVoiceListening(_ listening: Bool, ending: VoiceGlowPhase = .completed) {
    let collapses = listening && !isVoiceListening && !isResultsExpanded
      && addressedPreview == nil
    if collapses, screenSelectionPhase == .idle { beginFaceFlight() } else if !listening { endFaceFlight() }
    if !listening { listeningFace.hear(0) }
    if listening, !isVoiceListening {
      dictation = DictationTake(draft: field.draft, fieldText: field.string)
    }
    if listening { setComposerKeyTarget(.text) }
    isVoiceListening = listening
    isVoiceProcessing = !listening && ending == .processing
    refreshMascotEmotion()
    syncVoiceGlowPalette()
    if listening {
      placeVoiceGlow()
      voiceGlow.fillsShell = showsCompactListening
      setListeningWords("")
    }
    voiceGlow.setPhase(listening ? .listening : ending)
    if listening {
      recordingControls.startRecording()
      chatDictation.start()
    } else {
      if isVoiceProcessing { chatDictation.freeze() } else { chatDictation.stop() }
      recordingControls.stopRecording()
      setRecordingControlsRevealed(false, animated: false)
    }
    applyMicAppearance()
    syncChatDictation()
    needsLayout = true
    layoutSubtreeIfNeeded()
    if listening {
      setRecordingControlsRevealed(recordingHoverSensor.isPointerInside, animated: false)
    }
    syncPromptExpansion()
    syncPromptHeight()
    syncSendButton()
    onContentSizeChange?()
  }

  private func placeVoiceGlow() {
    guard voiceGlow.phase == .idle,
          let glow = subviews.firstIndex(of: voiceGlow),
          let glass = subviews.firstIndex(of: surfaceContainer)
    else { return }
    let underGlass = surface.usesSystemGlass
    guard underGlass != (glow < glass) else { return }
    addSubview(voiceGlow, positioned: underGlass ? .below : .above, relativeTo: surfaceContainer)
  }

  func setVoiceGlowPhase(_ phase: VoiceGlowPhase) {
    voiceGlow.setPhase(phase)
    let processing = phase == .processing
    if processing != isVoiceProcessing {
      isVoiceProcessing = processing
      if !processing, !isVoiceListening { chatDictation.stop() }
      syncChatDictation()
      needsLayout = true
    }
    applyMicAppearance()
    syncSendButton()
  }

  var isVoiceGlowActive: Bool { voiceGlow.phase != .idle }

  func discardVoiceTranscript() {
    field.setDraft(dictation?.before ?? PromptDraft())
    dictation?.restart(fieldText: field.string)
    hintLabel.isHidden = !field.isEmptyPrompt
    applyPromptForegroundAppearance()
    if isResultsExpanded {
      refreshResults(keepingSelection: true)
    }
  }

  func applyVoiceLevel(_ level: CGFloat) {
    if showsCompactListening { listeningFace.hear(hearingEnvelope.gated(level)) }
    micButton.setAudioLevel(level)
    recordingControls.setAudioLevel(level)
    chatDictation.setAudioLevel(level)
    voiceGlow.setAudioLevel(level)
  }

  func applyVoiceTranscript(_ transcript: String) {
    let change = dictation?.change(for: transcript, fieldText: field.string)
      ?? .setDraft(PromptDraft(transcript))
    if case .none = change { return }
    isApplyingVoiceTranscript = true
    defer {
      isApplyingVoiceTranscript = false
      dictation?.settle(on: field.string)
    }
    switch change {
    case .none: break
    case .replaceTail(let start, let tail): field.replaceTail(from: start, with: tail)
    case .setDraft(let draft): field.setDraft(draft)
    }
    hintLabel.isHidden = !field.isEmptyPrompt
    applyPromptForegroundAppearance()
    syncPromptExpansion()
    syncPromptHeight()
    if isResultsExpanded {
      refreshResults(keepingSelection: true)
    }
    if showsCompactListening {
      setListeningWords(transcript)
      needsLayout = true
    }
    if dictatesInChat { syncSendButton() }
  }

  private func setListeningWords(_ transcript: String) {
    let words = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    let before = listeningWords.wordCount
    listeningWords.setText(words, animated: window?.isVisible == true)
    if listeningWords.wordCount > before { listeningFace.nod() }
  }

  private func listeningShellSize() -> CGSize {
    let orb = AgentPaletteMetrics.listeningOrbDiameter
    guard !listeningWords.text.isEmpty else { return CGSize(width: orb, height: orb) }
    let inset = AgentPaletteMetrics.listeningWordsInset
    let room = AgentPaletteMetrics.listeningMaxWidth - inset * 2
    let measured = listeningWords.measure(width: room)
    let width = min(AgentPaletteMetrics.listeningMaxWidth, max(orb, measured.widest + inset * 2))
    let height = AgentPaletteMetrics.listeningWordedHeight(
      lines: measured.lines, lineHeight: listeningWords.lineHeight)
    return CGSize(width: width, height: height)
  }

  @discardableResult
  func focusField(caretAtEnd: Bool = false) -> Bool {
    field.isEditable = true
    field.isSelectable = true
    guard window != nil else { return false }

    applyPromptForegroundAppearance()
    let accepted = window?.makeFirstResponder(field) == true
    if caretAtEnd {
      field.setSelectedRange(NSRange(location: field.textStorage?.length ?? 0, length: 0))
      field.scrollRangeToVisible(field.selectedRange())
    }
    return accepted
  }

  private var readingText: NSTextView? {
    guard let text = window?.firstResponder as? NSTextView, text !== field, !text.isEditable,
          !field.isHiddenOrHasHiddenAncestor
    else { return nil }
    return text
  }

  func returnFocusAfterReadingPress() {
    guard let text = readingText else { return }
    if heldSelection !== text { heldSelection?.setSelectedRange(NSRange()) }
    let selects = text.selectedRange().length > 0
    if text is PaletteAnswerTextView {
      heldSelection = selects ? text : nil
      syncSelectionBar()
    } else if selects {
      heldSelection = nil
      return
    }
    applyPromptForegroundAppearance()
    window?.makeFirstResponder(field)
  }

  private var selectedAnswer: (text: PaletteAnswerTextView, words: String, message: ConversationMessage)? {
    guard let text = heldSelection as? PaletteAnswerTextView, addressedPreview != nil,
          text.window === window, !text.isHiddenOrHasHiddenAncestor,
          let range = Range(text.selectedRange(), in: text.string),
          let message = Self.messageView(holding: text)?.shownMessage
    else { return nil }
    let words = String(text.string[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    return words.isEmpty ? nil : (text, words, message)
  }

  func answerSelectionEnded(in text: PaletteAnswerTextView) {
    if heldSelection !== text { heldSelection?.setSelectedRange(NSRange()) }
    heldSelection = text.selectedRange().length > 0 ? text : nil
    syncSelectionBar()
  }

  private var selectionBarWords: (words: String, message: ConversationMessage)?

  private func syncSelectionBar() {
    if let selected = selectedAnswer { selectionBarWords = (selected.words, selected.message) }
    if selectionBar?.isAsking == true { return }
    guard let selected = selectedAnswer, !dictatesInChat, lightbox == nil,
          let anchor = selectionAnchor(in: selected.text)
    else {
      dismissSelectionBar()
      return
    }
    let isNew = selectionBar == nil
    let bar = selectionBar ?? makeSelectionBar()
    bar.offersSideChat = offersSideChat?() == true
    bar.offersDictation = !micButton.isHidden && micButton.isEnabled
    bar.layoutSubtreeIfNeeded()
    let room = convert(previewCard.transcriptScroll.bounds, from: previewCard.transcriptScroll)
    var frame = PaletteHelpPresenter.frame(
      of: bar.fittingSize, for: anchor, in: room, flipped: isFlipped)
    let scale = window?.backingScaleFactor ?? 2
    frame.origin = NSPoint(x: (frame.minX * scale).rounded() / scale, y: (frame.minY * scale).rounded() / scale)
    bar.frame = frame
    if isNew {
      bar.wantsLayer = true
      MotionPreferences.popIn(bar, from: 0.96)
    }
  }

  private func selectionAnchor(in text: PaletteAnswerTextView) -> NSRect? {
    guard let layout = text.layoutManager, let container = text.textContainer else { return nil }
    let glyphs = layout.glyphRange(forCharacterRange: text.selectedRange(), actualCharacterRange: nil)
    var rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
    rect.origin.x += text.textContainerOrigin.x
    rect.origin.y += text.textContainerOrigin.y
    let visible = text.convert(text.visibleRect, to: self)
    let anchor = convert(rect, from: text).intersection(visible)
    guard !anchor.isEmpty else { return nil }
    let gap = AgentPaletteMetrics.selectionBarGap - PaletteHelpPresenter.tagGap
    return anchor.insetBy(dx: 0, dy: -gap)
  }

  private func makeSelectionBar() -> PaletteSelectionBar {
    let bar = PaletteSelectionBar()
    bar.onAction = { [weak self] action in self?.act(on: action) }
    bar.onCancel = { [weak self] in
      self?.dismissSelectionBar()
      _ = self?.focusField()
    }
    addSubview(bar, positioned: .above, relativeTo: nil)
    selectionBar = bar
    selectionMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .scrollWheel]
    ) { [weak self] event in
      guard let self, let bar = self.selectionBar else { return event }
      if event.type == .leftMouseDown, event.window === bar.window,
         bar.bounds.contains(bar.convert(event.locationInWindow, from: nil)) {
        return event
      }
      self.dismissSelectionBar()
      return event
    }
    selectionResign = NotificationCenter.default.addObserver(
      forName: NSWindow.didResignKeyNotification, object: window, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.dismissSelectionBar() }
    }
    let scroll = previewCard.transcriptScroll
    scroll.contentView.postsBoundsChangedNotifications = true
    selectionFollow = [
      (NSView.boundsDidChangeNotification, scroll.contentView as NSView?),
      (NSView.frameDidChangeNotification, scroll.documentView),
    ].map { name, view in
      NotificationCenter.default.addObserver(forName: name, object: view, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.syncSelectionBar() }
      }
    }
    return bar
  }

  private static func messageView(holding view: NSView) -> PaletteChatMessageView? {
    var current = view.superview
    while let next = current {
      if let row = next as? PaletteChatMessageView { return row }
      current = next.superview
    }
    return nil
  }

  private func dismissSelectionBar() {
    guard let bar = selectionBar else { return }
    selectionBar = nil
    selectionBarWords = nil
    bar.removeFromSuperview()
    if let selectionMonitor { NSEvent.removeMonitor(selectionMonitor) }
    selectionMonitor = nil
    if let selectionResign { NotificationCenter.default.removeObserver(selectionResign) }
    selectionResign = nil
    selectionFollow.forEach { NotificationCenter.default.removeObserver($0) }
    selectionFollow = []
  }

  private func act(on action: PaletteSelectionBar.Action) {
    if case let .ask(question) = action {
      guard let kept = selectionBarWords else { return dismissSelectionBar() }
      selectedAnswer?.text.setSelectedRange(NSRange())
      heldSelection = nil
      dismissSelectionBar()
      let wasEmpty = currentDraft.isEffectivelyEmpty
      applyIngest(.attachments([
        PromptAttachment.quote(kept.words, label: currentDraft.nextGeneratedLabel(for: .quote)),
      ]))
      if wasEmpty {
        field.insertText(question, replacementRange: field.selectedRange())
        onDraftChange?()
        _ = focusField(caretAtEnd: true)
        confirmSelectionOrSubmit()
      } else {
        onDraftChange?()
        _ = focusField(caretAtEnd: true)
        field.insertText(" " + question, replacementRange: field.selectedRange())
      }
      return
    }
    guard let selected = selectedAnswer else { return dismissSelectionBar() }
    let words = selected.words.trimmingCharacters(in: .whitespacesAndNewlines)
    selected.text.setSelectedRange(NSRange())
    heldSelection = nil
    guard !words.isEmpty else { return }
    switch action {
    case .sideChat:
      onChatAction?(.message(.sideChat(after: selected.message, quoting: words)))
    case .quote, .dictate:
      applyIngest(.attachments([
        PromptAttachment.quote(words, label: currentDraft.nextGeneratedLabel(for: .quote)),
      ]))
      onDraftChange?()
      focusField(caretAtEnd: true)
      if action == .dictate, !micButton.isHidden, micButton.isEnabled { micButtonPressed() }
    case .ask:
      break
    }
  }

  private var lightbox: PaletteLightboxView?

  func showLightbox(
    _ content: PaletteLightboxView.Content, named name: String, file: URL?, from source: NSView, crop: CGRect?
  ) -> Bool {
    if lightbox != nil { return true }
    guard let parent = window, parent.isVisible else { return false }
    let panel = PassivePanel(
      contentRect: parent.frame, styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = parent.level
    panel.collectionBehavior = parent.collectionBehavior
    panel.animationBehavior = .none
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.appearance = parent.appearance
    Motion.applyTimeScale(to: panel)
    var room = CGRect(origin: .zero, size: parent.frame.size)
    room.size.height -= topReserve
    let view = PaletteLightboxView(
      content: content, named: name, file: file, source: source, room: room,
      scale: parent.backingScaleFactor, crop: crop)
    panel.contentView = view
    view.showGallery(lightboxGallery(around: source))
    view.onClosed = { [weak self, weak view, weak parent, weak panel] in
      if let panel {
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
      }
      if let self, self.lightbox === view { self.lightbox = nil }
    }
    PaletteHelpPresenter.shared.dismiss()
    parent.addChildWindow(panel, ordered: .above)
    lightbox = view
    view.open()
    return true
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    takeKeyForLightbox(event) || super.performKeyEquivalent(with: event)
  }

  private func takeKeyForLightbox(_ event: NSEvent) -> Bool {
    guard let lightbox else { return false }
    if lightbox.isClosing {
      lightbox.close()
      return false
    }
    guard event.type == .keyDown else { return true }
    let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
    let key = event.latinCharactersIgnoringModifiers
    switch Int(event.keyCode) {
    case kVK_Escape, kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter:
      lightbox.close()
    case kVK_LeftArrow where modifiers.isEmpty:
      lightbox.step(-1)
    case kVK_RightArrow where modifiers.isEmpty:
      lightbox.step(1)
    default:
      guard modifiers == [.command] || modifiers == [.command, .shift] else { break }
      switch key {
      case "=", "+": lightbox.zoom(by: AgentPaletteMetrics.lightboxZoomStep)
      case "-": lightbox.zoom(by: 1 / AgentPaletteMetrics.lightboxZoomStep)
      case "0": lightbox.resetZoom()
      case "c" where modifiers == [.command]: lightbox.copyPicture()
      default: break
      }
    }
    return true
  }

  private func lightboxGallery(around source: NSView) -> [PaletteLightboxView.GalleryItem] {
    let container: NSView = [attachmentStrip as NSView, previewCard].first { source.isDescendant(of: $0) } ?? source
    var found: [(item: PaletteLightboxView.GalleryItem, at: CGPoint)] = []
    var seen = Set<String>()
    func walk(_ view: NSView) {
      if let picture = view as? LightboxSource, !view.isHiddenOrHasHiddenAncestor,
         let file = picture.lightboxFile, PaletteLightboxView.isPicture(file),
         seen.insert(file.standardizedFileURL.path).inserted,
         FileManager.default.fileExists(atPath: file.path) {
        let shown: NSView = source.isDescendant(of: view) ? source : view
        let frame = view.convert(view.bounds, to: nil)
        found.append((PaletteLightboxView.GalleryItem(file: file, source: shown), CGPoint(x: frame.minX, y: frame.maxY)))
        return
      }
      view.subviews.forEach(walk)
    }
    walk(container)
    return found.sorted { $0.at.y != $1.at.y ? $0.at.y > $1.at.y : $0.at.x < $1.at.x }.map(\.item)
  }

  func closeLightbox(animated: Bool = true) {
    lightbox?.close(animated: animated)
  }

  func routeKeyFromReadingText(_ event: NSEvent) -> Bool {
    if takeKeyForLightbox(event) { return true }
    let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
    if modifiers == [.command], event.latinCharactersIgnoringModifiers == "c" {
      guard window?.firstResponder === field, field.selectedRange().length == 0,
            let held = heldSelection, held.selectedRange().length > 0,
            !held.isHiddenOrHasHiddenAncestor, held.window === window
      else { return false }
      held.copy(nil)
      return true
    }
    if selectionBar?.isAsking == true { return false }
    let barWasUp = selectionBar != nil
    dismissSelectionBar()
    if barWasUp, modifiers.isEmpty, event.keyCode == UInt16(kVK_Escape) { return true }
    guard readingText != nil, modifiers.isDisjoint(with: [.command, .control]) else { return false }
    applyPromptForegroundAppearance()
    window?.makeFirstResponder(field)
    return false
  }

  func setWorkingDirectory(_ chip: WorkingDirectoryChip?) {
    let wasHidden = directoryChip.isHidden
    workingDirectory = chip
    if let chip {
      directoryChip.apply(chip)
      branchChip.apply(chip)
    }
    syncDirectoryChipVisibility()
    needsLayout = true
    if wasHidden != directoryChip.isHidden { onContentSizeChange?() }
  }

  func showWorkingDirectoryMenu(_ menu: NSMenu) {
    menu.appearance = NSAppearance(named: .darkAqua)
    let gap: CGFloat = 4
    let below = NSPoint(
      x: 0,
      y: directoryChip.isFlipped ? directoryChip.bounds.maxY + gap : -gap)
    menu.popUp(positioning: nil, at: below, in: directoryChip)
  }

  func showBranchMenu(_ menu: NSMenu) {
    menu.appearance = NSAppearance(named: .darkAqua)
    let gap: CGFloat = 4
    let below = NSPoint(
      x: 0,
      y: branchChip.isFlipped ? branchChip.bounds.maxY + gap : -gap)
    menu.popUp(positioning: nil, at: below, in: branchChip)
  }

  private var composerIsUp: Bool { surfaceState.composerIsUp }

  private func syncDirectoryChipVisibility() {
    let composerIsUp = self.composerIsUp
    let bare = asksAboutRegion || regionChat != nil
    let hidden = workingDirectory == nil || !composerIsUp || bare
    if directoryChip.isHidden != hidden {
      directoryChip.isHidden = hidden
    }
    let branchHidden = hidden || workingDirectory?.branchLabel == nil
    if branchChip.isHidden != branchHidden {
      branchChip.isHidden = branchHidden
    }
    let diameter = composerControlDiameter
    directoryChip.diameter = diameter
    planRing.diameter = diameter
    planRing.ringOuterDiameter = AgentPaletteMetrics.planRingOuterDiameter(chat: composerGlyphsAreChat)
    trailingControls.setCustomSpacing(planRing.holdsSlot ? trailingControls.spacing : 0, after: planRing)
    let folderWidth: CGFloat = workingDirectory == nil || bare ? 0 : directoryChip.slotWidth
    if directorySlotWidth.constant != folderWidth { directorySlotWidth.constant = folderWidth }
    let branchWidth: CGFloat = workingDirectory?.branchLabel == nil || bare ? 0 : branchChip.slotWidth
    if branchSlotWidth.constant != branchWidth { branchSlotWidth.constant = branchWidth }
    let folderStack = composerGlyphsAreChat ? leadingControls : trailingControls
    let afterFolder = branchWidth == 0 ? folderStack.spacing : AgentPaletteMetrics.branchChipLeadingGap
    folderStack.setCustomSpacing(folderWidth == 0 ? 0 : afterFolder, after: directorySlot)
    folderStack.setCustomSpacing(branchWidth == 0 ? 0 : folderStack.spacing, after: branchSlot)
    syncModelChip()
    let usageHidden = !composerIsUp || !planRing.holdsSlot || bare
    planRing.chatIsOpen = addressedPreview != nil
    if planRing.isHidden != usageHidden {
      planRing.isHidden = usageHidden
    }
    syncLatestPill()
  }

  private var asksAboutRegion: Bool {
    surfaceState.asksAboutRegion
  }

  private func syncModelChip() {
    let chip = composerIsUp && composerGlyphsAreChat && regionChat == nil ? addressedPreview?.modelChip : nil
    let hidden = chip == nil
    if modelChipButton.isHidden != hidden { modelChipButton.isHidden = hidden }
    let width = chip.map(ModelChipButton.width) ?? 0
    if modelChipWidth.constant != width {
      let changesTogether = shownModelChip != nil && chip != nil && !MotionPreferences.reduceMotion
        && window?.isVisible == true
      if changesTogether {
        NSAnimationContext.runAnimationGroup { context in
          context.duration = Motion.quick
          context.timingFunction = Motion.standardCurve
          context.allowsImplicitAnimation = true
          modelChipWidth.animator().constant = width
          layoutSubtreeIfNeeded()
        }
      } else {
        modelChipWidth.constant = width
        needsLayout = true
      }
    }
    leadingControls.setCustomSpacing(hidden ? 0 : leadingControls.spacing, after: modelChipSlot)
    if directorySlot.superview === leadingControls {
      let gap = hidden ? leadingControls.spacing : AgentPaletteMetrics.modelChipLeadingGap
      let lastSlot = branchSlotWidth.constant == 0 ? directorySlot : branchSlot
      let lastWidth = lastSlot === branchSlot ? branchSlotWidth.constant : directorySlotWidth.constant
      leadingControls.setCustomSpacing(lastWidth == 0 ? leadingControls.spacing : gap, after: lastSlot)
    }
    syncRepeatChip()
    guard chip != shownModelChip else { return }
    let wasShown = shownModelChip != nil
    shownModelChip = chip
    guard let chip else { return }
    let button = modelChipButton
    if wasShown, !MotionPreferences.reduceMotion, let layer = button.layer {
      let fade = CATransition()
      fade.type = .fade
      fade.duration = Motion.quick
      fade.timingFunction = Motion.standardCurve
      layer.add(fade, forKey: "modelChip")
    }
    button.show(chip)
    button.restingTint = chip.isGone ? AgentPaletteMetrics.waitingAccent : ComposerControlGroup.footInk
    button.toolTip = chip.help
    button.setAccessibilityLabel(String(localized: "Model"))
    button.setAccessibilityValue(chip.title)
  }

  @objc private func modelChipPressed() { onModelMenu?() }

  func showMenu(_ menu: NSMenu, under source: NSView) {
    menu.appearance = NSAppearance(named: .darkAqua)
    let gap: CGFloat = 4
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: source.isFlipped ? source.bounds.maxY + gap : -gap), in: source)
  }

  func showModelMenu(_ menu: NSMenu) {
    menu.appearance = NSAppearance(named: .darkAqua)
    let gap: CGFloat = 4
    let below = NSPoint(
      x: 0,
      y: modelChipButton.isFlipped ? modelChipButton.bounds.maxY + gap : -gap)
    menu.popUp(positioning: nil, at: below, in: modelChipButton)
  }

  var modelChipButtonForTesting: ModelChipButton { modelChipButton }
  var isModelChipVisibleForTesting: Bool { !modelChipButton.isHidden }
  func pressModelChipForTesting() { modelChipPressed() }

  private func syncLatestPill() {
    let latestHidden = !offersLatest || addressedPreview == nil || !composerIsUp
      || !notice.isHidden
    setLatestPillShown(!latestHidden)
  }

  func setUsage(_ usage: AgentUsage?, agent: AgentId?, awaiting: Bool = false) {
    planRing.apply(usage, agent: agent, awaiting: awaiting)
    syncDirectoryChipVisibility()
    needsLayout = true
  }

  var planRingForTesting: PlanUsageRingView { planRing }

  private var isLatestPillShown = false

  private func setLatestPillShown(_ shown: Bool) {
    guard shown != isLatestPillShown else { return }
    isLatestPillShown = shown
    guard let window, window.isVisible else {
      latestPill.alphaValue = 1
      latestPill.isHidden = !shown
      return
    }
    if shown, latestPill.isHidden {
      latestPill.alphaValue = 0
      latestPill.isHidden = false
    }
    NSAnimationContext.runAnimationGroup({ context in
      context.duration = Motion.quick
      context.timingFunction = Motion.standardCurve
      latestPill.animator().alphaValue = shown ? 1 : 0
    }, completionHandler: { [weak self] in
      MainActor.assumeIsolated {
        guard let self, !self.isLatestPillShown else { return }
        self.latestPill.isHidden = true
        self.latestPill.alphaValue = 1
      }
    })
  }

  @objc private func scrollTranscriptToLatest() { previewCard.glideToLatest() }

  static let chatComposerPlaceholder = String(localized: "Reply…", comment: "The open chat's empty composer")

  static func composerPlaceholder(for preview: BolttyAISessionPreview) -> String {
    if preview.question?.planWordsOption != nil {
      return String(localized: "Or tell \(preview.agent.shortDisplayName) what to change")
    }
    if preview.question?.takesWordsAsRefusal == true {
      return String(localized: "Or tell \(preview.agent.shortDisplayName) what to do instead")
    }
    if preview.question?.takesWordsAsAnswer == true {
      return String(localized: "Or type your own answer")
    }
    if preview.isBusy, preview.question == nil { return steerPlaceholder }
    return teachesLists ? chatComposerListsPlaceholder : chatComposerPlaceholder
  }

  static let chatComposerListsPlaceholder = String(
    localized: "composer.replyTaught", defaultValue: "Reply… @ for files, / for skills",
    comment: "The open chat's empty composer, the first few times")
  static let listsTaughtKey = "boltty.composer.listsUsed"

  static var teachesLists: Bool {
    !AppDelegate.isHostingUnitTests
      && UserDefaults.standard.integer(forKey: listsTaughtKey) < AgentPaletteMetrics.listsTaughtUses
  }

  private func noteListUsed() {
    guard Self.teachesLists else { return }
    let used = UserDefaults.standard.integer(forKey: Self.listsTaughtKey)
    UserDefaults.standard.set(used + 1, forKey: Self.listsTaughtKey)
  }

  static let refusalHelp = String(localized: "Deny and Send")
  static let planChangesHelp = String(localized: "Request Changes")
  static let sendHelp = String(localized: "Send")
  static let queueHelp = String(localized: "Queue")

  private var draftHasWords: Bool {
    !(finding?.draft ?? field.draft).typedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  func setContext(_ usage: AgentContextUsage?, canCompact: Bool, cacheIsCold: Bool = false) {
    planRing.apply(context: usage, canCompact: canCompact, cacheIsCold: cacheIsCold)
    syncDirectoryChipVisibility()
    needsLayout = true
  }

  func announceQueued(_ message: String) {
    announce(message)
  }

  private func applyStopAffordance(_ preview: BolttyAISessionPreview) {
    stopTooltip = preview.stopIsAbrupt
      ? String(localized: "Stop\nThis turn is lost, the chat stays")
      : String(localized: "Stop")
  }

  private var showsHandOverNote = false

  private func syncHandOverNote(_ preview: BolttyAISessionPreview) {
    guard let note = preview.handOverNote else {
      if showsHandOverNote { hideRoutingFallback() }
      return
    }
    guard routingRow.isHidden || routingLabel.stringValue != note else { return }
    routingLabel.stringValue = note
    routingLabel.toolTip = nil
    routingRow.toolTip = nil
    routingButton.isHidden = false
    routingRow.isHidden = false
    showsHandOverNote = true
    announce(note)
    anchorErrorLabel()
    onContentSizeChange?()
  }

  func showRoutingFallback(_ fallback: AgentRoutingFallback) {
    showsHandOverNote = false
    routingLabel.stringValue = fallback.sentence
    routingLabel.toolTip = fallback.tooltip
    routingRow.toolTip = fallback.tooltip
    routingButton.isHidden = false
    routingRow.isHidden = false
    announce(fallback.sentence)
    anchorErrorLabel()
    onContentSizeChange?()
  }

  func hideRoutingFallback() {
    showsHandOverNote = false
    guard !routingRow.isHidden else { return }
    routingRow.isHidden = true
    anchorErrorLabel()
    onContentSizeChange?()
  }

  var routingFallbackTextForTesting: String? {
    routingRow.isHidden ? nil : routingLabel.stringValue
  }
  func pressRoutingSettingsForTesting() { openSettingsFromRouting() }

  @objc private func openSettingsFromRouting() { onOpenSettings?() }

  private func refuse(_ message: String, about question: AgentQuestion) {
    onRefused?()
    if !notice.isHidden, notice.alphaValue > 0.01, notice.message == message {
      shakeNotice()
    } else {
      showError(message, look: .info(.arrowUpCircle))
    }
    noticeQuestion = question.requestID
  }

  private func shakeNotice() {
    guard !MotionPreferences.reduceMotion, let layer = notice.layer else { return }
    let shake = CAKeyframeAnimation(keyPath: "transform.translation.x")
    let reach = AgentPaletteMetrics.noticeShakeReach
    shake.values = [0, -reach, reach, -reach * 0.7, reach * 0.7, -reach * 0.35, reach * 0.35, 0]
    shake.duration = AgentPaletteMetrics.noticeShakeDuration
    shake.timingFunctions = Array(
      repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: shake.values!.count - 1)
    shake.preferringHighFrameRate()
    layer.add(shake, forKey: "noticeShake")
  }

  private func letQuestionNoticeGo(unless question: AgentQuestion?) {
    guard let noticeQuestion, question?.requestID != noticeQuestion else { return }
    self.noticeQuestion = nil
    hideNotice()
  }

  func settleCardAnswer() { previewCard.settleAnswer() }

  func showError(
    _ message: String, look: PaletteNoticeView.Look = .failure,
    action: String? = nil, perform: (() -> Void)? = nil
  ) {
    noticeQuestion = nil
    notice.layer?.removeAnimation(forKey: "noticeLeave")
    notice.message = message
    notice.look = look
    notice.setAction(action, perform: perform)
    refreshMascotEmotion(overriding: .sad)
    let wasHidden = notice.isHidden
    notice.isHidden = false
    anchorNotice()
    syncLatestPill()
    layoutSubtreeIfNeeded()

    if wasHidden, let window, window.isVisible {
      notice.alphaValue = 0
      if !MotionPreferences.reduceMotion, let layer = notice.layer {
        let rise = CABasicAnimation(keyPath: "transform.translation.y")
        rise.fromValue = -AgentPaletteMetrics.errorRiseOffset
        rise.toValue = 0
        rise.duration = AgentPaletteMetrics.errorRevealDuration
        rise.timingFunction = Motion.standardCurve
        rise.preferringHighFrameRate()
        layer.add(rise, forKey: "noticeRise")
      }
      NSAnimationContext.runAnimationGroup { context in
        context.duration = AgentPaletteMetrics.errorRevealDuration
        context.timingFunction = Motion.standardCurve
        notice.animator().alphaValue = 1
      }
    } else {
      notice.alphaValue = 1
    }
    announce(message)
    onContentSizeChange?()
  }

  private func hideNotice(animated: Bool = true) {
    guard !notice.isHidden else { return }
    let leaving = notice.message
    let settle = { [weak self] in
      guard let self, !self.notice.isHidden, self.notice.message == leaving else { return }
      self.notice.isHidden = true
      self.notice.alphaValue = 1
      self.syncLatestPill()
      self.onContentSizeChange?()
    }
    guard animated, !MotionPreferences.reduceMotion, window?.isVisible == true,
          notice.alphaValue > 0.01 else {
      settle()
      return
    }
    if notice.layer?.animation(forKey: "noticeLeave") != nil { return }
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = notice.layer?.presentation()?.opacity ?? 1
    fade.toValue = 0
    fade.duration = Motion.quick
    fade.timingFunction = Motion.standardCurve
    notice.layer?.add(fade, forKey: "noticeLeave")
    notice.alphaValue = 0
    DispatchQueue.main.asyncAfter(deadline: .now() + Motion.scaled(Motion.quick)) {
      guard self.notice.alphaValue < 0.01 else { return }
      settle()
    }
  }

  func render(
    agent: AgentId,
    conversationID: UUID? = nil,
    emotion: MascotEmotion? = nil,
    animated: Bool
  ) {
    if animated { beginTargetSwap() }

    selectedAgentImage.showMascot(
      conversationID: conversationID ?? pendingConversationID,
      emotion: emotion ?? (isVoiceListening ? .listening : .curious),
      look: MascotLook.face(for: agent)
    )
    selectedAgentImage.setAccessibilityLabel("Boltty")
    selectedAgentImage.setAccessibilityRole(.image)
    syncVoiceGlowPalette()
    applyPromptForegroundAppearance()
    onContentSizeChange?()
  }

  private func syncVoiceGlowPalette() {
    let palette = selectedAgentImage.mascotPaletteID
      .flatMap(MascotPalette.palette(withID:))
      ?? MascotPalette.face(for: agentForNewPrompt)
    voiceGlow.apply(palette: palette)
    if let look = selectedAgentImage.mascotLook { listeningFace.apply(look: look) }
    listeningWords.colors = VoiceEdgeGlowLayout.rayColors(from: palette)
  }

  /// `CADisplayLink` retains its target, so a spring in flight when the view is
  /// torn down would keep itself and its clock alive.
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil {
      surfaceMotion.settle()
    }
  }

  func cancelAllAnimationsAndSettle() {
    endDrip()
    surfaceMotion.settle()
    layer?.removeAllAnimations()
    layer?.opacity = 1
    layer?.transform = CATransform3DIdentity
    promptCapsule.layer?.removeAllAnimations()
    promptCapsule.layer?.transform = CATransform3DIdentity
    promptCapsule.alphaValue = 1
    promptHost.layer?.removeAllAnimations()
    promptForeground.layer?.removeAllAnimations()
    resultsCapsule.layer?.removeAllAnimations()
    resultsCapsule.layer?.transform = CATransform3DIdentity
    resultsForeground.layer?.removeAllAnimations()
    previewCapsule.layer?.removeAllAnimations()
    previewCapsule.layer?.transform = CATransform3DIdentity
    previewForeground.layer?.removeAllAnimations()
    field.layer?.removeAllAnimations()
    hintLabel.layer?.removeAllAnimations()
    hintLabel.layer?.filters = nil
    selectedAgentImage.layer?.removeAllAnimations()
    selectedAgentImage.layer?.filters = nil
    field.alphaValue = 1
    hintLabel.alphaValue = 1
    applyPromptForegroundAppearance()
  }

  func prepareForPresentation(resumingChat: Bool = false) {
    letRecallGo()
    dismissSelectionBar()
    mentionPicker.reset()
    commandPicker.reset()
    actionPalette.close()
    commandList = nil
    if !resumingChat { picker.forgetReturn() }
    surfaceReady = false
    pendingConversationID = UUID()
    if !resumingChat {
      if mode == .search { field.clearPrompt() }
      mode = .prompt
      collapseResults(animated: false)
      leaveAddressing(animated: false)
    }
    syncPromptHeight()
    resetAgentChoice()
    setComposerKeyTarget(.text)
    if !resumingChat { renderPromptMark(animated: false) }
    field.alphaValue = 1
    hintLabel.alphaValue = 1
    selectedAgentImage.alphaValue = 1
  }

  func prepareCapsuleForEntrance() {
  }

  private func applyPromptForegroundAppearance() {
    selectedAgentImage.alphaValue = 1
    selectedAgentImage.contentTintColor = Self.promptIconTintColor
    field.textColor = Self.promptTypingTextColor
    field.insertionPointColor = Self.promptTypingTextColor
    field.typingAttributes = field.defaultTypingAttributes
  }

  func setSessions(
    _ items: [BolttyAISessionItem],
    transcripts: [UUID: ConversationTranscript] = [:]
  ) {
    picker.update(items, transcripts: transcripts)
    if isResultsExpanded { presentResults() }
  }

  var resultsStackForTesting: ResultsListView { resultsStack }
  var historyTabsForTesting: HistoryPageStripView { historyTabs }
  var folderHeadersForTesting: [AgentHistorySectionHeaderView] {
    resultsStack.subviews.compactMap { $0 as? AgentHistorySectionHeaderView }.filter(\.isFolder)
  }
  func collapseAllFoldersForTesting() {
    picker.setAllFolders(collapsed: true)
    presentResults()
  }
  var historyHeadingsForTesting: [String] {
    resultsStack.arrangedSubviews.compactMap {
      ($0 as? AgentHistorySectionHeaderView)?.title
    }
  }

  func expandResultsForTesting() {
    expandResults()
  }

  private func expandResults() {
    onWillShowSessions?()
    picker.open(query: mode == .search ? field.searchQuery : nil)
    presentResults()
  }

  var isShowingSessions: Bool { isResultsExpanded && !showsNoAgentsState }

  /// Full geometry until the fade is over: zeroing the height crushes the still-opaque card for a
  /// frame.
  private func collapseResults(animated: Bool = true) {
    picker.close()
    shownRows = []
    shownSections = []
    discardResultRows()
    releaseResultsHeight()
    needsLayout = true
    layoutSubtreeIfNeeded()
    if animated { revealSurfaceContent() }
  }

  private func releaseResultsHeight() {
    resultsCapsule.isHidden = true
    resultsHeightConstraint.constant = 0
    resultsTopConstraint.constant = 0
    anchorErrorLabel()
    onContentSizeChange?()
  }

  func enterAddressing(_ preview: BolttyAISessionPreview) {
    setComposerKeyTarget(.text)
    if preview.id == pendingConversationID { pendingConversationID = UUID() }
    picker.enteredChat(preview.id)

    if mode != .prompt {
      if mode == .search {
        field.setDraft(PromptDraft(field.searchQuery))
      }
      mode = .prompt
      applyModeChrome()
    }
    collapseResults(animated: false)
    addressedPreview = preview
    letQuestionNoticeGo(unless: preview.question)
    syncModelChip()
    letStopPendingGo()
    stopIsAvailable = preview.isBusy && preview.canStop
    applyStopAffordance(preview)
    syncHandOverNote(preview)
    syncSendButton()
    showPreview(animated: true)
    needsLayout = true
    layoutSubtreeIfNeeded()
    previewCard.apply(preview)
    previewCard.resumeAnimations()
    syncRegionChatFace(preview)
    render(
      agent: preview.agent,
      conversationID: preview.id,
      emotion: MascotEmotion(reportedState: preview.state),
      animated: true
    )
    hintLabel.stringValue = chatPlaceholder(for: preview)
    hintLabel.isHidden = !field.isEmptyPrompt
    needsLayout = true
    layoutSubtreeIfNeeded()
    syncPromptExpansion()
    syncPromptHeight()
  }

  func updateAddressing(_ preview: BolttyAISessionPreview) {
    guard addressedPreview?.id == preview.id else { return }
    let changed = preview != addressedPreview
    hintLabel.stringValue = chatPlaceholder(for: preview)
    if let line = BolttyAIAnnouncement.forTransition(from: addressedPreview, to: preview) {
      announce(line)
    }
    addressedPreview = preview
    letQuestionNoticeGo(unless: preview.question)
    if preview.question != nil { letRecallGo() }
    syncModelChip()
    if !preview.isBusy { letStopPendingGo() }
    stopIsAvailable = preview.isBusy && preview.canStop
    applyStopAffordance(preview)
    syncHandOverNote(preview)
    syncSendButton()
    previewCard.apply(preview)
    syncRegionChatFace(preview)
    render(
      agent: preview.agent,
      conversationID: preview.id,
      emotion: MascotEmotion(reportedState: preview.state),
      animated: false
    )
    guard changed else { return }
    previewBandHeight = reservedTranscriptHeight
    needsLayout = true
    layoutSubtreeIfNeeded()
    onContentSizeChange?()
  }

  private var reservedTranscriptHeight: CGFloat {
    max(0, chatSurfaceSize.height - chatComposerBand)
  }

  private var isOpenChat: Bool { surfaceState.isOpenChat }

  private var promptSurfaceWidth: CGFloat {
    isDraftExpanded && !asksAboutRegion
      ? AgentPaletteMetrics.promptGrownWidth : AgentPaletteMetrics.promptSize.width
  }

  private var isHistoryOpen: Bool { surfaceState.isHistoryOpen }

  private var surfaceTopInset: CGFloat {
    topReserve + AgentPaletteMetrics.lockedTopGap
  }

  private var chatSurfaceWidth: CGFloat {
    if regionChat != nil { return AgentPaletteMetrics.regionChatSize.width }
    guard bounds.width > 1 else { return surfaceSizes.chat.width }
    return min(surfaceSizes.chat.width,
               max(1, bounds.width - AgentPaletteMetrics.safeAreaX * 2))
  }

  private var historySurfaceWidth: CGFloat {
    guard bounds.width > 1 else { return surfaceSizes.history.width }
    return min(surfaceSizes.history.width,
               max(1, bounds.width - AgentPaletteMetrics.safeAreaX * 2))
  }

  private var chatSurfaceSize: CGSize {
    let room = bounds.height - surfaceTopInset - AgentPaletteMetrics.safeAreaY
    let wanted = regionChat != nil ? AgentPaletteMetrics.regionChatSize.height : surfaceSizes.chat.height
    return CGSize(
      width: chatSurfaceWidth,
      height: max(1, min(wanted, room))
    )
  }

  private var historySurfaceHeight: CGFloat {
    let room = bounds.height - surfaceTopInset - AgentPaletteMetrics.safeAreaY
    return max(1, min(surfaceSizes.history.height, room))
  }

  func leaveAddressing(animated: Bool) {
    guard let left = addressedPreview?.id else {
      hidePreview(animated: false)
      return
    }
    letRecallGo()
    endFind()
    heldSelection = nil
    addressedPreview = nil
    syncModelChip()
    onLeaveAddressing?(left)
    stopIsAvailable = false
    letStopPendingGo()
    hidePreview(animated: animated)
    if mode == .prompt {
      renderPromptMark(animated: false)
    }
    syncPromptExpansion()
    syncPromptHeight()
  }

  private func showPreview(animated: Bool) {
    previewTopConstraint.constant = AgentPaletteMetrics.previewTopSpacing
    previewBandHeight = addressedPreview == nil ? 0 : reservedTranscriptHeight
    anchorErrorLabel()
    onContentSizeChange?()

    if previewCard.superview == nil {
      previewCard.onClose = { [weak self] in self?.goBack() }
      previewCard.onAction = { [weak self] in self?.onChatAction?($0) }
      previewCard.onPlanStepChosen = { [weak self] _ in
        guard let self, let preview = self.addressedPreview else { return }
        self.hintLabel.stringValue = self.chatPlaceholder(for: preview)
      }
      previewCard.onStepOpened = { [weak self] _ in
        guard let self, let preview = self.addressedPreview else { return }
        self.hintLabel.stringValue = self.chatPlaceholder(for: preview)
      }
      previewCard.onQuoteStep = { [weak self] words in self?.quoteInComposer(words) }
      previewCard.chatMenu = { [weak self] id in self?.chatMenu?(id) }
      previewCard.onRenameEnded = { [weak self] in _ = self?.focusField() }
      previewCard.repeatMenu = { [weak self] in self?.repeatMenu?($0) }
      previewCard.onOffersLatestChange = { [weak self] offers in
        self?.offersLatest = offers
        self?.syncDirectoryChipVisibility()
      }
      previewCard.onRecover = { [weak self] text in
        guard let self else { return }
        var draft = self.currentDraft
        if !draft.isEffectivelyEmpty { draft.append(text: "\n") }
        draft.append(text: text)
        self.setChatDraft(draft)
        self.onDraftChange?()
        _ = self.focusField()
      }
      previewCard.onUseFile = { [weak self] url in
        guard let self else { return }
        let draft = self.currentDraft
        let kind = PromptAttachmentKind.resolve(for: url)
        let quote = PromptAttachment.quote(fromSentFile: url, label: draft.nextGeneratedLabel(for: .quote))
        self.applyIngest(.attachments([
          quote ?? PromptAttachment.file(url, label: draft.nextGeneratedLabel(for: kind)),
        ]))
        self.onDraftChange?()
        _ = self.focusField()
      }
      previewCard.onCancelQueued = { [weak self] prompt in
        guard let self, let id = self.addressedPreview?.id else { return }
        var draft = self.currentDraft
        draft.append(self.onCancelQueuedPrompt?(id) ?? PromptDraft(prompt))
        self.setChatDraft(draft)
        self.onDraftChange?()
        _ = self.focusField()
      }
      previewCard.onChoose = { [weak self] in self?.letQuestionNoticeGo(unless: nil) }
      previewCard.onAnswer = { [weak self] question, answers in
        guard let self, let id = self.addressedPreview?.id else { return }
        guard self.onAnswerQuestion != nil else { return self.settleCardAnswer() }
        let typed = self.field.draft.typedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let words = question.planWordsOption, answers == [words.value], !typed.isEmpty {
          self.onAnswerQuestion?(id, question, question.refusing(with: typed))
          return
        }
        guard let answer = question.answer(choosing: answers) else { return self.settleCardAnswer() }
        self.onAnswerQuestion?(id, question, answer)
      }
      previewForeground.addSubview(previewCard)
      NSLayoutConstraint.activate([
        previewCard.leadingAnchor.constraint(equalTo: previewForeground.leadingAnchor),
        previewCard.trailingAnchor.constraint(equalTo: previewForeground.trailingAnchor),
        previewCard.topAnchor.constraint(equalTo: previewForeground.topAnchor),
        previewCard.bottomAnchor.constraint(equalTo: previewForeground.bottomAnchor),
      ])
    }
    let isAppearing = previewCapsule.isHidden || previewCapsule.alphaValue < 1
    previewCapsule.isHidden = false
    guard animated, isAppearing else {
      previewCapsule.alphaValue = 1
      return
    }
    revealSurfaceContent()
  }

  private func hidePreview(animated: Bool) {
    releasePreviewHeight()
    needsLayout = true
    layoutSubtreeIfNeeded()
    if animated { revealSurfaceContent() }
  }

  private func releasePreviewHeight() {
    previewCard.removeFromSuperview()
    previewCapsule.isHidden = true
    previewCapsule.alphaValue = 0
    previewBandHeight = 0
    previewTopConstraint.constant = 0
    anchorErrorLabel()
    onContentSizeChange?()
  }

  private func refreshResults(keepingSelection: Bool) {
    picker.search(mode == .search ? field.searchQuery : nil, keepingSelection: keepingSelection)
    presentResults()
  }

  private func presentResults() {
    let contentChanged = picker.rows != shownRows || picker.sections != shownSections
      || picker.rows.isEmpty || shownHistoryPage != shownPage
    shownHistoryPage = shownPage
    shownRows = picker.rows
    shownSections = picker.sections
    historyTabs.setVisible(showsHistoryChrome)
    setResultsOverlap(showsHistoryChrome ? AgentPaletteMetrics.historyTabOverlap : 0)
    setHistoryFootVisible(mode == .picking)
    if showsHistoryChrome {
      historyTabs.apply(page: picker.page, badge: picker.nowBadge, animated: true)
    }

    if showInstallHintsIfNeeded() {
    } else if contentChanged {
      syncResultRows()
      if mode == .picking {
        renderAddressee()
      }
    } else {
      for row in rowsByConversation.values { row.setShowsFace(rowsShowFaces) }
      applySelectionHighlight(animated: false)
      scrollSelectedResultVisible()
    }

    let isAppearing = resultsCapsule.isHidden || resultsCapsule.alphaValue < 1

    resultsHeightConstraint.constant = measuredResultsCardHeight()
    resultsTopConstraint.constant = AgentPaletteMetrics.resultsTopSpacing
    anchorErrorLabel()
    onContentSizeChange?()

    resultsCapsule.isHidden = false

    guard isAppearing else { return }
    needsLayout = true
    layoutSubtreeIfNeeded()
    scrollSelectedResultVisible()
    revealSurfaceContent()
  }

  func layoutForPresentation() {
    needsLayout = true
    layoutSubtreeIfNeeded()
  }

  private static let targetSwapBlurFilterName = "bolttyTargetSwapBlur"
  private static let targetSwapBlurKey = "targetSwapBlur"

  func setInstallHints(_ agents: [AgentId], areInstalled: Bool = false) {
    showsNoAgentsState = !agents.isEmpty
    noAgentsAreInstalled = areInstalled
  }

  func revealInstallHintsIfNeeded() {
    guard showsNoAgentsState, mode == .prompt, field.isEmptyPrompt else { return }
    picker.open()
    presentResults()
  }

  func setCatalogScanning(_ scanning: Bool) {
    if scanning, agentForNewPrompt == nil, field.isEmptyPrompt, mode == .prompt {
      hintLabel.stringValue = String(localized: "Looking for agents…")
      hintLabel.isHidden = false
      selectedAgentImage.showMascot(
        conversationID: pendingConversationID,
        emotion: .thinking,
        look: MascotLook.face(for: nil)
      )
    } else if !scanning, agentForNewPrompt == nil, mode == .prompt {
      refreshMascotEmotion()
    }
  }

  private func measuredResultsCardHeight() -> CGFloat {
    max(0, historySurfaceHeight - (mode == .search ? promptCapsuleHeightConstraint.constant : 0))
  }

  func setListedAgents(_ agents: [AgentId]) {
    guard picker.setListed(agents) else { return }
    syncHistoryNewChat()
    syncHistoryLimits()
    if isResultsExpanded { presentResults() }
  }

  private func selectHistoryPage(_ page: HistoryPage) {
    guard picker.choose(page: page) else { return }
    showChosenTab()
  }

  private func stepHistoryTab(by delta: Int) {
    guard picker.stepPage(by: delta, pointer: pointerLocation) else { return }
    setResultHoverQuiet(true)
    showChosenTab()
    announce(picker.page.title)
  }

  private func showChosenTab() {
    syncBackdropPalette()
    syncHistoryLimits()
    resultsScroll.contentView.setBoundsOrigin(.zero)
    resultsScroll.reflectScrolledClipView(resultsScroll.contentView)
    presentResults()
  }

  private func showInstallHintsIfNeeded() -> Bool {
    guard showsNoAgentsState, mode == .prompt, field.isEmptyPrompt else {
      return false
    }
    isShowingInstallHints = true
    discardResultRows()
    picker.showNothing()
    shownRows = []
    let card = BolttyAINoAgentsView(areInstalled: noAgentsAreInstalled)
    card.onOpenSettings = { [weak self] in self?.onOpenSettings?() }
    resultsStack.addArrangedSubview(card)
    return true
  }

  private func discardResultRows() {
    resultsStack.removeAllArrangedSubviews()
    resultLines = []
    resultLineIndexByRow = []
    rowsByConversation = [:]
    headersByDay = [:]
    nowCards = [:]
    automationViews = [:]
  }

  private var shownPage: HistoryPage { showsHistoryChrome ? picker.page : .chats }

  private var rowsShowFaces: Bool {
    showsHistoryChrome && (activeHistoryAgent == nil || picker.page != .chats)
  }

  private var resultLineWidth: CGFloat {
    let width = resultsStack.bounds.width - resultsStack.edgeInsets.left - resultsStack.edgeInsets.right
    return width > 0 ? width : AgentPaletteMetrics.historySurfaceMinimumSize.width
  }

  private func setResultLines(_ lines: [ResultLine], rowLines: [Int] = []) {
    resultLines = lines
    resultLineIndexByRow = rowLines
    resultsStack.setLines(lines.map(\.listLine)) { [weak self] index in
      self?.resultLineView(at: index) ?? NSView()
    }
  }

  private func syncResultRows() {
    isShowingInstallHints = false
    if shownPage == .automations { return syncAutomationLines() }

    guard !shownRows.isEmpty || shownSections.contains(where: \.collapsed) else {
      if shownPage == .now {
        setResultLines([.message(String(
          localized: "history.now.empty", defaultValue: "Nothing needs you right now.",
          comment: "The Now page with nothing waiting, working or unread"))])
        return
      }
      discardResultRows()
      resultsStack.addArrangedSubview(
        (showsHistoryChrome ? activeHistoryAgent : nil)
          .map(BolttyAIEmptyResultsView.init(emptyHistoryFor:))
          ?? BolttyAIEmptyResultsView(query: resultsQuery, agent: agentForNewPrompt)
      )
      return
    }

    let live = Set(picker.all.map(\.id)).union(shownRows.map(\.id))
    for (id, row) in rowsByConversation where !live.contains(id) {
      row.removeFromSuperview()
      rowsByConversation.removeValue(forKey: id)
    }
    for (id, card) in nowCards where !live.contains(id) {
      card.removeFromSuperview()
      nowCards.removeValue(forKey: id)
    }
    let liveDays = Set(shownSections.map(\.id))
    for (day, header) in headersByDay where !liveDays.contains(day) {
      header.removeFromSuperview()
      headersByDay.removeValue(forKey: day)
    }
    firstWaitingID = shownPage == .now ? shownRows.first(where: NowFeed.waits)?.id : nil

    var lines: [ResultLine] = []
    var rowLines: [Int] = []
    lines.reserveCapacity(shownRows.count + shownSections.count)
    rowLines.reserveCapacity(shownRows.count)
    let width = resultLineWidth
    func appendRow(_ item: BolttyAISessionItem) {
      rowLines.append(lines.count)
      if shownPage == .now, NowFeed.waits(item) {
        let question = questionForSession?(item.id)
        lines.append(.nowCard(item, question: question,
                              height: HistoryNowCardView.height(for: question, width: width)))
      } else {
        lines.append(.row(item))
      }
    }
    if shownSections.isEmpty {
      shownRows.forEach(appendRow)
    } else {
      for section in shownSections {
        let followsRows: Bool = switch lines.last {
        case .none, .heading: false
        default: true
        }
        lines.append(.heading(section, followsRows: followsRows))
        section.items.forEach(appendRow)
      }
    }
    setResultLines(lines, rowLines: rowLines)

    scrollSelectedResultVisible()
    syncResultRowHover()
  }

  private func syncAutomationLines() {
    let rows = automationRowsProvider?() ?? []
    let names = Set(rows.map(\.name))
    let offered = AutomationSuggestion.all.filter { !names.contains($0.name) }
    var lines: [ResultLine] = []
    if rows.isEmpty {
      lines.append(.message(String(
        localized: "history.automations.empty", defaultValue: "Nothing repeats yet.",
        comment: "The Automations page with no automation")))
    } else {
      lines.append(.heading(AgentHistory.Section(
        id: "automations.scheduled",
        title: String(localized: "history.automations.scheduled", defaultValue: "Scheduled",
                      comment: "Heading over the automations on the Automations page"),
        items: []), followsRows: false))
      lines += rows.map { ResultLine.automation($0) }
    }
    if !offered.isEmpty {
      lines.append(.heading(AgentHistory.Section(
        id: "automations.suggestions",
        title: String(localized: "history.automations.suggestions", defaultValue: "Suggestions",
                      comment: "Heading over ready-made automations on the Automations page"),
        items: []), followsRows: true))
      lines += offered.map { ResultLine.suggestion($0) }
    }
    let live = Set(rows.map(\.id))
    for (id, view) in automationViews where !live.contains(id) {
      view.removeFromSuperview()
      automationViews.removeValue(forKey: id)
    }
    setResultLines(lines)
  }

  var onNewChatInFolder: ((String) -> Void)?

  private func startNewChat(in folder: String) {
    guard startNewChatFromKeyboard() else { return }
    onNewChatInFolder?(folder)
  }

  func toggleFolder(_ id: String) {
    picker.toggleFolder(id)
    presentResults()
  }

  private func sortList(folders: AgentHistory.FolderOrder, chats: AgentHistory.ChatOrder) {
    UserDefaults.standard.set(folders.rawValue, forKey: Self.folderOrderKey)
    UserDefaults.standard.set(chats.rawValue, forKey: Self.chatOrderKey)
    picker.sort(folders: folders, chats: chats)
    presentResults()
  }

  private func resultLineView(at index: Int) -> NSView {
    switch resultLines[index] {
    case .heading(let section, let followsRows):
      if let header = headersByDay[section.id] {
        header.apply(section, followsRows: followsRows)
        return header
      }
      let header = AgentHistorySectionHeaderView(section: section, followsRows: followsRows)
      header.onToggle = { [weak self] id in self?.toggleFolder(id) }
      header.onToggleAll = { [weak self] collapse in
        guard let self else { return }
        picker.setAllFolders(collapsed: collapse)
        presentResults()
      }
      header.onNewChat = { [weak self] folder in self?.startNewChat(in: folder) }
      header.onHover = { [weak self] id in
        guard let self else { return }
        let changed = self.picker.hoverFolder(id, pointer: self.pointerLocation)
        self.setResultHoverQuiet(self.picker.hoverIsQuiet)
        if changed { self.applySelectionHighlight(animated: true) }
      }
      header.sortOrder = { [weak self] in
        guard let self else { return (.mostChats, .recent) }
        return (self.picker.folderOrder, self.picker.chatOrder)
      }
      header.onSort = { [weak self] folders, chats in self?.sortList(folders: folders, chats: chats) }
      header.isCoveredAt = { [weak self] point in
        guard let self else { return false }
        return self.isUnderHistoryTabs(point) || self.isOnHistoryFoot(point)
      }
      header.isChosen = picker.selectedFolder == section.id
      header.hoverIsQuiet = picker.hoverIsQuiet
      headersByDay[section.id] = header
      return header
    case .row(let item):
      let row: BolttyAISessionRowView
      if let existing = rowsByConversation[item.id] {
        if existing.item != item { existing.apply(item: item) }
        row = existing
      } else {
        row = BolttyAISessionRowView(item: item)
        rowsByConversation[item.id] = row
      }
      bindSessionRowActions(row)
      row.setShowsFace(rowsShowFaces)
      row.setStep(shownPage == .now && item.state == .running ? item.subtitle : nil)
      row.setHighlighted(item.id == selectedResultID, animated: false)
      return row
    case .nowCard(let item, let question, _):
      if let card = nowCards[item.id], card.item == item, card.question == question { return card }
      nowCards[item.id]?.removeFromSuperview()
      let card = HistoryNowCardView(item: item, question: question, takesCommandReturn: item.id == firstWaitingID)
      card.onOpen = { [weak self] in self?.openResult(withID: item.id) }
      card.onAnswer = { [weak self] answer in
        guard let self, let question else { return }
        self.onAnswerFromList?(item.id, question, answer)
      }
      nowCards[item.id] = card
      return card
    case .automation(let row):
      let view: HistoryAutomationRowView
      if let existing = automationViews[row.id] {
        if existing.row != row { existing.apply(row: row) }
        view = existing
      } else {
        view = HistoryAutomationRowView(row: row)
        automationViews[row.id] = view
      }
      view.onToggle = { [weak self] isOn in self?.onAutomationToggle?(row.id, isOn) }
      view.onOpen = { [weak self] in
        if let chat = row.latestChat { self?.onOpenSession?(chat) }
      }
      view.onContextMenu = { [weak self, weak view] event in
        guard let self, let view, let chat = row.latestChat else { return }
        self.onSessionContextMenu?(chat, event, view)
      }
      return view
    case .suggestion(let suggestion):
      let view = HistorySuggestionRowView(suggestion: suggestion)
      view.onStart = { [weak self] in self?.onStartSuggestion?(suggestion) }
      return view
    case .message(let text):
      return HistoryPageMessageView(text)
    }
  }

  private var selectedResultID: UUID? { picker.selectedID }

  private func syncResultRowHover() {
    guard let window else { return }
    resultsScroll.layoutSubtreeIfNeeded()
    let point = window.convertPoint(fromScreen: pointerLocation)
    let uncovered: NSPoint? = isUnderHistoryTabs(point) || isOnHistoryFoot(point) ? nil : point
    for row in rowsByConversation.values {
      row.syncHover(pointerInWindow: uncovered)
    }
    for header in headersByDay.values {
      header.syncHover(pointerInWindow: uncovered)
    }
  }

  private func isUnderHistoryTabs(_ pointInWindow: NSPoint) -> Bool {
    guard resultsOverlap > 0, !historyTabs.isHidden else { return false }
    return historyTabs.bounds.contains(historyTabs.convert(pointInWindow, from: nil))
  }

  private func isOnHistoryFoot(_ pointInWindow: NSPoint) -> Bool {
    guard showsHistoryFoot else { return false }
    return [historyNewChatButton, historySettingsButton, historyLimits, undoDeleteButton].contains {
      $0.bounds.contains($0.convert(pointInWindow, from: nil))
    }
  }

  private func setHistoryFootVisible(_ visible: Bool) {
    syncHistoryNewChat()
    guard visible != showsHistoryFoot else { return }
    historyNewChatButton.isHidden = !visible
    historySettingsButton.isHidden = !visible
    undoDeleteButton.isHidden = !visible || onUndoDelete == nil
    syncHistoryLimits()
    var insets = resultsStack.edgeInsets
    insets.bottom = AgentPaletteMetrics.resultsVerticalInset
      + (visible ? AgentPaletteMetrics.historyFootHeight : 0)
    resultsStack.edgeInsets = insets
    updateResultsTopEdge()
  }

  func syncHistoryLimits() {
    let agent = activeHistoryAgent ?? HistoryLimitsReading.shown(
      among: [plannedAgent].compactMap { $0 } + newChatOrder.filter { listedAgents.contains($0) },
      usage: { usageForAgent?($0) })
    let everyone: [(agent: AgentId, usage: AgentUsage)] = activeHistoryAgent != nil ? []
      : listedAgents.compactMap { listed in usageForAgent?(listed).map { (listed, $0) } }
    historyLimits.apply(agent.flatMap { usageForAgent?($0) }, agent: agent, everyone: everyone)
    historyLimits.isHidden = !showsHistoryFoot || !historyLimits.hasReading || !undoDeleteButton.isHidden
  }

  func showUndoDelete(_ undo: @escaping () -> Void) {
    onUndoDelete = undo
    let limitsWereShown = !historyLimits.isHidden
    undoDeleteButton.isHidden = !showsHistoryFoot
    syncHistoryLimits()
    if !undoDeleteButton.isHidden {
      MotionPreferences.fadeIn(undoDeleteButton, over: Motion.standard)
      if limitsWereShown, historyLimits.isHidden { MotionPreferences.fadeAway(historyLimits, over: Motion.standard) }
    }
    NSAccessibility.post(
      element: undoDeleteButton, notification: .announcementRequested,
      userInfo: [.announcement: String(localized: "Chat moved to the Trash")])
  }

  func hideUndoDelete(fading: Bool = false) {
    onUndoDelete = nil
    let pillWasShown = !undoDeleteButton.isHidden
    undoDeleteButton.isHidden = true
    syncHistoryLimits()
    guard fading, pillWasShown else { return }
    MotionPreferences.fadeAway(undoDeleteButton, over: Motion.standard)
    if !historyLimits.isHidden { MotionPreferences.fadeIn(historyLimits, over: Motion.standard) }
  }


  @objc private func undoDelete() { onUndoDelete?() }


  private func syncHistoryNewChat() {
    let button = historyNewChatButton.button
    if let agent = activeHistoryAgent {
      button.isEnabled = agentChoices.contains(agent)
      button.toolTip = button.isEnabled
        ? String(localized: "New Chat with \(agent.displayName)") : String(localized: "\(agent.displayName) isn't ready")
    } else {
      button.isEnabled = !agentChoices.isEmpty
      button.toolTip = String(localized: "New Chat")
    }
    button.helpShortcut = button.isEnabled ? PanelChord.newChat.display : nil
  }

  @objc private func startNewChatFromHistory() {
    _ = startNewChatFromKeyboard()
  }

  private func startNewChatFromKeyboard() -> Bool {
    guard mode == .picking, addressedPreview == nil, historyNewChatButton.button.isEnabled
    else { return false }
    let agent = activeHistoryAgent
    chosenAgent = agent == plannedAgent ? nil : agent
    closeSwitcher()
    selectedAgentImage.pokeMascot()
    if let agent { announce(agent.displayName) }
    onAgentChoiceChange?()
    _ = focusField()
    return true
  }

  @objc private func openSettingsFromHistory() { onOpenSettings?() }

  private func setResultsOverlap(_ overlap: CGFloat) {
    guard overlap != resultsOverlap else { return }
    resultsOverlap = overlap
    resultsScrollTop.constant = -overlap
    var insets = resultsStack.edgeInsets
    insets.top = AgentPaletteMetrics.resultsVerticalInset + overlap
    resultsStack.edgeInsets = insets
    updateResultsTopEdge()
  }

  private func updateResultsTopEdge() {
    let height = resultsScroll.bounds.height
    guard height > 0 else { return }
    let overlap = min(resultsOverlap, height)
    let flipped = resultsScroll.layer?.isGeometryFlipped ?? resultsScroll.isFlipped
    let gone = overlap * 0.25
    var stops: [(y: CGFloat, alpha: CGFloat)] = overlap > 0
      ? ScrollEdgeFade.ramp(from: gone, to: overlap, alpha: 0, 1)
      : [(0, 1)]
    if overlap > 0 { stops.insert((0, 0), at: 0) }
    if showsHistoryFoot {
      let whole = max(
        stops.last?.y ?? 0,
        height - AgentPaletteMetrics.historyFootDiscInset - AgentPaletteMetrics.previewCloseDiameter * 1.5
          - AgentPaletteMetrics.previewScrollEdgeSoftness
      )
      let gone = min(height, max(whole, height - AgentPaletteMetrics.historyFootDiscInset
        - AgentPaletteMetrics.previewCloseDiameter / 2))
      stops += ScrollEdgeFade.ramp(from: whole, to: gone, alpha: 1, 0)
      if gone < height { stops.append((height, 0)) }
    } else {
      stops.append((height, 1))
    }

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    resultsTopEdge.startPoint = CGPoint(x: 0.5, y: flipped ? 0 : 1)
    resultsTopEdge.endPoint = CGPoint(x: 0.5, y: flipped ? 1 : 0)
    resultsTopEdge.frame = resultsScroll.bounds
    resultsTopEdge.colors = stops.map { NSColor.black.withAlphaComponent($0.alpha).cgColor }
    resultsTopEdge.locations = stops.map { NSNumber(value: Double(min(1, max(0, $0.y / height)))) }
    CATransaction.commit()
  }

  private func bindSessionRowActions(_ row: BolttyAISessionRowView) {
    let id = row.item.id
    row.onActivate = { [weak self] in
      self?.selectResult(withID: id)
    }
    row.onHover = { [weak self] in
      self?.hoverMoved(to: id)
    }
    row.onContextMenu = { [weak self, weak row] event in
      guard let self, let row else { return }
      self.onSessionContextMenu?(id, event, row)
    }
    row.hoverIsQuiet = picker.hoverIsQuiet
    row.isCoveredAt = { [weak self] point in
      guard let self else { return false }
      return self.isUnderHistoryTabs(point) || self.isOnHistoryFoot(point)
    }
  }

  private func hoverMoved(to conversationID: UUID) {
    let changed = picker.hover(conversationID, pointer: pointerLocation)
    setResultHoverQuiet(picker.hoverIsQuiet)
    if changed { applySelectionHighlight(animated: true) }
  }

  private func applySelectionHighlight(animated: Bool) {
    let selected = selectedResultID
    for row in rowsByConversation.values {
      row.setHighlighted(row.item.id == selected, animated: animated)
    }
    for (id, header) in headersByDay {
      header.isChosen = picker.selectedFolder == id
    }
    if mode == .picking {
      renderAddressee()
    }
  }

  private func renderAddressee() {
    guard let item = picker.selected else {
      renderPromptMark(animated: false)
      hintLabel.isHidden = !field.isEmptyPrompt
      return
    }
    render(agent: item.agent, conversationID: item.id, emotion: .focused, animated: false)
    selectedAgentImage.toolTip = String(localized: "Message \(item.title)")
    hintLabel.stringValue = String(localized: "Message this chat")
    hintLabel.isHidden = !field.isEmptyPrompt
  }

  private func moveResultSelection(by delta: Int) {
    showHighlight(picker.move(by: delta, pointer: pointerLocation))
  }

  private var resultRowsPerPage: Int {
    let foot = showsHistoryFoot ? AgentPaletteMetrics.historyFootHeight : 0
    let clear = resultsScroll.contentView.bounds.height - resultsOverlap - foot
      - 2 * AgentPaletteMetrics.resultsVerticalInset
    return max(1, Int(clear / AgentPaletteMetrics.resultsRowHeight))
  }

  private func highlightResult(at index: Int) {
    showHighlight(picker.highlight(at: index, pointer: pointerLocation))
  }

  private func showHighlight(_ item: BolttyAISessionItem?) {
    guard let item else { return }
    showHighlight(.chat(item.id), title: item.title)
  }

  private func showHighlight(_ stop: ChatPicker.Stop?) {
    switch stop {
    case nil: return
    case let .chat(id):
      showHighlight(stop, title: picker.rows.first { $0.id == id }?.title ?? "")
    case let .folder(id):
      showHighlight(stop, title: picker.sections.first { $0.id == id }?.title ?? "")
    }
  }

  private func showHighlight(_ stop: ChatPicker.Stop?, title: String) {
    setResultHoverQuiet(true)
    applySelectionHighlight(animated: false)
    scrollSelectedResultVisible()
    announce(title)
  }

  private func setResultHoverQuiet(_ quiet: Bool) {
    for row in rowsByConversation.values { row.hoverIsQuiet = quiet }
    for header in headersByDay.values { header.hoverIsQuiet = quiet }
  }

  private func scrollSelectedResultVisible() {
    let line: Int
    if let folder = picker.selectedFolder {
      guard let found = resultLines.firstIndex(where: {
        if case let .heading(section, _) = $0 { return section.id == folder }
        return false
      }) else { return }
      line = found
    } else {
      guard let selectedResultIndex = picker.selectedIndex,
            resultLineIndexByRow.indices.contains(selectedResultIndex) else { return }
      line = resultLineIndexByRow[selectedResultIndex]
    }
    let clipView = resultsScroll.contentView
    resultsScroll.layoutSubtreeIfNeeded()

    let rowFrame = resultsStack.frameOfLine(at: line)
    var head = rowFrame
    if line > 0, case .heading = resultLines[line - 1] {
      head = resultsStack.frameOfLine(at: line - 1)
    }
    let visible = clipView.bounds
    guard visible.height > 0 else { return }

    let inset = AgentPaletteMetrics.resultsVerticalInset
    let foot = showsHistoryFoot ? AgentPaletteMetrics.historyFootHeight : 0
    let top = max(0, head.minY - inset - resultsOverlap)
    let bottom = rowFrame.maxY + inset + foot - visible.height
    var origin = visible.origin
    if visible.minY > top {
      origin.y = top
    } else if visible.minY < bottom {
      origin.y = min(top, bottom)
    } else {
      return
    }

    clipView.setBoundsOrigin(origin)
    resultsScroll.reflectScrolledClipView(clipView)
  }

  func openResult(withID id: UUID) {
    selectResult(withID: id)
  }

  func renameResult(withID id: UUID) {
    if addressedSessionID != id { selectResult(withID: id) }
    DispatchQueue.main.async { [weak self] in
      guard let self, self.addressedSessionID == id else { return }
      self.previewCard.beginRenaming()
    }
  }

  func showSessionMenu(_ menu: NSMenu, with event: NSEvent, for row: NSView) {
    menu.appearance = NSAppearance(named: .darkAqua)
    NSMenu.popUpContextMenu(menu, with: event, for: row)
  }

  private func selectResult(withID id: UUID) {
    guard picker.rows.contains(where: { $0.id == id }) else { return }
    onOpenSession?(id)
  }

  private func confirmSelectionOrSubmit() {
    guard !isVoiceProcessing else { return }
    if isVoiceListening {
      onVoiceConfirm?()
      return
    }
    if let addressedPreview {
      if let question = previewCard.pendingQuestion {
        guard field.draft.attachments.isEmpty else {
          refuse(String(localized: "Answer this question with text or one of its options."), about: question)
          return
        }
        let typed = field.draft.typedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty, question.allowsCustom {
          onAnswerQuestion?(addressedPreview.id, question, .choices([typed]))
          return
        }
        if !typed.isEmpty, question.takesWordsAsRefusal {
          onAnswerQuestion?(addressedPreview.id, question, question.refusing(with: typed))
          return
        }
        if !typed.isEmpty, question.kind == .plan {
          onSubmit?(field.draft)
          return
        }
        if typed.isEmpty, previewCard.confirmOptions() { return }
        refuse(
          typed.isEmpty ? String(localized: "Choose at least one option.") : String(localized: "Choose one of the offered options."),
          about: question)
        return
      }
      onSubmit?(field.draft)
      return
    }
    guard mode != .prompt else {
      onSubmit?(field.draft)
      return
    }
    if let folder = picker.selectedFolder, mode != .search {
      toggleFolder(folder)
      return
    }
    guard let selected = picker.selectedID else {
      if mode == .search {
        let query = field.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty { onSubmit?(PromptDraft(query)) }
        return
      }
      if mode == .picking {
        onSubmit?(field.draft)
      }
      return
    }
    selectResult(withID: selected)
  }

  func confirmCurrentDraft() {
    confirmSelectionOrSubmit()
  }

  func openSwitcher() {
    guard mode == .prompt else { return }
    mentionPicker.reset()
    commandPicker.reset()
    actionPalette.close()
    setComposerKeyTarget(.text)
    leaveAddressing(animated: false)
    mode = .picking
    expandResults()
    applyModeChrome()
  }

  func closeSwitcher() {
    if mode == .search {
      field.setDraft(PromptDraft(field.searchQuery))
    }
    mode = .prompt
    applyModeChrome()
    collapseResults()
  }

  private func applyModeChrome() {
    switch mode {
    case .search:
      selectedAgentImage.showMascot(
        conversationID: pendingConversationID,
        emotion: .focused,
        look: MascotLook.face(for: agentForNewPrompt)
      )
      selectedAgentImage.setAccessibilityLabel(String(localized: "Search chats"))
      selectedAgentImage.toolTip = String(localized: "Searching chats")
      hintLabel.stringValue = String(localized: "Search chats")
    case .picking:
      renderAddressee()
    case .prompt:
      renderPromptMark(animated: false)
    }
    hintLabel.isHidden = !field.isEmptyPrompt
    applyPromptForegroundAppearance()
    syncTrailingHint()
  }

  func setAgentChoices(_ agents: [AgentId], planned: AgentId?, order: [AgentId] = []) {
    guard agents != agentChoices || planned != plannedAgent || order != newChatOrder else { return }
    let changed = agents != agentChoices
    agentChoices = agents
    plannedAgent = planned
    newChatOrder = order
    syncHistoryLimits()
    if let chosen = chosenAgent, !agents.contains(chosen) { chosenAgent = nil }
    syncHistoryNewChat()
    if changed, isResultsExpanded { refreshResults(keepingSelection: true) }
    if mode == .prompt, addressedPreview == nil {
      renderPromptMark(animated: false)
    }
    syncTrailingHint()
  }

  func chooseAgent(_ agent: AgentId) {
    guard agentChoices.contains(agent) else { return }
    let chosen = agent == plannedAgent ? nil : agent
    guard chosen != chosenAgent else { return }
    chosenAgent = chosen
    if mode == .prompt, addressedPreview == nil {
      renderPromptMark(animated: true)
    }
    onAgentChoiceChange?()
    syncTrailingHint()
  }

  func holdAgent(_ agent: AgentId) {
    guard agentChoices.contains(agent), chosenAgent != agent else { return }
    chosenAgent = agent
    if mode == .prompt, addressedPreview == nil {
      renderPromptMark(animated: true)
    }
    onAgentChoiceChange?()
    syncTrailingHint()
  }

  func resetAgentChoice() {
    guard chosenAgent != nil else { return }
    chosenAgent = nil
    if mode == .prompt, addressedPreview == nil {
      renderPromptMark(animated: false)
    }
    onAgentChoiceChange?()
  }

  @discardableResult
  private func cycleAgent(by delta: Int) -> Bool {
    guard mode == .prompt, addressedPreview == nil,
          let next = agentChoice(movingFrom: agentForNewPrompt, by: delta)
    else { return false }
    chosenAgent = next == plannedAgent ? nil : next
    renderPromptMark(animated: true)
    selectedAgentImage.pokeMascot()
    announce(next.displayName)
    onAgentChoiceChange?()
    return true
  }

  private func agentChoice(movingFrom agent: AgentId?, by delta: Int) -> AgentId? {
    guard agentChoices.count > 1 else { return nil }
    let count = agentChoices.count
    let current = agent.flatMap(agentChoices.firstIndex(of:)) ?? (delta > 0 ? -1 : 0)
    return agentChoices[((current + delta) % count + count) % count]
  }

  private enum ComposerKeyTarget: Equatable {
    case text
    case folder
    case branch
    case microphone
  }

  private var composerKeyTarget: ComposerKeyTarget = .text

  private var isFirstScreen: Bool { surfaceState.isFirstScreen }

  private var composerKeyStops: [ComposerKeyTarget] {
    var stops: [ComposerKeyTarget] = [.text]
    if !directoryChip.isHidden { stops.append(.folder) }
    if !branchChip.isHidden { stops.append(.branch) }
    if !micButton.isHidden, micButton.isEnabled { stops.append(.microphone) }
    return stops
  }

  private func cycleComposerKey() {
    let stops = composerKeyStops
    let index = stops.firstIndex(of: composerKeyTarget) ?? 0
    setComposerKeyTarget(stops[(index + 1) % stops.count])
  }

  private func setComposerKeyTarget(_ target: ComposerKeyTarget) {
    let resolved: ComposerKeyTarget = switch target {
    case .folder where directoryChip.isHidden: .text
    case .branch where branchChip.isHidden: .text
    case .microphone where micButton.isHidden || !micButton.isEnabled: .text
    default: target
    }
    guard resolved != composerKeyTarget else { return }
    composerKeyTarget = resolved
    directoryChip.isKeyboardTarget = resolved == .folder
    branchChip.isKeyboardTarget = resolved == .branch
    micButton.isKeyboardTarget = resolved == .microphone
    field.suppressesCaret = resolved != .text
    switch resolved {
    case .folder:
      announce(directoryChip.accessibilityLabel() ?? String(localized: "Working folder"))
    case .branch:
      announce(branchChip.accessibilityLabel() ?? String(localized: "Git branch"))
    case .microphone:
      announce(String(localized: "Dictate prompt"))
    case .text:
      break
    }
  }

  private func activateComposerKeyTarget() {
    switch composerKeyTarget {
    case .text:
      break
    case .folder:
      directoryChip.performClick(nil)
    case .branch:
      branchChip.performClick(nil)
    case .microphone:
      micButton.performClick(nil)
    }
  }

  private func suggestionWidth() -> CGFloat? {
    if addressedPreview == nil, mode != .prompt {
      return min(AgentPaletteMetrics.actionListWidth, surfaceFrame.width - AgentPaletteMetrics.shellContentInset * 2)
    }
    let width = addressedPreview != nil ? promptHost.frame.width : surfaceFrame.width
    return width > 0 ? width : nil
  }

  private func suggestionFrame(height: CGFloat) -> NSRect? {
    let gap = AgentPaletteMetrics.mentionGap
    if addressedPreview != nil {
      let composer = promptHost.convert(promptHost.bounds, to: self)
      guard composer.width > 0 else { return nil }
      let y = isFlipped ? composer.minY - gap - height : composer.maxY + gap
      return NSRect(x: composer.minX, y: y, width: composer.width, height: height)
    }
    let shell = surfaceFrame
    guard shell.width > 0 else { return nil }
    if mode != .prompt, let width = suggestionWidth() {
      let foot = AgentPaletteMetrics.historyFootHeight
      let y = isFlipped ? shell.maxY - foot - height : shell.minY + foot
      return NSRect(x: shell.midX - width / 2, y: y, width: width, height: height)
    }
    let y = isFlipped ? shell.maxY + gap : shell.minY - gap - height
    return NSRect(x: shell.minX, y: y, width: shell.width, height: height)
  }

  private func pressChatChord(_ chord: ChatChord) -> Bool {
    guard regionChat == nil, !asksInRegion, !dictatesInChat, finding == nil else { return false }
    let id = addressedPreview?.id ?? (mode != .prompt || isHistoryOpen ? selectedResultID : nil)
    return onChatChord?(chord, id) ?? false
  }

  func leaveChatForList() {
    guard addressedPreview != nil, regionChat == nil else { return }
    leaveAddressing(animated: true)
    openSwitcher()
    _ = focusField()
  }

  func press(_ chord: ComposerChord) -> Bool { pressComposerChord(chord) }

  func findFromActions() -> Bool { beginFind() }

  var isShowingList: Bool { mode != .prompt }

  var composerOffers: Set<ComposerChord> {
    guard mode == .prompt, !asksInRegion, !dictatesInChat else { return [] }
    var offered: Set<ComposerChord> = []
    if !micButton.isHidden, micButton.isEnabled { offered.insert(.dictate) }
    if !directoryChip.isHidden { offered.insert(.folder) }
    if !attachRestDisc.isHidden, attachRestDisc.button.isEnabled { offered.insert(.attach) }
    if !modelChipButton.isHidden, modelChipButton.isEnabled { offered.insert(.model) }
    return offered
  }

  func beginMention() {
    guard mode == .prompt, focusField() else { return }
    let text = field.string as NSString
    let caret = field.selectedRange().location
    let before = caret > 0 && caret <= text.length ? text.substring(with: NSRange(location: caret - 1, length: 1)) : " "
    let mark = before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "@" : " @"
    field.insertText(mark, replacementRange: field.selectedRange())
  }

  func newChatFromActions() {
    if mode != .prompt {
      _ = startNewChatFromKeyboard()
      return
    }
    if addressedPreview != nil { leaveAddressing(animated: true) }
    _ = focusField()
  }

  private func pressComposerChord(_ chord: ComposerChord) -> Bool {
    guard mode == .prompt else { return false }
    if asksInRegion || dictatesInChat, chord != .dictate { return true }
    let button: NSButton = switch chord {
    case .dictate: micButton
    case .folder: directoryChip
    case .attach: attachRestDisc.button
    case .model: modelChipButton
    }
    if chord == .attach, !attachRestDisc.isHidden, attachRestDisc.button.isEnabled {
      onChooseAttachments?()
      return true
    }
    let standing = switch chord {
    case .dictate: !micButton.isHidden
    case .folder: !directoryChip.isHidden
    case .attach: !attachRestDisc.isHidden
    case .model: !modelChipButton.isHidden
    }
    guard standing, button.isEnabled else { return false }
    button.performClick(nil)
    return true
  }

  func syncTrailingHint() {
    field.trailingHint = trailingHintKeys
  }

  private var trailingHintKeys: [PromptKeyHint] {
    if let words = finding?.find.words { return [PromptKeyHint(words: words, key: "")] }
    guard mode == .prompt, !isVoiceListening, !asksInRegion, !field.isEmptyPrompt else { return [] }
    guard !mentionPicker.isOpen, !commandPicker.isOpen else { return [] }
    if let preview = addressedPreview {
      if let question = previewCard.pendingQuestion, question.takesWordsAsRefusal, draftHasWords {
        return [PromptKeyHint(words: question.refusalWords, key: "↵")]
      }
      guard preview.isBusy, previewCard.pendingQuestion == nil else { return [] }
      return [PromptKeyHint(words: String(localized: "Queue"), key: "↵")]
    }
    guard let agent = agentForNewPrompt else { return [] }
    return [PromptKeyHint(words: String(localized: "Ask \(agent.shortDisplayName)"), key: "↵")]
  }

  var trailingHintForTesting: [String] { field.trailingHint.map { "\($0.words) \($0.key)" } }

  @objc func pokePromptMark() {
    selectedAgentImage.pokeMascot()
  }

  private func announce(_ message: String) {
    NSAccessibility.post(
      element: field,
      notification: .announcementRequested,
      userInfo: [.announcement: message]
    )
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    asksInRegion ? [] : .copy
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard !asksInRegion else { return false }
    applyIngest(PasteboardIngest.read(sender.draggingPasteboard, into: field.draft))
    return true
  }

  static func promptPlaceholder(chosen: AgentId?, planned: AgentId?) -> String {
    guard let agent = chosen ?? planned else { return String(localized: "Describe a task or ask") }
    if teachesLists {
      return String(
        localized: "Ask \(agent.shortDisplayName), @ for files, / for skills",
        comment: "The first screen's empty prompt, the first few times")
    }
    return String(localized: "Ask \(agent.displayName)")
  }

  private func renderPromptMark(animated: Bool) {
    if animated { beginTargetSwap() }
    defer {
      syncTrailingHint()
      syncSelectionOverlay()
    }

    hintLabel.stringValue = Self.promptPlaceholder(chosen: chosenAgent, planned: plannedAgent)
    selectedAgentImage.showMascot(
      conversationID: pendingConversationID,
      emotion: isVoiceListening ? .listening : .curious,
      look: MascotLook.face(for: agentForNewPrompt)
    )
    selectedAgentImage.setAccessibilityLabel(
      agentForNewPrompt.map { String(localized: "Boltty AI — \($0.displayName)") } ?? "Boltty AI"
    )
    selectedAgentImage.toolTip = agentForNewPrompt.map { String(localized: "Asking \($0.displayName)") }
      ?? String(localized: "No agent yet")
    selectedAgentImage.helpRows = agentChoices.count > 1
      ? [PaletteHelpRow(title: String(localized: "Another Agent"), shortcut: "⇧⇥")] : []
    syncVoiceGlowPalette()
    applyPromptForegroundAppearance()
  }

  private func refreshMascotEmotion(overriding emotion: MascotEmotion? = nil) {
    if let preview = addressedPreview {
      render(
        agent: preview.agent,
        conversationID: preview.id,
        emotion: emotion ?? MascotEmotion(reportedState: preview.state),
        animated: false
      )
    } else if mode == .search {
      selectedAgentImage.showMascot(
        conversationID: pendingConversationID,
        emotion: emotion ?? .focused,
        look: MascotLook.face(for: agentForNewPrompt)
      )
    } else {
      selectedAgentImage.showMascot(
        conversationID: pendingConversationID,
        emotion: emotion ?? (isVoiceListening ? .listening : .curious),
        look: MascotLook.face(for: agentForNewPrompt)
      )
    }
    syncVoiceGlowPalette()
  }

  private func beginTargetSwap() {
    guard !MotionPreferences.reduceMotion, let layer = selectedAgentImage.layer else { return }

    let crossfade = CATransition()
    crossfade.type = .fade
    crossfade.duration = AgentPaletteMetrics.targetSwapFadeDuration
    layer.add(crossfade, forKey: kCATransition)

    guard let blur = CIFilter(name: "CIGaussianBlur") else { return }
    blur.name = Self.targetSwapBlurFilterName
    blur.setValue(0, forKey: kCIInputRadiusKey)
    layer.filters = [blur]

    let resolve = CABasicAnimation(keyPath: "filters.\(Self.targetSwapBlurFilterName).inputRadius")
    resolve.fromValue = AgentPaletteMetrics.targetSwapBlurRadius
    resolve.toValue = 0
    resolve.duration = AgentPaletteMetrics.targetSwapBlurDuration
    resolve.timingFunction = Motion.standardCurve
    resolve.preferringHighFrameRate()

    CATransaction.begin()
    CATransaction.setCompletionBlock { [weak layer] in
      MainActor.assumeIsolated {
        guard layer?.animation(forKey: Self.targetSwapBlurKey) == nil else { return }
        layer?.filters = nil
      }
    }
    layer.add(resolve, forKey: Self.targetSwapBlurKey)
    CATransaction.commit()
  }

  private func setup() {
    wantsLayer = true
    layer?.masksToBounds = false

    field.delegate = self
    field.onPaste = { [weak self] forcePlainText in
      self?.handlePaste(forcePlainText: forcePlainText)
    }
    field.onPanelChord = { [weak self] chord in
      guard let self else { return false }
      return switch chord {
      case .stop: stopFromKeyboard()
      case .steer: submitSteeringFromKeyboard()
      case .newChat: startNewChatFromKeyboard()
      case .find: beginFind()
      case .showWork: previewCard.toggleLiveWork()
      }
    }
    previewCard.onFindCountChange = { [weak self] count in self?.findCountChanged(count) }
    field.onComposerChord = { [weak self] in self?.pressComposerChord($0) ?? false }
    field.onChatChord = { [weak self] in self?.pressChatChord($0) ?? false }
    field.onMouseDown = { [weak self] in self?.setComposerKeyTarget(.text) }
    field.onAttachmentsChange = { [weak self] animated in
      guard let self else { return }
      self.attachmentStrip.show(self.field.attachments, animated: animated)
    }
    attachmentStrip.onRemove = { [weak self] id in
      guard let self else { return }
      self.field.removeAttachment(id: id)
      _ = self.focusField()
    }
    attachmentStrip.onOpen = { attachment, card in
      guard let url = try? PromptAttachmentStore.shared.fileURL(for: attachment) else { return }
      FileQuickLookStore.shared.show(url: url, from: card)
    }
    registerForDraggedTypes([.fileURL, .png, .tiff, .string])
    let agentClick = NSClickGestureRecognizer(
      target: self,
      action: #selector(pokePromptMark)
    )
    selectedAgentImage.addGestureRecognizer(agentClick)
    promptScroll.setContentHuggingPriority(.defaultLow, for: .horizontal)
    promptScroll.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    selectedAgentImage.translatesAutoresizingMaskIntoConstraints = false
    selectedAgentImage.imageScaling = .scaleProportionallyDown
    selectedAgentImage.contentTintColor = Self.promptIconTintColor
    selectedAgentImage.alphaValue = 1
    selectedAgentImage.wantsLayer = true
    selectedAgentImage.setContentHuggingPriority(.required, for: .horizontal)
    selectedAgentImage.setContentHuggingPriority(.required, for: .vertical)

    promptForeground.translatesAutoresizingMaskIntoConstraints = false
    promptForeground.wantsLayer = true
    promptForeground.addSubview(selectedAgentImage)
    promptForeground.addSubview(promptScroll)

    configureMicButton()
    trailingControls.orientation = .horizontal
    trailingControls.alignment = .centerY
    trailingControls.spacing = AgentPaletteMetrics.restingControlsSpacing
    trailingControls.translatesAutoresizingMaskIntoConstraints = false
    trailingControls.detachesHiddenViews = false
    sendSlot.translatesAutoresizingMaskIntoConstraints = false
    sendSlot.addSubview(sendButton)
    sendButton.button.target = self
    sendButton.button.action = #selector(sendButtonPressed)
    sendButton.button.setAccessibilityIdentifier("boltty.ask.send")
    NSLayoutConstraint.activate([
      sendSlotWidth,
      sendSlot.heightAnchor.constraint(equalTo: sendButton.heightAnchor),
      sendButton.centerXAnchor.constraint(equalTo: sendSlot.centerXAnchor),
      sendButton.centerYAnchor.constraint(equalTo: sendSlot.centerYAnchor),
    ])
    sendButton.isHidden = true
    directorySlot.translatesAutoresizingMaskIntoConstraints = false
    directorySlot.addSubview(directoryChip)
    NSLayoutConstraint.activate([
      directorySlotWidth,
      directorySlot.heightAnchor.constraint(equalTo: directoryChip.heightAnchor),
      directoryChip.centerXAnchor.constraint(equalTo: directorySlot.centerXAnchor),
      directoryChip.centerYAnchor.constraint(equalTo: directorySlot.centerYAnchor),
    ])
    branchSlot.translatesAutoresizingMaskIntoConstraints = false
    branchSlot.addSubview(branchChip)
    NSLayoutConstraint.activate([
      branchSlotWidth,
      branchSlot.heightAnchor.constraint(equalTo: branchChip.heightAnchor),
      branchChip.centerXAnchor.constraint(equalTo: branchSlot.centerXAnchor),
      branchChip.centerYAnchor.constraint(equalTo: branchSlot.centerYAnchor),
    ])
    modelChipSlot.translatesAutoresizingMaskIntoConstraints = false
    modelChipSlot.addSubview(modelChipButton)
    modelChipButton.target = self
    modelChipButton.action = #selector(modelChipPressed)
    modelChipButton.setAccessibilityIdentifier("boltty.ask.model")
    modelChipButton.helpShortcut = ComposerChord.model.display
    modelChipButton.isHidden = true
    NSLayoutConstraint.activate([
      modelChipWidth,
      modelChipSlot.heightAnchor.constraint(equalToConstant: ComposerControlGroup.target),
      modelChipButton.leadingAnchor.constraint(equalTo: modelChipSlot.leadingAnchor),
      modelChipButton.trailingAnchor.constraint(equalTo: modelChipSlot.trailingAnchor),
      modelChipButton.topAnchor.constraint(equalTo: modelChipSlot.topAnchor),
      modelChipButton.bottomAnchor.constraint(equalTo: modelChipSlot.bottomAnchor),
    ])
    repeatChipSlot.translatesAutoresizingMaskIntoConstraints = false
    repeatChipSlot.addSubview(repeatChipButton)
    repeatChipButton.target = self
    repeatChipButton.action = #selector(repeatChipPressed)
    repeatChipButton.setAccessibilityIdentifier("boltty.ask.repeat")
    repeatChipButton.isHidden = true
    NSLayoutConstraint.activate([
      repeatChipWidth,
      repeatChipSlot.heightAnchor.constraint(equalToConstant: ComposerControlGroup.target),
      repeatChipButton.leadingAnchor.constraint(equalTo: repeatChipSlot.leadingAnchor),
      repeatChipButton.trailingAnchor.constraint(equalTo: repeatChipSlot.trailingAnchor),
      repeatChipButton.topAnchor.constraint(equalTo: repeatChipSlot.topAnchor),
      repeatChipButton.bottomAnchor.constraint(equalTo: repeatChipSlot.bottomAnchor),
    ])
    trailingControls.setViews([repeatChipSlot, planRing, directorySlot, branchSlot, micButton, sendSlot], in: .leading)
    ComposerControlGroup.style(planRing)
    ComposerControlGroup.style(directoryChip)
    ComposerControlGroup.style(branchChip)
    ComposerControlGroup.style(attachRestDisc.button)
    ComposerControlGroup.style(modelChipButton)
    ComposerControlGroup.style(repeatChipButton)
    repeatChipButton.wantsLayer = true
    repeatChipButton.restingBackground = AgentPaletteMetrics.folderChipFill
    repeatChipButton.hoverBackground = AgentPaletteMetrics.folderChipFill
    repeatChipButton.layer?.backgroundColor = AgentPaletteMetrics.folderChipFill.cgColor
    repeatChipButton.cornerRadius = AgentPaletteMetrics.folderChipCornerRadius(chat: true)
    modelChipButton.wantsLayer = true
    modelChipButton.restingBackground = AgentPaletteMetrics.folderChipFill
    modelChipButton.hoverBackground = AgentPaletteMetrics.folderChipFill
    modelChipButton.layer?.backgroundColor = AgentPaletteMetrics.folderChipFill.cgColor
    modelChipButton.cornerRadius = AgentPaletteMetrics.folderChipCornerRadius(chat: true)
    ComposerControlGroup.styleSendDisc(sendButton.button)
    recordingControls.translatesAutoresizingMaskIntoConstraints = false
    recordingControls.isHidden = true
    recordingControls.alphaValue = 0
    recordingControls.onCancel = { [weak self] in self?.onVoiceCancel?() }
    recordingControls.onConfirm = { [weak self] in self?.onVoiceConfirm?() }
    recordingHoverSensor.translatesAutoresizingMaskIntoConstraints = false
    recordingHoverSensor.onHoverChange = { [weak self] hovering in
      self?.setRecordingControlsRevealed(hovering, animated: true)
    }
    promptForeground.addSubview(trailingControls)
    leadingControls.orientation = .horizontal
    leadingControls.alignment = .centerY
    leadingControls.spacing = AgentPaletteMetrics.restingControlsSpacing
    leadingControls.translatesAutoresizingMaskIntoConstraints = false
    leadingControls.detachesHiddenViews = false
    leadingControls.setViews([attachRestSlot, modelChipSlot], in: .leading)
    promptForeground.addSubview(leadingControls)
    NSLayoutConstraint.activate([
      leadingControls.leadingAnchor.constraint(
        equalTo: promptForeground.leadingAnchor,
        constant: AgentPaletteMetrics.chatComposerControlsTrailingInset),
      leadingControls.centerYAnchor.constraint(equalTo: trailingControls.centerYAnchor),
      leadingControls.trailingAnchor.constraint(
        lessThanOrEqualTo: trailingControls.leadingAnchor,
        constant: -ComposerControlGroup.gap),
    ])
    promptForeground.addSubview(recordingHoverSensor)
    promptForeground.addSubview(recordingControls)
    chatDictation.translatesAutoresizingMaskIntoConstraints = false
    chatDictation.isHidden = true
    chatDictation.alphaValue = 0
    chatDictation.onCancel = { [weak self] in self?.onVoiceCancel?() }
    chatDictation.onStop = { [weak self] in self?.micButtonPressed() }
    promptForeground.addSubview(chatDictation)
    NSLayoutConstraint.activate([
      chatDictation.leadingAnchor.constraint(equalTo: leadingControls.leadingAnchor),
      chatDictation.trailingAnchor.constraint(
        equalTo: sendSlot.leadingAnchor, constant: -ComposerControlGroup.sendGap),
      chatDictation.centerYAnchor.constraint(equalTo: trailingControls.centerYAnchor),
    ])

    hintLabel.stringValue = String(localized: "Describe a task or ask")
    hintLabel.font = PromptTextView.promptFont
    hintLabel.textColor = AgentPaletteMetrics.chatComposerPlaceholderInk
    hintLabel.translatesAutoresizingMaskIntoConstraints = false
    hintLabel.wantsLayer = true
    hintLabel.setContentHuggingPriority(.required, for: .horizontal)
    hintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    hintLabel.isHidden = false
    promptForeground.addSubview(hintLabel)

    NSLayoutConstraint.activate([
      selectedAgentImage.centerXAnchor.constraint(
        equalTo: promptForeground.leadingAnchor,
        constant: AgentPaletteMetrics.promptLeadingInset + AgentPaletteMetrics.iconSize / 2
      ),
      selectedAgentImage.centerYAnchor.constraint(
        equalTo: promptForeground.topAnchor,
        constant: AgentPaletteMetrics.promptSize.height / 2
      ),
      selectedAgentImage.widthAnchor.constraint(
        equalToConstant: AgentPaletteMetrics.promptMarkHitSize
      ),
      selectedAgentImage.heightAnchor.constraint(
        equalToConstant: AgentPaletteMetrics.promptMarkHitSize
      ),

      editorLeading,
      promptScrollHeightConstraint,

      micWidth,
      micHeight,

      hintLabel.leadingAnchor.constraint(equalTo: promptScroll.leadingAnchor),
      hintBaseline,
      hintLabel.trailingAnchor.constraint(
        lessThanOrEqualTo: trailingControls.leadingAnchor,
        constant: -AgentPaletteMetrics.promptMicTextSpacing
      ),
      controlsTrailing,
      controlsTop,
      recordingControls.trailingAnchor.constraint(
        equalTo: trailingControls.trailingAnchor,
        constant: AgentPaletteMetrics.voiceControlsPadding
      ),
      recordingControls.centerYAnchor.constraint(equalTo: trailingControls.centerYAnchor),
      recordingHoverSensor.leadingAnchor.constraint(equalTo: recordingControls.leadingAnchor),
      recordingHoverSensor.trailingAnchor.constraint(equalTo: recordingControls.trailingAnchor),
      recordingHoverSensor.topAnchor.constraint(equalTo: recordingControls.topAnchor),
      recordingHoverSensor.bottomAnchor.constraint(equalTo: recordingControls.bottomAnchor),
    ])

    inlineControlConstraints = [
      promptScroll.centerYAnchor.constraint(equalTo: promptForeground.centerYAnchor),
    ]
    expandedPromptConstraints = [expandedPromptTop]
    NSLayoutConstraint.activate(inlineControlConstraints + [editorTrailing, editorClearOfControls])

    applyPromptForegroundAppearance()
    applyMicAppearance()
    field.onContentHeightChange = { [weak self] in
      guard let self else { return }
      guard !self.isPerformingLayout else {
        self.schedulePromptRemeasure()
        return
      }
      self.syncPromptExpansion()
      self.syncPromptHeight()
      self.refreshPromptEdgeFades()
    }
    // The wrap width settles after the scroll view tiles; never change constraints inside that
    // pass.
    field.onWrapWidthChange = { [weak self] in
      guard let self else { return }
      if self.updatePromptHeights() { self.refreshPromptEdgeFades() }
      // TextKit can finish after `setFrameSize` returns, so measure once more outside that pass.
      self.schedulePromptRemeasure()
    }
    promptScroll.contentView.postsBoundsChangedNotifications = true
    promptScroll.contentView.postsFrameChangedNotifications = true
    for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
      viewObservers.keep(NotificationCenter.default.addObserver(
        forName: name, object: promptScroll.contentView, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.refreshPromptEdgeFades()
          self?.field.syncTrailingHintView()
          self?.field.syncCaret()
        }
      })
    }

    resultsStack.edgeInsets = NSEdgeInsets(
      top: AgentPaletteMetrics.resultsVerticalInset,
      left: 0,
      bottom: AgentPaletteMetrics.resultsVerticalInset,
      right: 0
    )
    resultsStack.translatesAutoresizingMaskIntoConstraints = false

    resultsScroll.drawsBackground = false
    resultsScroll.hasVerticalScroller = true
    resultsScroll.hasHorizontalScroller = false
    resultsScroll.autohidesScrollers = true
    resultsScroll.borderType = .noBorder
    resultsScroll.scrollerStyle = .overlay
    resultsScroll.verticalScroller = PaletteInvisibleScroller()
    resultsScroll.scrollerStyle = .overlay
    resultsScroll.documentView = resultsStack
    resultsScroll.translatesAutoresizingMaskIntoConstraints = false
    resultsScroll.contentView.postsBoundsChangedNotifications = true
    viewObservers.keep(NotificationCenter.default.addObserver(
      forName: NSView.boundsDidChangeNotification,
      object: resultsScroll.contentView,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        self?.syncResultRowHover()
        self?.syncScrollIndicator()
      }
    })
    observeScrollIndicator(of: resultsScroll)
    observeScrollIndicator(of: previewCard.transcriptScroll)

    resultsScrollTop = resultsScroll.topAnchor.constraint(equalTo: historyTabs.bottomAnchor)
    resultsForeground.translatesAutoresizingMaskIntoConstraints = false
    resultsForeground.wantsLayer = true
    resultsForeground.layer?.backgroundColor = NSColor.clear.cgColor
    resultsForeground.addSubview(resultsScroll)
    resultsForeground.addSubview(historyTabs)
    resultsForeground.readsFirst = [historyTabs]
    resultsScroll.wantsLayer = true
    resultsScroll.layer?.mask = resultsTopEdge
    resultsScroll.postsFrameChangedNotifications = true
    viewObservers.keep(NotificationCenter.default.addObserver(
      forName: NSView.frameDidChangeNotification,
      object: resultsScroll,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        self?.updateResultsTopEdge()
      }
    })
    historyTabs.onSelect = { [weak self] page in
      self?.selectHistoryPage(page)
    }
    let footInset = AgentPaletteMetrics.historyFootDiscInset
    for (disc, action, id) in [
      (historyNewChatButton, #selector(startNewChatFromHistory), "boltty.ask.history.newChat"),
      (historySettingsButton, #selector(openSettingsFromHistory), "boltty.ask.history.settings"),
    ] {
      disc.button.target = self
      disc.button.action = action
      disc.setAccessibilityIdentifier(id)
      disc.isHidden = true
      resultsForeground.addSubview(disc)
    }
    historySettingsButton.button.toolTip = String(localized: "Settings")
    historyLimits.setAccessibilityIdentifier("boltty.ask.history.limits")
    historyLimits.isHidden = true
    resultsForeground.addSubview(historyLimits)
    undoDeleteButton.button.height = AgentPaletteMetrics.previewCloseDiameter
    undoDeleteButton.button.target = self
    undoDeleteButton.button.action = #selector(undoDelete)
    undoDeleteButton.setAccessibilityIdentifier("boltty.ask.history.undoDelete")
    undoDeleteButton.isHidden = true
    resultsForeground.addSubview(undoDeleteButton)
    NSLayoutConstraint.activate([
      historyLimits.centerXAnchor.constraint(equalTo: resultsForeground.centerXAnchor),
      historyLimits.bottomAnchor.constraint(
        equalTo: resultsForeground.bottomAnchor, constant: -footInset),
      undoDeleteButton.centerXAnchor.constraint(equalTo: resultsForeground.centerXAnchor),
      undoDeleteButton.bottomAnchor.constraint(
        equalTo: resultsForeground.bottomAnchor, constant: -footInset),
    ])
    NSLayoutConstraint.activate([
      historyNewChatButton.trailingAnchor.constraint(
        equalTo: resultsForeground.trailingAnchor, constant: -footInset),
      historyNewChatButton.bottomAnchor.constraint(
        equalTo: resultsForeground.bottomAnchor, constant: -footInset),
      historySettingsButton.leadingAnchor.constraint(
        equalTo: resultsForeground.leadingAnchor, constant: footInset),
      historySettingsButton.bottomAnchor.constraint(
        equalTo: resultsForeground.bottomAnchor, constant: -footInset),
    ])
    NSLayoutConstraint.activate([
      historyTabs.leadingAnchor.constraint(equalTo: resultsForeground.leadingAnchor),
      historyTabs.trailingAnchor.constraint(equalTo: resultsForeground.trailingAnchor),
      historyTabs.topAnchor.constraint(equalTo: resultsForeground.topAnchor),
      resultsScroll.leadingAnchor.constraint(equalTo: resultsForeground.leadingAnchor),
      resultsScroll.trailingAnchor.constraint(equalTo: resultsForeground.trailingAnchor),
      resultsScrollTop,
      resultsScroll.bottomAnchor.constraint(equalTo: resultsForeground.bottomAnchor),
      resultsStack.leadingAnchor.constraint(equalTo: resultsScroll.contentView.leadingAnchor),
      resultsStack.trailingAnchor.constraint(equalTo: resultsScroll.contentView.trailingAnchor),
      resultsStack.topAnchor.constraint(equalTo: resultsScroll.contentView.topAnchor),
      resultsStack.widthAnchor.constraint(equalTo: resultsScroll.contentView.widthAnchor),
    ])

    notice.isHidden = true
    notice.setAccessibilityIdentifier("boltty.ask.notice")

    directoryChip.onChoose = { [weak self] in self?.onWorkingDirectoryMenu?() }
    directoryChip.helpShortcut = ComposerChord.folder.display
    branchChip.onChoose = { [weak self] in self?.onBranchMenu?() }
    planRing.onCompact = { [weak self] in self?.onCompact?() }
    directoryChip.isHidden = true
    branchChip.isHidden = true
    latestPill.button.target = self
    latestPill.button.action = #selector(scrollTranscriptToLatest)
    latestPill.setAccessibilityIdentifier("boltty.ask.chat.latest")
    latestPill.isHidden = true

    routingLabel.font = roundedAppFont(size: AgentPaletteMetrics.promptNoteFontSize)
    routingLabel.textColor = PaletteInk.secondary
    routingLabel.lineBreakMode = .byTruncatingTail
    routingLabel.translatesAutoresizingMaskIntoConstraints = false
    routingButton.button.target = self
    routingButton.button.action = #selector(openSettingsFromRouting)
    routingButton.button.setAccessibilityIdentifier("boltty.ask.routing.openSettings")
    routingButton.setContentHuggingPriority(.required, for: .horizontal)
    routingRow.orientation = .horizontal
    routingRow.alignment = .centerY
    routingRow.spacing = 8
    routingRow.translatesAutoresizingMaskIntoConstraints = false
    routingRow.setViews([routingLabel, routingButton], in: .leading)
    routingRow.edgeInsets = NSEdgeInsets(top: 4, left: 12, bottom: 4, right: 4)
    routingRow.wantsLayer = true
    PaletteHelpBackdrop.install(in: routingRow)
    routingRow.isHidden = true

    bottomBar.orientation = .vertical
    bottomBar.alignment = .leading
    bottomBar.spacing = AgentPaletteMetrics.errorTopSpacing
    bottomBar.translatesAutoresizingMaskIntoConstraints = false
    bottomBar.setViews([routingRow], in: .leading)

    promptCapsule.translatesAutoresizingMaskIntoConstraints = false
    promptCapsule.wantsLayer = true
    promptCapsule.layer?.masksToBounds = false
    promptHost.translatesAutoresizingMaskIntoConstraints = false
    resultsCapsule.translatesAutoresizingMaskIntoConstraints = false
    resultsCapsule.wantsLayer = true
    resultsCapsule.layer?.masksToBounds = false
    resultsCapsule.isHidden = true
    resultsForeground.setAccessibilityIdentifier("boltty.ask.sessions")

    previewCapsule.translatesAutoresizingMaskIntoConstraints = false
    previewCapsule.wantsLayer = true
    previewCapsule.layer?.masksToBounds = false
    previewForeground.translatesAutoresizingMaskIntoConstraints = false
    previewForeground.wantsLayer = true
    previewForeground.layer?.backgroundColor = NSColor.clear.cgColor
    previewCapsule.isHidden = true
    previewForeground.layer?.cornerRadius = 0
    previewForeground.layer?.masksToBounds = true
    applyFloatingShadow(
      to: promptCapsule,
      corner: PaletteCorner(radius: AgentPaletteMetrics.cornerRadius, curve: .continuous)
    )

    promptCapsule.addSubview(promptHost)
    promptCapsule.addSubview(promptForeground)
    attachmentStrip.translatesAutoresizingMaskIntoConstraints = false
    attachmentStrip.isHidden = true
    promptCapsule.addSubview(attachmentStrip)
    promptHost.layer?.zPosition = 0
    promptForeground.layer?.zPosition = 10
    attachmentStrip.layer?.zPosition = 10
    resultsCapsule.addSubview(resultsForeground)
    resultsForeground.layer?.zPosition = 10
    previewCapsule.addSubview(previewForeground)
    previewForeground.layer?.zPosition = 10
    surface.translatesAutoresizingMaskIntoConstraints = true
    surface.wantsLayer = true
    surfaceContainer.wantsLayer = true
    surfaceContainer.addSubview(surface)
    screenOutlines.frame = bounds
    screenOutlines.autoresizingMask = [.width, .height]
    addSubview(screenOutlines)
    voiceGlow.translatesAutoresizingMaskIntoConstraints = true
    addSubview(voiceGlow)
    addSubview(surfaceContainer)
    addSubview(backdrop)
    listeningWordsHost.translatesAutoresizingMaskIntoConstraints = true
    listeningWordsHost.wantsLayer = true
    listeningWordsHost.layer?.masksToBounds = true
    listeningWordsHost.alphaValue = 0
    listeningWords.translatesAutoresizingMaskIntoConstraints = true
    listeningWords.alphaValue = 0
    listeningFace.emotion = .listening
    listeningFace.isHidden = true
    listeningWordsHost.addSubview(listeningWords)
    listeningWordsHost.addSubview(listeningFace)
    addSubview(listeningWordsHost)
    scrollIndicator.translatesAutoresizingMaskIntoConstraints = true
    scrollIndicator.autoresizingMask = [.width, .height]
    addSubview(previewCapsule)
    regionChatFace.isHidden = true
    regionChatFace.emotion = .curious
    addSubview(regionChatFace)
    addSubview(promptCapsule)
    addSubview(resultsCapsule)
    addSubview(bottomBar)
    addSubview(latestPill)
    NSLayoutConstraint.activate(latestPillConstraints)
    addSubview(notice)
    NSLayoutConstraint.activate([noticeCenterX, noticeTopToPrompt])

    errorTopToResultsConstraint.isActive = false
    errorTopToPreviewConstraint.isActive = false

    NSLayoutConstraint.activate([
      promptCenterXConstraint,
      promptTopConstraint,
      promptWidthConstraint,
      promptCapsuleHeightConstraint,

      promptHost.leadingAnchor.constraint(equalTo: promptCapsule.leadingAnchor),
      promptHostTrailing,
      promptHost.topAnchor.constraint(equalTo: promptCapsule.topAnchor),
      promptHost.bottomAnchor.constraint(equalTo: promptCapsule.bottomAnchor),

      promptForeground.leadingAnchor.constraint(equalTo: promptCapsule.leadingAnchor),
      promptForeground.trailingAnchor.constraint(equalTo: promptCapsule.trailingAnchor),
      promptForegroundTop,
      promptForeground.bottomAnchor.constraint(equalTo: promptCapsule.bottomAnchor),

      attachmentStrip.leadingAnchor.constraint(equalTo: promptCapsule.leadingAnchor),
      attachmentStrip.trailingAnchor.constraint(equalTo: promptCapsule.trailingAnchor),
      attachmentStrip.bottomAnchor.constraint(equalTo: promptForeground.topAnchor),
      attachmentStripHeight,

      resultsCapsule.centerXAnchor.constraint(equalTo: promptCapsule.centerXAnchor),
      resultsTopConstraint,
      resultsWidthConstraint,
      resultsHeightConstraint,

      resultsForeground.leadingAnchor.constraint(equalTo: resultsCapsule.leadingAnchor),
      resultsForeground.trailingAnchor.constraint(equalTo: resultsCapsule.trailingAnchor),
      resultsForeground.topAnchor.constraint(equalTo: resultsCapsule.topAnchor),
      resultsForeground.bottomAnchor.constraint(equalTo: resultsCapsule.bottomAnchor),

      previewCapsule.centerXAnchor.constraint(equalTo: promptCapsule.centerXAnchor),
      previewTopConstraint,
      previewWidthConstraint,
      previewHeightConstraint,

      previewForeground.leadingAnchor.constraint(equalTo: previewCapsule.leadingAnchor),
      previewForeground.trailingAnchor.constraint(equalTo: previewCapsule.trailingAnchor),
      previewForeground.topAnchor.constraint(equalTo: previewCapsule.topAnchor),
      previewForeground.bottomAnchor.constraint(equalTo: previewCapsule.bottomAnchor),

      bottomBar.leadingAnchor.constraint(equalTo: promptCapsule.leadingAnchor),
      bottomBar.trailingAnchor.constraint(equalTo: promptCapsule.trailingAnchor),
      errorTopToPromptConstraint,
    ])

    resizeGrabber.isHidden = true
    addSubview(resizeGrabber, positioned: .below, relativeTo: promptCapsule)
    scrollIndicator.frame = bounds
    addSubview(scrollIndicator)
    addSubview(selectionPointerHint)
  }

  override func setFrameSize(_ newSize: NSSize) {
    let heightChanged = abs(newSize.height - frame.height) > 0.5
    super.setFrameSize(newSize)
    applyPlacement()
    if heightChanged, addressedPreview != nil {
      previewBandHeight = reservedTranscriptHeight
    }
  }

  override func layout() {
    isPerformingLayout = true
    defer { isPerformingLayout = false }
    if dictatesInChat != isShowingChatDictation {
      DispatchQueue.main.async { [weak self] in
        self?.syncChatDictation()
        self?.syncSendButton()
      }
    }
    if !selectsOnDrag { hideSelectionPointerHint() }
    applyPlacement()
    super.layout()
    if window?.frame != outlinedWindowFrame { syncScreenOutlines() }
    updateUnifiedSurface()
    syncPointerWhereItIs()
    for capsule in [promptCapsule, resultsCapsule, previewCapsule] {
      capsule.layer?.shadowOpacity = 0
      // Guarded: `clipsToBounds` invalidates layout on every write, and from `layout()` that spins
      // the run loop.
      if capsule.clipsToBounds { capsule.clipsToBounds = false }
    }
  }

  private func applyPlacement() {
    let size = bounds.size
    guard size.width > 1, size.height > 1 else { return }
    let anchor = shellAnchor
    let top = anchor?.top ?? surfaceTopInset
    let offset = anchor?.offset ?? 0
    let chat = addressedPreview != nil
    applyComposerGlyphSize(chat: chat)
    promptHost.apply(surfaceStyle: chat ? .bolttyAIComposer : .bolttyAI)
    applySurfaceStyle(shellStyle)
    errorTopToPromptConstraint.constant = AgentPaletteMetrics.errorTopSpacing
    let height = promptCapsuleHeightConstraint.constant
    let grown = height > AgentPaletteMetrics.chatComposerHeight + 1
    promptHost.cornerRadius = chat
      ? (grown ? AgentPaletteMetrics.chatComposerRestingCornerRadius
        : AgentPaletteMetrics.chatComposerCornerRadius)
      : AgentPaletteMetrics.cornerRadius
    field.setChatComposerStyle(chat)
    selectedAgentImage.isHidden = chat
    hintLabel.font = chat ? PromptTextView.chatComposerFont : PromptTextView.promptFont
    hintLabel.textColor = AgentPaletteMetrics.chatComposerPlaceholderInk
    editorLeading.constant = chat
      ? AgentPaletteMetrics.chatComposerTextLeading
      : AgentPaletteMetrics.promptTextLeading
    bottomBar.edgeInsets = NSEdgeInsets(
      top: 0, left: editorLeading.constant, bottom: 0, right: editorLeading.constant)
    micWidth.constant = usesExpandedControlLayout
      ? AgentPaletteMetrics.voiceOrbDiameter
      : composerControlDiameter
    micHeight.constant = micWidth.constant
    micButton.setShowsGlass(usesExpandedControlLayout)
    let bottomControls = chat && isPromptExpanded
    let restingInset = usesExpandedControlLayout
      ? AgentPaletteMetrics.promptTrailingInset
      : chat
        ? AgentPaletteMetrics.chatComposerSendDiscInset
        : AgentPaletteMetrics.restingControlsTrailingInset
    controlsTrailing.constant = -restingInset
    trailingControls.spacing = usesExpandedControlLayout
      ? AgentPaletteMetrics.chatComposerMicSpacing
      : AgentPaletteMetrics.restingControlsSpacing
    applyAttachPlacement()
    syncDirectoryChipVisibility()
    syncSendButton()
    promptHostTrailing.constant = 0
    editorClearOfControls.isActive = !bottomControls
    editorTrailing.constant = bottomControls
      ? -AgentPaletteMetrics.chatComposerTextLeading
      : -restingEditorTrailing(chat: chat)
    hintBaseline.constant = field.typedBaselineFromTop
    _ = updatePromptHeights()
    expandedPromptTop.constant = bottomControls ? AgentPaletteMetrics.chatComposerGrownTextTop : 0
    controlsTop.constant = bottomControls
      ? promptCapsuleHeightConstraint.constant - attachmentBand
        - (AgentPaletteMetrics.chatComposerControlsPadding + ComposerControlGroup.glyph / 2)
      : (chat ? AgentPaletteMetrics.chatComposerHeight / 2 : AgentPaletteMetrics.promptSize.height / 2)
    let inset = chat ? AgentPaletteMetrics.shellContentInset : 0
    let width = chat ? chatSurfaceSize.width
      : isHistoryOpen ? historySurfaceWidth : promptSurfaceWidth
    promptWidthConstraint.constant = width - inset * 2
    notice.maximumWidth = chat
      ? promptWidthConstraint.constant - AgentPaletteMetrics.noticeChatInset * 2
      : width
    anchorNotice()
    resultsWidthConstraint.constant = historySurfaceWidth
    previewWidthConstraint.constant = chatSurfaceSize.width
    if addressedPreview != nil {
      previewBandHeight = reservedTranscriptHeight
    }
    if isResultsExpanded && addressedPreview == nil {
      resultsHeightConstraint.constant = measuredResultsCardHeight()
    }
    applyPreviewBandHeight()
    previewCard.setFloatingBottomInset(
      chip: 0,
      composer: chat ? chatComposerBand : 0
    )
    promptTopConstraint.constant = top
      + (chat
          ? previewBandHeight + AgentPaletteMetrics.surfaceStackSpacing
          : 0)
    promptCenterXConstraint.constant = offset
    resultsTopConstraint.constant = mode == .search ? 0 : -promptCapsuleHeightConstraint.constant
    previewTopConstraint.constant = -(promptCapsuleHeightConstraint.constant
      + previewBandHeight
      + (chat ? AgentPaletteMetrics.surfaceStackSpacing : 0))
  }

  private var shellStyle: PaletteSurfaceStyle {
    let reads = (addressedPreview != nil || isResultsExpanded) && !showsCompactListening
    return .bolttyAIPrompt(clearGlass: true, reading: reads)
  }
  private var wantedSurfaceStyle = PaletteSurfaceStyle.bolttyAI
  private var surfaceStyleIsScheduled = false

  private func applySurfaceStyle(_ style: PaletteSurfaceStyle) {
    wantedSurfaceStyle = style
    guard style != surface.currentSurfaceStyle else { return }
    guard style.wash != nil, window?.isVisible == true else {
      surface.apply(surfaceStyle: style)
      return
    }
    guard !surfaceStyleIsScheduled else { return }
    surfaceStyleIsScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.surfaceStyleIsScheduled = false
      self.surface.apply(surfaceStyle: self.wantedSurfaceStyle)
    }
  }

  private var showsInitialPrompt: Bool { surfaceState.showsInitialPrompt }

  private func updateUnifiedSurface() {
    guard bounds.width > 1, bounds.height > 1 else { return }
    let chat = addressedPreview != nil
    let listening = showsCompactListening
    let list = isResultsExpanded && !chat
    let searching = list && mode == .search
    let top = shellAnchor?.top ?? surfaceTopInset

    let width: CGFloat
    if listening {
      width = listeningShellSize().width
    } else {
      width = isOpenChat ? chatSurfaceSize.width
        : isHistoryOpen ? historySurfaceWidth : promptSurfaceWidth
    }
    let unclamped: CGFloat
    if listening {
      unclamped = listeningShellSize().height
    } else if list {
      unclamped = historySurfaceHeight
    } else if chat {
      unclamped = chatSurfaceSize.height
    } else {
      unclamped = promptCapsuleHeightConstraint.constant
    }
    let height = unclamped

    let rect = CGRect(
      x: bounds.midX + (shellAnchor?.offset ?? promptCenterXConstraint.constant) - width / 2,
      y: bounds.height - top - height,
      width: width,
      height: height
    )
    promptHost.isHidden = !chat || listening
    listeningWordsWidth = width
    let saysWords = listening && !listeningWords.text.isEmpty
    let fades: [(NSView, Bool)] = [(listeningWordsHost, listening), (listeningWords, saysWords)]
    if listening { listeningFace.isHidden = false }
    for (view, shown) in fades where shown != (view.alphaValue > 0) {
      let hidesFace = view === listeningWordsHost && !shown
      if !MotionPreferences.reduceMotion, window?.isVisible == true {
        NSAnimationContext.runAnimationGroup { context in
          context.duration = shown ? Motion.standard : Motion.quick
          context.timingFunction = Motion.emphasizedCurve
          view.animator().alphaValue = shown ? 1 : 0
        } completionHandler: { [weak self] in
          guard hidesFace, let self, !self.showsCompactListening else { return }
          self.listeningFace.isHidden = true
        }
      } else {
        view.alphaValue = shown ? 1 : 0
        if hidesFace { listeningFace.isHidden = true }
      }
    }
    listeningFace.reduceMotion = MotionPreferences.reduceMotion
    promptCapsule.alphaValue = (list && !searching) || listening ? 0 : 1
    previewCapsule.alphaValue = listening ? 0 : 1
    resultsCapsule.alphaValue = 1
    syncDirectoryChipVisibility()
    let jumps = placedPhase != screenSelectionPhase
    let opensBesideRegion = placedPhase == .drawing && screenSelectionPhase == .editing
    placedPhase = screenSelectionPhase
    let grows = opensBesideRegion && surfaceReady && dripTarget == nil
      && window?.isVisible == true && !MotionPreferences.reduceMotion
    if grows { surfaceMotion.move(to: regionSeed(for: rect), in: self, animated: false) }
    let growsBesideRegion = growsRegionChat && showsRegionChat && !listening
    if growsBesideRegion {
      growsRegionChat = false
      if window?.isVisible == true, !MotionPreferences.reduceMotion {
        surfaceMotion.move(to: regionChatSeed(for: rect), in: self, animated: false)
      }
    }
    _ = surfaceMotion.move(
      to: dripTarget ?? rect,
      in: self,
      animated: resizeDrag == nil && !isResizingRegionChat && surfaceReady
        && (!jumps || grows || growsBesideRegion)
        && window?.isVisible == true && !MotionPreferences.reduceMotion
    )
    surfaceReady = true
    if resizeTarget != rect {
      resizeTarget = rect
      window?.invalidateCursorRects(for: self)
    }
    drawSurface(at: surfaceFrame)
  }

  private struct CornerMorph {
    let shape: AgentPaletteMetrics.SurfaceShape
    let from: CGFloat
    let start: CGRect
    let end: CGRect
  }

  private var cornerMorph: CornerMorph?
  private var shownShape: AgentPaletteMetrics.SurfaceShape?
  private var shownCorner: CGFloat = 0

  private func shellCorner(
    for shape: AgentPaletteMetrics.SurfaceShape, at rect: CGRect
  ) -> CGFloat {
    let wanted = AgentPaletteMetrics.surfaceCornerRadius(forHeight: rect.height, shape: shape)
    let previousShape = shownShape
    shownShape = shape
    guard surfaceMotion.isMoving, !MotionPreferences.reduceMotion else {
      cornerMorph = nil
      shownCorner = wanted
      return wanted
    }
    let end = surfaceMotion.destination
    if let previousShape, previousShape != shape {
      cornerMorph = CornerMorph(shape: shape, from: shownCorner, start: rect, end: end)
    } else if let morph = cornerMorph, morph.end != end {
      cornerMorph = CornerMorph(shape: shape, from: shownCorner, start: rect, end: end)
    }
    guard let morph = cornerMorph, morph.shape == shape else {
      shownCorner = wanted
      return wanted
    }
    let spans = [
      (end.height - morph.start.height, rect.height - morph.start.height),
      (end.width - morph.start.width, rect.width - morph.start.width),
    ]
    let (span, gone) = spans.max { abs($0.0) < abs($1.0) } ?? (0, 0)
    let t = abs(span) < 1 ? 1 : min(1, max(0, gone / span))
    let corner = min(morph.from + (wanted - morph.from) * t, max(0, rect.height) / 2)
    shownCorner = corner
    return corner
  }

  private func drawSurface(at target: CGRect) {
    surfaceFrame = target
    let rect = window == nil ? target : backingAlignedRect(target, options: .alignAllEdgesNearest)
    rideAttachmentBand(at: target)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    surfaceContainer.frame = rect
    surface.frame = surfaceContainer.bounds
    voiceGlow.frame = rect
    let isChat = addressedPreview != nil && !showsCompactListening
    let isList = addressedPreview == nil && isResultsExpanded
    surface.cornerRadius = shellCorner(
      for: isChat ? .chat : (isList ? .list : (showsInitialPrompt ? .initial : .pill)),
      at: rect
    )
    surface.layoutSubtreeIfNeeded()
    let edge = surface.renderedCorner
    let corner = edge.radius
    let curve = edge.curve
    voiceGlow.surfaceCornerRadius = corner
    voiceGlow.surfaceCornerCurve = curve
    if !isDrippingIn {
      let skySize = dripTarget != nil ? resizeTarget.size : surfaceMotion.destination.size
      backdrop.morphingTo = surfaceMotion.isMoving ? skySize : nil
      showBackdrop()
      backdrop.layOut(in: rect, corner: corner, curve: curve)
    }
    layoutListeningWords(in: rect, corner: corner, curve: curve)
    layoutRegionChatFace(at: rect)
    layoutResizeGrabber(in: rect, corner: corner)
    scrollIndicatorShell = (rect, corner)
    syncScrollIndicator()
    applyFloatingShadow(to: surfaceContainer, corner: edge)
    syncShellShadow()
    revealComposerGlass(within: rect)
    let clippedContent = [promptForeground, attachmentStrip, resultsForeground, previewForeground]
    for content in clippedContent {
      let mask = content.layer?.mask ?? CALayer()
      let local = convert(rect, to: content)
      mask.backgroundColor = NSColor.black.cgColor
      mask.frame = local
      mask.applyCorner(edge)
      mask.masksToBounds = true
      content.layer?.mask = mask
    }
    CATransaction.commit()
  }

  private func showBackdrop() {
    let isChat = addressedPreview != nil && !showsCompactListening
    let isList = addressedPreview == nil && isResultsExpanded
    let chosen = isChat || isList ? ChatBackdrop.chosen() : .standard
    let palette: MascotPalette? = if let preview = addressedPreview {
      MascotPalette.face(for: preview.agent)
    } else {
      activeHistoryAgent.map { MascotPalette.face(for: $0) }
    }
    backdrop.show(chosen, palette: palette)
  }

  private func syncBackdropPalette() {
    guard surfaceReady, !isDrippingIn else { return }
    showBackdrop()
  }

  private func layoutListeningWords(in rect: CGRect, corner: CGFloat, curve: CALayerCornerCurve) {
    listeningWordsHost.frame = rect
    listeningWordsHost.layer?.cornerRadius = corner
    listeningWordsHost.layer?.cornerCurve = curve
    let inset = AgentPaletteMetrics.listeningWordsInset
    let blur = AgentPaletteMetrics.listeningWordBlur
    let room = AgentPaletteMetrics.listeningMaxWidth - inset * 2
    let lines = listeningWords.measure(width: room).lines
    let width = max(0, listeningWordsWidth - inset * 2)
    let headroom = AgentPaletteMetrics.listeningFaceTopInset
      + AgentPaletteMetrics.listeningFaceSize + AgentPaletteMetrics.listeningFaceWordsGap - blur
    let height = headroom + CGFloat(max(1, lines)) * listeningWords.lineHeight + blur * 2
    listeningWords.wrapWidth = room
    listeningWords.headroom = headroom
    listeningWords.frame = CGRect(
      x: ((rect.width - width) / 2).rounded(),
      y: (rect.height - height).rounded(),
      width: width,
      height: height
    )
    layoutListeningFace()
  }

  private func layoutListeningFace() {
    let rect = listeningWordsHost.frame
    let face = AgentPaletteMetrics.listeningFaceSize
    let orb = AgentPaletteMetrics.listeningOrbDiameter
    let worded = AgentPaletteMetrics.listeningWordedHeight(lines: 1, lineHeight: listeningWords.lineHeight)
    let grown = max(0, min(1, (rect.height - orb) / (worded - orb)))
    let centred = (rect.height - face) / 2
    let atTop = rect.height - AgentPaletteMetrics.listeningFaceTopInset - face
    var frame = CGRect(
      x: ((rect.width - face) / 2).rounded(),
      y: (centred + (atTop - centred) * grown).rounded(),
      width: face,
      height: face
    )
    if let flight = faceFlight {
      let progress = (Motion.now - flight.start) / AgentPaletteMetrics.listeningFaceFlight
      if progress >= 1 {
        endFaceFlight()
      } else {
        let p = CGFloat(max(0, progress))
        let eased = 1 - pow(1 - p, 3)
        let from = flight.from.offsetBy(dx: -rect.minX, dy: -rect.minY)
        let side = from.width + (face - from.width) * eased
        let midX = from.midX + (frame.midX - from.midX) * eased
        let midY = from.midY + (frame.midY - from.midY) * eased + sin(.pi * p) * 14
        frame = CGRect(x: midX - side / 2, y: midY - side / 2, width: side, height: side)
      }
    }
    listeningFace.frame = frame
    listeningFace.lookAtWindowPoint = listeningWords.newestWordCentre.map {
      listeningWords.convert($0, to: nil)
    }
  }

  private func beginFaceFlight() {
    guard !MotionPreferences.reduceMotion, window?.isVisible == true,
          selectedAgentImage.window != nil, !selectedAgentImage.isHidden
    else { return }
    let mark = selectedAgentImage
    let centre = mark.convert(CGPoint(x: mark.bounds.midX, y: mark.bounds.midY), to: self)
    let side = AgentPaletteMetrics.promptMascotSize
    faceFlight = (CGRect(x: centre.x - side / 2, y: centre.y - side / 2, width: side, height: side), Motion.now)
    if let identity = mark.mascotIdentity, let look = mark.mascotLook {
      listeningFace.reseed(conversationID: identity, look: look)
    }
    faceFlightTimer?.invalidate()
    let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.layoutListeningFace() }
    }
    RunLoop.main.add(timer, forMode: .common)
    faceFlightTimer = timer
  }

  private func endFaceFlight() {
    faceFlight = nil
    faceFlightTimer?.invalidate()
    faceFlightTimer = nil
  }

  private func revealSurfaceContent() {
    let content = addressedPreview != nil ? previewForeground : isResultsExpanded ? resultsForeground : promptForeground
    let fade = CABasicAnimation(keyPath: "opacity")
    let fading = content.layer?.animation(forKey: "surfaceContent") != nil
    fade.fromValue = fading ? content.layer?.presentation()?.opacity ?? 0 : 0
    fade.toValue = 1
    fade.duration = MotionPreferences.reduceMotion ? 0.15 : AgentPaletteMetrics.surfaceContentDuration
    fade.timingFunction = MotionPreferences.reduceMotion ? Motion.standardCurve : Motion.emphasizedCurve
    content.layer?.add(fade, forKey: "surfaceContent")
  }

  @objc private func goBack() {
    guard regionChat == nil else { onCancel?(); return }
    guard addressedPreview != nil else { closeSwitcher(); return }
    let previous = picker.takeReturn()
    leaveAddressing(animated: true)
    if let previous {
      openSwitcher()
      if picker.reselect(previous) {
        applySelectionHighlight(animated: false)
        scrollSelectedResultVisible()
      }
    }
    _ = focusField()
  }

  private enum ResizableShell { case chat, history }

  private var resizableShell: ResizableShell? {
    if isOpenChat { return regionChat == nil ? .chat : nil }
    if isHistoryOpen { return .history }
    return nil
  }

  private var resizeTarget: CGRect = .zero

  private let resizeGrabber = PaletteResizeGrabberView(frame: .zero)
  private var resizeHoverArea: NSTrackingArea?

  private func resizeEdges(at point: NSPoint) -> SurfaceResizeEdges? {
    guard resizableShell != nil, !resizeTarget.isEmpty else { return nil }
    if isOnHistoryFoot(convert(point, to: nil)) { return nil }
    return SurfaceResizeEdges.at(point, of: resizeTarget)
  }

  private func isNearShellEdge(_ point: NSPoint) -> Bool {
    guard resizableShell != nil, !resizeTarget.isEmpty else { return false }
    let outer = AgentPaletteMetrics.surfaceResizeOuterGrip
    return resizeTarget.insetBy(dx: -outer, dy: -outer).contains(point)
  }

  private func beginResize(edges: SurfaceResizeEdges, shell: ResizableShell, at point: NSPoint) {
    let size = shell == .chat
      ? CGSize(width: chatSurfaceWidth, height: chatSurfaceSize.height)
      : CGSize(width: historySurfaceWidth, height: historySurfaceHeight)
    resizeDrag = (edges, shell, point, size)
    resizeGrabber.isEngaged = true
    surfaceMotion.settle()
  }

  override func mouseDragged(with event: NSEvent) {
    guard let drag = resizeDrag else {
      super.mouseDragged(with: event)
      return
    }
    let point = convert(event.locationInWindow, from: nil)
    let dx = point.x - drag.start.x
    let dy = point.y - drag.start.y
    let minimum = drag.shell == .chat
      ? AgentPaletteMetrics.chatSurfaceMinimumSize
      : AgentPaletteMetrics.historySurfaceMinimumSize
    let room = CGSize(
      width: bounds.width - AgentPaletteMetrics.safeAreaX * 2,
      height: bounds.height - surfaceTopInset - AgentPaletteMetrics.safeAreaY
    )
    var size = drag.size
    if drag.edges.contains(.right) { size.width += dx * 2 }
    if drag.edges.contains(.left) { size.width -= dx * 2 }
    if drag.edges.contains(.bottom) { size.height -= dy }
    let width = Self.resisting(size.width, minimum.width, room.width)
    let height = Self.resisting(size.height, minimum.height, room.height)
    let atLimit = width.isPast || height.isPast
    if atLimit, !resizeIsAtLimit {
      NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
    resizeIsAtLimit = atLimit
    resizeLimits = (minimum, room)
    setSurfaceSize(CGSize(width: width.value, height: height.value), of: drag.shell)
  }

  private var resizeIsAtLimit = false
  private var resizeLimits: (minimum: CGSize, room: CGSize)?

  private func setSurfaceSize(_ size: CGSize, of shell: ResizableShell) {
    switch shell {
    case .chat: surfaceSizes.chat = size
    case .history: surfaceSizes.history = size
    }
    layoutSubtreeIfNeeded()
  }

  static func resisting(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> (value: CGFloat, isPast: Bool) {
    let high = max(low, high)
    let reach = AgentPaletteMetrics.surfaceResizeGive
    let pull = AgentPaletteMetrics.surfaceResizePull
    func give(_ over: CGFloat) -> CGFloat { reach * (1 - 1 / (over * pull / reach + 1)) }
    let resisted: CGFloat
    if value < low {
      resisted = low - give(low - value)
    } else if value > high {
      resisted = high + give(value - high)
    } else {
      return (AgentPaletteMetrics.onPixelGrid(value), false)
    }
    return (AgentPaletteMetrics.onPixelGrid(resisted), true)
  }

  override func mouseUp(with event: NSEvent) {
    guard resizeDrag != nil else {
      super.mouseUp(with: event)
      return
    }
    let drag = resizeDrag
    let limits = resizeLimits
    let wasAtLimit = resizeIsAtLimit
    resizeIsAtLimit = false
    resizeLimits = nil
    resizeDrag = nil
    if let drag, let limits, wasAtLimit {
      let current = drag.shell == .chat ? surfaceSizes.chat : surfaceSizes.history
      setSurfaceSize(CGSize(
        width: min(max(current.width, limits.minimum.width), max(limits.minimum.width, limits.room.width)),
        height: min(max(current.height, limits.minimum.height), max(limits.minimum.height, limits.room.height))
      ), of: drag.shell)
    }
    resizeGrabber.isEngaged = false
    onSurfaceSizesChange?(surfaceSizes)
    window?.invalidateCursorRects(for: self)
    syncPointer(at: convert(event.locationInWindow, from: nil))
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    if resizeEdges(at: convert(point, from: superview)) != nil { return self }
    return super.hitTest(point)
  }

  override func resetCursorRects() {
    super.resetCursorRects()
    guard resizableShell != nil, !resizeTarget.isEmpty else { return }
    for region in SurfaceResizeEdges.regions(of: resizeTarget) {
      addCursorRect(region.rect, cursor: NSCursor.frameResize(position: region.cursor, directions: .all))
    }
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let resizeHoverArea { removeTrackingArea(resizeHoverArea) }
    let area = NSTrackingArea(
      rect: .zero,
      options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self
    )
    addTrackingArea(area)
    resizeHoverArea = area
  }

  override func mouseMoved(with event: NSEvent) {
    super.mouseMoved(with: event)
    syncPointer(at: convert(event.locationInWindow, from: nil))
  }

  override func mouseExited(with event: NSEvent) {
    super.mouseExited(with: event)
    syncPointer(at: nil)
  }

  private func syncPointer(at point: NSPoint?) {
    syncSelectionPointerHint(at: point)
    guard resizeDrag == nil else { return }
    let onGrip = point.flatMap(gripRegion(at:)) != nil
    if onGrip != resizeGrabber.isHovered { resizeGrabber.isHovered = onGrip }
    if let cursor = heldCursor ?? point.flatMap(pointerCursor(at:)) {
      wear(cursor)
    } else {
      releasePointerCursor()
    }
  }

  private func syncPointerWhereItIs() {
    guard let window, window.isVisible else { return }
    let point = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
    syncPointer(at: bounds.contains(point) ? point : nil)
  }

  private func syncSelectionPointerHint(at point: NSPoint?) {
    guard let point, resizeDrag == nil, selectsOnDrag, regionHintIsNeeded, !showsRegionChat,
          isEmptyGlass(point), !isNearShellEdge(point) else {
      hideSelectionPointerHint()
      return
    }
    selectionPointerHint.setText(
      addressedPreview == nil
        ? AgentPaletteMetrics.screenSelectionHintText
        : AgentPaletteMetrics.screenSelectionChatHintText)
    selectionPointerHint.place(at: point, in: bounds)
    if selectionPointerHint.superview === self, subviews.last !== selectionPointerHint {
      addSubview(selectionPointerHint, positioned: .above, relativeTo: nil)
    }
    guard !selectionPointerHint.isShowing else { return }
    selectionPointerHintTimer?.invalidate()
    selectionPointerHintTimer = Timer.scheduledTimer(
      withTimeInterval: AgentPaletteMetrics.screenSelectionHintDelay,
      repeats: false
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.selectionPointerHint.show() }
    }
  }

  private var regionHintIsNeeded: Bool {
    UserDefaults.standard.integer(forKey: AgentPaletteMetrics.regionsDrawnKey)
      < AgentPaletteMetrics.regionHintUses
  }

  private func noteRegionDrawn() {
    guard !AppDelegate.isHostingUnitTests else { return }
    let drawn = UserDefaults.standard.integer(forKey: AgentPaletteMetrics.regionsDrawnKey)
    guard drawn < AgentPaletteMetrics.regionHintUses else { return }
    UserDefaults.standard.set(drawn + 1, forKey: AgentPaletteMetrics.regionsDrawnKey)
  }

  private func hideSelectionPointerHint() {
    selectionPointerHintTimer?.invalidate()
    selectionPointerHintTimer = nil
    selectionPointerHint.hide()
  }

  private var ownsPointer = false
  private var heldCursor: NSCursor?

  func releasePointerCursor() {
    hideSelectionPointerHint()
    guard ownsPointer else { return }
    ownsPointer = false
    NSCursor.arrow.set()
  }

  /// Never in the unit-test host: it would turn the developer's own pointer into a resize arrow.
  private func wear(_ cursor: NSCursor) {
    guard !AppDelegate.isHostingUnitTests else { return }
    cursor.set()
    ownsPointer = true
  }

  private func gripRegion(at point: NSPoint) -> (rect: CGRect, edges: SurfaceResizeEdges, cursor: NSCursor.FrameResizePosition)? {
    guard resizableShell != nil, !resizeTarget.isEmpty else { return nil }
    return SurfaceResizeEdges.regions(of: resizeTarget).first { $0.rect.contains(point) }
  }

  private func pointerCursor(at point: NSPoint) -> NSCursor? {
    if let region = gripRegion(at: point) {
      return NSCursor.frameResize(position: region.cursor, directions: .all)
    }
    if isNearShellEdge(point) || !isEmptyGlass(point) { return nil }
    if screenSelectionPhase == .editing || showsRegionChat, let handle = screenOutlines.handle(at: point) {
      return NSCursor.frameResize(position: handle.resizePosition, directions: .all)
    }
    return nil
  }

  private let scrollIndicator = PaletteCornerScrollIndicator(frame: .zero)
  private var scrollIndicatorShell: (rect: CGRect, corner: CGFloat)?

  private var indicatedScroll: NSScrollView? {
    if addressedPreview != nil {
      return showsCompactListening ? nil : previewCard.transcriptScroll
    }
    return isResultsExpanded ? resultsScroll : nil
  }

  private func observeScrollIndicator(of scroll: NSScrollView) {
    scroll.contentView.postsBoundsChangedNotifications = true
    for name in [NSScrollView.willStartLiveScrollNotification, NSScrollView.didLiveScrollNotification] {
      viewObservers.keep(NotificationCenter.default.addObserver(
        forName: name, object: scroll, queue: .main
      ) { [weak self] _ in
        Task { @MainActor in
          guard let self, self.indicatedScroll === scroll else { return }
          self.syncScrollIndicator()
          if self.scrollIndicatorReading != nil { self.scrollIndicator.flash() }
        }
      })
    }
    guard scroll !== resultsScroll else { return }
    viewObservers.keep(NotificationCenter.default.addObserver(
      forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in self?.syncScrollIndicator() }
    })
  }

  private var scrollIndicatorReading: PaletteCornerScrollIndicator.Reading? {
    indicatedScroll.flatMap(PaletteCornerScrollIndicator.reading(of:))
  }

  private func syncScrollIndicator() {
    guard let shell = scrollIndicatorShell, shell.rect.width > 1,
          let scroll = indicatedScroll,
          let reading = PaletteCornerScrollIndicator.reading(of: scroll)
    else {
      scrollIndicator.conceal(animated: false)
      return
    }
    let host: NSView = scroll === resultsScroll ? resultsScroll : self
    if scrollIndicator.superview !== host {
      scrollIndicator.removeFromSuperview()
      host.addSubview(scrollIndicator, positioned: .above, relativeTo: nil)
    }
    if scrollIndicator.frame != host.bounds { scrollIndicator.frame = host.bounds }
    let rect = host === self ? shell.rect : scrollIndicator.convert(shell.rect, from: self)
    let clearance = host === self ? 0 : max(0, rect.maxY - scrollIndicator.bounds.maxY)
    scrollIndicator.place(in: rect, corner: shell.corner, reading: reading, topClearance: clearance)
  }

  private func layoutResizeGrabber(in rect: CGRect, corner: CGFloat) {
    let shows = resizableShell != nil && rect.width > 1
    resizeGrabber.isHidden = !shows
    guard shows else { return }
    resizeGrabber.frame = bounds
    resizeGrabber.place(in: rect, corner: corner)
  }

  private func anchorErrorLabel() {
    anchorNotice()
    errorTopToPreviewConstraint.isActive = false
    errorTopToResultsConstraint.isActive = false
    errorTopToPromptConstraint.isActive = false
    if addressedPreview != nil {
      errorTopToPromptConstraint.isActive = true
    } else if isResultsExpanded {
      errorTopToResultsConstraint.isActive = true
    } else {
      errorTopToPromptConstraint.isActive = true
    }
  }

  private func anchorNotice() {
    let inChat = addressedPreview != nil
    let wanted = inChat ? noticeAboveComposer
      : isResultsExpanded ? noticeTopToResults : noticeTopToPrompt
    guard !wanted.isActive else { return }
    for constraint in [noticeTopToPrompt, noticeTopToResults, noticeAboveComposer]
    where constraint !== wanted {
      constraint.isActive = false
    }
    wanted.isActive = true
  }

  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    if let edges = resizeEdges(at: point), let shell = resizableShell {
      beginResize(edges: edges, shell: shell, at: point)
      return
    }
    if isNearShellEdge(point) { return }
    if showsRegionChat, !regionChatFace.isHidden, regionChatFace.frame.contains(point) { return }
    if showsRegionChat, let handle = screenOutlines.handle(at: point) {
      resizeRegionChat(by: handle)
      return
    }
    guard isEmptyGlass(point) else {
      super.mouseDown(with: event)
      return
    }
    if showsRegionChat { return }
    hideSelectionPointerHint()
    if screenSelectionPhase == .editing {
      editScreenSelection(from: point)
      return
    }
    guard acceptsScreenSelection else {
      onCancel?()
      return
    }
    trackScreenSelection(from: point)
  }

  private func isEmptyGlass(_ point: NSPoint) -> Bool {
    if surfaceFrame.contains(point) { return false }
    if isVoiceGlowActive, voiceGlow.frame.contains(point) { return false }
    if !previewCapsule.isHidden, previewCapsule.frame.contains(point) { return false }
    if isResultsExpanded, !resultsCapsule.isHidden, resultsCapsule.frame.contains(point) {
      return false
    }
    if !notice.isHidden, notice.frame.contains(point) { return false }
    return true
  }

  var screenSelectionPhase: RegionQuestion.Phase { regionQuestion.phase }
  private var frozenScreenGlobal: (image: CGImage, frame: CGRect)?
  private var placedPhase = RegionQuestion.Phase.idle

  var screenSelectionFrame: CGRect? { regionQuestion.frame }

  private var asksInRegion: Bool { regionQuestion.asks(inChat: addressedPreview != nil) }

  private var asksByVoice: Bool { regionQuestion.asksByVoice(inChat: addressedPreview != nil) }


  private var acceptsScreenSelection: Bool { surfaceState.acceptsScreenSelection }

  private var selectsOnDrag: Bool {
    acceptsScreenSelection && screenSelectionPhase == .idle
  }

  private func trackScreenSelection(from start: CGPoint, replacing: Bool = false) {
    guard let window else {
      onCancel?()
      return
    }
    let origin = window.convertPoint(toScreen: convert(start, to: nil))
    var isDrag = false
    while let event = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
      let here = NSEvent.mouseLocation
      if !isDrag, hypot(here.x - origin.x, here.y - origin.y)
        >= AgentPaletteMetrics.screenSelectionDragThreshold {
        isDrag = true
        beginScreenDrawing()
      }
      if isDrag, regionQuestion.phase == .drawing {
        regionQuestion.draw(clampedToScreen(Self.region(from: origin, to: here)))
        syncSelectionOverlay()
      }
      if event.type == .leftMouseUp { break }
    }
    guard isDrag else {
      if replacing { letGoOfRegion() } else { onCancel?() }
      return
    }
    let release = NSEvent.mouseLocation
    regionQuestion.endDrag(towardLeft: release.x < origin.x, towardFoot: release.y < origin.y)
    finishScreenDrawing()
  }

  private func editScreenSelection(from point: CGPoint) {
    guard let window, let region = regionQuestion.region else { return }
    let handle = screenOutlines.handle(at: point)
    let inside = convert(window.convertFromScreen(region), from: nil).contains(point)
    guard handle != nil || inside else {
      trackScreenSelection(from: point, replacing: true)
      return
    }
    let origin = NSEvent.mouseLocation
    let minimum = AgentPaletteMetrics.screenSelectionMinimumSide
    heldCursor = handle.map { NSCursor.frameResize(position: $0.resizePosition, directions: .all) }
    heldCursor.map(wear)
    defer {
      heldCursor = nil
      syncPointerWhereItIs()
    }
    while let event = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
      let here = NSEvent.mouseLocation
      if let handle {
        regionQuestion.move(clampedToScreen(handle.resizing(region, to: here, minimum: minimum)))
      } else {
        regionQuestion.move(movedOnScreen(region.offsetBy(dx: here.x - origin.x, dy: here.y - origin.y)))
      }
      syncSelectionOverlay()
      needsLayout = true
      if event.type == .leftMouseUp { break }
    }
    onRegionEvent?(.edited)
  }

  private func resizeRegionChat(by handle: ScreenSelectionOverlay.Handle) {
    guard let window, var region = regionChat?.region else { return }
    let minimum = AgentPaletteMetrics.screenSelectionMinimumSide
    isResizingRegionChat = true
    heldCursor = NSCursor.frameResize(position: handle.resizePosition, directions: .all)
    heldCursor.map(wear)
    defer {
      isResizingRegionChat = false
      heldCursor = nil
      syncPointerWhereItIs()
    }
    let start = region
    while let event = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
      region = clampedToScreen(handle.resizing(start, to: NSEvent.mouseLocation, minimum: minimum))
      regionChat?.region = region
      if event.type == .leftMouseUp { break }
    }
    if region != start { onRegionChatResize?(region) }
  }

  private func beginScreenDrawing() {
    PaletteHelpPresenter.shared.dismiss()
    hideNotice()
    regionQuestion.beginDrawing()
    screenOutlines.showsHandles = false
    screenOutlines.isDimmed = true
    onRegionEvent?(.began)
  }

  private func finishScreenDrawing() {
    let drawn = regionQuestion.finishDrawing(
      minimumSide: AgentPaletteMetrics.screenSelectionMinimumSide, inChat: addressedPreview != nil)
    switch drawn {
    case .tooSmall:
      cancelScreenSelection()
      return
    case let .card(region):
      noteRegionDrawn()
      onRegionEvent?(.card(region))
      return
    case .ready:
      noteRegionDrawn()
      setListeningWords("")
      syncVoiceGlowPalette()
    case .redrawn:
      break
    }
    screenOutlines.showsHandles = true
    syncSelectionOverlay()
    syncPointerWhereItIs()
    _ = focusField()
    onRegionEvent?(drawn == .ready ? .ready : .redrawn)
  }

  private static func region(from start: CGPoint, to end: CGPoint) -> CGRect {
    CGRect(
      x: min(start.x, end.x), y: min(start.y, end.y),
      width: abs(end.x - start.x), height: abs(end.y - start.y)
    )
  }

  private func clampedToScreen(_ rect: CGRect) -> CGRect {
    guard let screen = window?.screen?.frame else { return rect }
    return rect.intersection(screen)
  }

  private func movedOnScreen(_ rect: CGRect) -> CGRect {
    guard let screen = window?.screen?.frame else { return rect }
    var moved = rect
    moved.origin.x = min(max(rect.minX, screen.minX), screen.maxX - rect.width)
    moved.origin.y = min(max(rect.minY, screen.minY), screen.maxY - rect.height)
    return moved
  }

  func showFrozenScreen(_ image: CGImage, frame: CGRect) {
    guard regionQuestion.isActive else { return }
    frozenScreenGlobal = (image, frame)
    syncSelectionOverlay()
  }

  func insertScreenSelection(_ selection: ScreenSelection) {
    let card = PromptAttachment(
      kind: .image,
      payload: .screen(selection),
      label: field.draft.nextGeneratedLabel(for: .image)
    )
    applyIngest(.attachments([card]))
  }

  private func letGoOfRegion() {
    guard let onRegionEvent, regionQuestion.phase == .editing else {
      cancelScreenSelection()
      return
    }
    onRegionEvent(.letGo)
  }

  func cancelScreenSelection() {
    guard regionQuestion.canCancel else { return }
    endScreenSelection()
    onRegionEvent?(.cancelled)
  }

  func endScreenSelection() {
    regionQuestion.end()
    screenOutlines.alphaValue = 1
    frozenScreenGlobal = nil
    screenOutlines.showsHandles = false
    screenOutlines.isDimmed = false
    screenOutlines.selection = nil
    screenOutlines.frozen = nil
    syncScreenOutlines()
    syncPointerWhereItIs()
  }

  private var selectionPalette: [NSColor] {
    let look = addressedPreview.map { MascotLook.face(for: $0.agent) }
      ?? MascotLook.face(for: agentForNewPrompt)
    return look.palette.light(atLeast: AgentPaletteMetrics.screenSelectionLightness)
  }

  private func syncSelectionOverlay() {
    guard let window else { return }
    func local(_ rect: CGRect) -> CGRect { convert(window.convertFromScreen(rect), from: nil) }
    screenOutlines.palette = selectionPalette
    screenOutlines.selection = (regionQuestion.region ?? regionChat?.region).map(local)
    screenOutlines.frozen = frozenScreenGlobal.map { (image: $0.image, frame: local($0.frame)) }
  }

  private func regionSeed(for rect: CGRect) -> CGRect {
    let side = AgentPaletteMetrics.regionSeedSide
    let orb = AgentPaletteMetrics.listeningOrbDiameter
    var edge = rect.minX
    if let window, let global = regionQuestion.region,
       rect.midX < convert(window.convertFromScreen(global), from: nil).midX {
      edge = rect.maxX
    }
    return CGRect(x: edge - side / 2, y: rect.maxY - orb / 2 - side / 2, width: side, height: side)
  }

  private func regionChatSeed(for rect: CGRect) -> CGRect {
    let scale = AgentPaletteMetrics.regionChatSeedScale
    let size = CGSize(width: rect.width * scale, height: rect.height * scale)
    var facesRegionOnRight = true
    if let window, let global = regionChat?.region {
      facesRegionOnRight = rect.midX < convert(window.convertFromScreen(global), from: nil).midX
    }
    let x = facesRegionOnRight ? rect.maxX - size.width : rect.minX
    return CGRect(x: x, y: rect.maxY - size.height, width: size.width, height: size.height)
  }

  private func layoutRegionChatFace(at rect: CGRect) {
    let shown = showsRegionChat && !showsCompactListening
    if regionChatFace.isHidden == shown { regionChatFace.isHidden = !shown }
    guard shown else { return }
    let side = AgentPaletteMetrics.regionChatFaceSize
    regionChatFace.reduceMotion = MotionPreferences.reduceMotion
    regionChatFace.frame = CGRect(
      x: rect.minX - side * 0.3, y: rect.maxY - side * 0.7, width: side, height: side)
  }

  private func syncRegionChatFace(_ preview: BolttyAISessionPreview) {
    guard regionChat != nil else { return }
    let look = MascotLook.face(for: preview.agent)
    if regionChatFace.look != look { regionChatFace.reseed(conversationID: preview.id, look: look) }
    regionChatFace.emotion = MascotEmotion(reportedState: preview.state)
    syncSelectionOverlay()
  }

  private func regionChatAnchor(beside region: CGRect) -> (top: CGFloat, offset: CGFloat) {
    let size = chatSurfaceSize
    let gap = AgentPaletteMetrics.screenSelectionShellGap
    let face = AgentPaletteMetrics.regionChatFaceSize / 2
    let fitsLeft = region.minX - gap - size.width >= bounds.minX + gap + face
    let fitsRight = region.maxX + gap + size.width <= bounds.maxX - gap
    var left: CGFloat
    if fitsLeft {
      left = region.minX - gap - size.width
    } else if fitsRight {
      left = region.maxX + gap
    } else {
      left = bounds.maxX - gap - size.width
    }
    left = max(left, bounds.minX + gap + face)
    let highest = bounds.height - topReserve - gap - face
    let shellTop = min(max(region.maxY, size.height + gap), highest)
    return (top: bounds.height - shellTop, offset: left + size.width / 2 - bounds.midX)
  }

  private var shellAnchor: (top: CGFloat, offset: CGFloat)? {
    if let global = regionChat?.region, addressedPreview != nil, let window {
      return regionChatAnchor(beside: convert(window.convertFromScreen(global), from: nil))
    }
    switch screenSelectionPhase {
    case .idle:
      return nil
    case .drawing:
      return (top: -bounds.height, offset: 0)
    case .editing:
      guard let window, let global = regionQuestion.region else { return nil }
      let region = convert(window.convertFromScreen(global), from: nil)
      let prompt = promptSurfaceWidth
      let listening = showsCompactListening
      let size = listening ? listeningShellSize() : CGSize(width: prompt, height: promptCapsuleHeightConstraint.constant)
      let width = size.width
      let height = size.height
      let gap = AgentPaletteMetrics.screenSelectionShellGap
      let highest = bounds.height - topReserve - gap
      var left: CGFloat
      var shellTop = regionQuestion.endedAtFoot ? region.minY + AgentPaletteMetrics.listeningOrbDiameter : region.maxY
      let fitsRight = region.maxX + gap + prompt <= bounds.maxX - gap
      let fitsLeft = region.minX - gap - prompt >= bounds.minX + gap
      if fitsLeft, !fitsRight || regionQuestion.endedAtLeft {
        left = region.minX - gap - width
      } else if fitsRight {
        left = region.maxX + gap
      } else {
        left = min(max(region.midX - width / 2, bounds.minX + gap), bounds.maxX - gap - width)
        shellTop = region.minY - gap >= height + gap
          ? region.minY - gap
          : region.maxY + gap + height
      }
      left = max(left, bounds.minX + gap)
      shellTop = min(max(shellTop, height + gap), highest)
      return (top: bounds.height - shellTop, offset: left + width / 2 - bounds.midX)
    }
  }

  private func syncScreenOutlines() {
    outlinedWindowFrame = window?.frame
    guard let window else {
      screenOutlines.outlines = []
      return
    }
    screenOutlines.palette = selectionPalette
    screenOutlines.outlines = field.draft.attachments.compactMap { attachment in
      guard case let .screen(selection) = attachment.payload else { return nil }
      return convert(window.convertFromScreen(selection.frame), from: nil)
    }
    syncSelectionOverlay()
  }

  private var outlinedWindowFrame: CGRect?

  var screenOutlinesForTesting: [CGRect] { screenOutlines.drawnRectsForTesting }

  func screenChromeFrames() -> [CGRect] {
    guard let window else { return [] }
    var frames = [window.convertToScreen(convert(surfaceFrame, to: nil))]
    if !regionChatFace.isHidden {
      frames.append(window.convertToScreen(convert(regionChatFace.frame, to: nil)))
    }
    if let region = regionChat?.region {
      let reach = AgentPaletteMetrics.screenSelectionHandleReach
      for handle in ScreenSelectionOverlay.Handle.allCases where handle.isShown(on: region) {
        let spot = handle.point(on: region)
        frames.append(CGRect(x: spot.x - reach, y: spot.y - reach, width: reach * 2, height: reach * 2))
      }
    }
    return frames
  }
  func selectScreenRegionForTesting(_ region: CGRect) {
    guard acceptsScreenSelection, let window else { return }
    beginScreenDrawing()
    guard screenSelectionPhase == .drawing else { return }
    regionQuestion.draw(window.convertToScreen(convert(region, to: nil)))
    syncSelectionOverlay()
    finishScreenDrawing()
  }
  func pressEscapeForTesting() {
    _ = textView(field, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
  }

  func beginDrip(from source: CGRect) {
    layoutSubtreeIfNeeded()
    let shell = resizeTarget
    guard !shell.isEmpty, !MotionPreferences.reduceMotion else { return }
    dripRun += 1
    let run = dripRun
    let stations = PaletteDrip.stations(source: source, shell: shell)
    surfaceMotion.response = AgentPaletteMetrics.dripFallResponse
    dripTarget = stations.fallen
    isDrippingIn = true
    composerFollowsShell = true
    _ = surfaceMotion.move(to: stations.seed, in: self, animated: false)
    _ = surfaceMotion.move(to: stations.fallen, in: self, animated: true)
    fadeShellContent(in: true)
    DispatchQueue.main.asyncAfter(
      deadline: .now() + Motion.scaled(AgentPaletteMetrics.dripSpreadAfter)
    ) { [weak self] in
      guard let self, self.dripRun == run else { return }
      self.dripTarget = nil
      self.isDrippingIn = false
      self.surfaceMotion.response = AgentPaletteMetrics.dripSpreadResponse
      self.needsLayout = true
      self.layoutSubtreeIfNeeded()
    }
    DispatchQueue.main.asyncAfter(
      deadline: .now() + Motion.scaled(AgentPaletteMetrics.dripInDuration)
    ) { [weak self] in
      guard let self, self.dripRun == run else { return }
      self.surfaceMotion.response = AgentPaletteMetrics.surfaceResponse
    }
  }

  func beginDripOut(into source: CGRect) {
    let shell = resizeTarget
    guard !shell.isEmpty, !MotionPreferences.reduceMotion else { return }
    dripRun += 1
    let run = dripRun
    let stations = PaletteDrip.stations(source: source, shell: shell)
    fadeShellContent(in: false)
    isDrippingIn = false
    composerFollowsShell = true
    surfaceMotion.response = AgentPaletteMetrics.dripShrinkResponse
    dripTarget = stations.fallen
    _ = surfaceMotion.move(to: stations.fallen, in: self, animated: true)
    DispatchQueue.main.asyncAfter(
      deadline: .now() + Motion.scaled(AgentPaletteMetrics.dripRiseAfter)
    ) { [weak self] in
      guard let self, self.dripRun == run else { return }
      self.surfaceMotion.response = AgentPaletteMetrics.dripRiseResponse
      self.dripTarget = stations.seed
      _ = self.surfaceMotion.move(to: stations.seed, in: self, animated: true)
    }
  }

  func endDrip() {
    dripRun += 1
    let wasDripping = dripTarget != nil
    dripTarget = nil
    isDrippingIn = false
    surfaceMotion.response = AgentPaletteMetrics.surfaceResponse
    composerFollowsShell = false
    promptHost.alphaValue = 1
    for view in shellContentViews { view.layer?.removeAnimation(forKey: Self.dripFadeKey) }
    if wasDripping { needsLayout = true }
  }

  var isDripping: Bool { dripTarget != nil }

  private static let dripFadeKey = "boltty.drip.fade"

  private var shellContentViews: [NSView] { subviews.filter { $0 !== surfaceContainer } }
  private var composerFollowsShell = false

  // The composer's glass ignores its layers' opacity and masks, so it shows as much as the shell covers it.
  private func revealComposerGlass(within shell: CGRect) {
    guard composerFollowsShell, !promptHost.isHidden else { return }
    let frame = promptCapsule.frame
    let covered = frame.height > 0 ? shell.intersection(frame).height / frame.height : 1
    promptHost.alphaValue = covered * covered
    if !surfaceMotion.isMoving, dripTarget == nil {
      composerFollowsShell = false
      promptHost.alphaValue = 1
    }
  }

  private func fadeShellContent(in arriving: Bool) {
    for view in shellContentViews {
      guard let layer = view.layer else { continue }
      layer.removeAnimation(forKey: Self.dripFadeKey)
      let opacity = layer.opacity
      guard !view.isHidden, opacity > 0 else { continue }
      let fade = CABasicAnimation(keyPath: "opacity")
      fade.fromValue = arriving ? 0 : opacity
      fade.toValue = arriving ? opacity : 0
      fade.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
        + (arriving ? AgentPaletteMetrics.dripContentInAfter : 0)
      fade.duration = arriving ? AgentPaletteMetrics.dripContentInDuration : Motion.quick
      fade.timingFunction = Motion.standardCurve
      fade.fillMode = arriving ? .backwards : .forwards
      fade.isRemovedOnCompletion = arriving
      layer.add(fade, forKey: Self.dripFadeKey)
    }
  }

  private var shadowGeometry: [ObjectIdentifier: (bounds: CGRect, corner: PaletteCorner)] = [:]

  private func applyFloatingShadow(to view: NSView, corner: PaletteCorner) {
    view.wantsLayer = true
    guard let layer = view.layer else { return }

    let key = ObjectIdentifier(view)
    if let last = shadowGeometry[key], last.corner == corner, last.bounds == view.bounds {
      return
    }
    shadowGeometry[key] = (view.bounds, corner)

    layer.masksToBounds = false
    layer.applyCorner(corner)
    layer.shadowColor = NSColor.black.cgColor
    layer.shadowOpacity = PaletteGlassHost.floatingShadowOpacity
    layer.shadowRadius = PaletteGlassHost.floatingShadowRadius
    layer.shadowOffset = PaletteGlassHost.floatingShadowOffset
    if view.bounds.isEmpty {
      layer.shadowPath = nil
    } else {
      layer.shadowPath = corner.path(in: view.bounds)
    }
    if view === surfaceContainer { applyAmbientShadow(in: layer, corner: corner) }
  }

  private var shellCastsShadow = true

  private func syncShellShadow() {
    guard let layer = surfaceContainer.layer else { return }
    let casts = !showsCompactListening
    let contact: Float = casts ? PaletteGlassHost.floatingShadowOpacity : 0
    let pool: Float = casts ? 1 : 0
    if casts != shellCastsShadow, window?.isVisible == true, !MotionPreferences.reduceMotion {
      for (target, key, value) in [(layer, "shadowOpacity", contact), (ambientShadow, "opacity", pool)] {
        let fade = CABasicAnimation(keyPath: key)
        fade.fromValue = target.presentation()?.value(forKeyPath: key) ?? target.value(forKeyPath: key)
        fade.toValue = value
        fade.duration = Motion.standard
        fade.timingFunction = Motion.standardCurve
        target.add(fade, forKey: key)
      }
    }
    shellCastsShadow = casts
    layer.shadowOpacity = contact
    ambientShadow.opacity = pool
  }

  private let ambientShadow = CALayer()
  private let ambientShadowCutout = CAShapeLayer()

  private func applyAmbientShadow(in container: CALayer, corner: PaletteCorner) {
    if ambientShadow.superlayer !== container {
      ambientShadow.shadowColor = NSColor.black.cgColor
      ambientShadow.shadowOpacity = PaletteGlassHost.ambientShadowOpacity
      ambientShadow.shadowRadius = PaletteGlassHost.ambientShadowRadius
      ambientShadow.shadowOffset = PaletteGlassHost.ambientShadowOffset
      ambientShadow.zPosition = -1
      ambientShadowCutout.fillRule = .evenOdd
      ambientShadow.mask = ambientShadowCutout
      container.insertSublayer(ambientShadow, at: 0)
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    let bounds = container.bounds
    guard !bounds.isEmpty else {
      ambientShadow.shadowPath = nil
      return
    }
    let shape = corner.path(in: bounds)
    ambientShadow.frame = bounds
    ambientShadow.shadowPath = shape
    let reach = PaletteGlassHost.ambientShadowRadius * 3 + abs(PaletteGlassHost.ambientShadowOffset.height)
    let overlap = PaletteCorner.edgeOverlap
    let hole = corner.inset(by: overlap).path(in: bounds.insetBy(dx: overlap, dy: overlap))
    let cutout = CGMutablePath()
    cutout.addRect(bounds.insetBy(dx: -reach, dy: -reach))
    cutout.addPath(hole)
    ambientShadowCutout.frame = bounds
    ambientShadowCutout.path = cutout
  }

  override var fittingSize: NSSize {
    let base = AgentPaletteMetrics.panelSize()
    var extraHeight = max(
      0,
      promptCapsuleHeightConstraint.constant - AgentPaletteMetrics.promptSize.height
    )
    if addressedPreview != nil {
      extraHeight += AgentPaletteMetrics.resultsTopSpacing
      extraHeight += previewHeightConstraint.constant
      extraHeight += AgentPaletteMetrics.resultsShadowBleed
    } else if isResultsExpanded {
      extraHeight += AgentPaletteMetrics.resultsTopSpacing
      extraHeight += resultsHeightConstraint.constant
      extraHeight += AgentPaletteMetrics.resultsShadowBleed
    }
    if !routingRow.isHidden {
      extraHeight += AgentPaletteMetrics.errorTopSpacing
        + max(bottomBar.fittingSize.height, AgentPaletteMetrics.errorMinimumHeight)
    }
    if !notice.isHidden, addressedPreview == nil {
      extraHeight += AgentPaletteMetrics.noticeShellSpacing + notice.fittingSize.height
    }
    return CGSize(width: base.width, height: base.height + extraHeight)
  }

  private func syncPromptExpansion() {
    isDraftExpanded = !field.attachments.isEmpty
      || (!field.isEmptyPrompt && (isDraftExpanded || field.wrapsBeyondOneLine))
    let expanded = isDraftExpanded || isOpenChat
    guard expanded != isPromptExpanded else { return }
    isPromptExpanded = expanded
    needsLayout = true
    NSLayoutConstraint.deactivate(expanded ? inlineControlConstraints : expandedPromptConstraints)
    NSLayoutConstraint.activate(expanded ? expandedPromptConstraints : inlineControlConstraints)
    field.setExpandedStyle(expanded)
    syncPromptHeight()
    layoutSubtreeIfNeeded()
    syncPromptHeight()
    layoutSubtreeIfNeeded()
    field.scrollRangeToVisible(field.selectedRange())
  }

  private func schedulePromptRemeasure() {
    promptRemeasureWorkItem?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.syncPromptExpansion()
      self.syncPromptHeight()
      self.layoutSubtreeIfNeeded()
      self.field.scrollRangeToVisible(self.field.selectedRange())
      self.field.syncTrailingHintView()
      self.field.syncCaret()
    }
    promptRemeasureWorkItem = work
    DispatchQueue.main.async(execute: work)
  }

  private func refreshPromptEdgeFades() {
    let visible = promptScroll.documentVisibleRect
    let height = visible.height
    guard height > 0 else { return }

    guard field.isScrollable else {
      promptEdgeFadeMask.isHidden = true
      promptScroll.layer?.mask = nil
      return
    }

    let contentHeight = field.frame.height
    let maximum = PromptTextView.textOnlyLineHeight
    let scrolled = max(0, visible.minY)
    let remaining = max(0, contentHeight - height - scrolled)
    let top = min(min(maximum, scrolled) / height, 0.5)
    let bottom = min(min(maximum, remaining) / height, 0.5)

    let opaque = NSColor.black.cgColor
    let clear = NSColor.black.withAlphaComponent(0).cgColor

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    promptEdgeFadeMask.isHidden = false
    promptEdgeFadeMask.frame = promptScroll.bounds
    promptEdgeFadeMask.colors = [clear, opaque, opaque, clear]
    promptEdgeFadeMask.locations = [
      0,
      NSNumber(value: Double(top)),
      NSNumber(value: Double(1 - bottom)),
      1,
    ]
    promptScroll.layer?.mask = promptEdgeFadeMask
    CATransaction.commit()
  }

  private func syncPromptHeight() {
    guard updatePromptHeights() else { return }
    if addressedPreview != nil {
      previewBandHeight = reservedTranscriptHeight
    }
    refreshPromptEdgeFades()
    onContentSizeChange?()
  }

  @discardableResult
  private func updatePromptHeights() -> Bool {
    let band = attachmentBand
    field.maximumViewportHeight = isOpenChat
      ? max(PromptTextView.lineHeight,
          chatSurfaceSize.height - AgentPaletteMetrics.previewMinHeight
            - AgentPaletteMetrics.surfaceStackSpacing - AgentPaletteMetrics.shellContentInset
            - band
            - (isPromptExpanded
                ? AgentPaletteMetrics.chatComposerGrownTextTop
                  + AgentPaletteMetrics.chatComposerGrownControlsBand
                : 0))
      : AgentPaletteMetrics.promptGrownMaximumHeight
    let textHeight = field.clampedContentHeight
    let extra = textHeight - PromptTextView.lineHeight
    let bottomControls = addressedPreview != nil && isPromptExpanded
    let capsuleHeight = band + (!isOpenChat
      ? (isPromptExpanded
          ? max(AgentPaletteMetrics.promptSize.height, textHeight)
          : AgentPaletteMetrics.promptSize.height)
      : isPromptExpanded
        ? (bottomControls
            ? max(AgentPaletteMetrics.chatComposerBoxHeight,
                  AgentPaletteMetrics.chatComposerGrownTextTop + textHeight
                    + AgentPaletteMetrics.chatComposerGrownControlsBand)
            : textHeight)
        : AgentPaletteMetrics.chatComposerHeight + max(0, extra))

    attachmentStrip.placement = addressedPreview == nil
      ? AgentPaletteMetrics.attachmentStripOnFirstScreen : AgentPaletteMetrics.attachmentStripInChat
    placeAttachmentBand(band)

    guard abs(promptScrollHeightConstraint.constant - textHeight) > 0.5
      || abs(promptCapsuleHeightConstraint.constant - capsuleHeight) > 0.5
    else { return false }

    promptScrollHeightConstraint.constant = textHeight
    promptCapsuleHeightConstraint.constant = capsuleHeight
    return true
  }

  private var attachmentBand: CGFloat {
    guard !field.attachments.isEmpty, !isHistoryOpen else { return 0 }
    return (addressedPreview == nil
      ? AgentPaletteMetrics.attachmentStripOnFirstScreen : AgentPaletteMetrics.attachmentStripInChat).band
  }

  private func placeAttachmentBand(_ band: CGFloat) {
    let settled = bandTravel?.to ?? promptForegroundTop.constant
    if abs(band - settled) > 0.5 {
      bandTravel = addressedPreview == nil && surfaceReady && window?.isVisible == true
        ? (promptForegroundTop.constant, band, surfaceFrame.height) : nil
      if bandTravel == nil { promptForegroundTop.constant = band }
    }
    let held = max(band, promptForegroundTop.constant)
    if abs(attachmentStripHeight.constant - held) > 0.5, held > 0 { attachmentStripHeight.constant = held }
    attachmentStrip.isHidden = band == 0 && bandTravel == nil
  }

  private func rideAttachmentBand(at rect: CGRect) {
    guard let travel = bandTravel else { return }
    let span = promptCapsuleHeightConstraint.constant - travel.fromHeight
    let progress = surfaceMotion.isMoving && abs(span) > 1 && addressedPreview == nil
      ? min(max((rect.height - travel.fromHeight) / span, 0), 1)
      : 1
    let shown = travel.from + (travel.to - travel.from) * progress
    if progress >= 1 {
      bandTravel = nil
      attachmentStrip.isHidden = travel.to == 0
      if travel.to > 0 { attachmentStripHeight.constant = travel.to }
    }
    guard abs(promptForegroundTop.constant - shown) > 0.01 else { return }
    promptForegroundTop.constant = shown
    if !isPerformingLayout { promptCapsule.layoutSubtreeIfNeeded() }
  }

  private func configureMicButton() {
    attachRestSlot.translatesAutoresizingMaskIntoConstraints = false
    attachRestSlot.addSubview(attachRestDisc)
    attachRestDisc.button.target = self
    attachRestDisc.button.action = #selector(attachButtonPressed)
    attachRestDisc.button.toolTip = String(localized: "Attach")
    attachRestDisc.button.helpShortcut = ComposerChord.attach.display
    attachRestDisc.setAccessibilityIdentifier("boltty.ask.attach")
    attachRestDisc.button.setAccessibilityIdentifier("boltty.ask.attach")
    attachRestDisc.button.setAccessibilityLabel(String(localized: "Attach a file"))
    attachRestDisc.isHidden = true
    NSLayoutConstraint.activate([
      attachRestWidth,
      attachRestDisc.centerXAnchor.constraint(equalTo: attachRestSlot.centerXAnchor),
      attachRestDisc.centerYAnchor.constraint(equalTo: attachRestSlot.centerYAnchor),
      attachRestSlot.heightAnchor.constraint(equalTo: attachRestDisc.heightAnchor),
    ])

    micButton.translatesAutoresizingMaskIntoConstraints = false
    micButton.imagePosition = .imageOnly
    micButton.imageScaling = .scaleNone
    micButton.setButtonType(.momentaryChange)
    micButton.setContentHuggingPriority(.required, for: .horizontal)
    micButton.setContentCompressionResistancePriority(.required, for: .horizontal)
    micButton.setAccessibilityIdentifier("boltty.ask.mic")
    micButton.target = self
    micButton.action = #selector(micButtonPressed)
  }

  private func applyMicAppearance() {
    micButton.setListening(isVoiceListening)
    micButton.setShowsGlass(usesExpandedControlLayout)
    micButton.isEnabled = !isVoiceProcessing
    micButton.toolTip = isVoiceProcessing ? String(localized: "Processing…") : isVoiceListening
      ? String(localized: "Listening")
      : String(localized: "Dictate")
    micButton.helpShortcut = isVoiceProcessing || isVoiceListening ? nil : ComposerChord.dictate.display
    micButton.setAccessibilityLabel(isVoiceProcessing ? String(localized: "Processing recording") : isVoiceListening ? String(localized: "Listening") : String(localized: "Dictate prompt"))
    micButton.setAccessibilityValue(isVoiceProcessing ? String(localized: "Processing") : isVoiceListening ? String(localized: "Listening") : String(localized: "Idle"))
    if isVoiceListening {
      micButton.setAccessibilityCustomActions([
        NSAccessibilityCustomAction(name: String(localized: "Cancel dictation")) { [weak self] in
          self?.onVoiceCancel?()
          return true
        },
        NSAccessibilityCustomAction(name: String(localized: "Send dictation")) { [weak self] in
          self?.onVoiceConfirm?()
          return true
        },
      ])
    } else {
      micButton.setAccessibilityCustomActions(nil)
    }
  }

  func setAcceptsAttachments(_ accepts: Bool) {
    guard acceptsAttachments != accepts else { return }
    acceptsAttachments = accepts
    applyAttachPlacement()
    needsLayout = true
  }

  private func applyAttachPlacement() {
    let showsRest = acceptsAttachments && composerGlyphsAreChat && regionChat == nil
    attachRestDisc.isHidden = !showsRest
    attachRestDisc.diameter = composerControlDiameter
    attachRestWidth.constant = showsRest ? composerControlDiameter : 0
  }

  private func restingEditorTrailing(chat: Bool) -> CGFloat {
    let inset = chat
      ? AgentPaletteMetrics.chatComposerSendDiscInset
      : AgentPaletteMetrics.restingControlsTrailingInset
    let gap = AgentPaletteMetrics.restingControlsSpacing
    let target = composerControlDiameter
    let folderWidth = chat ? 0 : directorySlotWidth.constant
    let branchWidth = chat || folderWidth == 0 ? 0 : branchSlotWidth.constant
    let folder = folderWidth == 0 ? 0
      : folderWidth + (branchWidth == 0 ? gap : AgentPaletteMetrics.branchChipLeadingGap + branchWidth + gap)
    let plan = planRing.holdsSlot && !asksAboutRegion ? target + gap : 0
    let send = composerIsUp && composerGlyphsAreChat
      ? ComposerControlGroup.sendGap + ComposerControlGroup.sendDisc : 0
    let words = chat
      ? AgentPaletteMetrics.chatComposerTextControlsGap
      : AgentPaletteMetrics.promptMicTextSpacing
    return inset + folder + plan + target + send + words
  }

  var isAttachVisibleForTesting: Bool { !attachRestDisc.isHidden }

  @objc private func attachButtonPressed() {
    if actionPalette.isOpen { actionPalette.close() }
    onChooseAttachments?()
  }

  private lazy var actionPalette: ActionPalette = {
    let palette = ActionPalette(host: self)
    palette.frame = { [weak self] in self?.suggestionFrame(height: $0) }
    palette.width = { [weak self] in self?.suggestionWidth() }
    palette.onClose = { [weak self] in
      guard let self else { return }
      _ = self.focusField()
    }
    return palette
  }()

  var isActionPaletteOpen: Bool { actionPalette.isOpen }

  func showActionPalette(_ actions: [PaletteAction], placeholder: String) {
    guard !actions.isEmpty else { return }
    PaletteHelpPresenter.shared.dismiss()
    mentionPicker.close()
    commandPicker.close()
    dismissSelectionBar()
    actionPalette.close()
    actionPalette.open(actions, placeholder: placeholder)
  }

  func closeActionPalette() { actionPalette.close() }

  func appendAttachments(_ urls: [URL]) {
    applyIngest(PasteboardIngest.attachments(for: urls, into: field.draft))
  }

  @objc private func micButtonPressed() {
    if dictatesInChat {
      if isVoiceListening { onVoiceToggle?() }
      return
    }
    if isVoiceListening {
      setRecordingControlsRevealed(true, animated: true)
      return
    }
    onVoiceToggle?()
  }

  private func setRecordingControlsRevealed(_ revealed: Bool, animated: Bool) {
    let show = revealed && isVoiceListening && !dictatesInChat
    guard show != isRecordingControlsRevealed else { return }
    isRecordingControlsRevealed = show
    applyRecordingControlsVisibility(show, animated: animated)
  }

  private func applyRecordingControlsVisibility(_ revealed: Bool, animated: Bool) {
    if revealed {
      recordingControls.isHidden = false
      micButton.isHidden = false
    }
    let changes = {
      self.recordingControls.alphaValue = revealed ? 1 : 0
      self.micButton.alphaValue = revealed ? 0 : 1
    }
    let finish: @Sendable () -> Void = { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.recordingControls.isHidden = !revealed
        self.micButton.isHidden = revealed && self.isVoiceListening
        if !self.isVoiceListening {
          self.micButton.alphaValue = 1
          self.micButton.isHidden = false
        }
      }
    }
    if animated, !MotionPreferences.reduceMotion {
      NSAnimationContext.runAnimationGroup(
        { context in
          context.duration = AgentPaletteMetrics.hoverFadeDuration
          context.timingFunction = Motion.standardCurve
          context.allowsImplicitAnimation = true
          changes()
        },
        completionHandler: finish
      )
    } else {
      changes()
      finish()
    }
  }
}

extension AgentPaletteView {

  private func beginFind() -> Bool {
    guard mode == .prompt, addressedPreview != nil, !isResultsExpanded, screenSelectionPhase == .idle,
          !isVoiceListening, !isVoiceProcessing
    else { return false }
    if finding != nil {
      field.setSelectedRange(NSRange(location: 0, length: (field.string as NSString).length))
      return true
    }
    letRecallGo()
    finding = Finding(draft: field.draft)
    putDraft(PromptDraft(""))
    field.trailingHintDelay = 0
    if let preview = addressedPreview { hintLabel.stringValue = chatPlaceholder(for: preview) }
    syncSendButton()
    syncComposerLists()
    return true
  }

  private func runFind() {
    guard var walk = finding else { return }
    let query = field.string
    walk.find.search(query, found: previewCard.find(query))
    finding = walk
    previewCard.showMatch(walk.find.current)
    syncTrailingHint()
  }

  private func stepFind(by step: Int) {
    guard var walk = finding else { return }
    walk.find.step(by: step)
    finding = walk
    previewCard.showMatch(walk.find.current)
    syncTrailingHint()
  }

  private func findCountChanged(_ count: Int) {
    guard var walk = finding else { return }
    walk.find.search(walk.find.query, found: count)
    finding = walk
    syncTrailingHint()
  }

  func endFind() {
    guard let walk = finding else { return }
    dropFind()
    putDraft(walk.draft)
    if let preview = addressedPreview { hintLabel.stringValue = chatPlaceholder(for: preview) }
    syncSendButton()
    syncTrailingHint()
  }

  private func dropFind() {
    guard finding != nil else { return }
    finding = nil
    field.trailingHintDelay = AgentPaletteMetrics.keyHintDelay
    previewCard.endFind()
    syncTrailingHint()
  }

  var isRecallingForTesting: Bool { recall != nil }

  var keptDraft: PromptDraft { recall?.draft ?? finding?.draft ?? field.draft }

  private func questionJump(_ selector: Selector) -> Bool?? {
    let paired: [Selector: Bool?] = [
      #selector(NSResponder.moveBackward(_:)): true,
      #selector(NSResponder.moveForward(_:)): false,
      #selector(NSResponder.moveToBeginningOfParagraph(_:)): nil,
      #selector(NSResponder.moveToEndOfParagraph(_:)): nil,
    ]
    guard let earlier = paired[selector],
          let event = NSApp.currentEvent, event.type == .keyDown,
          event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function]) == .option,
          let key = event.charactersIgnoringModifiers?.unicodeScalars.first?.value,
          key == UInt32(NSUpArrowFunctionKey) || key == UInt32(NSDownArrowFunctionKey)
    else { return nil }
    return .some(earlier)
  }

  private var mayRecall: Bool {
    mode == .prompt && !isResultsExpanded && screenSelectionPhase == .idle
      && !isVoiceListening && !isVoiceProcessing && field.isEmptyPrompt
      && (addressedPreview == nil || previewCard.pendingQuestion == nil)
  }

  private var recallable: [String] {
    guard let preview = addressedPreview else { return earlierRequests?() ?? [] }
    return EarlierRequests.newestFirst(in: preview.messages)
  }

  private func beginRecall() -> Bool {
    guard mayRecall else { return false }
    let requests = recallable
    guard !requests.isEmpty else { return false }
    recall = Recall(requests: requests, shown: nil, draft: field.draft)
    return stepRecall(by: 1)
  }

  private func stepRecall(by step: Int) -> Bool {
    guard var walk = recall else { return false }
    let next = (walk.shown ?? -1) + step
    guard next >= 0 else {
      letRecallGo()
      return true
    }
    if next < walk.requests.count {
      walk.shown = next
      var draft = PromptDraft(walk.requests[next])
      field.attachments.forEach { draft.append($0) }
      putDraft(draft)
      field.setSelectedRange(NSRange(location: 0, length: (field.string as NSString).length))
    }
    recall = walk
    return true
  }

  func letRecallGo() {
    guard let walk = recall else { return }
    recall = nil
    putDraft(walk.draft)
  }

  private func syncRecallLook() {
    let whole = NSRange(location: 0, length: (field.string as NSString).length)
    field.showsSoftSelection = recall != nil && whole.length > 0 && field.selectedRange() == whole
  }
}

extension AgentPaletteView: NSTextViewDelegate {
  func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange,
                replacementString: String?) -> Bool {
    if asksInRegion, !isApplyingVoiceTranscript, !isRestoringChatDraft {
      return false
    }
    if composerKeyTarget != .text {
      if replacementString == " " {
        activateComposerKeyTarget()
        return false
      }
      setComposerKeyTarget(.text)
    }
    if replacementString == " ", field.isWhollyEmpty, addressedPreview != nil,
       previewCard.toggleFocusedOption() { return false }
    if let typed = replacementString, typed.count == 1, let number = Int(typed), number > 0,
       field.isWhollyEmpty, addressedPreview != nil,
       previewCard.chooseOption(number: number) { return false }
    return true
  }

  func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
    let modifiers = (commandModifierFlagsForTesting ?? NSApp.currentEvent?.modifierFlags ?? [])
      .intersection(.deviceIndependentFlagsMask)
    let key = paletteKey(for: commandSelector, modifiers: modifiers)
    for step in PaletteSurface.steps(for: key, in: keyContext(modifiers: modifiers)) {
      if let handled = perform(step, selector: commandSelector, in: textView) { return handled }
    }
    return false
  }

  private func paletteKey(for selector: Selector, modifiers: NSEvent.ModifierFlags) -> PaletteKey {
    switch selector {
    case #selector(moveUp(_:)): .up
    case #selector(moveDown(_:)): .down
    case #selector(moveLeft(_:)): .left
    case #selector(moveRight(_:)): .right
    case #selector(moveToBeginningOfDocument(_:)), #selector(scrollToBeginningOfDocument(_:)): .home
    case #selector(moveToEndOfDocument(_:)), #selector(scrollToEndOfDocument(_:)): .end
    case #selector(scrollPageUp(_:)), #selector(pageUp(_:)): .pageUp
    case #selector(scrollPageDown(_:)), #selector(pageDown(_:)): .pageDown
    case #selector(insertTab(_:)): .tab
    case #selector(insertBacktab(_:)): .backtab
    case #selector(deleteBackward(_:)): .deleteBackward
    case #selector(insertNewline(_:)), #selector(insertNewlineIgnoringFieldEditor(_:)):
      .returnKey(shift: modifiers.contains(.shift), option: modifiers.contains(.option))
    case #selector(cancelOperation(_:)): .escape
    default: questionJump(selector).map { PaletteKey.question(earlier: $0) } ?? .other
    }
  }

  private func keyContext(modifiers: NSEvent.ModifierFlags) -> PaletteKeyContext {
    PaletteKeyContext(
      surface: surfaceState,
      plainModifiers: modifiers.isDisjoint(with: [.shift, .option, .command, .control]),
      suggestionListIsOpen: mentionPicker.isOpen || commandPicker.isOpen,
      keyTargetIsText: composerKeyTarget == .text,
      selectsRegion: screenSelectionPhase != .idle,
      holdsRegionFrame: screenSelectionFrame != nil,
      mayRecall: mayRecall,
      fieldIsWhollyEmpty: field.isWhollyEmpty,
      fieldIsEmptyPrompt: field.isEmptyPrompt,
      caretOnFirstLine: field.isCaretOnFirstLine,
      caretOnLastLine: field.isCaretOnLastLine,
      selectionEndsOnLastLine: field.isSelectionEndOnLastLine,
      cardTakesOptions: addressedPreview != nil && previewCard.isAnswering,
      cardFocusedOption: previewCard.focusedOptionIndex,
      listIsAtTop: picker.isAtTop,
      showsInstallHints: isShowingInstallHints,
      searchIsEmpty: field.searchQuery.isEmpty,
      showsRegionChat: showsRegionChat)
  }

  private func perform(_ step: PaletteKeyStep, selector: Selector, in textView: NSTextView) -> Bool? {
    switch step {
    case .pass: return false
    case .swallow: return true
    case .suggestionList:
      return mentionPicker.handle(selector) || commandPicker.handle(selector) ? true : nil
    case .stepFind(let delta): stepFind(by: delta)
    case .jumpToQuestion(let earlier):
      if let earlier, !previewCard.jumpToQuestion(earlier: earlier) { NSSound.beep() }
    case .focusText:
      setComposerKeyTarget(.text)
      return nil
    case .approvalFocus(let delta): return previewCard.moveApprovalFocus(by: delta) ? true : nil
    case .optionFocus(let delta): return previewCard.moveOptionFocus(by: delta) ? true : nil
    case .historyTab(let delta): stepHistoryTab(by: delta)
    case .highlightFirstRow: highlightResult(at: 0)
    case .highlightLastRow: highlightResult(at: picker.rows.count - 1)
    case .moveRow(let delta): moveResultSelection(by: delta)
    case .movePage(let delta): moveResultSelection(by: delta * resultRowsPerPage)
    case .stepRecall(let delta): return stepRecall(by: delta)
    case .beginRecall: return beginRecall()
    case .openList: openSwitcher()
    case .closeList: closeSwitcher()
    case .collapseList: collapseResults()
    case .cycleComposerKey: cycleComposerKey()
    case .cycleAgent: cycleAgent(by: 1)
    case .regionChatAgent:
      if let preview = addressedPreview, let next = agentChoice(movingFrom: preview.agent, by: 1),
         next != preview.agent {
        onRegionChatAgent?(next)
      } else {
        NSSound.beep()
      }
    case .cyclePermissionMode: onCyclePermissionMode?()
    case .removeLastAttachment: return field.removeLastAttachmentFromFieldStart()
    case .insertNewline: textView.insertText("\n", replacementRange: textView.selectedRange())
    case .confirmVoice: onVoiceConfirm?()
    case .submit: confirmSelectionOrSubmit()
    case .escape(let escape):
      switch escape {
      case .endDictation: onVoiceCancel?()
      case .letGoOfRegion: letGoOfRegion()
      case .letRecallGo: letRecallGo()
      case .endFind: endFind()
      case .closeRegionChat: onCancel?()
      case .leaveChat: goBack()
      case .closeList: closeSwitcher()
      case .hide: onCancel?()
      }
    }
    return true
  }

  func textDidChange(_ notification: Notification) {
    if !isRestoringChatDraft { recall = nil }
    if finding != nil, !isRestoringChatDraft { runFind() }
    needsLayout = true
    syncSendButton()
    syncScreenOutlines()
    if mode == .picking, !isRestoringChatDraft, !field.isEmptyPrompt {
      setComposerKeyTarget(.text)
      mode = .search
      applyModeChrome()
    }
    if !isRestoringChatDraft { onDraftChange?() }
    if !isRestoringChatDraft, !isApplyingVoiceTranscript { hideNotice() }
    if !isApplyingVoiceTranscript, dictation?.interrupts(field.string) == true {
      onVoiceEditingInterrupted?()
      setVoiceListening(false)
    }
    syncPromptExpansion()
    hintLabel.isHidden = !field.isEmptyPrompt
    if isResultsExpanded {
      refreshResults(keepingSelection: mode != .search)
    }
    syncComposerLists()
  }

  func textViewDidChangeSelection(_ notification: Notification) {
    syncRecallLook()
    syncComposerLists()
  }

  private func syncComposerLists() {
    let allowed = mode == .prompt && !isResultsExpanded && !asksByVoice && !isVoiceListening && finding == nil
      && screenSelectionPhase == .idle && !isRestoringChatDraft && !isApplyingVoiceTranscript
      && window?.isVisible == true
    let folder = workingDirectory?.path ?? NSHomeDirectory()
    let chats = picker.all
    let openChat = addressedPreview?.id
    let offersChats = chatHistory != nil
    let offersRepeat = onRepeatChosen != nil && offersRepeat?() == true
    mentionPicker.update(allowed: allowed, context: folder) { [weak self] query, deliver in
      self?.fileSearch.search(query, in: folder) { files in
        let named = offersChats ? ChatMention.matching(query, in: chats, leaving: openChat) : []
        let repeats = offersRepeat ? RepeatMention.matching(query) : []
        let lead = repeats.map(Mention.repeating) + named.map(Mention.chat)
        deliver(lead + files.prefix(FileMentionSearch.resultLimit - lead.count).map(Mention.file))
      }
    }
    let key = commandKey(folder: folder)
    commandPicker.update(allowed: allowed && commandSource != nil, context: key) { [weak self] query, deliver in
      self?.readCommands(key: key, folder: folder) { list in
        deliver(AgentCommand.rank(list, query: query, limit: FileMentionSearch.resultLimit))
      }
    }
  }

  private func commandKey(folder: String) -> String {
    let who = addressedPreview.map { "chat:\($0.id)" } ?? "new:\(agentForNewPrompt?.rawValue ?? "")"
    return who + "|" + folder
  }

  private func readCommands(key: String, folder: String, deliver: @escaping @MainActor ([AgentCommand]) -> Void) {
    if let commandList, commandList.key == key {
      deliver(commandList.commands)
      return
    }
    guard let commandSource else { return }
    let task: Task<(agent: AgentId, commands: [AgentCommand])?, Never>
    if let running = commandRead, running.key == key {
      task = running.task
    } else {
      task = Task { await commandSource(folder) }
      commandRead = (key, task)
    }
    Task { [weak self] in
      let read = await task.value
      guard let self else { return }
      if self.commandRead?.key == key { self.commandRead = nil }
      guard let read else { return }
      self.commandList = (key, read.agent, read.commands)
      deliver(read.commands)
    }
  }

  private func useCommand(_ command: AgentCommand, replacing range: NSRange) {
    let length = (field.string as NSString).length
    guard NSMaxRange(range) <= length else { return }
    let rest = (field.string as NSString).substring(from: NSMaxRange(range))
    let spaced = rest.first == " " ? command.invocation : command.invocation + " "
    field.insertText(spaced, replacementRange: range)
    let end = range.location + (command.invocation as NSString).length + 1
    field.setSelectedRange(NSRange(location: end, length: 0))
    if addressedPreview == nil, let agent = commandList?.agent { holdAgent(agent) }
  }

  private func attachChat(_ item: BolttyAISessionItem, replacing range: NSRange) {
    let length = (field.string as NSString).length
    if NSMaxRange(range) <= length {
      field.insertText("", replacementRange: range)
    }
    guard let chat = chatHistory?(item.id) else {
      NSSound.beep()
      return
    }
    field.insertAttachments([.chat(chat.history, title: chat.title)])
  }

  private func chooseRepeat(_ schedule: AutomationSchedule, replacing range: NSRange) {
    let length = (field.string as NSString).length
    if NSMaxRange(range) <= length {
      field.insertText("", replacementRange: range)
    }
    onRepeatChosen?(schedule)
  }

  private func attachMentioned(_ url: URL, replacing range: NSRange) {
    let length = (field.string as NSString).length
    if NSMaxRange(range) <= length {
      field.insertText("", replacementRange: range)
    }
    applyIngest(PasteboardIngest.attachments(for: [url], into: field.draft))
  }

  private func handlePaste(forcePlainText: Bool) {
    guard !asksByVoice else { return }
    applyIngest(
      PasteboardIngest.read(
        .general,
        into: field.draft,
        forcePlainText: forcePlainText || asksInRegion
      )
    )
  }

  private func applyIngest(_ outcome: PasteboardIngest.Outcome) {
    switch outcome {
    case let .attachments(attachments):
      field.insertAttachments(attachments)
      hideNotice()
    case let .plainText(text):
      field.insertPlainText(text)
      hideNotice()
    case let .tooManyFiles(limit):
      showError(String(localized: "Too many files — paste up to \(limit) at once."), look: .info(.doc))
    case .nothing:
      break
    }
    hintLabel.isHidden = !field.isEmptyPrompt
    syncPromptExpansion()
    syncPromptHeight()
    if isResultsExpanded {
      refreshResults(keepingSelection: true)
    }
  }
}

private final class PassThroughView: NSView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class HoverSensor: NSView {
  var onHoverChange: ((Bool) -> Void)?
  private(set) var isPointerInside = false
  private var trackingArea: NSTrackingArea?

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea {
      removeTrackingArea(trackingArea)
    }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingArea = area
  }

  override func mouseEntered(with event: NSEvent) {
    isPointerInside = true
    onHoverChange?(true)
  }

  override func mouseExited(with event: NSEvent) {
    isPointerInside = false
    onHoverChange?(false)
  }
}

private final class BolttyAIChromeView: NSView {
  override var allowsVibrancy: Bool { false }
}

private final class BolttyAIMarkView: NSImageView {
  var helpRows: [PaletteHelpRow] = []
  private var helpText: String?
  override var toolTip: String? {
    get { helpText }
    set {
      helpText = newValue
      super.toolTip = nil
      setAccessibilityHelp(newValue)
    }
  }
  private var helpArea: NSTrackingArea?
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let helpArea { removeTrackingArea(helpArea) }
    let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
    addTrackingArea(area)
    helpArea = area
  }
  override func mouseEntered(with event: NSEvent) {
    if let toolTip { PaletteHelpPresenter.shared.schedule(for: self, text: toolTip, rows: helpRows) }
  }
  override func mouseExited(with event: NSEvent) { PaletteHelpPresenter.shared.dismiss(for: self) }

  private let mascot = MascotNSView(conversationID: UUID(), look: MascotLook.face(for: nil))
  private(set) var mascotIdentity: UUID?
  private(set) var mascotEmotion: MascotEmotion?
  var mascotPaletteID: String? {
    mascot.isHidden ? nil : mascot.paletteID
  }
  var mascotLook: MascotLook? {
    mascot.isHidden ? nil : mascot.look
  }

  override var allowsVibrancy: Bool { false }

  func showMascot(
    conversationID: UUID,
    emotion: MascotEmotion,
    look: MascotLook
  ) {
    if mascotIdentity != conversationID {
      mascot.reseed(conversationID: conversationID, look: look)
    } else {
      mascot.apply(look: look)
    }
    mascotIdentity = conversationID
    mascotEmotion = emotion
    image = nil
    if mascot.superview == nil { addSubview(mascot) }
    mascot.isHidden = false
    mascot.emotion = emotion
    mascot.reduceMotion = MotionPreferences.reduceMotion
    needsLayout = true
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    sharpenMascot()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    sharpenMascot()
  }

  private func sharpenMascot() {
    guard let window else { return }
    let scale = window.backingScaleFactor * AgentPaletteMetrics.promptMascotSupersampling
    if mascot.renderScale != scale { mascot.renderScale = scale }
  }

  func pokeMascot() {
    guard !mascot.isHidden else { return }
    mascot.poke()
  }

  override func layout() {
    super.layout()
    let side = AgentPaletteMetrics.promptMascotSize
    mascot.frame = CGRect(
      x: bounds.midX - side / 2,
      y: bounds.midY - side / 2,
      width: side,
      height: side
    )
  }
}

@MainActor
final class PaletteSurfaceMotion: NSObject {
  private var link: CADisplayLink?
  private var watchdog: Timer?
  private var current = [CGFloat](repeating: 0, count: 4)
  private var velocity = [CGFloat](repeating: 0, count: 4)
  private var target = [CGFloat](repeating: 0, count: 4)
  private var lastTime: CFTimeInterval?
  private var initialized = false
  private let render: (CGRect) -> Void
  var response: CGFloat = AgentPaletteMetrics.surfaceResponse
  init(render: @escaping (CGRect) -> Void) { self.render = render }

  var isMoving: Bool { link != nil }

  var destination: CGRect { CGRect(x: target[0], y: target[1], width: target[2], height: target[3]) }

  @discardableResult
  func move(to rect: CGRect, in view: NSView, animated: Bool) -> Bool {
    let next = [rect.minX, rect.minY, rect.width, rect.height]
    if !initialized || !animated {
      initialized = true
      target = next
      settle()
      return false
    }
    guard next != target else { return false }
    target = next
    if link == nil {
      lastTime = nil
      let link = view.displayLink(target: self, selector: #selector(tick))
      link.preferredFrameRateRange = MotionPreferences.highFrameRateRange
      link.add(to: .main, forMode: .common)
      self.link = link
    }
    watchdog?.invalidate()
    let timer = Timer(timeInterval: Motion.scaled(1), repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.settle() }
    }
    RunLoop.main.add(timer, forMode: .common)
    watchdog = timer
    return true
  }

  func settle() {
    link?.invalidate()
    link = nil
    watchdog?.invalidate()
    watchdog = nil
    current = target
    velocity = [CGFloat](repeating: 0, count: 4)
    paint()
  }

  @objc private func tick() {
    guard !MotionPreferences.reduceMotion else { settle(); return }
    let now = Motion.now
    let dt = Self.step(from: lastTime, to: now)
    lastTime = now
    advance(by: dt)
  }

  /// Time the main thread was held, building a long chat, is not time the shell has moved.
  static func step(from last: CFTimeInterval?, to now: CFTimeInterval) -> CGFloat {
    guard let last else { return 1.0 / 120 }
    return CGFloat(min(max(0, now - last), 1.0 / 30))
  }

  func advance(by dt: CGFloat) {
    let omega: CGFloat = 2 * .pi / max(response, 0.01)
    let decay = exp(-omega * dt)
    for i in current.indices {
      let delta = current[i] - target[i]
      let c = velocity[i] + omega * delta
      current[i] = target[i] + (delta + c * dt) * decay
      velocity[i] = (velocity[i] - omega * c * dt) * decay
    }
    if zip(current, target).allSatisfy({ abs($0 - $1) < 0.1 }) && velocity.allSatisfy({ abs($0) < 1 }) {
      settle()
    } else { paint() }
  }

  private func paint() {
    render(CGRect(x: current[0], y: current[1], width: max(1, current[2]), height: max(1, current[3])))
  }
}

struct SurfaceResizeEdges: OptionSet, Equatable {
  let rawValue: Int
  static let left = SurfaceResizeEdges(rawValue: 1 << 0)
  static let right = SurfaceResizeEdges(rawValue: 1 << 1)
  static let bottom = SurfaceResizeEdges(rawValue: 1 << 2)

  static func at(_ point: NSPoint, of frame: CGRect) -> SurfaceResizeEdges? {
    regions(of: frame).first { $0.rect.contains(point) }?.edges
  }

  static func regions(
    of frame: CGRect
  ) -> [(rect: CGRect, edges: SurfaceResizeEdges, cursor: NSCursor.FrameResizePosition)] {
    let outer = AgentPaletteMetrics.surfaceResizeOuterGrip
    let inner = AgentPaletteMetrics.surfaceResizeInnerGrip
    let reach = AgentPaletteMetrics.surfaceResizeCornerReach
    let top = AgentPaletteMetrics.surfaceResizeTopClearance
    let corner = reach + outer
    let sideBottom = frame.minY + reach
    let sideHeight = max(0, frame.maxY - top - sideBottom)
    return [
      (CGRect(x: frame.maxX - reach, y: frame.minY - outer, width: corner, height: corner),
       [.right, .bottom], .bottomRight),
      (CGRect(x: frame.minX - outer, y: frame.minY - outer, width: corner, height: corner),
       [.left, .bottom], .bottomLeft),
      (CGRect(x: frame.minX - outer, y: sideBottom, width: outer + inner, height: sideHeight),
       .left, .left),
      (CGRect(x: frame.maxX - inner, y: sideBottom, width: outer + inner, height: sideHeight),
       .right, .right),
      (CGRect(x: frame.minX + reach, y: frame.minY - outer,
              width: max(0, frame.width - reach * 2), height: outer + inner),
       .bottom, .bottom),
    ]
  }
}

@MainActor
final class PaletteResizeGrabberView: NSView {
  var isHovered = false { didSet { if isHovered != oldValue { applyInk() } } }
  var isEngaged = false { didSet { if isEngaged != oldValue { applyInk() } } }

  private let arc = CAShapeLayer()

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    arc.fillColor = nil
    arc.lineWidth = AgentPaletteMetrics.resizeGrabberLineWidth
    arc.lineCap = .round
    arc.shadowColor = NSColor.black.cgColor
    arc.shadowOpacity = 0.35
    arc.shadowRadius = 2
    arc.shadowOffset = .zero
    layer?.addSublayer(arc)
    applyInk(animated: false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override var allowsVibrancy: Bool { false }

  func place(in rect: CGRect, corner: CGFloat) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    arc.frame = bounds
    let radius = max(1, corner + AgentPaletteMetrics.resizeGrabberOutset)
    let centre = CGPoint(x: rect.maxX - corner, y: rect.minY + corner)
    let half = AgentPaletteMetrics.resizeGrabberHalfAngle
    let diagonal = -CGFloat.pi / 4
    let path = CGMutablePath()
    path.addArc(
      center: centre, radius: radius,
      startAngle: diagonal - half, endAngle: diagonal + half, clockwise: false
    )
    arc.path = path
    CATransaction.commit()
  }

  private func applyInk(animated: Bool = true) {
    let ink = (isHovered || isEngaged
      ? AgentPaletteMetrics.resizeGrabberLitInk
      : AgentPaletteMetrics.resizeGrabberRestingInk).cgColor
    let previous = arc.presentation()?.strokeColor ?? arc.strokeColor
    arc.strokeColor = ink
    arc.shadowOpacity = isHovered || isEngaged ? 0.35 : 0
    guard animated, !MotionPreferences.reduceMotion else { return }
    let fade = CABasicAnimation(keyPath: "strokeColor")
    fade.fromValue = previous
    fade.toValue = ink
    fade.duration = Motion.quick
    fade.timingFunction = Motion.standardCurve
    arc.add(fade, forKey: "ink")
  }
}

private enum ResultLine {
  case heading(AgentHistory.Section, followsRows: Bool)
  case row(BolttyAISessionItem)
  case nowCard(BolttyAISessionItem, question: AgentQuestion?, height: CGFloat)
  case automation(AutomationListRow)
  case suggestion(AutomationSuggestion)
  case message(String)

  var listLine: ResultsListView.Line {
    switch self {
    case .heading(let section, let followsRows):
      ResultsListView.Line(
        id: section.id,
        height: AgentPaletteMetrics.historyHeaderHeight(for: section, followsRows: followsRows)
      )
    case .row(let item):
      ResultsListView.Line(id: item.id, height: AgentPaletteMetrics.resultsRowHeight)
    case .nowCard(let item, _, let height):
      ResultsListView.Line(id: "card.\(item.id.uuidString)", height: height)
    case .automation(let row):
      ResultsListView.Line(id: "automation.\(row.id.uuidString)", height: HistoryListMetrics.automationRowHeight)
    case .suggestion(let suggestion):
      ResultsListView.Line(id: "suggestion.\(suggestion.id)", height: HistoryListMetrics.suggestionRowHeight)
    case .message(let text):
      ResultsListView.Line(id: "message.\(text)", height: HistoryListMetrics.messageLineHeight)
    }
  }
}

/// Draws its subviews in their order, but VoiceOver reads `readsFirst` before the rest: the list's
/// pages stand over its rows, so they come after them in the view tree.
final class ReadingOrderView: NSView {
  var readsFirst: [NSView] = []

  override func accessibilityChildren() -> [Any]? {
    guard let children = super.accessibilityChildren() else { return nil }
    let isFirst = { (child: Any) in self.readsFirst.contains { $0 === child as AnyObject } }
    return children.filter(isFirst) + children.filter { !isFirst($0) }
  }
}
