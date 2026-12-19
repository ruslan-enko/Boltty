import AppKit

final class BolttyAIPreviewCard: NSView {
  var messageCountForTesting: Int { messageRows.count }
  func messageIdentityForTesting(_ id: String) -> ObjectIdentifier? { messageRows[id].map(ObjectIdentifier.init) }
  var bodyForTesting: String {
    guard bodyLabel.isHidden, let timeline else {
      return bodyLabel.attributedStringValue.string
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
    button.font = roundedAppFont(size: AgentPaletteMetrics.previewActivityNameFontSize)
    button.image = BolttyIcon.undoCircle.image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewActivityNameFontSize + 2))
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
  private let queuedTitle = PaletteServiceStack.makeEyebrow(String(localized: "Queued message"))
  private let queuedLabel = NSTextField(wrappingLabelWithString: "")
  private let cancelQueuedButton = GlassPillButton.titled(String(localized: "Edit Message"))
  private var queuedPrompt: String?

  var queuedTextForTesting: String? { queuedRow.isHidden ? nil : queuedLabel.stringValue }
  func cancelQueuedForTesting() { cancelQueued(cancelQueuedButton.button) }
  var optionsFooterForTesting: String? { optionsFooter.isHidden ? nil : optionsFooter.stringValue }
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
  private var turnHeaders: [String: PaletteTurnHeaderView] = [:]
  private var agentChanges: [String: PaletteAgentChangeView] = [:]
  private var timeCaptions: [String: PaletteAgentChangeView] = [:]
  private var expandedTurns: Set<String> = []
  private var heldTurns: Set<String> = []
  private var isHeldFoldScheduled = false
  private var findTurns: Set<String> = []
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
  var turnHeaderTextsForTesting: [String] {
    messages.arrangedSubviews.compactMap { ($0 as? PaletteTurnHeaderView)?.textForTesting }
  }
  func turnHeaderForTesting(_ id: String) -> PaletteTurnHeaderView? { turnHeaders[id] }
  var transcriptOrderForTesting: [String] {
    messages.arrangedSubviews.compactMap { view in
      if let header = view as? PaletteTurnHeaderView { return "turn:" + header.turnID }
      return messageRows.first { $0.value === view }?.key
    }
  }
  private let workingLine = PaletteWorkingLineView()
  private let backgroundLine = PaletteBackgroundWorkView()
  private let workingOutput = NSTextField(wrappingLabelWithString: "")
  private let workingOutputBox = NSView()
  private let liveWorkView = PaletteActivityGroupView(activities: [], expanded: [], showsHead: false)
  private var liveWorkOpen = false
  var workingLineForTesting: PaletteWorkingLineView { workingLine }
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
  private var timeline: ChatTimeline?
  private var displayedPreview: BolttyAISessionPreview? { timeline?.preview }
  private let options = NSStackView()
  private let optionsFooter = NSTextField(labelWithString: "")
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
    optionsFooter.translatesAutoresizingMaskIntoConstraints = false
    optionsFooter.font = roundedAppFont(size: AgentPaletteMetrics.previewFooterFontSize)
    optionsFooter.textColor = AgentPaletteMetrics.previewFooterTextColor
    optionsFooter.lineBreakMode = .byTruncatingTail
    optionsFooter.isHidden = true
    optionsFooter.setAccessibilityRole(.staticText)

