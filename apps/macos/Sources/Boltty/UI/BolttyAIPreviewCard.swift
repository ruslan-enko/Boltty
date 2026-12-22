import AppKit

final class BolttyAIPreviewCard: NSView {
  var messageCountForTesting: Int { messageRows.count }
  func messageIdentityForTesting(_ id: String) -> ObjectIdentifier? { messageRows[id].map(ObjectIdentifier.init) }
  var bodyForTesting: String {
    guard bodyLabel.isHidden, let timeline else {
      return bodyLabel.attributedStringValue.string.replacingOccurrences(of: "\u{FFFC}", with: "")
    }
    return timeline.visibleMessages.isEmpty && timeline.preview.question == nil ? timeline.preview.displayBody : ""
  }
  var isScrollableForTesting: Bool { scroll.documentVisibleRect.height < content.frame.height }
  var viewportBoundsForTesting: NSRect { scroll.bounds }
  var scrollOffsetForTesting: CGFloat { scroll.documentVisibleRect.minY }
  func scrollForTesting(to points: CGFloat) {
    scroll.contentView.scroll(to: NSPoint(x: 0, y: points))
    scroll.reflectScrolledClipView(scroll.contentView)
  }
  var contentHeightForTesting: CGFloat { content.bounds.height }
  var latestOriginForTesting: CGFloat { latestOrigin.y }
  func scrollToLatestForTesting() { scrollToLatest() }
  var followsBottomForTesting: Bool { follow.followsEnd }
  var isLatestPillVisibleForTesting: Bool { offersLatest }



