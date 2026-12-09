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
  var selectableLabelsForTesting: [NSTextField] {
    [bodyLabel] + messageRows.values.flatMap { $0.textFieldsForTesting }
  }
  var bodyAttributesForTesting: [NSAttributedString.Key: Any] {
    var text = bodyLabel.attributedStringValue
    if bodyLabel.isHidden, let body = timeline?.body,
       let field = messageRows[body.id]?.answerViewsForTesting.first {
      text = field.attributedStringValue
    }
    guard text.length > 0 else { return [:] }
    return text.attributes(at: 0, effectiveRange: nil)
  }
  var contentInsetsForTesting: NSEdgeInsets {
    NSEdgeInsets(
      top: bounds.maxY - scroll.frame.maxY + scroll.contentInsets.top,
      left: scroll.frame.minX,
      bottom: scroll.frame.minY + scroll.contentInsets.bottom,
      right: bounds.maxX - scroll.frame.maxX
    )
  }
  var isScrollableForTesting: Bool { scroll.documentVisibleRect.height < content.frame.height }
  var contentWidthForTesting: CGFloat { content.frame.width }
  var viewportFrameForTesting: NSRect { scroll.contentView.frame }
  var viewportBoundsForTesting: NSRect { scroll.bounds }
  var scrollOffsetForTesting: CGFloat { scroll.documentVisibleRect.minY }
  func scrollForTesting(to points: CGFloat) {
    scroll.contentView.scroll(to: NSPoint(x: 0, y: points))
    scroll.reflectScrolledClipView(scroll.contentView)
  }
  var contentHeightForTesting: CGFloat { content.bounds.height }
  func scrollToLatestForTesting() { scrollToLatest() }
  var followsBottomForTesting: Bool { follow.followsEnd }
  var isLatestPillVisibleForTesting: Bool { offersLatest }
  var edgeMaskForTesting: CALayer? { scroll.layer?.mask }

  var edgeMaskRunsTopDownForTesting: Bool {
    let flipped = scroll.layer?.isGeometryFlipped ?? scroll.isFlipped
    return flipped
      ? scrollEdge.startPoint.y < scrollEdge.endPoint.y
      : scrollEdge.startPoint.y > scrollEdge.endPoint.y
  }

  func edgeOpacityForTesting(atY y: CGFloat) -> CGFloat {
    let height = scroll.bounds.height
    let stops = zip(
      (scrollEdge.locations ?? []).map { CGFloat($0.doubleValue) * height },
      (scrollEdge.colors as? [CGColor] ?? []).map(\.alpha)
    ).map { (y: $0, alpha: $1) }
    guard let first = stops.first, let last = stops.last else { return 1 }
    if y <= first.y { return first.alpha }
    for (a, b) in zip(stops, stops.dropFirst()) where y <= b.y {
      return b.y - a.y < 0.001 ? b.alpha : a.alpha + (b.alpha - a.alpha) * (y - a.y) / (b.y - a.y)
    }
    return last.alpha
  }

  var onClose: (() -> Void)?
  var onRecover: ((String) -> Void)?
  var onUseFile: ((URL) -> Void)?
  var onMessageAction: ((ChatMessageAction) -> Void)?
  private var canFork = false
  private var forkAgents: [AgentId] = []
  private var canUndo = false
  var speakingMessageID: String? {
    didSet {
      guard speakingMessageID != oldValue else { return }
      for (id, row) in messageRows { row.isSpeaking = id == speakingMessageID }
    }
  }
  var onRetry: ((String) -> Void)?
  var onChooseModel: (() -> Void)?
  var onChooseAgent: ((NSView) -> Void)?
  var onResume: ((Date?) -> Void)?
  var onChooseFolder: (() -> Void)?
  var onHandOver: ((AgentId) -> Void)?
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
  private let cancelQueuedButton = GlassPillButton.titled(String(localized: "Edit message"))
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
  var closeButtonUsesSystemGlassForTesting: Bool { closeButton.usesSystemGlass }
  private let headerTitle = NSTextField(labelWithString: "")
  var headerTitleForTesting: String { headerTitle.stringValue }
  var isCloseVisibleForTesting: Bool { !closeButton.isHidden }
  private var messageRows: [String: PaletteChatMessageView] = [:]
  private var turnHeaders: [String: PaletteTurnHeaderView] = [:]
  private var agentChanges: [String: PaletteAgentChangeView] = [:]
  private var expandedTurns: Set<String> = []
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
  private let workingOutput = NSTextField(wrappingLabelWithString: "")
  private let workingOutputBox = NSView()
  var workingLineForTesting: PaletteWorkingLineView { workingLine }
  private var streamedMessageID: String?
  private let statusLabel = NSTextField(wrappingLabelWithString: "")
  private(set) var offersLatest = false {
    didSet { if offersLatest != oldValue { onOffersLatestChange?(offersLatest) } }
  }
  var onOffersLatestChange: ((Bool) -> Void)?
  private let scroll = NSScrollView()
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
    queuedLabel.textColor = PaletteInk.secondary
    queuedLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    cancelQueuedButton.translatesAutoresizingMaskIntoConstraints = false
    cancelQueuedButton.button.target = self
    cancelQueuedButton.button.action = #selector(cancelQueued(_:))
    cancelQueuedButton.setAccessibilityIdentifier("boltty.ask.chat.cancelQueued")
    cancelQueuedButton.button.setContentHuggingPriority(.required, for: .horizontal)
    let queuedNote = NSTextField(labelWithString: String(localized: "Sends after this turn finishes."))
    queuedNote.font = roundedAppFont(size: AgentPaletteMetrics.typeMeta)
    queuedNote.textColor = PaletteInk.secondary
    let queuedActions = NSStackView(views: [queuedNote, cancelQueuedButton])
    queuedActions.orientation = .horizontal
    queuedActions.alignment = .centerY
    queuedActions.spacing = 12
    queuedRow.orientation = .vertical
    queuedRow.alignment = .leading
    queuedRow.spacing = 12
    queuedRow.translatesAutoresizingMaskIntoConstraints = false
    queuedRow.setViews([queuedTitle, queuedLabel, queuedActions], in: .leading)
    queuedRow.setCustomSpacing(AgentPaletteMetrics.serviceEyebrowGap, after: queuedTitle)
    queuedRow.setCustomSpacing(AgentPaletteMetrics.serviceActionsGap, after: queuedLabel)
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
      [messages, workingLine, workingOutputBox, queuedRow, questionSurface, statusLabel, failureCard,
       recoverButton],
      in: .leading
    )
    workingOutputBox.translatesAutoresizingMaskIntoConstraints = false
    workingOutputBox.isHidden = true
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
    failureCard.onRetry = { [weak self] prompt in self?.retry(prompt) }
    failureCard.onHandOver = { [weak self] agent in self?.onHandOver?(agent) }
    failureCard.onChooseModel = { [weak self] in self?.onChooseModel?() }
    failureCard.onChooseAgent = { [weak self] source in self?.onChooseAgent?(source) }
    failureCard.onResume = { [weak self] at in self?.onResume?(at) }
    failureCard.onChooseFolder = { [weak self] in self?.onChooseFolder?() }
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
    headerTitle.font = roundedAppFont(size: AgentPaletteMetrics.typeMeta, weight: .semibold)
    headerTitle.textColor = PaletteInk.primary
    headerTitle.alignment = .center
    headerTitle.lineBreakMode = .byTruncatingTail
    headerTitle.maximumNumberOfLines = 1
    headerTitle.isSelectable = false
    headerTitle.setAccessibilityElement(false)
    headerTitle.translatesAutoresizingMaskIntoConstraints = false
    headerTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    addSubview(headerTitle)
    let titleRoom = AgentPaletteMetrics.previewCloseInset + AgentPaletteMetrics.previewCloseDiameter
      + AgentPaletteMetrics.previewHeaderTitleGap
    NSLayoutConstraint.activate([
      headerTitle.centerXAnchor.constraint(equalTo: centerXAnchor),
      headerTitle.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
      headerTitle.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: titleRoom),
      headerTitle.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -titleRoom),
      closeButton.leadingAnchor.constraint(
        equalTo: leadingAnchor,
        constant: AgentPaletteMetrics.previewCloseInset
      ),
      closeButton.topAnchor.constraint(
        equalTo: topAnchor,
        constant: AgentPaletteMetrics.previewCloseInset
      ),
      messages.widthAnchor.constraint(equalTo: content.widthAnchor),
      workingLine.widthAnchor.constraint(equalTo: content.widthAnchor),
      workingOutputBox.widthAnchor.constraint(equalTo: content.widthAnchor),
      statusLabel.widthAnchor.constraint(equalTo: content.widthAnchor),
      failureCard.widthAnchor.constraint(equalTo: content.widthAnchor),
    ])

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
    onRetry?(prompt)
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
      distanceFromEnd: content.bounds.height - scroll.documentVisibleRect.maxY,
      hasTranscript: displayedPreview?.messages.isEmpty == false)
    if case .person(stoppedEasing: true) = heard { stopEasing() }
  }

  @objc func scrollToLatest() {
    stopEasing()
    scroll.contentView.scroll(to: latestOrigin)
    scroll.reflectScrolledClipView(scroll.contentView)
    follow.jumped()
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
      onMessageAction?(.regenerate(question))
    } else {
      onMessageAction?(action)
    }
  }

  private func toggleActivity(_ id: String) {
    if expandedActivities.contains(id) {
      expandedActivities.remove(id)
    } else {
      expandedActivities.insert(id)
    }
    for row in messageRows.values { row.setExpandedActivities(expandedActivities) }
    needsLayout = true
    superview?.needsLayout = true
  }

  private func toggleTurn(_ id: String) {
    if expandedTurns.contains(id) {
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

  // Only its ink goes: taking its room as words began, the chat sank by its height and rose again.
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

  private func applyWorkingLine(_ timeline: ChatTimeline) {
    let preview = timeline.preview
    let wasShown = !workingLine.isHidden
    workingLine.isHidden = !preview.isBusy || preview.question != nil
    standAside(preview.isWriting && !workingLine.isHidden, animated: wasShown)
    let output = workingLine.isHidden ? nil : timeline.workingOutput
    if workingOutput.stringValue != (output ?? "") { workingOutput.stringValue = output ?? "" }
    workingOutputBox.isHidden = output == nil
    guard !workingLine.isHidden else { return }
    workingLine.apply(preview)
    workingLine.say(timeline.workingWords)
  }

  var permissionWellTextForTesting: String? { permissionWell.isHidden ? nil : permissionWell.stringForTesting }
  var approvalBarForTesting: BolttyAIApprovalBar? { approvalHost.isHidden ? nil : approvalBar }

  @objc private func closeChat() { onClose?() }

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
    workingLine.suspend()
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

  private func updateScrollEdge() {
    let height = scroll.bounds.height
    guard height > 0 else { return }
    let soft = AgentPaletteMetrics.previewScrollEdgeSoftness
    let titled = !headerTitle.stringValue.isEmpty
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

  private var restingScrollOrigin: NSPoint {
    NSPoint(x: 0, y: -scroll.contentInsets.top)
  }

  func apply(_ preview: BolttyAISessionPreview) {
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
    if changedConversation {
      expandedActivities.removeAll()
      expandedTurns.removeAll()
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
    if report == nil, !preview.isBusy, preview.question == nil, !isTranscript {
      status = String(localized: "No output yet.")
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
    case .keep: scroll.contentView.scroll(to: scrollPosition)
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
    if headerTitle.stringValue != preview.title {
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
      if case let .message(value, _)? = next { following = value }
      return PaletteChatMessageView.spacing(
        after: message, before: following, offersCopy: copies.contains(message.id))
    case .turnHeader, .agentChange:
      return AgentPaletteMetrics.previewTurnHeaderSpacing
    }
  }

  private func renderTranscript(
    _ timeline: ChatTimeline, changedConversation: Bool,
    revealsArrivals: Bool = false, sentID: String? = nil
  ) {
    let preview = timeline.preview
    let items = timeline.items(expandedTurns: expandedTurns)
    let copies = ChatTimeline.copyOffers(in: items, isBusy: preview.isBusy)
    let answered = ChatTimeline.answeredQuestions(in: items)
    var arrived: [PaletteChatMessageView] = []
    var wanted: [NSView] = []
    var liveRows = Set<String>()
    var liveHeaders = Set<String>()
    var liveChanges = Set<String>()
    var running = false
    let column = messages.bounds.width > 0 ? messages.bounds.width : contentLayoutWidth
    let arriving = revealsArrivals && preview.isBusy ? timeline.streamedRowID : nil
    let light = MascotLook.face(for: preview.agent).palette.arrivalLight
    for item in items {
      switch item {
      case let .message(message, folded):
        liveRows.insert(message.id)
        let row = changedConversation ? nil : messageRows[message.id] ?? adoptStandIn(for: message, items: items)
        let view = row ?? {
          let made = PaletteChatMessageView(
            message: message, folded: folded, offersCopy: copies.contains(message.id))
          made.onUseFile = { [weak self] in self?.onUseFile?($0) }
          made.onToggleActivity = { [weak self] in self?.toggleActivity($0) }
          made.onAction = { [weak self] in self?.relay($0) }
          made.forks = { [weak self] in self?.canFork == true && self?.onMessageAction != nil }
          made.forkAgents = { [weak self] in self?.onMessageAction == nil ? [] : self?.forkAgents ?? [] }
          made.undoes = { [weak self] in self?.canUndo == true && self?.onMessageAction != nil }
          if revealsArrivals, message.id != sentID, message.id != streamedMessageID { arrived.append(made) }
          made.fit(width: column)
          return made
        }()
        if let old = messageRows[message.id], old !== view { old.removeFromSuperview() }
        messageRows[message.id] = view
        view.setExpandedActivities(expandedActivities)
        view.agent = preview.agent
        view.arrivalLight = message.id == arriving ? light : nil
        view.apply(message, folded: folded, offersCopy: copies.contains(message.id))
        view.isSpeaking = message.id == speakingMessageID
        view.isAnswered = answered.contains(message.id)
        view.offersEdit = onMessageAction != nil && timeline.edits(message)
        view.offersRegenerate = onMessageAction != nil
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
      }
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
    for row in arrived { row.revealArrival() }
    if running || preview.isBusy { startTurnClock() } else { stopTurnClock() }
  }

  private func adoptStandIn(
    for message: ConversationMessage, items: [PaletteTranscriptItem]
  ) -> PaletteChatMessageView? {
    guard message.role == .user else { return nil }
    let wanted = Set(items.compactMap { item -> String? in
      if case let .message(value, _) = item { return value.id }
      return nil
    })
    guard let key = messageRows.keys.first(where: { $0.hasPrefix("pending-") && !wanted.contains($0) }),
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

final class PaletteAgentChangeView: NSView {
  private let label = NSTextField(labelWithString: "")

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
    label.stringValue = change.text
    setAccessibilityLabel(change.text)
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
  private let faceBox = NSView()
  private var face: MascotNSView?
  private var identity: UUID?
  private let label = NSTextField(labelWithString: String(localized: "Thinking"))
  private let glow = CALayer()
  private let textMask = CALayer()
  private let band = CAGradientLayer()
  private let halo = CAGradientLayer()
  private let haloMask = CALayer()
  private var maskedSize = NSSize.zero
  private var animates = false
  private var lightAgent: AgentId?
  private var light: [NSColor] = []

  var textForTesting: String { label.stringValue }
  var showsFaceForTesting: Bool { face?.isHidden == false }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    for view in [faceBox, label] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    label.font = roundedAppFont(size: AgentPaletteMetrics.previewBodyFontSize)
    label.textColor = PaletteInk.secondary
    label.wantsLayer = true
    for gradient in [band, halo] {
      gradient.startPoint = CGPoint(x: 0, y: 0.5)
      gradient.endPoint = CGPoint(x: 1, y: 0.5)
    }
    glow.mask = textMask
    glow.addSublayer(band)
    halo.mask = haloMask
    layer?.insertSublayer(halo, at: 0)
    layer?.addSublayer(glow)
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.workingLineHeight),
      faceBox.leadingAnchor.constraint(
        equalTo: leadingAnchor, constant: AgentPaletteMetrics.workingLineLeadingInset),
      faceBox.centerYAnchor.constraint(equalTo: centerYAnchor),
      faceBox.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.workingLineFaceSize),
      faceBox.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.workingLineFaceSize),
      label.leadingAnchor.constraint(
        equalTo: faceBox.trailingAnchor, constant: AgentPaletteMetrics.workingLineFaceGap),
      label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
    label.lineBreakMode = .byTruncatingTail
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
    setAccessibilityLabel(label.stringValue)
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(motionChanged),
      name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(_ preview: BolttyAISessionPreview) {
    if identity != preview.id {
      face?.removeFromSuperview()
      let made = MascotNSView(conversationID: preview.id, look: MascotLook.face(for: preview.agent))
      made.emotion = .thinking
      face = made
      identity = preview.id
      addSubview(made)
      needsLayout = true
    }
    if lightAgent != preview.agent {
      lightAgent = preview.agent
      light = MascotLook.face(for: preview.agent).palette.arrivalLight
      needsLayout = true
    }
    motionChanged()
  }

  private var announcedKind = ""
  private var announcedAt: CFTimeInterval = 0

  func say(_ words: String) {
    guard label.stringValue != words else { return }
    label.stringValue = words
    setAccessibilityLabel(words)
    maskedSize = .zero
    needsLayout = true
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

  func suspend() {
    animates = false
    stopBreathing()
    face?.isHidden = true
  }

  override var isHidden: Bool {
    didSet { if isHidden != oldValue { motionChanged() } }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    motionChanged()
  }

  override func layout() {
    super.layout()
    face?.frame = faceBox.frame
    let reach = AgentPaletteMetrics.workingLineHaloBlur * 2
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    glow.frame = label.frame
    textMask.frame = glow.bounds
    band.frame = glow.bounds
    halo.frame = label.frame.insetBy(dx: -reach, dy: -reach)
    haloMask.frame = halo.bounds
    paintLight()
    if !animates { rest() }
    CATransaction.commit()
    refreshMask()
    if animates, glow.animation(forKey: "breath") == nil { breathe() }
  }

  private func paintLight() {
    let colors = OklabGradient.cgColors(light)
    band.colors = colors
    halo.colors = colors
  }

  private func breathe() {
    let half = AgentPaletteMetrics.workingLineBreathDuration
    func breath(_ keyPath: String, from: CGFloat, to: CGFloat) -> CABasicAnimation {
      let animation = CABasicAnimation(keyPath: keyPath)
      animation.fromValue = from
      animation.toValue = to
      animation.duration = half
      animation.autoreverses = true
      animation.repeatCount = .infinity
      animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      return animation
    }
    glow.add(breath("opacity", from: AgentPaletteMetrics.workingLineBreathLitLow, to: 1), forKey: "breath")
    let swell = CAAnimationGroup()
    swell.animations = [
      breath("opacity", from: 0, to: AgentPaletteMetrics.workingLineHaloOpacity),
      breath("transform.scale", from: 0.96, to: 1.04),
    ]
    swell.duration = half
    swell.autoreverses = true
    swell.repeatCount = .infinity
    halo.add(swell, forKey: "breath")
  }

  private func stopBreathing() {
    glow.removeAnimation(forKey: "breath")
    halo.removeAnimation(forKey: "breath")
  }

  private func rest() {
    glow.opacity = 1
    halo.opacity = Float(AgentPaletteMetrics.workingLineHaloOpacity / 3)
    halo.transform = CATransform3DIdentity
  }

  private func refreshMask() {
    let size = label.bounds.size
    guard size.width > 0, size.height > 0, maskedSize != size,
          let rep = label.bitmapImageRepForCachingDisplay(in: label.bounds)
    else { return }
    let ink = label.textColor
    label.textColor = .white
    label.cacheDisplay(in: label.bounds, to: rep)
    label.textColor = ink
    let scale = window?.backingScaleFactor ?? 2
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    textMask.contents = rep.cgImage
    textMask.contentsScale = scale
    haloMask.contents = rep.cgImage.flatMap {
      Self.blurred($0, reach: AgentPaletteMetrics.workingLineHaloBlur * 2 * scale,
                   blur: AgentPaletteMetrics.workingLineHaloBlur * scale)
    }
    haloMask.contentsScale = scale
    CATransaction.commit()
    maskedSize = size
  }

  private static func blurred(_ silhouette: CGImage, reach: CGFloat, blur: CGFloat) -> CGImage? {
    let width = silhouette.width + Int(ceil(reach * 2))
    let height = silhouette.height + Int(ceil(reach * 2))
    guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    let away = CGFloat(width) * 4
    context.setShadow(
      offset: CGSize(width: away, height: 0), blur: blur, color: CGColor(gray: 1, alpha: 1))
    context.draw(silhouette, in: CGRect(
      x: reach - away, y: reach,
      width: CGFloat(silhouette.width), height: CGFloat(silhouette.height)))
    return context.makeImage()
  }

  @objc private func motionChanged() {
    animates = !isHidden && window != nil && !MotionPreferences.refreshReduceMotion()
    face?.isHidden = isHidden
    if !animates { stopBreathing() }
    needsLayout = true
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