    queuedLabel.translatesAutoresizingMaskIntoConstraints = false
    queuedLabel.font = roundedAppFont(size: AgentPaletteMetrics.previewBodyFontSize)
    queuedLabel.textColor = PaletteInk.primary
    queuedLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    cancelQueuedButton.translatesAutoresizingMaskIntoConstraints = false
    cancelQueuedButton.button.target = self
    cancelQueuedButton.button.action = #selector(cancelQueued(_:))
    cancelQueuedButton.setAccessibilityIdentifier("boltty.ask.chat.cancelQueued")
    cancelQueuedButton.button.setContentHuggingPriority(.required, for: .horizontal)
    let queuedNote = NSTextField(labelWithString: String(localized: "Sends after this turn finishes."))
    queuedNote.font = roundedAppFont(size: AgentPaletteMetrics.typeMeta)
    queuedNote.textColor = PaletteInk.secondary
    queuedRow.orientation = .vertical
    queuedRow.alignment = .leading
    queuedRow.spacing = AgentPaletteMetrics.serviceActionsGap
    queuedRow.translatesAutoresizingMaskIntoConstraints = false
    queuedRow.setViews([queuedTitle, queuedLabel, queuedNote, cancelQueuedButton], in: .leading)
    queuedRow.setCustomSpacing(AgentPaletteMetrics.serviceEyebrowGap, after: queuedTitle)
    queuedRow.setCustomSpacing(AgentPaletteMetrics.serviceEyebrowGap, after: queuedLabel)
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
    questionSurface.fill = AgentPaletteMetrics.askingCardFill
    questionSurface.setStyled(false)
    content.setViews(
      [messages, workingLine, liveWorkView, workingOutputBox, backgroundLine, queuedRow, questionSurface, statusLabel,
       failureCard, recoverButton],
      in: .leading
    )
    workingOutputBox.translatesAutoresizingMaskIntoConstraints = false
    workingOutputBox.isHidden = true
    liveWorkView.isHidden = true
    liveWorkView.onToggle = { [weak self] in self?.toggleActivity($0) }
    liveWorkView.onShowAll = { [weak self] activity, view, done in
      self?.relay(.showAllOutput(activity, from: view, done: done))
    }
    workingLine.onToggle = { [weak self] in self?.toggleLiveWork() }
    backgroundLine.isHidden = true
    backgroundLine.onStop = { [weak self] in self?.onAction?(.stopBackgroundWork($0)) }
    workingOutput.translatesAutoresizingMaskIntoConstraints = false
    workingOutput.font = NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.previewActivityDetailFontSize, weight: .regular)
    workingOutput.textColor = PaletteInk.secondary
    workingOutput.maximumNumberOfLines = AgentPaletteMetrics.workingOutputLines
    workingOutput.lineBreakMode = .byTruncatingTail
    workingOutputBox.addSubview(workingOutput)
    NSLayoutConstraint.activate([
      workingOutput.leadingAnchor.constraint(
        equalTo: workingOutputBox.leadingAnchor, constant: AgentPaletteMetrics.workingOutputIndent),
      workingOutput.trailingAnchor.constraint(equalTo: workingOutputBox.trailingAnchor),
      workingOutput.topAnchor.constraint(equalTo: workingOutputBox.topAnchor),
      workingOutput.bottomAnchor.constraint(equalTo: workingOutputBox.bottomAnchor),
    ])
    recoverButton.target = self
    recoverButton.action = #selector(recoverPrompt)
    recoverButton.isHidden = true
    failureCard.isHidden = true
    failureCard.onAction = { [weak self] action in
      if case let .retry(prompt) = action { self?.retry(prompt) } else { self?.onAction?(action) }
    }
    scroll.documentView = content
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
    addSubview(headerMenuButton)
    addSubview(headerTitle)
    let titleRoom = AgentPaletteMetrics.previewCloseInset + AgentPaletteMetrics.previewCloseDiameter
      + AgentPaletteMetrics.previewHeaderTitleGap
    NSLayoutConstraint.activate([
      headerTitle.centerXAnchor.constraint(
        equalTo: centerXAnchor,
        constant: (AgentPaletteMetrics.headerFaceSize + AgentPaletteMetrics.headerFaceGap
          - AgentPaletteMetrics.headerMenuChevronGap - AgentPaletteMetrics.headerMenuChevronSide) / 2),
      headerTitle.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
      headerTitle.leadingAnchor.constraint(
        greaterThanOrEqualTo: leadingAnchor,
        constant: titleRoom + AgentPaletteMetrics.headerFaceSize + AgentPaletteMetrics.headerFaceGap
          + AgentPaletteMetrics.headerMenuPadding),
      headerTitle.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -titleRoom),
      headerMenuButton.leadingAnchor.constraint(
        equalTo: headerTitle.leadingAnchor,
        constant: -AgentPaletteMetrics.headerMenuPadding),
      headerMenuButton.trailingAnchor.constraint(
        equalTo: headerTitle.trailingAnchor,
        constant: AgentPaletteMetrics.headerMenuChevronGap + AgentPaletteMetrics.headerMenuChevronSide
          + AgentPaletteMetrics.headerMenuPadding),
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
      workingLine.widthAnchor.constraint(equalTo: content.widthAnchor),
      workingOutputBox.widthAnchor.constraint(equalTo: content.widthAnchor),
      liveWorkView.widthAnchor.constraint(equalTo: content.widthAnchor),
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
      scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontal),
      scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontal),
      top,
      bottom,

      content.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
      content.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
      content.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
      content.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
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
    sizeLiveWork()
    let width = contentLayoutWidth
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
    (scroll.contentView.layer?.bounds.origin, content.layer?.position)
  }

  private func glideScroll(
    from before: (clip: CGPoint?, document: CGPoint?), over duration: TimeInterval, key: String
  ) {
    for (layer, keyPath, start, end) in [
      (scroll.contentView.layer, "bounds.origin", before.clip, scroll.contentView.layer?.bounds.origin),
      (content.layer, "position", before.document, content.layer?.position),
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
    foldHeldTurnsAtTheEnd()
  }

  private func foldHeldTurnsAtTheEnd() {
    guard !heldTurns.isEmpty, !isHeldFoldScheduled else { return }
    isHeldFoldScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.isHeldFoldScheduled = false
      let distance = self.distanceFromEnd
      guard !self.heldTurns.isEmpty, self.follow.followsEnd, self.follow.move == .still, distance <= 1,
            let timeline = self.timeline
      else { return }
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
    if expandedActivities.contains(id) {
      expandedActivities.remove(id)
    } else {
      expandedActivities.insert(id)
    }
    for row in messageRows.values { row.setExpandedActivities(expandedActivities) }
    if let timeline { applyWorkingLine(timeline) }
    needsLayout = true
    superview?.needsLayout = true
  }

  private func toggleLiveWork() {
    guard let timeline else { return }
    liveWorkOpen.toggle()
    let group = AgentActivityGroup.id(of: timeline.liveWork)
    if !liveWorkOpen { expandedActivities.remove(group) }
    applyWorkingLine(timeline)
    needsLayout = true
    superview?.needsLayout = true
  }

  private func sizeLiveWork() {
    guard !liveWorkView.isHidden else { return }
    let width = contentLayoutWidth
    guard width > 0 else { return }
    liveWorkView.setWidth(width, height: PaletteActivityGroupView.height(
      for: liveWorkView.activities, width: width, expanded: expandedActivities, showsHead: false),
      expanded: expandedActivities)
  }

  private func toggleTurn(_ id: String) {
    let wasOpen = heldTurns.remove(id) != nil || expandedTurns.contains(id)
    if wasOpen {
      expandedTurns.remove(id)
    } else {
      expandedTurns.insert(id)
    }
    guard let timeline else { return }
    renderTranscript(timeline, changedConversation: false)
    applyWorkingLine(timeline)
    needsLayout = true
    superview?.needsLayout = true
  }

  private var workingLineAside = false
  private var gapUnderTranscript = AgentPaletteMetrics.previewOptionsTopSpacing

  private func spaceWorkingLine() {
    let gap = workingLine.isHidden ? AgentPaletteMetrics.previewOptionsTopSpacing : gapUnderTranscript
    if content.customSpacing(after: messages) != gap { content.setCustomSpacing(gap, after: messages) }
  }

  @discardableResult
  func find(_ query: String) -> Int {
    findQuery = query
    findCurrent = nil
    let turns = timeline.map { $0.turns(mentioning: query) } ?? []
    if turns != findTurns, let timeline {
      findTurns = turns
      renderTranscript(timeline, changedConversation: false)
      layoutSubtreeIfNeeded()
    }
    return light()
  }

  func showMatch(_ index: Int?) {
    findCurrent = index
    findLights.show(index)
    guard let index, let rect = findLights.rect(of: index, in: content) else { return }
    reveal(rect)
  }

  func endFind() {
    findQuery = ""
    findCurrent = nil
    findLights.clear()
    guard !findTurns.isEmpty, let timeline else { return }
    findTurns = []
    renderTranscript(timeline, changedConversation: false)
    needsLayout = true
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

  private func standAside(_ aside: Bool, animated: Bool) {
    guard aside != workingLineAside else { return }
    workingLineAside = aside
    workingLine.setAccessibilityElement(!aside)
    workingLine.layer?.removeAnimation(forKey: "opacity")
    guard animated, window?.isVisible == true else {
      workingLine.alphaValue = aside ? 0 : 1
      return
    }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Motion.quick
      context.timingFunction = Motion.emphasizedCurve
      workingLine.animator().alphaValue = aside ? 0 : 1
    }
  }

  private static func coloured(_ output: String) -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingTail
    let text = NSMutableAttributedString(string: output, attributes: [
      .font: NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.previewActivityDetailFontSize, weight: .regular),
      .foregroundColor: PaletteInk.secondary,
      .paragraphStyle: paragraph,
    ])
    for (range, ink) in CodeHighlighting.outputSpans(in: output as NSString) {
      text.addAttribute(.foregroundColor, value: ink.color, range: range)
    }
    return text
  }

  private func applyWorkingLine(_ timeline: ChatTimeline) {
    let preview = timeline.preview
    let wasShown = !workingLine.isHidden
    workingLine.isHidden = !preview.isBusy || preview.question != nil
    spaceWorkingLine()
    standAside(preview.isWriting && !workingLine.isHidden, animated: wasShown)
    if !preview.isBusy { liveWorkOpen = false }
    let work = workingLine.isHidden ? [] : timeline.liveWork
    let open = liveWorkOpen && !work.isEmpty
    if open { expandedActivities.insert(AgentActivityGroup.id(of: work)) }
    workingLine.offer(!work.isEmpty, isOpen: open)
    if open { liveWorkView.apply(work, expanded: expandedActivities) }
    liveWorkView.isHidden = !open
    let under = open ? 0 : NSStackView.useDefaultSpacing
    if content.customSpacing(after: workingLine) != under { content.setCustomSpacing(under, after: workingLine) }
    sizeLiveWork()
    let output = workingLine.isHidden || open ? nil : timeline.workingOutput
    if workingOutput.stringValue != (output ?? "") { workingOutput.attributedStringValue = Self.coloured(output ?? "") }
    workingOutputBox.isHidden = output == nil
    let background = preview.isBusy || preview.question != nil ? [] : preview.backgroundWork
    backgroundLine.isHidden = background.isEmpty
    backgroundLine.apply(background, canStop: preview.canStopBackgroundWork && onAction != nil)
    guard !workingLine.isHidden else { return }
    workingLine.wear(preview.agent)
    workingLine.showPlan(timeline.planProgress)
    workingLine.say(timeline.workingWords)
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
    let titled = !headerTitle.isHidden && !headerTitle.stringValue.isEmpty
    let topWhole = min(
      height,
      titled
        ? AgentPaletteMetrics.previewHeaderHeight
        : AgentPaletteMetrics.previewCloseInset + AgentPaletteMetrics.previewCloseDiameter + soft
    )
    let band = chipBottomInset + composerBottomInset
    let edge = band > 0 ? max(0, band - AgentPaletteMetrics.surfaceStackSpacing) : 0
    let bottomWhole = max(topWhole, height - edge - soft)
    let bottomGone = min(height, max(bottomWhole, height - edge + soft))

    let titleHalf = titled ? ceil(headerTitle.intrinsicContentSize.height / 2) : 0
    let topGone = min(
      topWhole, AgentPaletteMetrics.previewCloseInset + AgentPaletteMetrics.previewCloseDiameter / 2 + titleHalf)
    let curve = ScrollEdgeBlur.smoothstep
    let gentle = (0...12).map { step -> (t: CGFloat, s: CGFloat) in
      let t = CGFloat(step) / 12
      return (t, t * t * (3 - 2 * t))
    }
    var stops: [(y: CGFloat, alpha: CGFloat)] = [(0, 0)]
    stops += gentle.map { (topGone + (topWhole - topGone) * $0.t, $0.s) }
    stops += curve.map { (bottomWhole + (bottomGone - bottomWhole) * $0.t, 1 - $0.s) }
    stops.append((height, 0))

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    orientScrollEdge()
    scrollEdge.frame = scroll.bounds
    scrollEdge.colors = stops.map { NSColor.black.withAlphaComponent($0.alpha).cgColor }
    scrollEdge.locations = stops.map { NSNumber(value: Double(min(1, max(0, $0.y / height)))) }
    CATransaction.commit()

    ScrollEdgeBlur.apply(to: scroll.layer, stops: [], height: height, radius: 0)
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
      applyWorkingLine(timeline)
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
    let wasWorking = !workingLine.isHidden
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
    if follows {
      heldTurns.removeAll()
    } else if previous?.preview.isBusy == true, !preview.isBusy,
              distanceFromEnd > 1,
              let request = previous?.drawn.last(where: { $0.role == .user }) {
      heldTurns.insert(request.id)
    }
    if changedConversation {
      liveWorkOpen = false
      expandedActivities.removeAll()
      expandedTurns.removeAll()
      findTurns.removeAll()
      findLights.clear()
      findQuery = ""
      findCurrent = nil
      streamedMessageID = streamed
    } else if let streamed {
      streamedMessageID = streamed
    }
    renderTranscript(
      next, changedConversation: changedConversation,
      revealsArrivals: previous != nil && !changedConversation,
      sentID: sent?.id)
    applyWorkingLine(next)
    let body = preview.question == nil
      ? ""
      : (isTranscript ? preview.question?.prompt ?? "" : preview.displayBody)
    bodyLabel.isHidden = preview.withholdsAnswer || body.isEmpty
    let bodyWeight: NSFont.Weight = preview.question == nil ? .regular : .semibold
    let bodyText = Self.bodyText(body, color: PaletteInk.primary, weight: bodyWeight)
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
    if wasWorking, workingLine.isHidden, follows, !changedConversation, sent == nil,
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
      case .turnHeader?, nil:
        break
      }
      return PaletteChatMessageView.spacing(
        after: message, before: following, opensTurn: opensTurn, offersCopy: copies.contains(message.id))
    case .turnHeader, .agentChange, .time:
      return AgentPaletteMetrics.previewTurnHeaderSpacing
    }
  }

  private func renderTranscript(
    _ timeline: ChatTimeline, changedConversation: Bool,
    revealsArrivals: Bool = false, sentID: String? = nil
  ) {
    let preview = timeline.preview
    let items = timeline.items(expandedTurns: expandedTurns.union(findTurns).union(heldTurns))
    let copies = ChatTimeline.copyOffers(in: items, isBusy: preview.isBusy)
    let changes = timeline.changes(in: items, undoes: canUndo && onAction != nil)
    let changedTurns = Set(changes.values.map(\.id))
    let answered = ChatTimeline.answeredQuestions(in: items)
    var arrived: [PaletteChatMessageView] = []
    var wanted: [NSView] = []
    var liveRows = Set<String>()
    var liveHeaders = Set<String>()
    var liveChanges = Set<String>()
    var running = false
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
      case let .turnHeader(header):
        liveHeaders.insert(header.id)
        running = running || header.isRunning
        let existing = changedConversation ? nil : turnHeaders[header.id]
        let view = existing ?? {
          let made = PaletteTurnHeaderView()
          made.onToggle = { [weak self] id in self?.toggleTurn(id) }
          return made
        }()
        if let old = turnHeaders[header.id], old !== view { old.removeFromSuperview() }
        turnHeaders[header.id] = view
        view.apply(header)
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
    for (id, header) in turnHeaders where !liveHeaders.contains(id) {
      header.removeFromSuperview()
      turnHeaders[id] = nil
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
    spaceWorkingLine()
    for row in arrived { row.revealArrival() }
    if running || preview.isBusy { startTurnClock() } else { stopTurnClock() }
    if !findQuery.isEmpty { relightFind() }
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
        for header in self.turnHeaders.values { header.tick() }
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
    questionTitle.isHidden = question == nil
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
    optionsFooter.stringValue = wordsAreTheAnswer
      ? AgentQuestion.typedAnswerFooter
      : question.keyboardFooter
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
    case eyebrow, title, well, options, footer
    case actions(captioned: Bool)
  }

  static func serviceGap(_ above: ServicePiece, _ below: ServicePiece) -> CGFloat {
    switch (above, below) {
    case (.eyebrow, .title):
      AgentPaletteMetrics.serviceEyebrowGap
    case (.well, .actions(captioned: true)), (.options, .footer):
      AgentPaletteMetrics.serviceCaptionGap
    case (_, .actions(captioned: false)):
      AgentPaletteMetrics.serviceActionsGap
    default:
      AgentPaletteMetrics.serviceContentGap
    }
  }

  static func serviceBottomInset(for question: AgentQuestion) -> CGFloat {
    guard question.kind == .question else { return AgentPaletteMetrics.failureCardPadding }
    return AgentPaletteMetrics.inkInset(
      AgentPaletteMetrics.failureCardPadding,
      less: AgentPaletteMetrics.baselineTrim(optionsFooterFont))
  }

  private static var optionsFooterFont: NSFont {
    roundedAppFont(size: AgentPaletteMetrics.previewFooterFontSize)
  }

  private func applyServiceGaps() {
    let captioned = question.map { BolttyAIApprovalBar.isCaptioned($0.options) } ?? false
    let pieces: [(NSView, ServicePiece)] = [
      (questionTitle, .eyebrow), (bodyLabel, .title), (permissionWell, .well),
      (options, .options), (optionsFooter, .footer), (approvalHost, .actions(captioned: captioned)),
    ]
    let shown = pieces.filter { !$0.0.isHidden }
    for (above, below) in zip(shown, shown.dropFirst()) {
      questionSurface.setCustomSpacing(Self.serviceGap(above.1, below.1), after: above.0)
    }
  }

  static func serviceCardHeight(
    for question: AgentQuestion, width: CGFloat, wellExpanded: Bool
  ) -> CGFloat {
    var pieces: [(ServicePiece, CGFloat)] = [(.eyebrow, PaletteServiceStack.eyebrowHeight)]
    if !question.prompt.isEmpty {
      let title = bodyText(question.prompt, color: PaletteInk.primary, weight: .semibold)
        .boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                      options: [.usesLineFragmentOrigin, .usesFontLeading])
      pieces.append((.title, ceil(title.height)))
    }
    if question.kind == .question {
      let rows = AgentPaletteMetrics.previewOptionsHeight(options: question.options, width: width)
        - AgentPaletteMetrics.previewOptionsTopSpacing
      pieces.append((.options, max(rows, 0)))
      pieces.append((.footer, AgentPaletteMetrics.labelHeight(optionsFooterFont)))
    } else {
      if let detail = question.detail, !detail.isEmpty {
        pieces.append((.well, BolttyAICommandWell.height(
          for: detail, width: width, expanded: wellExpanded)))
      }
      pieces.append((.actions(captioned: BolttyAIApprovalBar.isCaptioned(question.options)),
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
      optionsFooter.stringValue = wordsAreTheAnswer
        ? AgentQuestion.typedAnswerFooter
        : question.keyboardFooter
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
    weight: NSFont.Weight = .regular
  ) -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.minimumLineHeight = AgentPaletteMetrics.previewBodyLineHeight
    paragraph.maximumLineHeight = AgentPaletteMetrics.previewBodyLineHeight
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
  var onStop: (([String]) -> Void)?
  private let rows = NSStackView()
  private var shown: [BackgroundTask] = []
  private var stoppable = false

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.cornerCurve = .continuous
    rows.translatesAutoresizingMaskIntoConstraints = false
    rows.orientation = .vertical
    rows.alignment = .leading
    rows.spacing = 0
    addSubview(rows)
    let inset = AgentPaletteMetrics.backgroundWorkInset
    NSLayoutConstraint.activate([
      rows.topAnchor.constraint(equalTo: topAnchor, constant: inset),
      rows.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
      rows.leadingAnchor.constraint(equalTo: leadingAnchor, constant: AgentPaletteMetrics.backgroundWorkLeadingInset),
      rows.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var wantsUpdateLayer: Bool { true }

  override func updateLayer() {
    layer?.backgroundColor = AgentPaletteMetrics.backgroundWorkFill.cgColor
    layer?.cornerRadius = AgentPaletteMetrics.backgroundWorkCornerRadius
  }

  func apply(_ tasks: [BackgroundTask], canStop: Bool) {
    guard tasks != shown || canStop != stoppable else { return }
    shown = tasks
    stoppable = canStop
    rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
    for task in tasks {
      let row = PaletteBackgroundTaskRow(task, canStop: canStop)
      row.onStop = { [weak self] in self?.onStop?([task.id]) }
      rows.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
    }
    setAccessibilityLabel(Self.words(for: tasks))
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
  var onStop: (() -> Void)?
  private let dot = MessageBubbleView()
  private let label = NSTextField(labelWithString: "")
  private let stopButton = PaletteIconButton()

  init(_ task: BackgroundTask, canStop: Bool) {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    let side = AgentPaletteMetrics.backgroundWorkDotSize
    dot.translatesAutoresizingMaskIntoConstraints = false
    dot.fill = AgentPaletteMetrics.backgroundWorkDotInk
    dot.radius = side / 2
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = roundedAppFont(size: AgentPaletteMetrics.typeMeta)
    label.textColor = PaletteInk.secondary
    label.lineBreakMode = .byTruncatingTail
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let words = task.summary.isEmpty ? PaletteBackgroundWorkView.words(for: [task]) : task.summary
    label.stringValue = words
    label.toolTip = words
    let title = String(localized: "Stop")
    stopButton.translatesAutoresizingMaskIntoConstraints = false
    stopButton.isBordered = false
    stopButton.title = ""
    stopButton.imagePosition = .imageOnly
    stopButton.contentTintColor = .white
    stopButton.restingTint = ComposerControlGroup.restingInk
    stopButton.hoverTint = .white
    stopButton.hoverBackground = .clear
    stopButton.toolTip = title
    stopButton.setAccessibilityLabel(title)
    stopButton.image = BolttyIcon.stopCircle.image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewFileGlyphPointSize), description: title)
    stopButton.target = self
    stopButton.action = #selector(stop)
    stopButton.isHidden = !canStop
    [dot, label, stopButton].forEach(addSubview)
    let height = AgentPaletteMetrics.backgroundWorkRowHeight
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: height),
      dot.leadingAnchor.constraint(equalTo: leadingAnchor),
      dot.centerYAnchor.constraint(equalTo: centerYAnchor),
      dot.widthAnchor.constraint(equalToConstant: side),
      dot.heightAnchor.constraint(equalToConstant: side),
      label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: AgentPaletteMetrics.backgroundWorkDotGap),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
      label.trailingAnchor.constraint(lessThanOrEqualTo: stopButton.leadingAnchor, constant: -4),
      stopButton.trailingAnchor.constraint(equalTo: trailingAnchor),
      stopButton.centerYAnchor.constraint(equalTo: centerYAnchor),
      stopButton.widthAnchor.constraint(equalToConstant: height),
      stopButton.heightAnchor.constraint(equalToConstant: height),
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel(words)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func stop() {
    stopButton.isEnabled = false
    onStop?()
    DispatchQueue.main.asyncAfter(deadline: .now() + AgentPaletteMetrics.backgroundStopGrace) { [weak self] in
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

final class PaletteTurnHeaderView: NSView {
  var onToggle: ((String) -> Void)?
  private(set) var turnID = ""
  private var header: PaletteTurnHeader?
  private let label = NSTextField(labelWithString: "")
  private let chevron = NSImageView()
  private let button = PaletteDisclosureButton()

  var textForTesting: String { label.stringValue }
  var isCollapsedForTesting: Bool { header?.isCollapsed ?? false }
  func pressForTesting() { didPress() }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = roundedAppFont(size: AgentPaletteMetrics.previewTurnHeaderFontSize).withMonospacedDigits
    label.textColor = PaletteInk.secondary
    label.lineBreakMode = .byTruncatingTail
    chevron.translatesAutoresizingMaskIntoConstraints = false
    chevron.imageScaling = .scaleProportionallyDown
    chevron.contentTintColor = PaletteInk.tertiary
    button.translatesAutoresizingMaskIntoConstraints = false
    button.isBordered = false
    button.title = ""
    button.target = self
    button.action = #selector(didPress)
    button.onHover = { [weak self] _ in self?.applyInk() }
    button.onPress = { [weak self] _ in self?.applyInk() }
    for view in [label, chevron, button] { addSubview(view) }
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewTurnHeaderHeight),
      label.leadingAnchor.constraint(equalTo: leadingAnchor),
      label.topAnchor.constraint(equalTo: topAnchor),
      label.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewTurnHeaderLabelHeight),
      chevron.leadingAnchor.constraint(
        equalTo: label.trailingAnchor, constant: AgentPaletteMetrics.previewActivityRowSpacing * 2),
      chevron.centerYAnchor.constraint(
        equalTo: label.firstBaselineAnchor,
        constant: -(label.font?.capHeight ?? 0) / 2),
      chevron.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewActivityGlyphSize),
      chevron.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
      button.leadingAnchor.constraint(equalTo: leadingAnchor),
      button.trailingAnchor.constraint(equalTo: trailingAnchor),
      button.topAnchor.constraint(equalTo: topAnchor),
      button.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.disclosureTriangle)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(_ value: PaletteTurnHeader) {
    header = value
    turnID = value.id
    label.stringValue = value.text()
    chevron.isHidden = value.isRunning
    button.isEnabled = !value.isRunning
    chevron.image = BolttyIcon.disclosure(isOpen: !value.isCollapsed).image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewActivityChevronPointSize),
      description: value.isCollapsed ? String(localized: "Show the work") : String(localized: "Hide the work")
    )
    setAccessibilityLabel(label.stringValue)
    setAccessibilityValue(value.isRunning ? nil : (value.isCollapsed ? String(localized: "collapsed") : String(localized: "expanded")))
  }

  private func applyInk() {
    let lit = button.isHovered && !button.isPressed
    label.textColor = button.isPressed ? PaletteInk.tertiary : lit ? PaletteInk.primary : PaletteInk.secondary
    chevron.contentTintColor = lit ? PaletteInk.secondary : PaletteInk.tertiary
  }

  func tick() {
    guard let header, header.isRunning else { return }
    label.stringValue = header.text()
  }

  @objc private func didPress() {
    guard let header, !header.isRunning else { return }
    onToggle?(header.id)
  }
}