  var onClose: (() -> Void)?
  var onRecover: ((String) -> Void)?
  var onUseFile: ((URL) -> Void)?
  var onAction: ((ChatAction) -> Void)?
  var repeatMenu: ((String?) -> NSMenuItem?)?
  private var canFork = false
  private var forkAgents: [AgentId] = []
  private var canUndo = false
  var speakingMessageID: String? {
    didSet {
      guard speakingMessageID != oldValue else { return }
      for (id, row) in messageRows { row.isSpeaking = id == speakingMessageID }
    }
  }
  private var retriedReport: AgentFailureReport?
  private var failureWatch: DispatchWorkItem?
  private let recoverButton: PaletteIconButton = {
    let button = PaletteIconButton()
    button.translatesAutoresizingMaskIntoConstraints = false
    button.isBordered = false
    button.title = String(localized: "Restore Unsent Message")
    button.font = roundedAppFont(size: AgentPaletteMetrics.workLineFontSize)
    button.image = BolttyIcon.undoCircle.image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.workLineFontSize + 2))
    button.imagePosition = .imageLeading
    button.imageHugsTitle = true
    button.restingTint = PaletteInk.secondary
    button.hoverTint = PaletteInk.primary
    button.hoverBackground = .clear
    return button
  }()
  private let failureCard = BolttyAIFailureCard()
  var onCancelQueued: ((String) -> Void)?
  private let queuedRow = PaletteServiceStack(frame: .zero)
  private let queuedLabel = NSTextField(wrappingLabelWithString: "")
  private let cancelQueuedButton = GlassPillButton.titled(String(localized: "Edit Message"))
  private var queuedPrompt: String?

  var queuedTextForTesting: String? { queuedRow.isHidden ? nil : queuedLabel.stringValue }
  func cancelQueuedForTesting() { cancelQueued(cancelQueuedButton.button) }
  var optionsFooterForTesting: String? { optionsFooter.isHidden ? nil : optionsFooter.plainText }
  var chosenRowsForTesting: [Int] { optionRows.indices.filter { optionRows[$0].isChosen } }

  var failureCardForTesting: BolttyAIFailureCard { failureCard }
  var isFailureCardVisibleForTesting: Bool { !failureCard.isHidden }
  var filePathsForTesting: [String: [String]] {
    messageRows.mapValues(\.filePathsForTesting)
  }
  var messageFileRowsForTesting: [String: [PaletteFileRowView]] {
    messageRows.mapValues(\.fileRowsForTesting)
  }
  var messageSentCardsForTesting: [String: [PromptAttachmentCard]] {
    messageRows.mapValues(\.sentCardsForTesting)
  }
  func messageRowForTesting(_ id: String) -> PaletteChatMessageView? { messageRows[id] }
  var statusTextForTesting: String? { statusLabel.isHidden ? nil : statusLabel.stringValue }
  var isRecoverVisibleForTesting: Bool { !recoverButton.isHidden }
  private let messages = NSStackView()
  private let closeButton = GlassCircleButton(
    icon: .chevronLeft,
    accessibilityDescription: String(localized: "Back"),
    diameter: AgentPaletteMetrics.previewCloseDiameter,
    size: AgentPaletteMetrics.discArrowGlyphPointSize
  )
  private let minimalCloseButton = GlassCircleButton(
    icon: .xmark,
    accessibilityDescription: String(localized: "Close"),
    diameter: AgentPaletteMetrics.minimalChatDiscDiameter,
    size: AgentPaletteMetrics.minimalChatDiscGlyphPointSize
  )
  private let expandButton = GlassCircleButton(
    icon: .expand,
    accessibilityDescription: String(localized: "Expand"),
    diameter: AgentPaletteMetrics.minimalChatDiscDiameter,
    size: AgentPaletteMetrics.minimalChatDiscGlyphPointSize
  )

  var isMinimal = false {
    didSet {
      guard isMinimal != oldValue else { return }
      closeButton.isHidden = isMinimal
      minimalCloseButton.isHidden = !isMinimal
      expandButton.isHidden = !isMinimal
      if isMinimal, statusLabel.stringValue == Self.noOutput { statusLabel.isHidden = true }
      headerTitle.isHidden = isMinimal
      headerMenuButton.isHidden = isMinimal
      headerFace?.isHidden = isMinimal
      updateScrollEdge()
      needsLayout = true
    }
  }
  private let headerTitle = PaletteHeaderTitleField(labelWithString: "")
  private var renaming = false
  private lazy var renamingWidth = headerTitle.widthAnchor.constraint(
    equalTo: widthAnchor,
    constant: -2 * (AgentPaletteMetrics.previewCloseInset + AgentPaletteMetrics.previewCloseDiameter))
  var onRename: ((UUID, String) -> Void)?
  var chatMenu: ((UUID) -> NSMenu?)?
  private let headerMenuButton = HeaderMenuButton()
  var onRenameEnded: (() -> Void)?
  var isCloseVisibleForTesting: Bool { !closeButton.isHidden }
  private var messageRows: [String: PaletteChatMessageView] = [:]
  private var turnWorks: [String: PaletteTurnWorkView] = [:]
  private(set) var earlierItems = 0
  private var earlierIsScheduled = false
  private var earlierWait: TimeInterval = 0
  private var agentChanges: [String: PaletteAgentChangeView] = [:]
  private var timeCaptions: [String: PaletteAgentChangeView] = [:]
  private var openTurns: Set<String> = []
  private var heldTurns: Set<String> = []
  private var findTurns: Set<String> = []
  private var isHeldFoldScheduled = false
  private var shownOpenTurns: Set<String> { openTurns.union(heldTurns).union(findTurns) }
  var onQuoteStep: ((String) -> Void)?
  private var findQuery = ""
  private var findCurrent: Int?
  private let findLights = ChatFindHighlights()
  var onFindCountChange: ((Int) -> Void)?
  private var turnClock: Timer?
  private var reflowedWidth: CGFloat = 0
  private var isReflowSettleScheduled = false
  struct FlightOrigin {
    var frameInWindow: NSRect
    var image: NSImage?
  }
  private var fileFlightOrigins: [String: FlightOrigin] = [:]
  private var fileFlightOriginsAt: Date?
  private var wordsFlightOrigin: FlightOrigin?
  private(set) var fileFlightsForTesting: [(path: String, start: NSRect, landing: NSRect)] = []
  private(set) var fileFlightGrowsForTesting: [Bool] = []
  private(set) var fileFlightWhipsForTesting = 0
  private var follow = TranscriptFollow() {
    didSet { offersLatest = follow.offersLatest }
  }
  private var followLink: CADisplayLink?
  private var sendFlightRun = 0
  private var flightLandings: [Int: () -> Void] = [:]
  private var followSpring = TranscriptFollow.Spring(offset: 0)
  private var followResponse = AgentPaletteMetrics.transcriptFollowResponse
  private var followTime: CFTimeInterval = 0
  var turnWorkTextsForTesting: [String] {
    messages.arrangedSubviews.compactMap { ($0 as? PaletteTurnWorkView)?.textForTesting }
  }
  func turnWorkForTesting(_ id: String) -> PaletteTurnWorkView? { turnWorks[id] }
  var transcriptOrderForTesting: [String] {
    messages.arrangedSubviews.compactMap { view in
      if let work = view as? PaletteTurnWorkView { return "turn:" + work.turnID }
      return messageRows.first { $0.value === view }?.key
    }
  }
  private let deck = PaletteDeckView()
  private let deckPlan = PaletteDeckPlanView()
  var onPlanStepChosen: ((String?) -> Void)?
  var chosenPlanStep: String? { deckPlan.isHidden ? nil : deckPlan.chosen }

  func notePlanStep(_ words: String, delivered: Bool) -> String? {
    deckPlan.isHidden ? nil : deckPlan.note(words, delivered: delivered)
  }
  private let backgroundLine = PaletteBackgroundWorkView()
  var deckForTesting: PaletteDeckView { deck }
  private var streamedMessageID: String?
  private var shownReply: ShownReply?
  private let statusLabel = NSTextField(wrappingLabelWithString: "")
  private(set) var offersLatest = false {
    didSet { if offersLatest != oldValue { onOffersLatestChange?(offersLatest) } }
  }
  var onOffersLatestChange: ((Bool) -> Void)?
  private let scroll = TranscriptScrollView()
  var transcriptScroll: NSScrollView { scroll }
  private let content = FlippedStackView()
  private let document = DeckFlippedView()
  private var timeline: ChatTimeline?
  private var displayedPreview: BolttyAISessionPreview? { timeline?.preview }
  private let options = NSStackView()
  private let optionsFooter = CardKeyHintsView()
  private let permissionWell = BolttyAICommandWell(frame: .zero)
  private let approvalHost = NSView()
  private var approvalBar: BolttyAIApprovalBar?
  private var composerHasWords = false
  private var optionRows: [BolttyAIOptionRow] = []
  private var question: AgentQuestion?
  private var chosenOptions: Set<Int> = []
  private var focusedOption = 0

  var onAnswer: ((AgentQuestion, [String]) -> Void)?
  var onChoose: (() -> Void)?

  var optionLabelsForTesting: [String] { optionRows.map(\.label) }
  var chosenOptionLabelsForTesting: [String] { chosenValues }
  private let questionSurface = PaletteServiceStack(frame: .zero)
  private let questionTitle = NSTextField(labelWithString: "")
  private var questionWidthConstraints: [NSLayoutConstraint] = []
  var questionTitleForTesting: String? { questionTitle.isHidden ? nil : questionTitle.stringValue }
  private let bodyLabel = NSTextField(wrappingLabelWithString: "")

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true

    bodyLabel.translatesAutoresizingMaskIntoConstraints = false
    bodyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    scroll.drawsBackground = false
    scroll.automaticallyAdjustsContentInsets = false
    scroll.contentInsets = NSEdgeInsets(
      top: AgentPaletteMetrics.previewHeaderHeight,
      left: 0,
      bottom: AgentPaletteMetrics.previewContentVerticalPadding,
      right: 0
    )
    applyFloatingBottomInset()
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = false
    scroll.verticalScrollElasticity = .none
    scroll.horizontalScrollElasticity = .none
    scroll.autohidesScrollers = true
    scroll.borderType = .noBorder
    scroll.scrollerStyle = .overlay
    scroll.verticalScroller = PaletteInvisibleScroller()
    scroll.scrollerStyle = .overlay
    scroll.scrollerKnobStyle = .light
    content.orientation = .vertical
    content.alignment = .leading
    content.spacing = AgentPaletteMetrics.previewOptionsTopSpacing
    content.translatesAutoresizingMaskIntoConstraints = false
    messages.orientation = .vertical
    messages.alignment = .leading
    messages.spacing = AgentPaletteMetrics.previewMessageSpacing
    messages.translatesAutoresizingMaskIntoConstraints = false
    messages.setHuggingPriority(.defaultHigh, for: .vertical)
    content.setHuggingPriority(.defaultLow - 1, for: .vertical)
    statusLabel.translatesAutoresizingMaskIntoConstraints = false
    statusLabel.textColor = .secondaryLabelColor
    statusLabel.font = roundedAppFont(size: AgentPaletteMetrics.previewBodyFontSize)
    bodyLabel.isSelectable = true
    bodyLabel.allowsEditingTextAttributes = true
    optionsFooter.isHidden = true

    queuedLabel.translatesAutoresizingMaskIntoConstraints = false
    queuedLabel.font = roundedAppFont(size: AgentPaletteMetrics.previewBodyFontSize)
    queuedLabel.textColor = PaletteInk.primary
    queuedLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    cancelQueuedButton.translatesAutoresizingMaskIntoConstraints = false
    cancelQueuedButton.button.target = self
    cancelQueuedButton.button.action = #selector(cancelQueued(_:))
    cancelQueuedButton.setAccessibilityIdentifier("boltty.ask.chat.cancelQueued")
    cancelQueuedButton.button.setContentHuggingPriority(.required, for: .horizontal)
    queuedRow.orientation = .vertical
    queuedRow.alignment = .leading
    queuedRow.spacing = AgentPaletteMetrics.serviceActionsGap
    queuedRow.translatesAutoresizingMaskIntoConstraints = false
    queuedRow.setViews([queuedLabel, cancelQueuedButton], in: .leading)
    queuedRow.toolTip = String(localized: "Sends after this turn finishes.")
    queuedLabel.widthAnchor.constraint(equalTo: queuedRow.widthAnchor,
      constant: -AgentPaletteMetrics.failureCardPadding * 2).isActive = true
    queuedRow.isHidden = true

    questionTitle.font = PaletteServiceStack.eyebrowFont
    questionTitle.textColor = PaletteInk.secondary
    questionTitle.lineBreakMode = .byTruncatingTail
    questionTitle.isHidden = true
    permissionWell.isHidden = true
    permissionWell.onResize = { [weak self] in
      self?.needsLayout = true
      self?.superview?.needsLayout = true
    }
    approvalHost.translatesAutoresizingMaskIntoConstraints = false
    approvalHost.isHidden = true
    questionSurface.setViews([questionTitle, bodyLabel, permissionWell,
                              options, optionsFooter, approvalHost], in: .leading)
    questionSurface.setStyled(false)
    content.setViews(
      [messages, deck, questionSurface, deckPlan, backgroundLine, queuedRow, statusLabel, failureCard, recoverButton],
      in: .leading
    )
    deck.isHidden = true
    deck.onResize = { [weak self] in
      self?.needsLayout = true
      self?.superview?.needsLayout = true
    }
    deck.onAsk = { [weak self] in self?.onQuoteStep?($0) }
    deckPlan.isHidden = true
    deckPlan.onResize = deck.onResize
    deckPlan.onSteer = { [weak self] in self?.onAction?(.steer($0)) }
    deckPlan.onChoose = { [weak self] in self?.onPlanStepChosen?($0) }
    backgroundLine.isHidden = true
    backgroundLine.onStop = { [weak self] in self?.onAction?(.stopBackgroundWork($0)) }
    recoverButton.target = self
    recoverButton.action = #selector(recoverPrompt)
    recoverButton.isHidden = true
    failureCard.isHidden = true
    failureCard.onAction = { [weak self] action in
      if case let .retry(prompt) = action { self?.retry(prompt) } else { self?.onAction?(action) }
    }
    document.translatesAutoresizingMaskIntoConstraints = false
    document.wantsLayer = true
    document.addSubview(content)
    scroll.documentView = document
    scroll.contentView.scroll(to: restingScrollOrigin)
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.wantsLayer = true
    configureScrollEdge()
    addSubview(scroll)
    closeButton.button.image = BolttyIcon.chevronLeft.image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.discArrowGlyphPointSize),
      nudgedLeft: AgentPaletteMetrics.previewCloseGlyphNudge,
      description: String(localized: "Back")
    )
    closeButton.button.toolTip = String(localized: "Back")
    closeButton.button.helpShortcut = "Esc"
    closeButton.button.target = self
    closeButton.button.action = #selector(closeChat)
    closeButton.button.setAccessibilityIdentifier("boltty.ask.chat.close")
    addSubview(closeButton)
    for (disc, tip, key, action) in [
      (minimalCloseButton, String(localized: "Close"), "Esc", #selector(closeChat)),
      (expandButton, String(localized: "Expand"), "", #selector(expandChat)),
    ] {
      disc.button.toolTip = tip
      if !key.isEmpty { disc.button.helpShortcut = key }
      disc.button.target = self
      disc.button.action = action
      disc.isHidden = true
      disc.translatesAutoresizingMaskIntoConstraints = false
      addSubview(disc)
    }

    headerTitle.font = roundedAppFont(size: AgentPaletteMetrics.typeSecondary, weight: .semibold)
    headerTitle.textColor = PaletteInk.primary
    headerTitle.alignment = .center
    headerTitle.lineBreakMode = .byTruncatingTail
    headerTitle.maximumNumberOfLines = 1
    headerTitle.isSelectable = false
    headerTitle.setAccessibilityElement(false)
    headerTitle.translatesAutoresizingMaskIntoConstraints = false
    headerTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    headerTitle.focusRingType = .none
    headerTitle.delegate = self
    headerMenuButton.target = self
    headerMenuButton.action = #selector(showChatMenu)
    headerMenuButton.cornerRadius = AgentPaletteMetrics.headerMenuHeight / 2
    headerMenuButton.setAccessibilityLabel(String(localized: "Chat Menu"))
    headerMenuButton.setContentHuggingPriority(.init(1), for: .horizontal)
    headerMenuButton.setContentCompressionResistancePriority(.init(1), for: .horizontal)
    headerMenuButton.showsChevron = false
    addSubview(headerMenuButton)
    addSubview(headerTitle)
    let titleRoom = AgentPaletteMetrics.previewCloseInset + AgentPaletteMetrics.previewCloseDiameter
      + AgentPaletteMetrics.previewHeaderTitleGap
    NSLayoutConstraint.activate([
      headerTitle.centerXAnchor.constraint(
        equalTo: centerXAnchor,
        constant: (AgentPaletteMetrics.headerFaceSize + AgentPaletteMetrics.headerFaceGap) / 2),
      headerTitle.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
      headerTitle.leadingAnchor.constraint(
        greaterThanOrEqualTo: leadingAnchor,
        constant: titleRoom + AgentPaletteMetrics.headerFaceSize + AgentPaletteMetrics.headerFaceGap
          + AgentPaletteMetrics.headerMenuPadding),
      headerTitle.trailingAnchor.constraint(
        lessThanOrEqualTo: trailingAnchor, constant: -titleRoom - AgentPaletteMetrics.headerMenuPadding),
      headerMenuButton.leadingAnchor.constraint(
        equalTo: headerTitle.leadingAnchor, constant: -AgentPaletteMetrics.headerMenuPadding),
      headerMenuButton.trailingAnchor.constraint(
        equalTo: headerTitle.trailingAnchor, constant: AgentPaletteMetrics.headerMenuPadding),
      headerMenuButton.centerYAnchor.constraint(equalTo: headerTitle.centerYAnchor),
      headerMenuButton.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.headerMenuHeight),
      closeButton.leadingAnchor.constraint(
        equalTo: leadingAnchor,
        constant: AgentPaletteMetrics.previewCloseInset
      ),
      closeButton.topAnchor.constraint(
        equalTo: topAnchor,
        constant: AgentPaletteMetrics.previewCloseInset
      ),
      minimalCloseButton.trailingAnchor.constraint(
        equalTo: trailingAnchor,
        constant: -AgentPaletteMetrics.previewCloseInset
          - (AgentPaletteMetrics.previewCloseDiameter - AgentPaletteMetrics.minimalChatDiscDiameter) / 2),
      minimalCloseButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
      expandButton.trailingAnchor.constraint(
        equalTo: minimalCloseButton.leadingAnchor, constant: -AgentPaletteMetrics.minimalChatDiscGap),
      expandButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
      messages.widthAnchor.constraint(equalTo: content.widthAnchor),
      deck.widthAnchor.constraint(equalTo: content.widthAnchor),
      deckPlan.widthAnchor.constraint(equalTo: content.widthAnchor),
      backgroundLine.widthAnchor.constraint(equalTo: content.widthAnchor),
      statusLabel.widthAnchor.constraint(equalTo: content.widthAnchor),
      failureCard.widthAnchor.constraint(equalTo: content.widthAnchor),
    ])

    scroll.onScrollUp = { [weak self] in
      guard let self else { return }
      self.stopEasing()
      self.follow.personScrolledUp()
    }
    scroll.contentView.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(clipViewDidScroll),
      name: NSView.boundsDidChangeNotification,
      object: scroll.contentView
    )

    options.orientation = .vertical
    options.alignment = .leading
    options.distribution = .fill
    options.spacing = AgentPaletteMetrics.previewOptionSpacing
    options.translatesAutoresizingMaskIntoConstraints = false
    options.isHidden = true

    let horizontal = AgentPaletteMetrics.previewContentHorizontalPadding
    let top = scroll.topAnchor.constraint(equalTo: topAnchor)
    let bottom = scroll.bottomAnchor.constraint(equalTo: bottomAnchor)
    top.priority = .defaultHigh
    bottom.priority = .defaultHigh
    setContentCompressionResistancePriority(.defaultLow, for: .vertical)

    NSLayoutConstraint.activate([
      scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
      top,
      bottom,

      document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
      document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
      document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
      content.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: horizontal),
      content.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -horizontal),
      content.topAnchor.constraint(equalTo: document.topAnchor),
      content.bottomAnchor.constraint(equalTo: document.bottomAnchor),
      questionSurface.widthAnchor.constraint(equalTo: content.widthAnchor),
      queuedRow.widthAnchor.constraint(equalTo: content.widthAnchor),
    ])

    questionWidthConstraints = [bodyLabel, options, optionsFooter,
                                permissionWell, approvalHost].map {
      $0.widthAnchor.constraint(equalTo: questionSurface.widthAnchor)
    }
    NSLayoutConstraint.activate(questionWidthConstraints)
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityIdentifier("boltty.ask.preview")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private var contentLayoutWidth: CGFloat {
    let cardWidth = bounds.width > 0 ? bounds.width : AgentPaletteMetrics.promptSize.width
    return max(1, cardWidth - AgentPaletteMetrics.previewContentHorizontalPadding * 2)
  }

  override func layout() {
    super.layout()
    updateScrollEdge()
    if follow.laidOut() { scrollToLatest() }
    if abs(bounds.width - reflowedWidth) > 0.5 {
      reflowedWidth = bounds.width
      scheduleReflowSettle()
    }
    let width = contentLayoutWidth
    deck.fit(width: width)
    deckPlan.fit(width: width)
    let bodyWidth = width - (question == nil ? 0 : AgentPaletteMetrics.failureCardPadding * 2)
    guard bodyWidth > 0 else { return }
    for label in [bodyLabel] where abs(label.preferredMaxLayoutWidth - bodyWidth) > 0.5 {
      label.preferredMaxLayoutWidth = bodyWidth
      label.invalidateIntrinsicContentSize()
    }
    let queuedWidth = width - AgentPaletteMetrics.failureCardPadding * 2
    if abs(queuedLabel.preferredMaxLayoutWidth - queuedWidth) > 0.5 {
      queuedLabel.preferredMaxLayoutWidth = queuedWidth
      queuedLabel.invalidateIntrinsicContentSize()
    }
  }

  private func scheduleReflowSettle() {
    guard !isReflowSettleScheduled else { return }
    isReflowSettleScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.isReflowSettleScheduled = false
      self.layoutSubtreeIfNeeded()
      if self.follow.reflowed() { self.scrollToLatest() }
    }
  }

  func prepareFileFlights(_ origins: [String: FlightOrigin]) {
    fileFlightOrigins = origins
    fileFlightOriginsAt = Date()
  }

  private func queuedWordsSnapshot() -> FlightOrigin? {
    let bounds = queuedLabel.bounds
    guard queuedLabel.window != nil, bounds.width > 1, bounds.height > 1,
          let rep = queuedLabel.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
    queuedLabel.cacheDisplay(in: bounds, to: rep)
    let image = NSImage(size: bounds.size)
    image.addRepresentation(rep)
    return FlightOrigin(frameInWindow: queuedLabel.convert(bounds, to: nil), image: image)
  }

  func prepareWordsFlight(_ origin: FlightOrigin?) {
    wordsFlightOrigin = origin
    fileFlightOriginsAt = Date()
  }

  private func takeFileFlightOrigins() -> [String: FlightOrigin] {
    defer {
      fileFlightOrigins = [:]
      wordsFlightOrigin = nil
      fileFlightOriginsAt = nil
    }
    guard let at = fileFlightOriginsAt, Date().timeIntervalSince(at) < 2 else { return [:] }
    return fileFlightOrigins
  }

  private func launch(_ message: ConversationMessage, from origin: NSPoint) {
    let spoken = fileFlightOriginsAt.map { Date().timeIntervalSince($0) < 2 } == true
      ? wordsFlightOrigin : nil
    let origins = takeFileFlightOrigins()
    fileFlightsForTesting = []
    fileFlightGrowsForTesting = []
    guard let row = messageRows[message.id], let window, window.isVisible else { return }
    guard !MotionPreferences.reduceMotion else {
      MotionPreferences.fadeIn(row, over: Motion.standard)
      return
    }
    let target = scroll.contentView.bounds.origin
    let landing = convert(row.bounds, from: row)
    let landedBubble = convert(row.bubbleFrameForFlight, from: row)
    let cards = row.fileCardsForFlight.map { card in
      (card.path, card.name, convert(card.frame, from: row))
    }
    let words = row.drawsBubble ? NSRect(
      x: landing.minX, y: landedBubble.minY, width: landing.width, height: landedBubble.height
    ) : nil
    let lead = words ?? cards.last?.2 ?? landing
    let liftOff = max(composerBottomInset / 2, lead.height / 2)
    let rise = liftOff - lead.midY

    var risers: [(view: NSView, landing: NSPoint)] = []
    var wordsMorph: WordsMorph?
    if let words {
      var typed = message
      typed.parts.removeAll { part in
        if case let .attachment(attachment) = part { return attachment.url != nil }
        return false
      }
      let ghostFrame = isFlipped
        ? NSRect(x: landing.minX, y: landedBubble.minY,
                 width: landing.width, height: landing.maxY - landedBubble.minY)
        : NSRect(x: landing.minX, y: landing.minY,
                 width: landing.width, height: landedBubble.maxY - landing.minY)
      let ghost = PaletteChatMessageView(message: typed)
      ghost.translatesAutoresizingMaskIntoConstraints = true
      ghost.frame = ghostFrame.offsetBy(dx: 0, dy: rise)
      addSubview(ghost, positioned: .above, relativeTo: scroll)
      ghost.layoutSubtreeIfNeeded()
      if let spoken, let image = spoken.image,
         let morph = makeWordsMorph(ghost, landing: ghostFrame, row: row, from: spoken, image: image) {
        wordsMorph = morph
      } else {
        risers.append((ghost, ghostFrame.origin))
      }
    }
    var morphs: [(card: NSView, chip: NSImageView?, grow: CATransform3D?)] = []
    var whips: [PaletteWhipView] = []
    for (path, name, landed) in cards {
      let card = PromptAttachmentCard(
        sentPath: path, name: name, corner: AgentPaletteMetrics.attachmentCardCornerInChat)
      card.translatesAutoresizingMaskIntoConstraints = true
      card.frame = landed
      addSubview(card, positioned: .above, relativeTo: scroll)
      card.layoutSubtreeIfNeeded()
      guard let chip = origins[path] else {
        card.setFrameOrigin(landed.origin.applying(.init(translationX: 0, y: rise)))
        risers.append((card, landed.origin))
        fileFlightsForTesting.append((path, card.frame, landed))
        continue
      }
      let start = convert(chip.frameInWindow, from: nil)
      var picture: NSImageView?
      if let whip = makeWhip(chip.image, from: start, to: landed, above: card) {
        whips.append(whip)
      } else if let image = chip.image {
        let view = NSImageView(frame: start)
        view.image = image
        view.imageScaling = .scaleAxesIndependently
        view.wantsLayer = true
        addSubview(view, positioned: .above, relativeTo: card)
        picture = view
      }
      let grow = card.layer.flatMap { Self.transform(of: $0, showing: start, framedAt: landed) }
      morphs.append((card, picture, grow))
      fileFlightsForTesting.append((path, start, landed))
      fileFlightGrowsForTesting.append(grow != nil)
    }
    fileFlightWhipsForTesting = whips.count

    row.alphaValue = 0
    follow.flightBegan()
    let duration = AgentPaletteMetrics.previewSendFlightDuration
    let ghosts = risers.map(\.view) + morphs.flatMap { [$0.card, $0.chip].compactMap { $0 } }
      + whips + [wordsMorph?.bubble, wordsMorph?.typed, wordsMorph?.landed].compactMap { $0 }
    // The clip view's animator() runs on the main thread, which a starting turn keeps busy.
    sendFlightRun += 1
    let run = sendFlightRun
    flightLandings[run] = { [weak self, weak row] in
      ghosts.forEach { $0.removeFromSuperview() }
      row?.alphaValue = 1
      guard let self else { return }
      self.scroll.reflectScrolledClipView(self.scroll.contentView)
      if self.follow.flightLanded() { self.followLatest() }
    }
    // A completion block can be lost (the panel ordered out mid-flight); the timer lands it then.
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(Motion.scaled(duration) + AgentPaletteMetrics.lightboxCloseGrace))
      self?.landFlight(run)
    }
    CATransaction.begin()
    CATransaction.setCompletionBlock { [weak self] in
      MainActor.assumeIsolated { self?.landFlight(run) }
    }
    let clip = scroll.contentView
    clip.setBoundsOrigin(origin)
    let before = scrollPlace
    clip.setBoundsOrigin(target)
    scroll.reflectScrolledClipView(clip)
    glideScroll(from: before, over: duration, key: "sendScroll")
    for riser in risers {
      let start = riser.view.frame.origin
      riser.view.setFrameOrigin(riser.landing)
      riser.view.wantsLayer = true
      riser.view.layer?.add(Self.glide(
        "position", by: CGPoint(x: start.x - riser.landing.x, y: start.y - riser.landing.y),
        over: duration), forKey: "sendRise")
    }
    for morph in morphs {
      if let layer = morph.card.layer, let from = morph.grow {
        let grow = CABasicAnimation(keyPath: "transform")
        grow.fromValue = NSValue(caTransform3D: from)
        grow.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        grow.duration = duration
        grow.timingFunction = Motion.emphasizedCurve
        layer.add(grow, forKey: "sendFlight")
      }
      morph.card.layer?.add(Self.fade([0, 1, 1], at: [0, 0.5, 1], over: duration), forKey: "sendFade")
      morph.chip?.layer?.add(Self.fade([1, 0, 0], at: [0, 0.4, 1], over: duration), forKey: "sendFade")
    }
    if let wordsMorph {
      let grow = CABasicAnimation(keyPath: "transform")
      grow.fromValue = NSValue(caTransform3D: wordsMorph.from)
      grow.toValue = NSValue(caTransform3D: CATransform3DIdentity)
      grow.duration = duration
      grow.timingFunction = Motion.emphasizedCurve
      wordsMorph.bubble.layer?.add(grow, forKey: "sendFlight")
      wordsMorph.bubble.layer?.add(
        Self.fade([0, 1, 1], at: [0, 0.12, 1], over: duration), forKey: "sendFade")
      let rise = { (words: NSView) in
        words.layer?.add(Self.glide(
          "position", by: CGPoint(x: -wordsMorph.by.x, y: -wordsMorph.by.y), over: duration),
          forKey: "sendRise")
      }
      rise(wordsMorph.landed)
      if wordsMorph.linesMatch {
        rise(wordsMorph.typed)
        wordsMorph.typed.layer?.add(
          Self.fade([1, 1, 0, 0], at: [0, 0.1, 0.5, 1], over: duration), forKey: "sendFade")
        wordsMorph.landed.layer?.add(
          Self.fade([0, 0, 1, 1], at: [0, 0.1, 0.5, 1], over: duration), forKey: "sendFade")
      } else {
        wordsMorph.typed.layer?.add(
          Self.fade([1, 0, 0], at: [0, 0.15, 1], over: duration), forKey: "sendFade")
        wordsMorph.landed.layer?.add(
          Self.fade([0, 1, 1], at: [0, 0.45, 1], over: duration), forKey: "sendFade")
      }
    }
    whips.forEach { $0.start() }
    if morphs.contains(where: { $0.chip != nil }) {
      NSAnimationContext.runAnimationGroup { context in
        context.duration = duration
        context.timingFunction = Motion.emphasizedCurve
        context.allowsImplicitAnimation = true
        for morph in morphs { morph.chip?.animator().frame = morph.card.frame }
      }
    }
    CATransaction.commit()
  }

  private struct WordsMorph {
    var bubble: NSView
    var from: CATransform3D
    var typed: NSImageView
    var landed: NSImageView
    var by: CGPoint
    var linesMatch: Bool
  }

  private func makeWordsMorph(
    _ bubble: NSView, landing: NSRect, row: PaletteChatMessageView,
    from spoken: FlightOrigin, image: NSImage
  ) -> WordsMorph? {
    guard !isFlipped, let ghost = bubble as? PaletteChatMessageView,
          let landedWords = row.bubbleTextSnapshotForFlight() else { return nil }
    bubble.frame = landing
    bubble.wantsLayer = true
    bubble.layoutSubtreeIfNeeded()
    ghost.hidesBubbleTextForFlight()
    guard let layer = bubble.layer else { return nil }
    let typedFrame = convert(spoken.frameInWindow, from: nil)
    let textFrame = convert(landedWords.frame, from: row)
    let by = CGPoint(x: textFrame.midX - typedFrame.midX, y: textFrame.midY - typedFrame.midY)

    let scale: CGFloat = AgentPaletteMetrics.sendWordsBubbleStartScale
    let position = layer.position
    let anchor = CGPoint(x: textFrame.midX, y: textFrame.midY)
    let target = CGPoint(x: typedFrame.midX, y: typedFrame.midY)
    let shift = CGPoint(
      x: target.x - position.x - scale * (anchor.x - position.x),
      y: target.y - position.y - scale * (anchor.y - position.y))
    let from = CATransform3DScale(CATransform3DMakeTranslation(shift.x, shift.y, 0), scale, scale, 1)

    func picture(_ image: NSImage, at frame: NSRect) -> NSImageView {
      let view = NSImageView(frame: frame)
      view.image = image
      view.imageScaling = .scaleNone
      view.wantsLayer = true
      addSubview(view, positioned: .above, relativeTo: bubble)
      return view
    }
    let linesMatch = abs(typedFrame.width - textFrame.width) < 2
      && abs(typedFrame.height - textFrame.height) < 2
    let typed = picture(image, at: linesMatch ? typedFrame.offsetBy(dx: by.x, dy: by.y) : typedFrame)
    let landed = picture(landedWords.image, at: textFrame)
    return WordsMorph(
      bubble: bubble, from: from, typed: typed, landed: landed, by: by, linesMatch: linesMatch)
  }

  /// Additive, so the model value is already where it ends and anything AppKit
  /// sets on the layer meanwhile does not cut the flight short.
  private static var personJustActed: Bool {
    guard let event = NSApp.currentEvent,
          [.keyDown, .leftMouseDown, .leftMouseUp].contains(event.type) else { return false }
    return ProcessInfo.processInfo.systemUptime - event.timestamp < 1
  }

  private func retry(_ prompt: String) {
    retriedReport = failureCard.shownReport
    leaveFading(failureCard)
    failureCard.isHidden = true
    layoutSubtreeIfNeeded()
    onAction?(.retry(prompt))
    watchFailure(retriedReport, within: Self.retryStartGrace)
  }

  private static let retryStartGrace: TimeInterval = 3

  private func watchFailure(_ report: AgentFailureReport?, within grace: TimeInterval? = nil) {
    failureWatch?.cancel()
    failureWatch = nil
    let due = grace ?? report?.retryReturns.map { $0.timeIntervalSinceNow + 1 }
    guard let due, report != nil else { return }
    let watch = DispatchWorkItem { [weak self] in
      guard let self, let preview = self.timeline?.preview else { return }
      self.retriedReport = nil
      self.showFailure(AgentFailureReport.make(from: preview))
    }
    failureWatch = watch
    DispatchQueue.main.asyncAfter(deadline: .now() + max(0, due), execute: watch)
  }

  private func showFailure(_ report: AgentFailureReport?) {
    guard let report else { return }
    let wasHidden = failureCard.isHidden
    failureCard.apply(report)
    failureCard.isHidden = false
    if wasHidden { MotionPreferences.fadeIn(failureCard, over: Motion.standard) }
    layoutSubtreeIfNeeded()
    if follow.follows(changedConversation: false, sent: false) { followLatest() }
    watchFailure(report)
  }

  private func leaveFading(_ card: NSView) {
    guard window?.isVisible == true, !card.isHidden, let host = card.superview,
          card.bounds.width > 1, card.bounds.height > 1,
          let rep = card.bitmapImageRepForCachingDisplay(in: card.bounds) else { return }
    card.cacheDisplay(in: card.bounds, to: rep)
    let image = NSImage(size: card.bounds.size)
    image.addRepresentation(rep)
    let ghost = NSImageView(frame: card.frame)
    ghost.image = image
    ghost.imageScaling = .scaleNone
    host.addSubview(ghost, positioned: .above, relativeTo: card)
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Motion.quick
      context.timingFunction = Motion.emphasizedCurve
      ghost.animator().alphaValue = 0
    } completionHandler: { [weak ghost] in
      MainActor.assumeIsolated { ghost?.removeFromSuperview() }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + Motion.scaled(Motion.quick) + AgentPaletteMetrics.lightboxCloseGrace) {
      [weak ghost] in ghost?.removeFromSuperview()
    }
  }

  private var scrollPlace: (clip: CGPoint?, document: CGPoint?) {
    (scroll.contentView.layer?.bounds.origin, document.layer?.position)
  }

  private func glideScroll(
    from before: (clip: CGPoint?, document: CGPoint?), over duration: TimeInterval, key: String
  ) {
    for (layer, keyPath, start, end) in [
      (scroll.contentView.layer, "bounds.origin", before.clip, scroll.contentView.layer?.bounds.origin),
      (document.layer, "position", before.document, document.layer?.position),
    ] {
      guard let layer, let start, let end, hypot(start.x - end.x, start.y - end.y) > 0.5 else { continue }
      layer.add(Self.glide(
        keyPath, by: CGPoint(x: start.x - end.x, y: start.y - end.y), over: duration), forKey: key)
      return
    }
  }

  private static func glide(_ keyPath: String, by offset: CGPoint, over duration: TimeInterval) -> CAAnimation {
    let glide = CABasicAnimation(keyPath: keyPath)
    glide.isAdditive = true
    glide.fromValue = NSValue(point: offset)
    glide.toValue = NSValue(point: .zero)
    glide.duration = duration
    glide.timingFunction = Motion.emphasizedCurve
    return glide
  }

  private func makeWhip(
    _ image: NSImage?, from start: NSRect, to landed: NSRect, above card: NSView
  ) -> PaletteWhipView? {
    guard let picture = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
      return nil
    }
    let room = AgentPaletteMetrics.whipReach(height: max(start.height, landed.height))
    let stretch = start.union(landed).insetBy(dx: -room, dy: -room)
    let local = { (rect: NSRect) in rect.offsetBy(dx: -stretch.minX, dy: -stretch.minY) }
    guard !isFlipped, let whip = PaletteWhipView.make(
      image: picture, from: local(start), to: local(landed),
      duration: AgentPaletteMetrics.previewSendFlightDuration)
    else { return nil }
    whip.frame = stretch
    addSubview(whip, positioned: .above, relativeTo: card)
    return whip
  }

  private static func fade(_ values: [Double], at times: [Double], over duration: TimeInterval) -> CAAnimation {
    let fade = CAKeyframeAnimation(keyPath: "opacity")
    fade.values = values
    fade.keyTimes = times.map { NSNumber(value: $0) }
    fade.duration = duration
    fade.fillMode = .forwards
    fade.isRemovedOnCompletion = false
    return fade
  }

  static func transform(of layer: CALayer, showing target: NSRect, framedAt framed: NSRect) -> CATransform3D? {
    guard framed.height > 0, abs(layer.frame.midX - framed.midX) < 0.5,
          abs(layer.frame.height - framed.height) < 0.5 else { return nil }
    let up: CGFloat
    if abs(layer.frame.midY - framed.midY) < 0.5 {
      up = 1
    } else if let superlayer = layer.superlayer,
              abs(layer.frame.midY - (superlayer.bounds.height - framed.midY)) < 0.5 {
      up = -1
    } else {
      return nil
    }
    let scale = max(0.1, min(1, target.height / framed.height))
    let goal = CGPoint(
      x: layer.frame.midX + (target.midX - framed.midX),
      y: layer.frame.midY + (target.midY - framed.midY) * up)
    let size = layer.bounds.size
    let saved = layer.transform
    defer {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      layer.transform = saved
      CATransaction.commit()
    }
    for side: CGFloat in [1, -1] {
      let toCentre = CGPoint(
        x: (0.5 - layer.anchorPoint.x) * size.width,
        y: (0.5 - layer.anchorPoint.y) * size.height * side)
      let candidate = CATransform3DConcat(
        CATransform3DMakeScale(scale, scale, 1),
        CATransform3DMakeTranslation(
          goal.x - layer.frame.midX + (1 - scale) * toCentre.x,
          goal.y - layer.frame.midY + (1 - scale) * toCentre.y, 0))
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      layer.transform = candidate
      CATransaction.commit()
      let shown = layer.frame
      if hypot(shown.midX - goal.x, shown.midY - goal.y) < 1,
         abs(shown.height - framed.height * scale) < 1 { return candidate }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      layer.transform = saved
      CATransaction.commit()
    }
    return nil
  }

  @objc private func clipViewDidScroll() {
    let heard = follow.scrolled(
      to: scroll.contentView.bounds.origin.y,
      distanceFromEnd: distanceFromEnd,
      hasTranscript: displayedPreview?.messages.isEmpty == false)
    if case .person(stoppedEasing: true) = heard { stopEasing() }
    scheduleEarlier()
    foldHeldTurnsAtTheEnd()
  }

  private func foldHeldTurnsAtTheEnd() {
    guard !heldTurns.isEmpty, !isHeldFoldScheduled else { return }
    isHeldFoldScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.isHeldFoldScheduled = false
      guard !self.heldTurns.isEmpty, self.follow.followsEnd, self.follow.move == .still, self.distanceFromEnd <= 1,
            let timeline = self.timeline else { return }
      self.heldTurns.removeAll()
      self.renderTranscript(timeline, changedConversation: false)
      self.layoutSubtreeIfNeeded()
      self.scrollToLatest()
    }
  }

  @objc func scrollToLatest() {
    stopEasing()
    scroll.contentView.scroll(to: latestOrigin)
    scroll.reflectScrolledClipView(scroll.contentView)
    follow.jumped()
  }

  // The visible rect stops at the document, so scrolling within the composer's inset read as still at the end.
  private var distanceFromEnd: CGFloat {
    latestOrigin.y - scroll.contentView.bounds.origin.y
  }

  private var latestOrigin: NSPoint {
    NSPoint(x: 0, y: max(
      -scroll.contentInsets.top,
      content.bounds.height - scroll.contentView.bounds.height + scroll.contentInsets.bottom
    ))
  }

  private func followLatest(response: TimeInterval = AgentPaletteMetrics.transcriptFollowResponse) {
    let distance = latestOrigin.y - scroll.contentView.bounds.origin.y
    guard let window, window.isVisible, !MotionPreferences.reduceMotion,
          abs(distance) <= scroll.contentView.bounds.height
    else { return scrollToLatest() }
    let moving = followLink == nil && abs(distance) > 0.5
    follow.easingBegan(moving: moving)
    guard moving else { return }
    followSpring = TranscriptFollow.Spring(offset: -distance)
    followResponse = response
    followTime = Motion.now
    let link = displayLink(target: self, selector: #selector(followTick))
    link.preferredFrameRateRange = MotionPreferences.highFrameRateRange
    link.add(to: .main, forMode: .common)
    followLink = link
  }

  @objc private func followTick() {
    let clip = scroll.contentView
    let now = Motion.now
    let target = latestOrigin.y
    followSpring.offset = clip.bounds.origin.y - target
    followSpring.advance(by: now - followTime, response: followResponse)
    followTime = now
    let scale = window?.backingScaleFactor ?? 2
    let settled = followSpring.isSettled
    let y = settled ? target : ((target + followSpring.offset) * scale).rounded() / scale
    follow.eased(to: y)
    clip.setBoundsOrigin(NSPoint(x: 0, y: y))
    scroll.reflectScrolledClipView(clip)
    if settled { stopEasing() }
  }

  private func stopEasing() {
    followLink?.invalidate()
    followLink = nil
    followSpring = TranscriptFollow.Spring(offset: 0)
    follow.easingEnded()
    foldHeldTurnsAtTheEnd()
  }

  private func landFlight(_ run: Int) {
    flightLandings.removeValue(forKey: run)?()
  }

  @objc func glideToLatest() {
    stopEasing()
    let target = latestOrigin
    let clip = scroll.contentView
    let screen = clip.bounds.height
    if target.y - clip.bounds.origin.y > screen * 1.5 {
      clip.setBoundsOrigin(NSPoint(x: 0, y: target.y - screen))
      scroll.reflectScrolledClipView(clip)
    }
    followLatest(response: AgentPaletteMetrics.transcriptGlideResponse)
  }

  private var expandedActivities: Set<String> = []

  var expandedActivitiesForTesting: Set<String> { expandedActivities }

  private func relay(_ action: ChatMessageAction) {
    if case let .regenerate(answer) = action {
      guard let question = timeline?.question(before: answer.id) else { return }
      onAction?(.message(.regenerate(question)))
    } else {
      onAction?(.message(action))
    }
  }

  private func toggleActivity(_ id: String) {
    openActivities([id], !expandedActivities.contains(id))
  }

  private func openActivities(_ ids: [String], _ open: Bool) {
    if open { expandedActivities.formUnion(ids) } else { expandedActivities.subtract(ids) }
    for row in messageRows.values { row.setExpandedActivities(expandedActivities) }
    if let timeline { applyDeck(timeline) }
    needsLayout = true
    superview?.needsLayout = true
  }

  @discardableResult
  func toggleLiveWork() -> Bool {
    guard !isHidden, window != nil, !deck.isHidden, deck.toggleDone() else { return false }
    needsLayout = true
    superview?.needsLayout = true
    return true
  }

  private func toggleTurn(_ id: String) {
    let wasOpen = shownOpenTurns.contains(id)
    for turns in [\BolttyAIPreviewCard.openTurns, \.heldTurns, \.findTurns] { self[keyPath: turns].remove(id) }
    guard let timeline else { return }
    if !wasOpen {
      openTurns.insert(id)
      if let run = timeline.onlyRun(in: id) { expandedActivities.insert(run) }
    }
    renderTranscript(timeline, changedConversation: false, revealsArrivals: !wasOpen, staggers: false)
    applyDeck(timeline)
    needsLayout = true
    superview?.needsLayout = true
  }

  private var gapUnderTranscript = AgentPaletteMetrics.previewOptionsTopSpacing

  private func spaceDeck() {
    let gap = deck.isHidden ? AgentPaletteMetrics.previewOptionsTopSpacing : gapUnderTranscript
    if content.customSpacing(after: messages) != gap { content.setCustomSpacing(gap, after: messages) }
    let plans = !deckPlan.isHidden
    let under = !deck.isHidden && (deck.hostsQuestion || plans) ? 0 : NSStackView.useDefaultSpacing
    if content.customSpacing(after: deck) != under { content.setCustomSpacing(under, after: deck) }
    let afterQuestion = plans ? 0 : NSStackView.useDefaultSpacing
    if content.customSpacing(after: questionSurface) != afterQuestion {
      content.setCustomSpacing(afterQuestion, after: questionSurface)
    }
  }

  @discardableResult
  func find(_ query: String) -> Int {
    findQuery = query
    findCurrent = nil
    let turns = timeline?.turns(mentioning: query) ?? []
    if turns != findTurns {
      findTurns = turns
      if let timeline { renderTranscript(timeline, changedConversation: false) }
    }
    if !query.isEmpty { showEarlier(whole: true) }
    layoutSubtreeIfNeeded()
    return light()
  }

  func showMatch(_ index: Int?) {
    findCurrent = index
    findLights.show(index)
    guard let index, let rect = findLights.rect(of: index, in: content) else { return }
    reveal(rect)
  }

  func endFind() {
    let found = findCurrent.flatMap { findLights.matches.indices.contains($0) ? findLights.matches[$0].target.view : nil }
      .flatMap { view in messageRows.values.first { view.isDescendant(of: $0) } }
      .flatMap { timeline?.question(before: $0.shownMessage.id)?.id }
    findQuery = ""
    findCurrent = nil
    findLights.clear()
    guard !findTurns.isEmpty else { return }
    let reading = readingAnchor()
    let origin = scroll.contentView.bounds.origin
    if let found, findTurns.contains(found) { openTurns.insert(found) }
    findTurns = []
    guard let timeline else { return }
    renderTranscript(timeline, changedConversation: false)
    layoutSubtreeIfNeeded()
    scroll.contentView.scroll(to: keptOrigin(origin, reading: reading))
  }

  private func light() -> Int {
    guard !findQuery.isEmpty else {
      findLights.clear()
      return 0
    }
    let rows = messages.arrangedSubviews.compactMap { $0 as? PaletteChatMessageView }
    return findLights.light(rows.flatMap(\.findTargets), query: findQuery)
  }

  private func relightFind() {
    let before = findLights.matches.count
    let count = light()
    let current = findCurrent.map { min($0, count - 1) }.flatMap { $0 >= 0 ? $0 : nil }
    findCurrent = current
    findLights.show(current)
    if count != before { onFindCountChange?(count) }
  }

  func jumpToQuestion(earlier: Bool) -> Bool {
    if earlier { showEarlier(whole: false) }
    let clip = scroll.contentView
    let lead = scroll.contentInsets.top + AgentPaletteMetrics.questionJumpLead
    let top = clip.bounds.minY + lead
    let questions = messages.arrangedSubviews
      .compactMap { $0 as? PaletteChatMessageView }
      .filter { $0.isQuestion && !$0.isHidden }
      .map { $0.convert($0.bounds, to: content).minY }
    let goal = earlier
      ? questions.last { $0 < top - 1 }
      : questions.first { $0 > top + 1 }
    guard let goal else {
      guard !earlier, latestOrigin.y - clip.bounds.origin.y > 1 else { return false }
      glide(to: latestOrigin.y)
      return true
    }
    glide(to: goal - lead)
    return true
  }

  private func glide(to y: CGFloat) {
    let clip = scroll.contentView
    stopEasing()
    let before = scrollPlace
    clip.setBoundsOrigin(NSPoint(x: 0, y: min(max(y, -scroll.contentInsets.top), latestOrigin.y)))
    scroll.reflectScrolledClipView(clip)
    if window?.isVisible == true, !MotionPreferences.reduceMotion {
      glideScroll(from: before, over: AgentPaletteMetrics.transcriptGlideResponse, key: "jump")
    }
  }

  private func reveal(_ rect: NSRect) {
    let clip = scroll.contentView
    let visible = clip.bounds.insetBy(dx: 0, dy: AgentPaletteMetrics.findRevealMargin)
    guard rect.minY < visible.minY || rect.maxY > visible.maxY else { return }
    glide(to: rect.midY - clip.bounds.height / 2)
  }

  private func applyDeck(_ timeline: ChatTimeline) {
    let preview = timeline.preview
    let asks = preview.question.map { !$0.isLate } ?? false
    deck.isHidden = !preview.isBusy && !asks
    if deck.isHidden {
      deck.reset()
      if deckPlan.chosen != nil { onPlanStepChosen?(nil) }
      deckPlan.reset()
    } else {
      deckPlan.apply(steps: timeline.livePlan, agent: preview.agent)
    }
    if !deck.isHidden {
      deck.apply(
        work: timeline.liveWork, hostsQuestion: asks,
        said: preview.note == nil ? nil : timeline.workingWords)
    }
    spaceDeck()
    let background = preview.isBusy || preview.question != nil ? [] : preview.backgroundWork
    backgroundLine.isHidden = background.isEmpty
    backgroundLine.apply(background, canStop: preview.canStopBackgroundWork && onAction != nil)
  }

  var permissionWellTextForTesting: String? { permissionWell.isHidden ? nil : permissionWell.stringForTesting }
  var approvalBarForTesting: BolttyAIApprovalBar? { approvalHost.isHidden ? nil : approvalBar }

  @objc private func closeChat() { onClose?() }

  @objc private func expandChat() { onAction?(.expand) }

  private static let noOutput = String(localized: "No output yet.")

  @objc private func cancelQueued(_ sender: NSButton) {
    guard let prompt = queuedPrompt else { return }
    queuedRow.isHidden = true
    queuedPrompt = nil
    onCancelQueued?(prompt)
  }

  @objc private func recoverPrompt() {
    guard let prompt = displayedPreview?.retryPrompt else { return }
    onRecover?(prompt)
    recoverButton.isEnabled = false
  }

  func suspendAnimations() {
    if followLink != nil { scrollToLatest() }
    stopTurnClock()
  }

  func resumeAnimations() {
    if displayedPreview?.isBusy == true { startTurnClock() }
  }

  var turnClockIsRunningForTesting: Bool { turnClock != nil }

  private var chipBottomInset: CGFloat = 0

  private var composerBottomInset: CGFloat = 0

  func setFloatingBottomInset(chip: CGFloat, composer: CGFloat) {
    guard chipBottomInset != chip || composerBottomInset != composer else { return }
    chipBottomInset = chip
    composerBottomInset = composer
    applyFloatingBottomInset()
  }

  private func applyFloatingBottomInset() {
    scroll.contentInsets.bottom = AgentPaletteMetrics.previewContentVerticalPadding
      + chipBottomInset + composerBottomInset
    updateScrollEdge()
  }

  private let scrollEdge = CAGradientLayer()

  private func configureScrollEdge() {
    scroll.layer?.mask = scrollEdge
  }

  private func orientScrollEdge() {
    let flipped = scroll.layer?.isGeometryFlipped ?? scroll.isFlipped
    scrollEdge.startPoint = CGPoint(x: 0.5, y: flipped ? 0 : 1)
    scrollEdge.endPoint = CGPoint(x: 0.5, y: flipped ? 1 : 0)
  }

  @objc private func showChatMenu() {
    guard !renaming, let id = displayedPreview?.id, let menu = chatMenu?(id) else { return }
    menu.appearance = NSAppearance(named: .darkAqua)
    headerMenuButton.isMenuOpen = true
    let anchor = headerMenuButton
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.isFlipped ? anchor.bounds.height + 4 : -4), in: anchor)
    headerMenuButton.isMenuOpen = false
  }

  private func updateScrollEdge() {
    let height = scroll.bounds.height
    guard height > 0 else { return }
    let soft = AgentPaletteMetrics.previewScrollEdgeSoftness
    let topGone = AgentPaletteMetrics.previewCloseInset + AgentPaletteMetrics.previewCloseDiameter / 2
      + ceil(headerTitle.intrinsicContentSize.height / 2)
    let topWhole = min(height, max(topGone, AgentPaletteMetrics.previewHeaderHeight))
    let band = chipBottomInset + composerBottomInset
    let edge = band > 0 ? max(0, band - AgentPaletteMetrics.surfaceStackSpacing) : 0
    let bottomWhole = max(topWhole, height - edge - soft)
    let bottomGone = min(height, max(bottomWhole, height - edge + min(edge, AgentPaletteMetrics.scrollEdgeFootFade)))

    var stops: [(y: CGFloat, alpha: CGFloat)] = [(0, 0)]
    stops += ScrollEdgeFade.ramp(from: topGone, to: topWhole, alpha: 0, 1)
    stops += ScrollEdgeFade.ramp(from: bottomWhole, to: bottomGone, alpha: 1, 0)
    stops.append((height, 0))

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    orientScrollEdge()
    scrollEdge.frame = scroll.bounds
    scrollEdge.colors = stops.map { NSColor.black.withAlphaComponent($0.alpha).cgColor }
    scrollEdge.locations = stops.map { NSNumber(value: Double(min(1, max(0, $0.y / height)))) }
    CATransaction.commit()
  }

  private func readingAnchor() -> (view: NSView, offset: CGFloat)? {
    let top = scroll.documentVisibleRect.minY
    for view in messages.arrangedSubviews where !view.isHidden {
      let frame = view.convert(view.bounds, to: content)
      if frame.maxY > top { return (view, frame.minY - top) }
    }
    return nil
  }

  private func keptOrigin(_ origin: NSPoint, reading: (view: NSView, offset: CGFloat)?) -> NSPoint {
    guard let reading, !reading.view.isHidden, messages.arrangedSubviews.contains(where: { $0 === reading.view })
    else { return origin }
    let top = reading.view.convert(reading.view.bounds, to: content).minY - reading.offset
    return NSPoint(x: origin.x, y: min(max(top, -scroll.contentInsets.top), latestOrigin.y))
  }

  private var restingScrollOrigin: NSPoint {
    NSPoint(x: 0, y: -scroll.contentInsets.top)
  }

  private var headerFace: MascotNSView?
  private var headerFaceOwner: (id: UUID, agent: AgentId)?

  private func applyHeaderFace(_ preview: BolttyAISessionPreview) {
    if headerFaceOwner?.id != preview.id || headerFaceOwner?.agent != preview.agent {
      headerFace?.removeFromSuperview()
      let face = MascotNSView(conversationID: preview.id, look: MascotLook.face(for: preview.agent))
      face.translatesAutoresizingMaskIntoConstraints = false
      addSubview(face)
      let side = AgentPaletteMetrics.headerFaceSize
      NSLayoutConstraint.activate([
        face.widthAnchor.constraint(equalToConstant: side),
        face.heightAnchor.constraint(equalToConstant: side),
        face.trailingAnchor.constraint(equalTo: headerMenuButton.leadingAnchor, constant: -AgentPaletteMetrics.headerFaceGap),
        face.centerYAnchor.constraint(equalTo: headerMenuButton.centerYAnchor),
      ])
      headerFace = face
      headerFaceOwner = (preview.id, preview.agent)
    }
    headerFace?.emotion = MascotEmotion(reportedState: preview.state)
    headerFace?.isHidden = isMinimal
  }

  func apply(_ preview: BolttyAISessionPreview) {
    applyHeaderFace(preview)
    canFork = preview.canFork
    forkAgents = preview.forkAgents
    canUndo = preview.canUndo
    if let timeline, timeline.preview == preview {
      applyDeck(timeline)
      return
    }
    let previous = self.timeline
    let next = ChatTimeline(preview)
    let changedConversation = previous?.preview.id != preview.id
    let sent: ConversationMessage? = {
      guard let previous, !changedConversation, next.requestCount > previous.requestCount else { return nil }
      return next.visibleMessages.last(where: { $0.role == .user })
    }()
    let follows = follow.follows(changedConversation: changedConversation, sent: sent != nil)
    let scrollPosition = scroll.contentView.bounds.origin
    let reading = follows ? nil : readingAnchor()
    let wasWorking = !deck.isHidden
    let cardsBefore = (question: questionSurface.isHidden, failure: failureCard.isHidden)
    let placeBefore = scrollPlace
    let report = AgentFailureReport.make(from: preview)
    if preview.isBusy || report != retriedReport { retriedReport = nil }
    let cardReport = report == retriedReport ? nil : report
    if !changedConversation, !Self.personJustActed {
      if question != nil, preview.question == nil { leaveFading(questionSurface) }
      if !failureCard.isHidden, cardReport == nil { leaveFading(failureCard) }
    }
    timeline = next
    applyQuestion(preview.question)
    let isTranscript = next.isTranscript
    messages.isHidden = !isTranscript
    let streamed = preview.isBusy ? next.streamedRowID : nil
    if changedConversation {
      deck.reset()
      deckPlan.reset()
      expandedActivities.removeAll()
      openTurns.removeAll()
      heldTurns.removeAll()
      findTurns.removeAll()
      findLights.clear()
      findQuery = ""
      findCurrent = nil
      streamedMessageID = streamed
    } else if let streamed {
      streamedMessageID = streamed
    }
    if follows {
      heldTurns.removeAll()
    } else if previous?.preview.isBusy == true, !preview.isBusy, distanceFromEnd > 1,
              let request = next.drawn.last(where: { $0.role == .user }) {
      heldTurns.insert(request.id)
    }
    renderTranscript(
      next, changedConversation: changedConversation,
      revealsArrivals: previous != nil && !changedConversation,
      sentID: sent?.id)
    applyDeck(next)
    let body = preview.question == nil
      ? ""
      : (isTranscript ? preview.question?.prompt ?? "" : preview.displayBody)
    bodyLabel.isHidden = preview.withholdsAnswer || body.isEmpty
    let bodyText = preview.question.map { TranscriptCardTitle.make(body, icon: TranscriptCardTitle.icon(for: $0.kind)) }
      ?? Self.bodyText(body, color: PaletteInk.primary)
    if !bodyLabel.attributedStringValue.isEqual(to: bodyText) {
      bodyLabel.attributedStringValue = bodyText
    }
    questionSurface.isHidden = bodyLabel.isHidden && preview.question == nil
    applyServiceGaps()
    if sent != nil, !queuedRow.isHidden, preview.queuedPrompt == nil, let origin = queuedWordsSnapshot() {
      prepareWordsFlight(origin)
    }
    queuedPrompt = preview.queuedPrompt
    queuedRow.isHidden = preview.queuedPrompt == nil
    if let queued = preview.queuedPrompt {
      queuedLabel.stringValue = queued
      queuedLabel.toolTip = queued
    }

    if let cardReport {
      failureCard.apply(cardReport)
    }
    failureCard.isHidden = cardReport == nil
    if retriedReport == nil { watchFailure(report) }
    for (card, wasHidden) in [(questionSurface as NSView, cardsBefore.question), (failureCard, cardsBefore.failure)]
    where wasHidden && !card.isHidden {
      if changedConversation {
        card.alphaValue = 1
      } else {
        MotionPreferences.fadeIn(card, over: Motion.standard)
      }
    }

    var status = ""
    if report == nil, !preview.isBusy, preview.question == nil, isTranscript, next.saidNothing {
      status = String(localized: "Finished without a text response.")
    }
    if report == nil, !preview.isBusy, preview.question == nil, !isTranscript, !isMinimal {
      status = Self.noOutput
    }
    recoverButton.isHidden = preview.retryPrompt == nil || report != nil
    if previous?.preview.retryPrompt != preview.retryPrompt { recoverButton.isEnabled = true }
    statusLabel.stringValue = status
    statusLabel.isHidden = status.isEmpty
    layoutSubtreeIfNeeded()
    switch follow.contentChanged(
      follow: follows, changedConversation: changedConversation, sent: sent != nil,
      isBusy: preview.isBusy, wasBusy: previous?.preview.isBusy == true,
      hasContent: !next.visibleMessages.isEmpty || preview.question != nil) {
    case .ease: followLatest()
    case .jump: scrollToLatest()
    case .keep: scroll.contentView.scroll(to: keptOrigin(scrollPosition, reading: reading))
    case .rest: scroll.contentView.scroll(to: restingScrollOrigin)
    case .none, .afterLanding: break
    }
    scroll.reflectScrolledClipView(scroll.contentView)
    if wasWorking, deck.isHidden, follows, !changedConversation, sent == nil,
       follow.move != .flying, window?.isVisible == true, !MotionPreferences.reduceMotion {
      glideScroll(from: placeBefore, over: AgentPaletteMetrics.transcriptFollowResponse, key: "workingLineGone")
    }
    if let sent, follow.move != .flying {
      follow.sending()
      launch(sent, from: scrollPosition)
    }
    setAccessibilityLabel("\(preview.agent.displayName), \(preview.title), \(preview.statusLabel)")
    if changedConversation, renaming { finishRenaming(keeping: false) }
    if !renaming, headerTitle.stringValue != preview.title {
      headerTitle.stringValue = preview.title
      updateScrollEdge()
    }
  }

  private static func spacing(
    after item: PaletteTranscriptItem, before next: PaletteTranscriptItem?, copies: Set<String>
  ) -> CGFloat {
    switch item {
    case let .message(message, _):
      var following: ConversationMessage?
      var opensTurn = false
      switch next {
      case let .message(value, _)?:
        following = value
        opensTurn = value.role == .user
      case .time?, .agentChange?:
        opensTurn = true
      case .turnWork?:
        guard message.role == .user else { return AgentPaletteMetrics.turnWorkTopGap }
        return max(0, AgentPaletteMetrics.previewQuestionAnswerSpacing - PaletteChatMessageView.questionMetaHeight(for: message))
      case nil:
        break
      }
      return PaletteChatMessageView.spacing(
        after: message, before: following, opensTurn: opensTurn, offersCopy: copies.contains(message.id))
    case .turnWork:
      if case .message? = next { return AgentPaletteMetrics.turnWorkAnswerGap }
      return AgentPaletteMetrics.previewTurnSpacing
    case .agentChange, .time:
      return AgentPaletteMetrics.previewTurnHeaderSpacing
    }
  }

  private func renderTranscript(
    _ timeline: ChatTimeline, changedConversation: Bool,
    revealsArrivals: Bool = false, staggers: Bool = true, sentID: String? = nil
  ) {
    let preview = timeline.preview
    let whole = timeline.items(openTurns: shownOpenTurns)
    if changedConversation {
      earlierItems = Self.earlierItems(in: whole, shownFrom: whole.count)
      earlierWait = CACurrentMediaTime() + Self.earlierDelay
    }
    earlierItems = min(earlierItems, max(0, whole.count - 1))
    let items = Array(whole.dropFirst(earlierItems))
    let copies = ChatTimeline.copyOffers(in: items, isBusy: preview.isBusy)
    let changes = timeline.changes(in: items, undoes: canUndo && onAction != nil)
    let changedTurns = Set(changes.values.map(\.id))
    let answered = ChatTimeline.answeredQuestions(in: items)
    var arrived: [PaletteChatMessageView] = []
    var wanted: [NSView] = []
    var liveRows = Set<String>()
    var liveHeaders = Set<String>()
    var liveChanges = Set<String>()
    let column = messages.bounds.width > 0 ? messages.bounds.width : contentLayoutWidth
    let arriving = revealsArrivals && preview.isBusy ? timeline.streamedRowID : nil
    let present = Set(timeline.drawn.map(\.id))
    let replacing = messageRows.keys.contains { id in
      !present.contains(id) && !id.hasPrefix("pending-") && !id.hasPrefix("body-")
    }
    let reply = ShownReply.last(in: items)
    for item in items {
      switch item {
      case let .message(message, folded):
        liveRows.insert(message.id)
        let row = changedConversation
          ? nil
          : messageRows[message.id] ?? adoptStandIn(for: message, present: present, reply: reply)
        let view = row ?? {
          let made = PaletteChatMessageView(
            message: message, folded: folded, offersCopy: copies.contains(message.id))
          made.onUseFile = { [weak self] in self?.onUseFile?($0) }
          made.onToggleActivity = { [weak self] in self?.toggleActivity($0) }
          made.onOpenActivities = { [weak self] in self?.openActivities($0, $1) }
          made.onAskStep = { [weak self] in self?.onQuoteStep?($0) }
          made.onAction = { [weak self] in self?.relay($0) }
          made.forks = { [weak self] in self?.canFork == true && self?.onAction != nil }
          made.forkAgents = { [weak self] in self?.onAction == nil ? [] : self?.forkAgents ?? [] }
          made.undoes = { [weak self] in self?.canUndo == true && self?.onAction != nil }
          made.repeats = { [weak self] in self?.repeatMenu?($0) }
          if revealsArrivals, !replacing, message.id != sentID, message.id != streamedMessageID { arrived.append(made) }
          made.fit(width: column)
          return made
        }()
        if let old = messageRows[message.id], old !== view { old.removeFromSuperview() }
        messageRows[message.id] = view
        view.setExpandedActivities(expandedActivities)
        view.agent = preview.agent
        view.folder = preview.folder
        view.arrives = message.id == arriving
        view.apply(message, folded: folded, offersCopy: copies.contains(message.id), changes: changes[message.id])
        view.isSpeaking = message.id == speakingMessageID
        view.isAnswered = answered.contains(message.id)
        view.offersEdit = onAction != nil && timeline.edits(message)
        view.offersRestore = canUndo && onAction != nil && message.carriedFrom == nil
          && changedTurns.contains(message.id)
        view.offersRegenerate = onAction != nil
          && timeline.regenerates(message, offersCopy: copies.contains(message.id))
        view.revealsNewContent = message.id != streamedMessageID
        wanted.append(view)
      case let .turnWork(work):
        liveHeaders.insert(work.id)
        let existing = changedConversation ? nil : turnWorks[work.id]
        let view = existing ?? {
          let made = PaletteTurnWorkView()
          made.onToggle = { [weak self] id in self?.toggleTurn(id) }
          if revealsArrivals { MotionPreferences.fadeIn(made, over: Motion.standard) }
          return made
        }()
        if let old = turnWorks[work.id], old !== view { old.removeFromSuperview() }
        turnWorks[work.id] = view
        view.apply(work)
        wanted.append(view)
      case let .agentChange(change):
        liveChanges.insert(change.id)
        let view = agentChanges[change.id] ?? PaletteAgentChangeView()
        agentChanges[change.id] = view
        view.apply(change)
        wanted.append(view)
      case let .time(caption):
        liveChanges.insert(caption.id)
        let view = timeCaptions[caption.id] ?? PaletteAgentChangeView(centred: true)
        timeCaptions[caption.id] = view
        view.apply(text: caption.text())
        wanted.append(view)
      }
    }
    for (id, caption) in timeCaptions where !liveChanges.contains(id) {
      caption.removeFromSuperview()
      timeCaptions[id] = nil
    }
    for (id, change) in agentChanges where !liveChanges.contains(id) {
      change.removeFromSuperview()
      agentChanges[id] = nil
    }
    for (id, row) in messageRows where !liveRows.contains(id) {
      row.removeFromSuperview()
      messageRows[id] = nil
    }
    for (id, work) in turnWorks where !liveHeaders.contains(id) {
      work.removeFromSuperview()
      turnWorks[id] = nil
    }
    if messages.arrangedSubviews != wanted {
      for view in messages.arrangedSubviews { messages.removeArrangedSubview(view) }
      for view in wanted {
        let isNew = view.superview !== messages
        messages.addArrangedSubview(view)
        if isNew { view.widthAnchor.constraint(equalTo: messages.widthAnchor).isActive = true }
      }
    }
    for (index, (view, item)) in zip(wanted, items).enumerated() {
      let next = index + 1 < items.count ? items[index + 1] : nil
      messages.setCustomSpacing(Self.spacing(after: item, before: next, copies: copies), after: view)
    }
    shownReply = reply
    if case let .message(message, _)? = items.last, message.role == .user {
      gapUnderTranscript = max(
        0, AgentPaletteMetrics.previewQuestionAnswerSpacing - PaletteChatMessageView.questionMetaHeight(for: message))
    } else {
      gapUnderTranscript = AgentPaletteMetrics.previewOptionsTopSpacing
    }
    spaceDeck()
    for row in arrived { row.revealArrival(staggers: staggers) }
    if preview.isBusy || timeline.holdsTurn { startTurnClock() } else { stopTurnClock() }
    if !findQuery.isEmpty { relightFind() }
  }

  private static let itemsPerPage = 14
  private static let earlierReach: CGFloat = 900
  private static let earlierDelay: TimeInterval = 0.5

  /// How many items stay unbuilt above, a page further back, so that what is built begins with a question.
  static func earlierItems(in items: [PaletteTranscriptItem], shownFrom end: Int) -> Int {
    var start = min(end, items.count) - itemsPerPage
    while start > 0 {
      if case let .message(message, _) = items[start], message.role == .user { break }
      start -= 1
    }
    if start > 0, case .time = items[start - 1] { start -= 1 }
    return max(0, start)
  }

  private func scheduleEarlier() {
    guard earlierItems > 0, !earlierIsScheduled, scroll.contentView.bounds.minY < Self.earlierReach else { return }
    earlierIsScheduled = true
    let wait = max(0, earlierWait - CACurrentMediaTime())
    DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
      guard let self else { return }
      self.earlierIsScheduled = false
      guard self.earlierItems > 0, self.scroll.contentView.bounds.minY < Self.earlierReach else { return }
      self.showEarlier(whole: false)
    }
  }

  private func showEarlier(whole: Bool) {
    guard earlierItems > 0, let timeline else { return }
    let items = timeline.items(openTurns: shownOpenTurns)
    earlierItems = whole ? 0 : Self.earlierItems(in: items, shownFrom: earlierItems)
    let reading = readingAnchor()
    let origin = scroll.contentView.bounds.origin
    renderTranscript(timeline, changedConversation: false)
    layoutSubtreeIfNeeded()
    scroll.contentView.scroll(to: keptOrigin(origin, reading: reading))
    scroll.reflectScrolledClipView(scroll.contentView)
  }

  private struct ShownReply {
    let id: String
    let turn: Int

    static func last(in items: [PaletteTranscriptItem]) -> ShownReply? {
      var requests = 0
      var reply: ShownReply?
      for case let .message(message, _) in items {
        if message.role == .user { requests += 1 }
        if message.role == .agent { reply = ShownReply(id: message.id, turn: requests) }
      }
      return reply
    }
  }

  private func adoptStandIn(
    for message: ConversationMessage, present: Set<String>, reply: ShownReply?
  ) -> PaletteChatMessageView? {
    guard message.role == .user else {
      // A CLI's record names a reply differently from its stream: the row it was shown in goes on showing it.
      guard let reply, reply.id == message.id, let shown = shownReply, shown.turn == reply.turn,
            !present.contains(shown.id), let row = messageRows.removeValue(forKey: shown.id)
      else { return nil }
      if streamedMessageID == shown.id { streamedMessageID = message.id }
      return row
    }
    guard let key = messageRows.keys.first(where: { $0.hasPrefix("pending-") && !present.contains($0) }),
          let row = messageRows.removeValue(forKey: key)
    else { return nil }
    return row
  }

  private func startTurnClock() {
    guard turnClock == nil else { return }
    let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.deck.tick()
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    turnClock = timer
  }

  private func stopTurnClock() {
    turnClock?.invalidate()
    turnClock = nil
  }

  var isAnswering: Bool { !optionRows.isEmpty }

  var focusedOptionIndex: Int { focusedOption }

  var pendingQuestion: AgentQuestion? { question }

  private func applyQuestion(_ question: AgentQuestion?) {
    guard question != self.question else { return }
    self.question = question
    questionSurface.setStyled(
      question != nil, bottom: question.map(Self.serviceBottomInset(for:)))
    questionTitle.isHidden = true
    questionTitle.stringValue = question.map(Self.title(of:)) ?? ""
    for constraint in questionWidthConstraints {
      constraint.constant = question == nil ? 0 : -AgentPaletteMetrics.failureCardPadding * 2
    }

    for row in optionRows {
      options.removeArrangedSubview(row)
      row.removeFromSuperview()
    }
    optionRows = []
    chosenOptions = []
    focusedOption = 0

    approvalBar?.removeFromSuperview()
    approvalBar = nil
    approvalHost.isHidden = true
    permissionWell.isHidden = true

    guard let question else {
      options.isHidden = true
      optionsFooter.isHidden = true
      return
    }
    let isPermission = question.kind != .question
    if isPermission {
      permissionWell.show(question.detail ?? "")
      permissionWell.isHidden = (question.detail ?? "").isEmpty
      let bar = BolttyAIApprovalBar(
        options: question.options, copyText: question.copyText,
        returnReach: question.returnReachableCount)
      bar.onClick = { [weak self] index in self?.clicked(index) }
      bar.returnPressesAnAnswer = !composerHasWords
      approvalHost.addSubview(bar)
      NSLayoutConstraint.activate([
        bar.leadingAnchor.constraint(equalTo: approvalHost.leadingAnchor),
        bar.trailingAnchor.constraint(equalTo: approvalHost.trailingAnchor),
        bar.topAnchor.constraint(equalTo: approvalHost.topAnchor),
        bar.bottomAnchor.constraint(equalTo: approvalHost.bottomAnchor),
      ])
      approvalBar = bar
      approvalHost.isHidden = false
    }
    optionsFooter.show(wordsAreTheAnswer ? AgentQuestion.typedAnswerHints : question.keyHints)
    optionsFooter.isHidden = isPermission

    for (index, option) in question.options.enumerated() {
      let row = BolttyAIOptionRow(
        option: option, multiple: question.allowsMultiple,
        number: question.answersByNumber ? index + 1 : nil)
      row.onClick = { [weak self] in self?.clicked(index) }
      options.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: options.widthAnchor).isActive = true
      optionRows.append(row)
    }

    if !question.allowsMultiple { chosenOptions = [0] }
    options.isHidden = isPermission
    refreshRows()
  }

  @discardableResult
  func moveOptionFocus(by delta: Int) -> Bool {
    guard !optionRows.isEmpty else { return false }
    let reachable = min(question?.returnReachableCount ?? optionRows.count, optionRows.count)
    focusedOption = min(max(focusedOption + delta, 0), reachable - 1)
    if question?.allowsMultiple == false { chosenOptions = [focusedOption] }
    refreshRows()
    optionRows[focusedOption].scrollToVisible(optionRows[focusedOption].bounds)
    return true
  }

  @discardableResult
  func moveApprovalFocus(by step: Int) -> Bool {
    guard let approvalBar, !composerHasWords, !optionRows.isEmpty else { return false }
    guard let next = approvalBar.answer(beside: focusedOption, step: step) else { return true }
    focusedOption = next
    chosenOptions = [next]
    refreshRows()
    return true
  }

  enum ServicePiece: Equatable {
    case eyebrow, title, well, options, footer, actions
  }

  static func serviceGap(_ above: ServicePiece, _ below: ServicePiece) -> CGFloat {
    switch (above, below) {
    case (.options, .footer):
      AgentPaletteMetrics.transcriptCardHeadGap
    case (_, .actions):
      AgentPaletteMetrics.serviceActionsGap
    default:
      AgentPaletteMetrics.serviceContentGap
    }
  }

  static func serviceBottomInset(for question: AgentQuestion) -> CGFloat {
    AgentPaletteMetrics.failureCardPadding
  }

  private func applyServiceGaps() {
    let pieces: [(NSView, ServicePiece)] = [
      (questionTitle, .eyebrow), (bodyLabel, .title), (permissionWell, .well),
      (options, .options), (optionsFooter, .footer), (approvalHost, .actions),
    ]
    let shown = pieces.filter { !$0.0.isHidden }
    for (above, below) in zip(shown, shown.dropFirst()) {
      questionSurface.setCustomSpacing(Self.serviceGap(above.1, below.1), after: above.0)
    }
  }

  static func serviceCardHeight(
    for question: AgentQuestion, width: CGFloat, wellExpanded: Bool
  ) -> CGFloat {
    var pieces: [(ServicePiece, CGFloat)] = []
    if !question.prompt.isEmpty {
      let title = TranscriptCardTitle.make(question.prompt, icon: TranscriptCardTitle.icon(for: question.kind))
        .boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                      options: [.usesLineFragmentOrigin, .usesFontLeading])
      pieces.append((.title, ceil(title.height)))
    }
    if question.kind == .question {
      let rows = AgentPaletteMetrics.previewOptionsHeight(options: question.options, width: width)
        - AgentPaletteMetrics.previewOptionsTopSpacing
      pieces.append((.options, max(rows, 0)))
      pieces.append((.footer, CardKeyHintsView.height))
    } else {
      if let detail = question.detail, !detail.isEmpty {
        pieces.append((.well, BolttyAICommandWell.height(
          for: detail, width: width, expanded: wellExpanded)))
      }
      pieces.append((.actions,
        BolttyAIApprovalBar.height(
          for: question.options, copies: question.copyText != nil,
          returnReach: question.returnReachableCount, width: width)))
    }
    let gaps = zip(pieces, pieces.dropFirst()).reduce(CGFloat(0)) { total, pair in
      total + serviceGap(pair.0.0, pair.1.0)
    }
    return PaletteServiceStack.eyebrowTopInset + serviceBottomInset(for: question)
      + pieces.reduce(0) { $0 + $1.1 } + gaps
  }

  static func title(of question: AgentQuestion) -> String {
    if question.kind == .permission { return String(localized: "Needs your approval") }
    if question.kind == .plan { return question.header ?? String(localized: "Plan") }
    let header = question.header?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return header.isEmpty ? String(localized: "Question") : header
  }

  func setComposerHasWords(_ hasWords: Bool) {
    guard hasWords != composerHasWords else { return }
    composerHasWords = hasWords
    approvalBar?.returnPressesAnAnswer = !hasWords
    if let question, question.takesWordsAsAnswer {
      optionsFooter.show(wordsAreTheAnswer ? AgentQuestion.typedAnswerHints : question.keyHints)
      refreshRows()
    }
  }

  private var wordsAreTheAnswer: Bool {
    composerHasWords && question?.takesWordsAsAnswer == true
  }

  @discardableResult
  func chooseOption(number: Int) -> Bool {
    guard let question, question.answersByNumber, optionRows.indices.contains(number - 1) else {
      return false
    }
    clicked(number - 1)
    return true
  }

  @discardableResult
  func toggleFocusedOption() -> Bool {
    guard !optionRows.isEmpty, question?.allowsMultiple == true else { return false }
    if chosenOptions.contains(focusedOption) {
      chosenOptions.remove(focusedOption)
    } else {
      chosenOptions.insert(focusedOption)
      onChoose?()
    }
    refreshRows()
    return true
  }

  @discardableResult
  func confirmOptions() -> Bool {
    guard let question, !chosenValues.isEmpty else { return false }
    if approvalBar?.sentIndex != nil { return true }
    approvalBar?.sentIndex = chosenOptions.min()
    onAnswer?(question, chosenValues)
    return true
  }

  func settleAnswer() { approvalBar?.sentIndex = nil }

  private func clicked(_ index: Int) {
    focusedOption = index
    if question?.allowsMultiple == true {
      _ = toggleFocusedOption()
    } else {
      chosenOptions = [index]
      refreshRows()
      _ = confirmOptions()
    }
  }

  private var chosenValues: [String] {
    chosenOptions.sorted().compactMap { index in
      optionRows.indices.contains(index) ? optionRows[index].value : nil
    }
  }

  private func refreshRows() {
    let rowsAnswer = !wordsAreTheAnswer
    for (index, row) in optionRows.enumerated() {
      row.isFocused = rowsAnswer && index == focusedOption
      row.isChosen = rowsAnswer && chosenOptions.contains(index)
    }
    approvalBar?.focusedIndex = focusedOption
  }

  static func bodyText(
    _ body: String,
    color: NSColor,
    weight: NSFont.Weight = .regular,
    lineHeight: CGFloat = AgentPaletteMetrics.previewBodyLineHeight
  ) -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.minimumLineHeight = lineHeight
    paragraph.maximumLineHeight = lineHeight
    paragraph.lineBreakMode = .byWordWrapping
    return NSAttributedString(
      string: body,
      attributes: [
        .font: roundedAppFont(size: AgentPaletteMetrics.previewBodyFontSize, weight: weight),
        .foregroundColor: color,
        .paragraphStyle: paragraph,
      ]
    )
  }
}

extension BolttyAIPreviewCard: NSTextFieldDelegate {
  @discardableResult
  func beginRenaming() -> Bool {
    guard onAction != nil, !renaming, displayedPreview != nil, !headerTitle.isHidden else { return false }
    renaming = true
    headerTitle.isEditable = true
    headerTitle.cell?.isScrollable = true
    headerTitle.cell?.wraps = false
    renamingWidth.isActive = true
    guard window?.makeFirstResponder(headerTitle) == true else {
      finishRenaming(keeping: false)
      return false
    }
    headerTitle.currentEditor()?.selectAll(nil)
    return true
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
    guard control === headerTitle, renaming else { return false }
    switch commandSelector {
    case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
      finishRenaming(keeping: true)
    case #selector(NSResponder.cancelOperation(_:)):
      finishRenaming(keeping: false)
    case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
      finishRenaming(keeping: true)
    default:
      return false
    }
    return true
  }

  func controlTextDidEndEditing(_ notification: Notification) {
    guard (notification.object as? NSTextField) === headerTitle, renaming else { return }
    finishRenaming(keeping: true, refocus: false)
  }

  private func finishRenaming(keeping: Bool, refocus: Bool = true) {
    guard renaming else { return }
    renaming = false
    let words = headerTitle.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let preview = displayedPreview
    headerTitle.isEditable = false
    headerTitle.cell?.isScrollable = false
    renamingWidth.isActive = false
    if keeping, let preview, !words.isEmpty, words != preview.title {
      headerTitle.stringValue = words
      onAction?(.rename(preview.id, to: words))
    } else {
      headerTitle.stringValue = preview?.title ?? ""
    }
    if refocus { onRenameEnded?() }
  }
}