final class PaletteWorkingLineView: NSView {
  private let label = NSTextField(labelWithString: String(localized: "Thinking"))
  private let planMeter = SegmentedUsageMeter()
  private let eyes = ThinkingEyesView()
  private let chevron = NSImageView()
  private let button = PaletteDisclosureButton()
  private(set) var isOpen = false
  private(set) var opens = false
  var onToggle: (() -> Void)?
  private let shine = NSView()
  private let shimmer = ShimmerBand()
  private var shimmerCut: (text: String, size: NSSize)?
  private var shimmerPaint: (light: [NSColor], still: Bool)?
  private var light: [NSColor] = []
  private var planWidth: NSLayoutConstraint?
  private var planGap: NSLayoutConstraint?
  private(set) var plan: PlanProgress?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    for view in [planMeter, label, eyes, chevron, button] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    shine.wantsLayer = true
    shine.layer?.addSublayer(shimmer)
    addSubview(shine, positioned: .above, relativeTo: label)
    chevron.imageScaling = .scaleProportionallyDown
    chevron.isHidden = true
    button.isHidden = true
    button.target = self
    button.action = #selector(didPress)
    button.onHover = { [weak self] _ in self?.applyInk() }
    button.onPress = { [weak self] _ in self?.applyInk() }
    planMeter.fill = BolttyBrand.accentOnGlass
    planMeter.track = AgentPaletteMetrics.planRingTrack
    planMeter.isHidden = true
    let planWidth = planMeter.widthAnchor.constraint(equalToConstant: 0)
    let planGap = label.leadingAnchor.constraint(equalTo: planMeter.trailingAnchor, constant: 0)
    self.planWidth = planWidth
    self.planGap = planGap
    label.font = roundedAppFont(size: AgentPaletteMetrics.previewBodyFontSize)
    label.textColor = PaletteInk.secondary
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.workingLineHeight),
      planMeter.leadingAnchor.constraint(equalTo: leadingAnchor),
      planMeter.centerYAnchor.constraint(equalTo: centerYAnchor),
      planMeter.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.workingLinePlanHeight),
      planWidth, planGap,
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
      label.trailingAnchor.constraint(
        lessThanOrEqualTo: trailingAnchor,
        constant: -(AgentPaletteMetrics.workingEyesBox.width + AgentPaletteMetrics.workingEyesGap
          + AgentPaletteMetrics.previewWorkPillChevronGap + AgentPaletteMetrics.previewWorkPillChevronWidth)),
      chevron.leadingAnchor.constraint(
        equalTo: eyes.trailingAnchor, constant: AgentPaletteMetrics.previewWorkPillChevronGap),
      chevron.centerYAnchor.constraint(equalTo: label.centerYAnchor),
      chevron.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewWorkPillChevronWidth),
      button.leadingAnchor.constraint(equalTo: leadingAnchor),
      button.trailingAnchor.constraint(equalTo: chevron.trailingAnchor),
      button.topAnchor.constraint(equalTo: topAnchor),
      button.bottomAnchor.constraint(equalTo: bottomAnchor),
      eyes.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: AgentPaletteMetrics.workingEyesGap),
      eyes.centerYAnchor.constraint(equalTo: label.centerYAnchor),
      eyes.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.workingEyesBox.width),
      eyes.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.workingEyesBox.height),
    ])
    label.lineBreakMode = .byTruncatingTail
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
    setAccessibilityLabel(label.stringValue)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func offer(_ opens: Bool, isOpen: Bool) {
    guard opens != self.opens || isOpen != self.isOpen else { return }
    self.opens = opens
    self.isOpen = isOpen
    chevron.isHidden = !opens
    button.isHidden = !opens
    chevron.image = (isOpen ? BolttyIcon.chevronUp : .chevronDown).image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewWorkPillChevronPointSize),
      description: isOpen ? String(localized: "Hide steps") : String(localized: "Show steps"))
    setAccessibilityRole(opens ? .disclosureTriangle : .staticText)
    setAccessibilityValue(opens ? (isOpen ? String(localized: "expanded") : String(localized: "collapsed")) : nil)
    applyInk()
  }

  @objc private func didPress() { onToggle?() }

  override func accessibilityPerformPress() -> Bool {
    guard opens else { return false }
    onToggle?()
    return true
  }

  private func applyInk() {
    let lit = button.isHovered && !button.isPressed
    label.textColor = button.isPressed ? PaletteInk.tertiary : lit ? PaletteInk.primary : PaletteInk.secondary
    chevron.contentTintColor = lit ? PaletteInk.secondary : PaletteInk.tertiary
  }

  func wear(_ agent: AgentId) {
    light = MascotLook.face(for: agent).palette.arrivalLight
    eyes.colours = light
    needsLayout = true
  }

  override func layout() {
    super.layout()
    shine.frame = label.frame
    layoutShimmer()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil { shimmer.stopSweep() } else { needsLayout = true }
  }

  override func viewDidHide() {
    super.viewDidHide()
    shimmer.stopSweep()
  }

  override func viewDidUnhide() {
    super.viewDidUnhide()
    needsLayout = true
  }

  private func layoutShimmer() {
    guard !light.isEmpty, label.frame.width > 0 else { return }
    let still = MotionPreferences.reduceMotion
    if shimmerPaint?.light != light || shimmerPaint?.still != still {
      shimmerPaint = (light, still)
      shimmer.paint(light, still: still)
    }
    let words = min(label.frame.width, ceil(label.attributedStringValue.size().width) + 4)
    let travel = shimmer.lay(in: shine.bounds, wordsWidth: words, still: still)
    cutShimmerWords()
    if still || window == nil || isHiddenOrHasHiddenAncestor {
      shimmer.stopSweep()
    } else {
      shimmer.sweep(across: travel)
    }
  }

  private func cutShimmerWords() {
    let size = label.bounds.size
    let text = label.stringValue
    guard size.width > 0, size.height > 0,
          shimmerCut?.text != text || shimmerCut?.size != size,
          let rep = label.bitmapImageRepForCachingDisplay(in: label.bounds)
    else { return }
    let ink = label.textColor
    label.textColor = .white
    label.cacheDisplay(in: label.bounds, to: rep)
    label.textColor = ink
    shimmer.cut(rep.cgImage, scale: window?.backingScaleFactor ?? 2)
    shimmerCut = (text, size)
  }

  private var announcedKind = ""
  private var announcedAt: CFTimeInterval = 0

  func showPlan(_ progress: PlanProgress?) {
    guard progress != plan else { return }
    let appears = plan == nil && progress != nil
    plan = progress
    planMeter.isHidden = progress == nil
    planWidth?.constant = progress.map { AgentPaletteMetrics.workingLinePlanWidth(steps: $0.total) } ?? 0
    planGap?.constant = progress == nil ? 0 : AgentPaletteMetrics.workingLinePlanGap
    guard let progress else { return }
    planMeter.growsOnAppear = appears
    planMeter.segments = progress.total
    planMeter.used = progress.fraction
    planMeter.toolTip = progress.current
  }

  func say(_ words: String) {
    let shown = plan?.saying(words) ?? words
    guard label.stringValue != shown else { return }
    label.stringValue = shown
    needsLayout = true
    setAccessibilityLabel(shown)
    announce(words)
  }

  private func announce(_ words: String) {
    let kind = words.split(separator: " ").first.map(String.init) ?? words
    let now = CACurrentMediaTime()
    guard kind != announcedKind, now - announcedAt >= 2, window != nil, !isHidden,
          NSWorkspace.shared.isVoiceOverEnabled else { return }
    announcedKind = kind
    announcedAt = now
    NSAccessibility.post(
      element: self, notification: .announcementRequested,
      userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.low.rawValue])
  }

}