final class PaletteBackgroundWorkView: NSView {
  typealias M = AgentPaletteMetrics
  var onStop: (([String]) -> Void)?
  private let title = NSTextField(labelWithString: "")
  private let rows = NSStackView()
  private var shown: [BackgroundTask] = []
  private var stoppable = false

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    title.translatesAutoresizingMaskIntoConstraints = false
    title.maximumNumberOfLines = 0
    title.isSelectable = false
    title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    rows.translatesAutoresizingMaskIntoConstraints = false
    rows.orientation = .vertical
    rows.alignment = .leading
    rows.spacing = M.backgroundWorkRowGap
    addSubview(title)
    addSubview(rows)
    let pad = M.transcriptCardPadding
    NSLayoutConstraint.activate([
      title.topAnchor.constraint(equalTo: topAnchor, constant: pad),
      title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
      title.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -pad),
      rows.topAnchor.constraint(equalTo: title.bottomAnchor, constant: M.transcriptCardHeadGap),
      rows.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -pad),
      rows.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
      rows.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var wantsUpdateLayer: Bool { true }

  override func updateLayer() {
    layer?.backgroundColor = M.transcriptCardFill.cgColor
    layer?.applyPaletteCorner(radius: M.transcriptCardCorner)
  }

  func apply(_ tasks: [BackgroundTask], canStop: Bool) {
    guard tasks != shown || canStop != stoppable else { return }
    shown = tasks
    stoppable = canStop
    let words = Self.words(for: tasks)
    let agents = !tasks.isEmpty && tasks.allSatisfy { $0.kind == .agent }
    title.attributedStringValue = TranscriptCardTitle.make(
      words.prefix(1).uppercased() + words.dropFirst(), icon: agents ? .sparkles : .terminal)
    rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
    for task in tasks {
      let row = PaletteBackgroundTaskRow(task, canStop: canStop)
      row.onStop = { [weak self] in self?.onStop?([task.id]) }
      rows.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
    }
    setAccessibilityLabel(words)
  }

  static func words(for tasks: [BackgroundTask]) -> String {
    let count = tasks.count
    if tasks.allSatisfy({ $0.kind == .command }) {
      return String(localized: "\(count) commands running in the background")
    }
    if tasks.allSatisfy({ $0.kind == .agent }) {
      return String(localized: "\(count) agents working in the background")
    }
    return String(localized: "\(count) tasks running in the background")
  }
}

private final class PaletteBackgroundTaskRow: NSView {
  typealias M = AgentPaletteMetrics
  var onStop: (() -> Void)?
  private let dot = MessageBubbleView()
  private let kind = NSImageView()
  private let label = NSTextField(labelWithString: "")
  private let stopButton = PaletteIconButton()

  init(_ task: BackgroundTask, canStop: Bool) {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    let side = M.backgroundWorkDotSize
    dot.translatesAutoresizingMaskIntoConstraints = false
    dot.fill = M.backgroundWorkDotInk
    dot.radius = side / 2
    let glyph = M.previewActivityGlyphPointSize
    kind.translatesAutoresizingMaskIntoConstraints = false
    kind.imageScaling = .scaleNone
    kind.image = (task.kind == .agent ? BolttyIcon.sparkles : .terminal).image(size: glyph)
    kind.contentTintColor = PaletteInk.secondary
    kind.setAccessibilityElement(false)
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = task.kind == .command
      ? NSFont.monospacedSystemFont(ofSize: M.answerCodeFontSize, weight: .regular)
      : roundedAppFont(size: M.typeChat)
    label.textColor = PaletteInk.primary
    label.lineBreakMode = .byTruncatingTail
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let words = task.summary.isEmpty ? PaletteBackgroundWorkView.words(for: [task]) : task.summary
    label.stringValue = words
    label.toolTip = words
    let title = String(localized: "Stop")
    let stopSide = M.backgroundWorkStopSide
    stopButton.translatesAutoresizingMaskIntoConstraints = false
    stopButton.isBordered = false
    stopButton.title = ""
    stopButton.imagePosition = .imageOnly
    stopButton.restingTint = PaletteInk.secondary
    stopButton.hoverTint = PaletteInk.primary
    stopButton.hoverBackground = PaletteInk.fill
    stopButton.cornerRadius = stopSide / 2
    stopButton.toolTip = title
    stopButton.setAccessibilityLabel(title)
    stopButton.image = BolttyIcon.stopCircle.image(size: M.iconSide(glyph), description: title)
    stopButton.target = self
    stopButton.action = #selector(stop)
    stopButton.isHidden = !canStop
    [dot, kind, label, stopButton].forEach(addSubview)
    let pad = M.transcriptBlockPadding
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: M.backgroundWorkRowHeight),
      dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
      dot.centerYAnchor.constraint(equalTo: centerYAnchor),
      dot.widthAnchor.constraint(equalToConstant: side),
      dot.heightAnchor.constraint(equalToConstant: side),
      kind.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: M.backgroundWorkDotGap),
      kind.centerYAnchor.constraint(equalTo: centerYAnchor),
      kind.widthAnchor.constraint(equalToConstant: glyph),
      kind.heightAnchor.constraint(equalToConstant: glyph),
      label.leadingAnchor.constraint(equalTo: kind.trailingAnchor, constant: M.transcriptCardIconGap),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
      label.trailingAnchor.constraint(lessThanOrEqualTo: stopButton.leadingAnchor, constant: -M.transcriptCardIconGap),
      stopButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -(M.backgroundWorkRowHeight - stopSide) / 2),
      stopButton.centerYAnchor.constraint(equalTo: centerYAnchor),
      stopButton.widthAnchor.constraint(equalToConstant: stopSide),
      stopButton.heightAnchor.constraint(equalToConstant: stopSide),
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel(words)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var wantsUpdateLayer: Bool { true }

  override func updateLayer() {
    layer?.backgroundColor = M.deckWellFill.cgColor
    layer?.applyPaletteCorner(radius: M.transcriptBlockCorner)
  }

  @objc private func stop() {
    stopButton.isEnabled = false
    onStop?()
    DispatchQueue.main.asyncAfter(deadline: .now() + M.backgroundStopGrace) { [weak self] in
      self?.stopButton.isEnabled = true
    }
  }
}