final class ThinkingEyesView: NSView {
  private let eyeLayers = [CAGradientLayer(), CAGradientLayer()]
  private var link: CADisplayLink?
  private var started = Motion.now
  var colours: [NSColor] = [] {
    didSet { if colours != oldValue { paint() } }
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    for eye in eyeLayers {
      eye.bounds = CGRect(origin: .zero, size: AgentPaletteMetrics.workingEyeSize)
      eye.cornerRadius = AgentPaletteMetrics.workingEyeSize.width / 2
      eye.cornerCurve = .continuous
      layer?.addSublayer(eye)
    }
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layout() {
    super.layout()
    place(at: Motion.now)
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    resume()
  }

  override func viewDidHide() {
    super.viewDidHide()
    resume()
  }

  override func viewDidUnhide() {
    super.viewDidUnhide()
    resume()
  }

  private func resume() {
    let moves = window != nil && !isHiddenOrHasHiddenAncestor && !MotionPreferences.reduceMotion
    guard moves else {
      link?.invalidate()
      link = nil
      place(at: started)
      return
    }
    guard link == nil else { return }
    started = Motion.now
    let link = displayLink(target: self, selector: #selector(tick))
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  @objc private func tick() {
    guard window != nil else {
      link?.invalidate()
      link = nil
      return
    }
    place(at: Motion.now)
  }

  private func paint() {
    let shown = colours.isEmpty ? [PaletteInk.secondary, PaletteInk.secondary] : [colours[0], colours[colours.count - 1]]
    for eye in eyeLayers {
      eye.colors = OklabGradient.cgColors(shown)
      eye.startPoint = CGPoint(x: 0.5, y: 1)
      eye.endPoint = CGPoint(x: 0.5, y: 0)
    }
  }

  private func place(at now: CFTimeInterval) {
    let loop = AgentPaletteMetrics.workingEyesLoop
    let t = ((now - started) / loop).truncatingRemainder(dividingBy: 1)
    let angle = t * 2 * .pi + .pi / 4
    let reach = AgentPaletteMetrics.workingEyesOrbit
    let sphere = AgentPaletteMetrics.workingEyesSphere
    let gaze = CGPoint(x: reach * cos(angle), y: reach * sin(angle))
    let squeeze = 1 - 0.12 * abs(gaze.x) / reach
    let half = (AgentPaletteMetrics.workingEyeSize.width + AgentPaletteMetrics.workingEyeSpacing) / 2 * squeeze
    let lean = 0.5 * gaze.x * gaze.y / (sphere * sphere)
    let blink = abs(t - 0.5) < 0.035 ? 0.15 + 0.85 * abs(t - 0.5) / 0.035 : 1
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for (index, eye) in eyeLayers.enumerated() {
      let side: CGFloat = index == 0 ? -1 : 1
      eye.position = CGPoint(
        x: bounds.midX + gaze.x + side * half * cos(lean),
        y: bounds.midY + gaze.y + side * half * sin(lean))
      eye.setAffineTransform(CGAffineTransform(rotationAngle: lean).scaledBy(x: squeeze, y: blink))
    }
    CATransaction.commit()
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