final class PaletteHeaderTitleField: NSTextField {
  override func hitTest(_ point: NSPoint) -> NSView? {
    isEditable ? super.hitTest(point) : nil
  }
}

final class HeaderMenuButton: PaletteIconButton {
  private let chevron = NSImageView()
  var showsChevron = true {
    didSet { chevron.isHidden = !showsChevron }
  }

  var isMenuOpen = false {
    didSet { applyTint() }
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    isBordered = false
    bezelStyle = .regularSquare
    imagePosition = .noImage
    title = ""
    opensMenuOnPress = true
    restingTint = PaletteInk.secondary
    hoverTint = PaletteInk.primary
    hoverBackground = PaletteInk.fill
    chevron.image = BolttyIcon.chevronDown.image(size: AgentPaletteMetrics.headerMenuChevronSide)
    chevron.imageScaling = .scaleNone
    addSubview(chevron)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func applyTint() {
    super.applyTint()
    if isMenuOpen { contentTintColor = hoverTint }
    chevron.contentTintColor = contentTintColor
  }

  override func layout() {
    super.layout()
    let side = AgentPaletteMetrics.headerMenuChevronSide
    chevron.frame = NSRect(
      x: bounds.maxX - AgentPaletteMetrics.headerMenuPadding - side,
      y: ((bounds.height - side) / 2).rounded(), width: side, height: side)
  }
}

final class PaletteAgentChangeView: NSView {
  private let label = NSTextField(labelWithString: "")

  convenience init(centred: Bool) {
    self.init(frame: .zero)
    guard centred else { return }
    constraints.first { $0.firstAttribute == .leading && $0.firstItem === label }?.isActive = false
    label.alignment = .center
    NSLayoutConstraint.activate([
      label.centerXAnchor.constraint(equalTo: centerXAnchor),
      label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
    ])
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = roundedAppFont(size: AgentPaletteMetrics.previewTurnHeaderFontSize)
    label.textColor = PaletteInk.secondary
    label.lineBreakMode = .byTruncatingTail
    addSubview(label)
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewTurnHeaderHeight),
      label.leadingAnchor.constraint(equalTo: leadingAnchor),
      label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
      label.topAnchor.constraint(equalTo: topAnchor),
      label.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewTurnHeaderLabelHeight),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(_ change: PaletteAgentChange) {
    apply(text: change.text)
  }

  func apply(text: String) {
    label.stringValue = text
    setAccessibilityLabel(text)
  }
}

final class MessageBubbleView: NSView {
  var fill: NSColor? { didSet { applyFill() } }
  var radius: CGFloat = AgentPaletteMetrics.previewUserBubbleCornerRadius {
    didSet { reshape() }
  }

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.cornerCurve = .continuous
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var wantsUpdateLayer: Bool { true }
  override func updateLayer() { applyFill() }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard !clipsToBounds, !isHidden else { return super.hitTest(point) }
    let local = convert(point, from: superview)
    for child in subviews.reversed() where !child.isHidden && child.frame.contains(local) {
      if let hit = child.hitTest(local) { return hit }
    }
    return super.hitTest(point)
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    reshape()
  }

  private func applyFill() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer?.backgroundColor = fill?.cgColor
    CATransaction.commit()
  }

  private func reshape() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer?.cornerRadius = min(radius, bounds.height / 2, bounds.width / 2)
    CATransaction.commit()
  }
}

private final class TranscriptScrollView: NSScrollView {
  var onScrollUp: (() -> Void)?

  override func scrollWheel(with event: NSEvent) {
    if event.scrollingDeltaY > 0 { onScrollUp?() }
    super.scrollWheel(with: event)
  }
}
