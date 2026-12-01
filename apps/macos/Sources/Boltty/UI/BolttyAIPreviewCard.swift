import AppKit

final class BolttyAIPreviewCard: NSView {
  var messageCountForTesting: Int { messageRows.count }
  func messageIdentityForTesting(_ id: String) -> ObjectIdentifier? { messageRows[id].map(ObjectIdentifier.init) }
  var bodyForTesting: String {
    guard bodyLabel.isHidden, let preview = displayedPreview else {
      return bodyLabel.attributedStringValue.string
    }
    return preview.visibleMessages.isEmpty && preview.question == nil ? preview.displayBody : ""
  }
  var selectableLabelsForTesting: [NSTextField] {
    [bodyLabel] + messageRows.values.flatMap { $0.textFieldsForTesting }
  }
  var bodyAttributesForTesting: [NSAttributedString.Key: Any] {
    var text = bodyLabel.attributedStringValue
    if bodyLabel.isHidden, let preview = displayedPreview,
       let body = Self.bodyMessage(for: preview),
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
  var followsBottomForTesting: Bool { followsBottom }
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

  var onStop: (() -> Void)?
  var onClose: (() -> Void)?
  var onRecover: ((String) -> Void)?
  var onUseFile: ((URL) -> Void)?
  var onSpeak: ((ConversationMessage) -> Void)?
  var onFork: ((ConversationMessage) -> Void)?
  private var canFork = false
  var onForkInto: ((ConversationMessage, AgentId) -> Void)?
  private var forkAgents: [AgentId] = []
  var onUndo: ((ConversationMessage) -> Void)?
  private var canUndo = false
  var speakingMessageID: String? {
    didSet {
      guard speakingMessageID != oldValue else { return }
      for (id, row) in messageRows { row.isSpeaking = id == speakingMessageID }
    }
  }
  var onRetry: ((String) -> Void)?
  var onChooseModel: (() -> Void)?
  var onChooseFolder: (() -> Void)?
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
  private var expandedTurns: Set<String> = []
  private var turnClock: Timer?
  private var reflowedWidth: CGFloat = 0
  private var isReflowSettleScheduled = false
  private var isFlying = false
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
  private var isGliding = false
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
  var workingLineForTesting: PaletteWorkingLineView { workingLine }
  private let streamingTail = PaletteStreamingTailView()
  private var streamedMessageID: String?
  private var pendingHandOff: PaletteStreamingTailView.HandOff?
  var streamingTailTextForTesting: String? { streamingTail.isHidden ? nil : streamingTail.textForTesting }
  var streamingTailForTesting: PaletteStreamingTailView { streamingTail }
  private let statusLabel = NSTextField(wrappingLabelWithString: "")
  private(set) var offersLatest = false {
    didSet { if offersLatest != oldValue { onOffersLatestChange?(offersLatest) } }
  }
  var onOffersLatestChange: ((Bool) -> Void)?
  private var followsBottom = true
  private var pendingBottomScroll = false
  private var lastScrollOriginY: CGFloat = 0
  private let scroll = NSScrollView()
  var transcriptScroll: NSScrollView { scroll }
  private let content = FlippedStackView()
  private var displayedPreview: BolttyAISessionPreview?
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
    questionSurface.setStyled(false)
    content.setViews(
      [messages, streamingTail, workingLine, queuedRow, questionSurface, statusLabel, failureCard, recoverButton],
      in: .leading
    )
    streamingTail.isHidden = true
    streamingTail.onHandOff = { [weak self] in self?.pendingHandOff = $0 }
    recoverButton.target = self
    recoverButton.action = #selector(recoverPrompt)
    recoverButton.isHidden = true
    failureCard.isHidden = true
    failureCard.onRetry = { [weak self] prompt in self?.onRetry?(prompt) }
    failureCard.onChooseModel = { [weak self] in self?.onChooseModel?() }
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
      streamingTail.widthAnchor.constraint(equalTo: content.widthAnchor),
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
    if pendingBottomScroll, !isFlying {
      pendingBottomScroll = false
      scrollToLatest()
    }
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

  /// A new width wraps the words again in a pass after this one, so the place
  /// at the end is worked out once it has.
  private func scheduleReflowSettle() {
    guard !isReflowSettleScheduled else { return }
    isReflowSettleScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.isReflowSettleScheduled = false
      self.layoutSubtreeIfNeeded()
      if self.followsBottom, !self.isFlying { self.scrollToLatest() }
    }
  }

  func prepareFileFlights(_ origins: [String: FlightOrigin]) {
    fileFlightOrigins = origins
    fileFlightOriginsAt = Date()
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
    guard let row = messageRows[message.id], let window, window.isVisible,
          !MotionPreferences.reduceMotion else { return }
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
    isFlying = true
    let duration = AgentPaletteMetrics.previewSendFlightDuration
    let ghosts = risers.map(\.view) + morphs.flatMap { [$0.card, $0.chip].compactMap { $0 } }
      + whips + [wordsMorph?.bubble, wordsMorph?.typed, wordsMorph?.landed].compactMap { $0 }
    // The clip view's animator() runs on the main thread, which a starting turn keeps busy.
    CATransaction.begin()
    CATransaction.setCompletionBlock { [weak self, weak row] in
      MainActor.assumeIsolated {
        ghosts.forEach { $0.removeFromSuperview() }
        row?.alphaValue = 1
        guard let self else { return }
        self.isFlying = false
        self.scroll.reflectScrolledClipView(self.scroll.contentView)
        if self.pendingBottomScroll {
          self.pendingBottomScroll = false
          self.scrollToLatest()
        }
      }
    }
    let clip = scroll.contentView
    clip.setBoundsOrigin(origin)
    let clipBefore = clip.layer?.bounds.origin
    let documentBefore = content.layer?.position
    clip.setBoundsOrigin(target)
    scroll.reflectScrolledClipView(clip)
    for (layer, keyPath, before, after) in [
      (clip.layer, "bounds.origin", clipBefore, clip.layer?.bounds.origin),
      (content.layer, "position", documentBefore, content.layer?.position),
    ] {
      guard let layer, let before, let after,
            hypot(before.x - after.x, before.y - after.y) > 0.5 else { continue }
      layer.add(Self.glide(
        keyPath, by: CGPoint(x: before.x - after.x, y: before.y - after.y), over: duration),
        forKey: "sendScroll")
      break
    }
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
        Self.fade([0, 1, 1], at: [0, 0.45, 1], over: duration), forKey: "sendFade")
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
    guard !isGliding else { return }
    let distanceFromFloor = content.bounds.height - scroll.documentVisibleRect.maxY
    let originY = scroll.contentView.bounds.origin.y
    let rose = originY < lastScrollOriginY - 0.5
    lastScrollOriginY = originY
    // Any move up lets go of the end: within the slack, the next streamed word
    // pulled a slow scroll back down every time.
    if rose, distanceFromFloor > 1 {
      followsBottom = false
      pendingBottomScroll = false
    } else if distanceFromFloor <= AgentPaletteMetrics.transcriptFollowSlack {
      followsBottom = true
    }
    let hasTranscript = displayedPreview?.messages.isEmpty == false
    offersLatest =
      hasTranscript && distanceFromFloor > AgentPaletteMetrics.transcriptLatestPillSlack
  }

  @objc func scrollToLatest() {
    scroll.contentView.scroll(to: latestOrigin)
    scroll.reflectScrolledClipView(scroll.contentView)
    followsBottom = true
    offersLatest = false
  }

  private var latestOrigin: NSPoint {
    NSPoint(x: 0, y: max(
      -scroll.contentInsets.top,
      content.bounds.height - scroll.contentView.bounds.height + scroll.contentInsets.bottom
    ))
  }

  @objc func glideToLatest() {
    let target = latestOrigin
    let clip = scroll.contentView
    guard let window, window.isVisible, !MotionPreferences.reduceMotion,
          abs(target.y - clip.bounds.origin.y) > 1 else {
      scrollToLatest()
      return
    }
    let screen = clip.bounds.height
    if target.y - clip.bounds.origin.y > screen * 1.5 {
      clip.setBoundsOrigin(NSPoint(x: 0, y: target.y - screen))
    }
    followsBottom = true
    offersLatest = false
    isGliding = true
    NSAnimationContext.runAnimationGroup({ context in
      context.duration = Motion.standard
      context.timingFunction = Motion.emphasizedCurve
      context.allowsImplicitAnimation = true
      clip.animator().setBoundsOrigin(target)
    }, completionHandler: { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.isGliding = false
        self.scroll.reflectScrolledClipView(self.scroll.contentView)
        if abs(self.scroll.contentView.bounds.origin.y - target.y) <= 1 {
          self.scrollToLatest()
        } else {
          self.clipViewDidScroll()
        }
      }
    })
  }

  private var expandedActivities: Set<String> = []

  var expandedActivitiesForTesting: Set<String> { expandedActivities }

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
    guard let preview = displayedPreview else { return }
    renderTranscript(preview, changedConversation: false)
    applyWorkingLine(preview)
    needsLayout = true
    superview?.needsLayout = true
  }

  private func applyWorkingLine(_ preview: BolttyAISessionPreview) {
    workingLine.isHidden = !preview.isBusy || preview.question != nil
    guard !workingLine.isHidden else { return }
    workingLine.apply(preview)
    workingLine.say(Self.liveWords(Self.liveWork(of: preview).work))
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

  private func applyStreamingTail(_ preview: BolttyAISessionPreview) {
    guard let tail = preview.streamingTail else {
      streamingTail.isHidden = true
      streamingTail.clear()
      content.setCustomSpacing(NSStackView.useDefaultSpacing, after: messages)
      return
    }
    streamedMessageID = preview.messages.last { $0.role == .agent && $0.completedAt == nil }
      .map { PaletteTranscript.rowID(
        of: $0.id, in: preview.visibleMessages.filter(PaletteChatMessageView.draws)) }
    streamingTail.isHidden = false
    streamingTail.apply(tail, column: contentLayoutWidth, agent: preview.agent)
    content.setCustomSpacing(Self.streamingTailSpacing(preview), after: messages)
  }

  private static func streamingTailSpacing(_ preview: BolttyAISessionPreview) -> CGFloat {
    guard let last = preview.visibleMessages.last(where: PaletteChatMessageView.draws) else {
      return AgentPaletteMetrics.previewMessageSpacing
    }
    guard last.role == .agent, let segment = last.paletteSegments.last else {
      return PaletteChatMessageView.spacing(after: last, before: nil, offersCopy: false)
    }
    switch segment {
    case .group: return AgentPaletteMetrics.previewWorkPillSpacingBelow
    case .text: return AgentPaletteMetrics.answerParagraphSpacing
    case .activity: return AgentPaletteMetrics.previewActivityRowsTopMargin
    }
  }

  private func streamingTailHeight(_ preview: BolttyAISessionPreview, width: CGFloat) -> CGFloat {
    guard let tail = preview.streamingTail else { return 0 }
    return PaletteStreamingTailView.height(of: tail, width: width) + Self.streamingTailSpacing(preview)
  }

  func suspendAnimations() {
    streamingTail.suspend()
    workingLine.suspend()
    stopTurnClock()
  }

  func resumeAnimations() {
    streamingTail.resume()
    if displayedPreview?.isBusy == true { startTurnClock() }
  }

  var turnClockIsRunningForTesting: Bool { turnClock != nil }

  func measuredHeight() -> CGFloat {
    guard let preview = displayedPreview else { return AgentPaletteMetrics.previewMinHeight }
    let width = contentLayoutWidth
    let items = transcriptItems(for: preview)
    let copies = Self.copyOffers(in: items, isBusy: preview.isBusy)
    var transcriptHeight: CGFloat = 0
    for (index, item) in items.enumerated() {
      switch item {
      case let .message(message, folded):
        transcriptHeight += PaletteChatMessageView.height(
          for: message, width: width, expanded: expandedActivities, folded: folded,
          offersCopy: copies.contains(message.id))
      case .turnHeader:
        transcriptHeight += AgentPaletteMetrics.previewTurnHeaderHeight
      }
      if index < items.count - 1 {
        transcriptHeight += Self.spacing(after: item, before: items[index + 1], copies: copies)
      }
    }
    let questionWidth = width - AgentPaletteMetrics.failureCardPadding * 2
    let questionHeight = preview.question.map { question in
      Self.serviceCardHeight(
        for: question, width: questionWidth, wellExpanded: permissionWell.showsEverything)
    } ?? 0
    let statusHeight = statusLabel.isHidden
      ? 0
      : PaletteChatMessageView.textHeight(statusLabel.stringValue, width: width) + 20
    let failureHeight = failureCard.isHidden
      ? 0
      : failureCard.measuredHeight(width: width) + AgentPaletteMetrics.previewMessageSpacing
    let recoverHeight = recoverButton.isHidden
      ? 0 : recoverButton.fittingSize.height + AgentPaletteMetrics.previewOptionsTopSpacing
    let queuedHeight = queuedRow.isHidden
      ? 0
      : PaletteServiceStack.eyebrowTopInset + PaletteServiceStack.eyebrowHeight
        + AgentPaletteMetrics.serviceEyebrowGap
        + PaletteChatMessageView.textHeight(queuedLabel.stringValue, width: questionWidth)
        + AgentPaletteMetrics.serviceActionsGap + AgentPaletteMetrics.glassButtonHeight
        + AgentPaletteMetrics.failureCardPadding
    return max(
      AgentPaletteMetrics.previewMinHeight,
      transcriptHeight
        + questionHeight
        + streamingTailHeight(preview, width: width)
        + (preview.isBusy && preview.question == nil
          ? AgentPaletteMetrics.workingLineHeight + AgentPaletteMetrics.previewOptionsTopSpacing : 0)
        + statusHeight
        + failureHeight
        + recoverHeight
        + queuedHeight
        + AgentPaletteMetrics.previewHeaderHeight
        + AgentPaletteMetrics.previewContentVerticalPadding
    )
  }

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
    guard displayedPreview != preview else {
      applyWorkingLine(preview)
      return
    }
    let previous = displayedPreview
    let changedConversation = previous?.id != preview.id
    let sent: ConversationMessage? = {
      guard let previous, !changedConversation,
            let request = preview.visibleMessages.last(where: { $0.role == .user }),
            preview.visibleMessages.filter({ $0.role == .user }).count
              > previous.visibleMessages.filter({ $0.role == .user }).count
      else { return nil }
      return request
    }()
    let follow = changedConversation || followsBottom || sent != nil
    let scrollPosition = scroll.contentView.bounds.origin
    displayedPreview = preview
    applyQuestion(preview.question)
    let isTranscript = !preview.visibleMessages.isEmpty || Self.bodyMessage(for: preview) != nil
    messages.isHidden = !isTranscript
    applyStreamingTail(preview)
    if changedConversation {
      expandedActivities.removeAll()
      expandedTurns.removeAll()
      if preview.streamingTail == nil { streamedMessageID = nil }
    }
    renderTranscript(
      preview, changedConversation: changedConversation,
      revealsArrivals: previous != nil && !changedConversation,
      sentID: sent?.id)
    if let handOff = pendingHandOff {
      pendingHandOff = nil
      if !changedConversation, let id = streamedMessageID { messageRows[id]?.continueArrival(handOff) }
    }
    applyWorkingLine(preview)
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
    queuedPrompt = preview.queuedPrompt
    queuedRow.isHidden = preview.queuedPrompt == nil
    if let queued = preview.queuedPrompt {
      queuedLabel.stringValue = queued
      queuedLabel.toolTip = queued
    }

    let report = AgentFailureReport.make(from: preview)
    if let report {
      failureCard.apply(report)
    }
    failureCard.isHidden = report == nil

    var status = ""
    if report == nil, !preview.isBusy, preview.question == nil, isTranscript,
       Self.bodyMessage(for: preview) == nil, Self.lastTurnSaidNothing(preview.messages) {
      status = String(localized: "Finished without a text response.")
    }
    if report == nil, !preview.isBusy, preview.question == nil, !isTranscript {
      status = String(localized: "No output yet.")
    }
    recoverButton.isHidden = preview.retryPrompt == nil || report != nil
    if previous?.retryPrompt != preview.retryPrompt { recoverButton.isEnabled = true }
    statusLabel.stringValue = status
    statusLabel.isHidden = status.isEmpty
    layoutSubtreeIfNeeded()
    if isFlying {
      pendingBottomScroll = pendingBottomScroll || follow
    } else if !preview.visibleMessages.isEmpty || preview.question != nil {
      pendingBottomScroll = follow
      if follow { scrollToLatest() } else { scroll.contentView.scroll(to: scrollPosition) }
    } else if changedConversation {
      scroll.contentView.scroll(to: restingScrollOrigin)
    }
    scroll.reflectScrolledClipView(scroll.contentView)
    if let sent, !isFlying {
      pendingBottomScroll = false
      launch(sent, from: scrollPosition)
    }
    setAccessibilityLabel("\(preview.agent.displayName), \(preview.title), \(preview.statusLabel)")
    if headerTitle.stringValue != preview.title {
      headerTitle.stringValue = preview.title
      updateScrollEdge()
    }
  }

  static func lastTurnSaidNothing(_ messages: [ConversationMessage]) -> Bool {
    !messages.reversed().prefix { $0.role != .user }.contains { message in
      message.role == .agent
        && !message.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
  }

  private func transcriptItems(for preview: BolttyAISessionPreview) -> [PaletteTranscriptItem] {
    if let body = Self.bodyMessage(for: preview) { return [.message(body, folded: false)] }
    return PaletteTranscript.items(
      for: Self.liveWork(of: preview).messages,
      isBusy: preview.isBusy,
      expandedTurns: expandedTurns
    )
  }

  static func liveWork(
    of preview: BolttyAISessionPreview
  ) -> (messages: [ConversationMessage], work: [AgentActivity]) {
    var messages = preview.visibleMessages.filter(PaletteChatMessageView.draws)
    guard preview.isBusy, preview.question == nil, preview.streamingTail == nil else { return (messages, []) }
    var work: [AgentActivity] = []
    while let last = messages.last, last.role == .agent {
      let words = last.parts.lastIndex { part in
        switch part {
        case let .text(text): !text.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .attachment: true
        case .reasoning, .activity: false
        }
      }
      work = last.parts[(words.map { $0 + 1 } ?? 0)...].compactMap { part in
        switch part {
        case let .activity(activity): return activity
        case let .reasoning(reasoning) where !part.isEmpty:
          return AgentActivityGroup.thought(id: reasoning.id, text: reasoning.text)
        case .reasoning, .text, .attachment: return nil
        }
      } + work
      guard let words else {
        messages.removeLast()
        continue
      }
      var kept = last
      kept.parts = Array(last.parts[...words])
      if PaletteChatMessageView.draws(kept) { messages[messages.count - 1] = kept } else { messages.removeLast() }
      break
    }
    return (messages, work)
  }

  static func liveWords(_ work: [AgentActivity]) -> String {
    let thought = work.lastIndex(where: \.isThought)
    if let thought, !work[(thought + 1)...].contains(where: { !$0.isThought }) {
      return work[thought].headline
    }
    guard let doing = work.last(where: { ($0.state == .running || $0.state == .pending) && !$0.isThought })
    else { return String(localized: "Thinking") }
    return AgentActivityGroup.progress(for: doing)
  }

  private static func bodyMessage(for preview: BolttyAISessionPreview) -> ConversationMessage? {
    guard preview.visibleMessages.isEmpty, preview.question == nil,
          !preview.withholdsAnswer else { return nil }
    let body = preview.displayBody.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !body.isEmpty else { return nil }
    let isRequest = [preview.retryPrompt, preview.title].contains {
      $0?.trimmingCharacters(in: .whitespacesAndNewlines) == body
    }
    return ConversationMessage(
      id: "body-\(preview.id)", role: isRequest ? .user : .agent,
      createdAt: .distantPast, completedAt: .distantPast,
      parts: [.text(TextPart(id: "body", kind: .text, text: body))])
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
    case .turnHeader:
      return AgentPaletteMetrics.previewTurnHeaderSpacing
    }
  }

  private static func answeredQuestions(in items: [PaletteTranscriptItem]) -> Set<String> {
    var answered = Set<String>()
    var waiting: [String] = []
    for item in items {
      guard case let .message(message, _) = item else { continue }
      if message.role == .user {
        waiting.append(message.id)
      } else {
        answered.formUnion(waiting)
        waiting = []
      }
    }
    return answered
  }

  private static func copyOffers(in items: [PaletteTranscriptItem], isBusy: Bool) -> Set<String> {
    let messages = items.compactMap { item -> ConversationMessage? in
      if case let .message(message, _) = item { return message }
      return nil
    }
    var offers = Set<String>()
    for (index, message) in messages.enumerated()
    where message.role == .agent && message.completedAt != nil && !message.copyableText.isEmpty {
      let next = index + 1 < messages.count ? messages[index + 1] : nil
      if next?.role == .user || (next == nil && !isBusy) { offers.insert(message.id) }
    }
    return offers
  }

  private func renderTranscript(
    _ preview: BolttyAISessionPreview, changedConversation: Bool,
    revealsArrivals: Bool = false, sentID: String? = nil
  ) {
    let items = transcriptItems(for: preview)
    let copies = Self.copyOffers(in: items, isBusy: preview.isBusy)
    let answered = Self.answeredQuestions(in: items)
    var arrived: [PaletteChatMessageView] = []
    var wanted: [NSView] = []
    var liveRows = Set<String>()
    var liveHeaders = Set<String>()
    var running = false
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
          made.onSpeak = { [weak self] in self?.onSpeak?($0) }
          made.onFork = { [weak self] message in self?.onFork?(message) }
          made.forks = { [weak self] in self?.canFork == true && self?.onFork != nil }
          made.onForkInto = { [weak self] message, agent in self?.onForkInto?(message, agent) }
          made.forkAgents = { [weak self] in self?.onForkInto == nil ? [] : self?.forkAgents ?? [] }
          made.onUndo = { [weak self] message in self?.onUndo?(message) }
          made.undoes = { [weak self] in self?.canUndo == true && self?.onUndo != nil }
          if revealsArrivals, message.id != sentID { arrived.append(made) }
          return made
        }()
        if let old = messageRows[message.id], old !== view { old.removeFromSuperview() }
        messageRows[message.id] = view
        view.setExpandedActivities(expandedActivities)
        view.agent = preview.agent
        view.apply(message, folded: folded, offersCopy: copies.contains(message.id))
        view.isSpeaking = message.id == speakingMessageID
        view.isAnswered = answered.contains(message.id)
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
      }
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
    }
    refreshRows()
    return true
  }

  @discardableResult
  func confirmOptions() -> Bool {
    guard let question, !chosenValues.isEmpty else { return false }
    onAnswer?(question, chosenValues)
    return true
  }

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

  fileprivate static func bodyText(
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

final class PaletteChatMessageView: NSView {
  private let bubble = MessageBubbleView()
  private let bodyStack = NSStackView()
  private var textViews: [NSTextField] = []
  private var answerViews: [PaletteAnswerTextView] = []
  private var codeViews: [PaletteCodeBlockView] = []
  private var activityRows: [PaletteActivityRowView] = []
  private var groupViews: [PaletteActivityGroupView] = []
  private var shownKeys: [String] = []
  var revealsNewContent = false
  private var userMaxWidth: NSLayoutConstraint?
  private var copyConstraints: [NSLayoutConstraint] = []
  private(set) var isFolded = false
  private var expandedActivities: Set<String> = []
  var onToggleActivity: ((String) -> Void)?
  var textFieldsForTesting: [NSTextField] { textViews }
  var answerViewsForTesting: [PaletteAnswerTextView] { answerViews }
  var activityGroupsForTesting: [PaletteActivityGroupView] { groupViews }
  private var message: ConversationMessage
  var shownMessage: ConversationMessage { message }
  private var rowHeight: NSLayoutConstraint!
  private let fileStack = NSStackView()
  private var fileRowsTop: NSLayoutConstraint!
  private var userBubbleTop: NSLayoutConstraint?
  private var shownFiles: [String] = []
  var onUseFile: ((URL) -> Void)? {
    didSet {
      for row in fileRows { row.onUse = onUseFile }
      for card in sentCards { card.onUse = onUseFile }
      askedView?.onUse = onUseFile
    }
  }
  private var fileRows: [PaletteFileRowView] = []
  private var sentCards: [PromptAttachmentCard] = []
  private var askedView: PaletteAskedRegionView?
  var askedViewForTesting: PaletteAskedRegionView? { askedView }
  var agent: AgentId? {
    didSet {
      guard agent != oldValue, let agent else { return }
      askedView?.colours = Self.drawingColours(of: agent)
    }
  }

  private static func drawingColours(of agent: AgentId) -> [NSColor] {
    MascotLook.face(for: agent).palette.light(atLeast: AgentPaletteMetrics.screenSelectionLightness)
  }
  var filePathsForTesting: [String] { shownFiles }
  var fileRowsForTesting: [PaletteFileRowView] { fileRows }
  var sentCardsForTesting: [PromptAttachmentCard] { sentCards }

  private static func attributed(_ message: ConversationMessage) -> NSAttributedString {
    attributed(blocks: message.paletteBlocks, of: message)
  }

  private static func attributed(
    blocks: [PaletteMessageBlock], of message: ConversationMessage
  ) -> NSAttributedString {
    guard message.role == .agent, message.completedAt != nil || message.proseIsClosed else {
      return message.role == .user
        ? BolttyAIPreviewCard.bodyText(Self.flat(blocks), color: AgentPaletteMetrics.previewUserBubbleInk)
        : PaletteAnswerText.streaming(Self.flat(blocks), color: PaletteInk.primary)
    }
    return PaletteAnswerText.attributed(blocks: blocks, color: PaletteInk.primary)
  }

  private static func flat(_ blocks: [PaletteMessageBlock]) -> String {
    blocks.compactMap { block -> String? in
      switch block {
      case let .prose(text): return text
      case let .attachment(attachment): return attachment.displayName
      case let .failure(message): return message
      case .reasoning, .activity: return nil
      }
    }.joined(separator: "\n\n")
  }

  private let copyButton = PaletteIconButton()
  private lazy var copying = CopyConfirmation { [weak self] copied in self?.applyCopyGlyph(copied ? .check : .copy) }
  private let speakButton = PaletteIconButton()
  var onSpeak: ((ConversationMessage) -> Void)? {
    didSet { syncAnswerActions() }
  }
  var onFork: ((ConversationMessage) -> Void)?
  var forks: (() -> Bool)?
  var onForkInto: ((ConversationMessage, AgentId) -> Void)?
  var forkAgents: (() -> [AgentId])?
  var onUndo: ((ConversationMessage) -> Void)?
  var undoes: (() -> Bool)?

  static let undoTitle = String(localized: "Undo Changes from Here…")

  private func undoMenuItems() -> [NSMenuItem] {
    guard message.role == .user, message.carriedFrom == nil, undoes?() == true else { return [] }
    return [WorkingDirectoryMenuItem(title: Self.undoTitle) { [weak self] in
      guard let self else { return }
      self.onUndo?(self.message)
    }]
  }

  static let forkTitle = String(localized: "Fork from Here")

  private func forkMenuItems() -> [NSMenuItem] {
    guard message.role == .agent else { return [] }
    var items: [NSMenuItem] = []
    if forks?() == true {
      items.append(WorkingDirectoryMenuItem(title: Self.forkTitle) { [weak self] in
        guard let self else { return }
        self.onFork?(self.message)
      })
    }
    let into = ForkInMenu.item(fromHere: true, agents: forkAgents?() ?? []) { [weak self] agent in
      guard let self else { return }
      self.onForkInto?(self.message, agent)
    }
    if let into { items.append(into) }
    return items
  }
  private var isHovered = false
  var isSpeaking = false {
    didSet {
      guard isSpeaking != oldValue else { return }
      applySpeakGlyph()
    }
  }
  var isSpeakVisibleForTesting: Bool { !speakButton.isHidden }
  func pressSpeakForTesting() { speak(speakButton) }

  var isCopyVisibleForTesting: Bool { !copyButton.isHidden }
  var copyLayoutForTesting: (copy: NSRect, text: NSRect) {
    func inSelf(_ view: NSView) -> NSRect {
      convert(view.alignmentRect(forFrame: view.frame), from: view.superview)
    }
    return (inSelf(copyButton), inSelf(answerViews.last ?? textViews.first ?? bodyStack))
  }
  var bubbleFrameForFlight: NSRect { convert(bubble.bounds, from: bubble) }
  func bubbleTextSnapshotForFlight() -> (frame: NSRect, image: NSImage)? {
    let rect = bodyStack.bounds
    guard rect.width > 1, rect.height > 1,
          let rep = bodyStack.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
    bodyStack.cacheDisplay(in: rect, to: rep)
    let image = NSImage(size: rect.size)
    image.addRepresentation(rep)
    return (convert(rect, from: bodyStack), image)
  }

  func hidesBubbleTextForFlight() { bodyStack.alphaValue = 0 }
  func hoverForTesting(_ inside: Bool) { setCopyRevealed(inside) }
  func pressCopyForTesting() { copyText(copyButton) }

  private(set) var offersCopy = false

  init(message: ConversationMessage, folded: Bool = false, offersCopy: Bool = false) {
    self.message = message
    self.isFolded = folded
    self.offersCopy = offersCopy
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    bubble.translatesAutoresizingMaskIntoConstraints = false
    bodyStack.translatesAutoresizingMaskIntoConstraints = false
    bodyStack.orientation = .vertical
    bodyStack.alignment = .leading
    bodyStack.spacing = 0
    addSubview(bubble)
    bubble.addSubview(bodyStack)
    let user = message.role == .user
    fileStack.translatesAutoresizingMaskIntoConstraints = false
    fileStack.orientation = .vertical
    fileStack.alignment = .leading
    fileStack.spacing = AgentPaletteMetrics.previewFileRowSpacing
    if !user { bubble.addSubview(fileStack) }
    if user {
      bubble.fill = AgentPaletteMetrics.previewUserBubbleFill
    } else {
      bubble.radius = 0
    }
    bubble.clipsToBounds = user
    let side = user ? AgentPaletteMetrics.previewUserBubbleHorizontalPadding : 0
    let top = user ? AgentPaletteMetrics.previewUserBubbleVerticalPadding : 0
    if user {
      let limit = bubble.widthAnchor.constraint(
        lessThanOrEqualToConstant: AgentPaletteMetrics.previewBubbleMaxWidth(in: 464))
      userMaxWidth = limit
    }
    let bubbleTop = bubble.topAnchor.constraint(equalTo: topAnchor)
    bubbleBottom = bubble.bottomAnchor.constraint(
      equalTo: bottomAnchor, constant: -Self.questionMetaHeight(for: message))
    NSLayoutConstraint.activate([
      bubbleTop,
      bubbleBottom,
      userMaxWidth ?? bubble.widthAnchor.constraint(equalTo: widthAnchor),
      user
        ? bubble.trailingAnchor.constraint(equalTo: trailingAnchor)
        : bubble.leadingAnchor.constraint(equalTo: leadingAnchor),
      bodyStack.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: side),
      bodyStack.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -side),
      bodyStack.topAnchor.constraint(equalTo: bubble.topAnchor, constant: top),
    ])
    if user {
      userBubbleTop = bubbleTop
    } else {
      fileRowsTop = fileStack.topAnchor.constraint(equalTo: bodyStack.bottomAnchor)
      NSLayoutConstraint.activate([
        fileRowsTop,
        fileStack.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: side),
        fileStack.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -side),
        fileStack.bottomAnchor.constraint(lessThanOrEqualTo: bubble.bottomAnchor),
      ])
    }
    syncFileRows(message)
    rowHeight = heightAnchor.constraint(equalToConstant: Self.height(
      for: message, width: 464, folded: folded, offersCopy: offersCopy))
    rowHeight.isActive = true
    syncSegments(message)
    setAccessibilityIdentifier("boltty.ask.chat.message.\(message.id)")
    setUpCopyButton(user: user)
  }
  required init?(coder: NSCoder) { nil }

  private func setUpCopyButton(user: Bool) {
    copyButton.isHidden = true
    copyButton.translatesAutoresizingMaskIntoConstraints = false
    copyButton.isBordered = false
    copyButton.title = ""
    copyButton.imagePosition = .imageOnly
    copyButton.contentTintColor = .white
    copyButton.restingTint = ComposerControlGroup.restingInk
    copyButton.hoverTint = .white
    copyButton.hoverBackground = .clear
    copyButton.target = self
    copyButton.action = #selector(copyText(_:))
    copyButton.toolTip = String(localized: "Copy this answer")
    copyButton.setAccessibilityIdentifier("boltty.ask.chat.message.copy")
    copyButton.setAccessibilityLabel(String(localized: "Copy this answer"))
    applyCopyGlyph(.copy)
    if user { return setUpQuestionMeta() }
    bubble.addSubview(copyButton)
    speakButton.isHidden = true
    speakButton.translatesAutoresizingMaskIntoConstraints = false
    speakButton.isBordered = false
    speakButton.title = ""
    speakButton.imagePosition = .imageOnly
    speakButton.contentTintColor = .white
    speakButton.restingTint = ComposerControlGroup.restingInk
    speakButton.hoverTint = .white
    speakButton.hoverBackground = .clear
    speakButton.target = self
    speakButton.action = #selector(speak(_:))
    speakButton.setAccessibilityIdentifier("boltty.ask.chat.message.speak")
    applySpeakGlyph()
    bubble.addSubview(speakButton)
    NSLayoutConstraint.activate([
      copyButton.widthAnchor.constraint(
        equalToConstant: AgentPaletteMetrics.previewCopyButtonSize),
      copyButton.heightAnchor.constraint(
        equalToConstant: AgentPaletteMetrics.previewCopyButtonSize),
      speakButton.widthAnchor.constraint(equalTo: copyButton.widthAnchor),
      speakButton.heightAnchor.constraint(equalTo: copyButton.heightAnchor),
      speakButton.leadingAnchor.constraint(equalTo: copyButton.trailingAnchor),
      speakButton.centerYAnchor.constraint(equalTo: copyButton.centerYAnchor),
    ])
    pinCopyButton()
    syncAnswerActions()
  }

  private func setUpQuestionMeta() {
    copyButton.toolTip = String(localized: "Copy this message")
    copyButton.setAccessibilityLabel(String(localized: "Copy this message"))
    copyButton.setAccessibilityIdentifier("boltty.ask.chat.message.copyQuestion")
    questionStatus.contentTintColor = ComposerControlGroup.restingInk
    questionStatus.imageScaling = .scaleNone
    questionTime.font = roundedAppFont(size: AgentPaletteMetrics.typeMeta)
    questionTime.textColor = ComposerControlGroup.restingInk
    questionTime.isSelectable = false
    questionTime.stringValue = Self.sentTime(message.createdAt)
    applyQuestionStatus()
    questionMeta.translatesAutoresizingMaskIntoConstraints = false
    questionMeta.orientation = .horizontal
    questionMeta.alignment = .centerY
    questionMeta.spacing = AgentPaletteMetrics.previewQuestionMetaSpacing
    questionMeta.setViews([questionStatus, questionTime, copyButton], in: .leading)
    questionMeta.setCustomSpacing(0, after: questionTime)
    questionMeta.isHidden = true
    addSubview(questionMeta)
    let glyph = Self.copyImage(.copy)?.size.width ?? AgentPaletteMetrics.previewFileGlyphPointSize
    let inkInset = (AgentPaletteMetrics.previewCopyButtonSize - glyph) / 2
    NSLayoutConstraint.activate([
      copyButton.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewCopyButtonSize),
      copyButton.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewQuestionMetaRowHeight),
      questionMeta.topAnchor.constraint(
        equalTo: bubble.bottomAnchor, constant: AgentPaletteMetrics.previewQuestionMetaTopGap),
      questionMeta.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewQuestionMetaRowHeight),
      questionMeta.trailingAnchor.constraint(
        equalTo: bubble.trailingAnchor,
        constant: inkInset - AgentPaletteMetrics.previewUserBubbleHorizontalPadding),
    ])
    addTrackingArea(NSTrackingArea(
      rect: .zero,
      options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
      owner: self
    ))
  }

  private let questionMeta = NSStackView()
  private let questionStatus = NSImageView()
  private let questionTime = NSTextField(labelWithString: "")
  private var bubbleBottom: NSLayoutConstraint!

  var isAnswered = false {
    didSet { if isAnswered != oldValue { applyQuestionStatus() } }
  }

  private func applyQuestionStatus() {
    let label = isAnswered ? String(localized: "Taken up by the agent") : String(localized: "Sent")
    questionStatus.image = Self.statusImage(answered: isAnswered)
    questionStatus.setAccessibilityLabel(label)
  }

  static func questionMetaHeight(for message: ConversationMessage) -> CGFloat {
    message.role == .user && !message.copyableText.isEmpty
      ? AgentPaletteMetrics.previewQuestionMetaTopGap + AgentPaletteMetrics.previewQuestionMetaRowHeight : 0
  }

  private static func statusImage(answered: Bool) -> NSImage? {
    guard let mark = BolttyIcon.check.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.typeMeta + 1)) else { return nil }
    guard answered else { return mark }
    let offset = (mark.size.width * 0.42).rounded()
    let image = NSImage(
      size: NSSize(width: mark.size.width + offset, height: mark.size.height), flipped: false
    ) { _ in
      mark.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
      mark.draw(at: NSPoint(x: offset, y: 0), from: .zero, operation: .sourceOver, fraction: 1)
      return true
    }
    image.isTemplate = true
    return image
  }

  static func sentTime(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
    if calendar.isDate(date, inSameDayAs: now) { return clockFormatter.string(from: date) }
    if calendar.isDateInYesterday(date) { return String(localized: "Yesterday, \(clockFormatter.string(from: date))") }
    let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
    return (sameYear ? dayFormatter : yearFormatter).string(from: date)
  }

  private static let clockFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate("jmm")
    return formatter
  }()

  private static let dayFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate("d MMM jmm")
    return formatter
  }()

  private static let yearFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate("d MMM y")
    return formatter
  }()

  private func pinCopyButton() {
    NSLayoutConstraint.deactivate(copyConstraints)
    guard copyButton.superview === bubble else { return copyConstraints = [] }
    let glyph = Self.copyImage(.copy)?.size.width ?? AgentPaletteMetrics.previewFileGlyphPointSize
    let inkInset = (AgentPaletteMetrics.previewCopyButtonSize - glyph) / 2
    copyConstraints = [
      copyButton.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: -inkInset),
      copyButton.bottomAnchor.constraint(equalTo: bubble.bottomAnchor),
    ]
    NSLayoutConstraint.activate(copyConstraints)
  }

  private func applyCopyGlyph(_ icon: BolttyIcon) {
    copyButton.image = Self.copyImage(icon)
  }

  private static func copyImage(_ icon: BolttyIcon) -> NSImage? {
    icon.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewFileGlyphPointSize), description: String(localized: "Copy this answer"))
  }

  override func mouseEntered(with event: NSEvent) { setCopyRevealed(true) }
  override func mouseExited(with event: NSEvent) { setCopyRevealed(false) }

  private func setCopyRevealed(_ revealed: Bool) {
    isHovered = revealed
    guard message.role == .user else { return }
    questionMeta.isHidden = Self.questionMetaHeight(for: message) == 0 || !revealed
    copyButton.isHidden = questionMeta.isHidden
  }

  private func syncAnswerActions() {
    guard message.role != .user else { return }
    let offered = offersCopy && !message.copyableText.isEmpty
    copyButton.isHidden = !offered
    speakButton.isHidden = !(offered && onSpeak != nil && speaksThisAnswer)
  }

  private var speaksThisAnswer: Bool {
    let words = message.copyableText
    if let known = spokenAnswer, known.words == words { return known.speaks }
    let speaks = SpeechOutput.canSpeak(text: String(words.prefix(2000)))
    spokenAnswer = (words, speaks)
    return speaks
  }

  private var spokenAnswer: (words: String, speaks: Bool)?

  private func applySpeakGlyph() {
    let label = isSpeaking ? String(localized: "Stop reading aloud") : String(localized: "Read this answer aloud")
    speakButton.restingTint = isSpeaking ? .white : ComposerControlGroup.restingInk
    speakButton.image = BolttyIcon.speaker.image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewFileGlyphPointSize), description: label)
    speakButton.toolTip = label
    speakButton.setAccessibilityLabel(label)
  }

  @objc private func speak(_ sender: NSButton) {
    guard !message.copyableText.isEmpty else { return }
    onSpeak?(message)
  }

  @objc private func copyText(_ sender: NSButton) {
    copying.copy(message.copyableText)
  }

  func apply(_ value: ConversationMessage, folded: Bool = false, offersCopy: Bool = false) {
    guard value != message || folded != isFolded || offersCopy != self.offersCopy else { return }
    if value.id != message.id { setAccessibilityIdentifier("boltty.ask.chat.message.\(value.id)") }
    message = value
    isFolded = folded
    self.offersCopy = offersCopy
    syncSegments(value)
    syncFileRows(value)
    if value.role == .user {
      let meta = Self.questionMetaHeight(for: value)
      if bubbleBottom.constant != -meta { bubbleBottom.constant = -meta }
      questionTime.stringValue = Self.sentTime(value.createdAt)
      setCopyRevealed(isHovered)
    } else {
      syncAnswerActions()
    }
    needsLayout = true
  }

  func setExpandedActivities(_ ids: Set<String>) {
    guard ids != expandedActivities else { return }
    expandedActivities = ids
    for row in activityRows {
      row.apply(row.activity, isExpanded: ids.contains(row.activity.id))
    }
    for group in groupViews { group.apply(group.activities, expanded: ids) }
    needsLayout = true
  }

  fileprivate enum Unit {
    case field([PaletteMessageBlock])
    case answer([PaletteMessageBlock])
    case code(String)
    case activity(AgentActivity)
    case group([AgentActivity])
    case note(String)

    var key: String {
      switch self {
      case .field: "f"
      case .answer: "t"
      case .code: "c"
      case let .activity(activity): "a:\(activity.id)"
      case let .group(activities): AgentActivityGroup.id(of: activities)
      case .note: "n"
      }
    }

    var isText: Bool {
      switch self {
      case .field, .answer, .code: true
      case .activity, .group, .note: false
      }
    }
  }

  fileprivate static func units(of message: ConversationMessage, folded: Bool) -> [Unit] {
    var units = segments(of: message, folded: folded).flatMap { segment -> [Unit] in
      switch segment {
      case let .text(blocks):
        message.role == .user
          ? [.field(blocks)]
          : PaletteAnswerRun.pieces(of: blocks).map { piece -> Unit in
            switch piece {
            case let .text(words): .answer(words)
            case let .code(code): .code(code)
            }
          }
      case let .activity(activity): [.activity(activity)]
      case let .group(activities): [.group(activities)]
      }
    }
    if message.role == .agent, message.failure?.isAbort == true { units.append(.note(String(localized: "Stopped"))) }
    return units
  }

  static func draws(_ message: ConversationMessage) -> Bool {
    guard !message.paletteText.isEmpty else { return false }
    return message.role == .user || !units(of: message, folded: false).isEmpty
      || !message.resultFiles.isEmpty
  }

  private func syncSegments(_ value: ConversationMessage) {
    let units = Self.units(of: value, folded: isFolded)
    let keys = units.map(\.key)
    if keys != shownKeys {
      let kept = zip(keys, shownKeys).prefix { $0 == $1 }.count
      for view in bodyStack.arrangedSubviews {
        bodyStack.removeArrangedSubview(view)
        view.removeFromSuperview()
      }
      textViews = []
      answerViews = []
      codeViews = []
      activityRows = []
      groupViews = []
      for unit in units {
        switch unit {
        case .field:
          let field = PaletteBubbleField(wrappingLabelWithString: "")
          field.extraMenuItems = { [weak self] in self?.undoMenuItems() ?? [] }
          field.translatesAutoresizingMaskIntoConstraints = false
          field.isSelectable = true
          field.allowsEditingTextAttributes = true
          field.lineBreakMode = .byWordWrapping
          bodyStack.addArrangedSubview(field)
          field.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
          textViews.append(field)
        case .answer:
          let view = PaletteAnswerTextView()
          view.extraMenuItems = { [weak self] in self?.forkMenuItems() ?? [] }
          bodyStack.addArrangedSubview(view)
          view.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
          answerViews.append(view)
        case .code:
          let view = PaletteCodeBlockView()
          bodyStack.addArrangedSubview(view)
          view.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
          codeViews.append(view)
        case .note:
          let note = NSTextField(labelWithString: "")
          note.translatesAutoresizingMaskIntoConstraints = false
          note.font = roundedAppFont(size: AgentPaletteMetrics.previewActivityNameFontSize)
          note.textColor = PaletteInk.secondary
          bodyStack.addArrangedSubview(note)
          note.heightAnchor.constraint(
            equalToConstant: AgentPaletteMetrics.previewActivityRowHeight).isActive = true
        case let .activity(activity):
          let row = PaletteActivityRowView(
            activity: activity, isExpanded: expandedActivities.contains(activity.id)
          )
          row.onToggle = { [weak self] id in self?.onToggleActivity?(id) }
          bodyStack.addArrangedSubview(row)
          row.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
          activityRows.append(row)
        case let .group(activities):
          let group = PaletteActivityGroupView(activities: activities, expanded: expandedActivities)
          group.onToggle = { [weak self] id in self?.onToggleActivity?(id) }
          bodyStack.addArrangedSubview(group)
          group.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
          groupViews.append(group)
        }
      }
      applyBodySpacing(units)
      pinCopyButton()
      if revealsNewContent { Self.reveal(Array(bodyStack.arrangedSubviews.dropFirst(kept))) }
      shownKeys = keys
    }

    for (unit, view) in zip(units, bodyStack.arrangedSubviews) {
      switch unit {
      case let .field(blocks):
        (view as? NSTextField)?.attributedStringValue = Self.attributed(blocks: blocks, of: value)
      case let .answer(blocks):
        (view as? PaletteAnswerTextView)?.attributedStringValue = Self.attributed(blocks: blocks, of: value)
      case let .code(code):
        (view as? PaletteCodeBlockView)?.apply(code)
      case let .activity(activity):
        (view as? PaletteActivityRowView)?.apply(
          activity, isExpanded: expandedActivities.contains(activity.id))
      case let .group(activities):
        (view as? PaletteActivityGroupView)?.apply(activities, expanded: expandedActivities)
      case let .note(text):
        (view as? NSTextField)?.stringValue = text
      }
    }
    needsLayout = true
  }

  static func reveal(_ views: [NSView]) {
    guard let window = views.first?.window, window.isVisible else { return }
    for (index, view) in views.enumerated() {
      view.alphaValue = 0
      let beat = min(index, AgentPaletteMetrics.previewRevealStaggerSteps)
      DispatchQueue.main.asyncAfter(
        deadline: .now() + Motion.scaled(AgentPaletteMetrics.previewRevealStagger * Double(beat))
      ) { [weak view] in
        NSAnimationContext.runAnimationGroup { context in
          context.duration = AgentPaletteMetrics.previewRevealDuration
          context.timingFunction = Motion.emphasizedCurve
          view?.animator().alphaValue = 1
        }
      }
    }
  }

  func continueArrival(_ handOff: PaletteStreamingTailView.HandOff) {
    guard let view = answerViews.last, !handOff.words.isEmpty else { return }
    let shown = view.string as NSString
    let all = PaletteStreamingTailView.words(in: view.string)
    for extra in 0...min(12, max(0, all.count - handOff.words.count)) {
      let ranges = Array(all.suffix(handOff.words.count + extra))
      guard zip(ranges, handOff.words).allSatisfy({ shown.substring(with: $0) == $1 }) else { continue }
      let births = handOff.births + PaletteStreamingTailView.births(
        for: extra, after: handOff.births.last, now: Motion.now)
      view.arrival.light = handOff.light
      view.arrival.add(zip(ranges, births).map { WordArrival.Word(range: $0, born: $1) })
      return
    }
  }

  func revealArrival() {
    Self.reveal(bodyStack.arrangedSubviews + fileRows)
  }

  private func applyBodySpacing(_ units: [Unit]) {
    let views = bodyStack.arrangedSubviews
    for (index, view) in views.enumerated() where index < views.count - 1 {
      bodyStack.setCustomSpacing(Self.gap(between: units[index], and: units[index + 1]), after: view)
    }
  }

  fileprivate static func segments(
    of message: ConversationMessage, folded: Bool = false
  ) -> [PaletteSegment] {
    guard message.role != .user else {
      let typed = message.typedBlocks
      return typed.isEmpty ? [] : [.text(typed)]
    }
    let segments = message.paletteSegments
    guard folded else { return segments }
    return segments.last(where: \.isText).map { [$0] } ?? []
  }

  private static func gap(between here: Unit, and next: Unit) -> CGFloat {
    if case .group = next { return AgentPaletteMetrics.previewWorkPillSpacingAbove }
    if case .group = here { return AgentPaletteMetrics.previewWorkPillSpacingBelow }
    if here.isText, next.isText { return AgentPaletteMetrics.answerParagraphSpacing }
    return here.isText || next.isText
      ? AgentPaletteMetrics.previewActivityRowsTopMargin
      : AgentPaletteMetrics.previewActivityRowSpacing
  }

  private func syncAskedRegion(_ message: ConversationMessage) -> Bool {
    guard message.role == .user, let asked = message.askedRegion else {
      askedView?.removeFromSuperview()
      askedView = nil
      return false
    }
    if let askedView, askedView.regionPath == asked.path {
      askedView.apply(asked.region, animates: true)
    } else {
      askedView?.removeFromSuperview()
      let view = PaletteAskedRegionView(path: asked.path, region: asked.region)
      if let agent { view.colours = Self.drawingColours(of: agent) }
      view.onUse = onUseFile
      addSubview(view)
      askedView = view
    }
    if !sentCards.isEmpty {
      sentCards.forEach { $0.removeFromSuperview() }
      sentCards = []
    }
    shownFiles = []
    placeSentCards()
    return true
  }

  private func syncFileRows(_ message: ConversationMessage) {
    if syncAskedRegion(message) { return }
    let paths = message.resultFiles
    guard paths != shownFiles else { return }
    shownFiles = paths
    let names = message.fileCardNames
    if message.role == .user {
      sentCards.forEach { $0.removeFromSuperview() }
      sentCards = paths.map { path in
        let card = PromptAttachmentCard(
          sentPath: path, name: names[path], corner: AgentPaletteMetrics.attachmentCardCornerInChat)
        card.onUse = onUseFile
        addSubview(card)
        return card
      }
      placeSentCards()
      return
    }
    for row in fileRows {
      fileStack.removeArrangedSubview(row)
      row.removeFromSuperview()
    }
    fileRows = paths.map { path in
      let row = PaletteFileRowView(path: path, name: names[path])
      row.onUse = onUseFile
      fileStack.addArrangedSubview(row)
      let preferred = row.widthAnchor.constraint(
        equalToConstant: AgentPaletteMetrics.previewFileCardWidth)
      preferred.priority = .defaultHigh
      NSLayoutConstraint.activate([
        preferred,
        row.widthAnchor.constraint(lessThanOrEqualTo: fileStack.widthAnchor),
      ])
      return row
    }
    fileRowsTop.constant = paths.isEmpty ? 0 : AgentPaletteMetrics.previewFileRowsTopMargin
  }

  private func placeSentCards() {
    let width = bounds.width > 0 ? bounds.width : 464
    let frames = AgentPaletteMetrics.sentCardFrames(widths: sentCards.map(\.frame.width), width: width)
    for (card, frame) in zip(sentCards, frames) {
      card.frame = CGRect(
        x: frame.minX, y: bounds.height - frame.maxY, width: frame.width, height: frame.height)
    }
    if let askedView {
      let side = Self.askedRegionWidth(in: width)
      let height = PaletteAskedRegionView.height(for: askedView.region, width: side)
      askedView.frame = CGRect(x: 0, y: bounds.height - height, width: side, height: height)
    }
  }

  static func askedRegionWidth(in width: CGFloat) -> CGFloat {
    max(0, width)
  }

  var fileCardsForFlight: [(path: String, name: String?, frame: NSRect)] {
    let names = message.fileCardNames
    let views: [NSView] = message.role == .user ? sentCards : fileRows
    return zip(shownFiles, views).map { path, view in
      (path, names[path], convert(view.bounds, from: view))
    }
  }

  var drawsBubble: Bool { !Self.units(of: message, folded: isFolded).isEmpty }
  var isBubbleShownForTesting: Bool { !bubble.isHidden }
  override func layout() {
    super.layout()
    let width = bounds.width > 0 ? bounds.width : 464
    let inner = Self.textWidth(for: message, in: width)
    for field in textViews { field.preferredMaxLayoutWidth = inner }
    for view in answerViews { view.fit(width: inner) }
    for view in codeViews { view.fit(width: inner) }
    userMaxWidth?.constant = AgentPaletteMetrics.previewBubbleMaxWidth(in: width)
    for row in activityRows {
      row.setWidth(inner, height: PaletteActivityRowView.height(
        for: row.activity, width: inner,
        isExpanded: expandedActivities.contains(row.activity.id)
      ))
    }
    for group in groupViews {
      group.setWidth(inner, height: PaletteActivityGroupView.height(
        for: group.activities, width: inner, expanded: expandedActivities
      ), expanded: expandedActivities)
    }
    let height = Self.height(
      for: message, width: width, expanded: expandedActivities, folded: isFolded,
      offersCopy: offersCopy)
    if abs(rowHeight.constant - height) > 0.5 { rowHeight.constant = height }
    if let userBubbleTop {
      let offset = Self.userBubbleOffset(for: message, width: width)
      if abs(userBubbleTop.constant - offset) > 0.5 { userBubbleTop.constant = offset }
      bubble.isHidden = !drawsBubble
    }
    if message.role == .user { placeSentCards() }
  }

  static func textWidth(for message: ConversationMessage, in width: CGFloat) -> CGFloat {
    guard message.role == .user else { return width }
    return AgentPaletteMetrics.previewBubbleMaxWidth(in: width)
      - AgentPaletteMetrics.previewUserBubbleHorizontalPadding * 2
  }
  static func textHeight(_ message: ConversationMessage, width: CGFloat) -> CGFloat {
    height(of: attributed(message), width: width)
  }

  static func bodyHeight(
    for message: ConversationMessage, width: CGFloat, expanded: Set<String>,
    folded: Bool = false
  ) -> CGFloat {
    let units = units(of: message, folded: folded)
    var total: CGFloat = 0
    for (index, unit) in units.enumerated() {
      switch unit {
      case let .field(blocks), let .answer(blocks):
        total += height(of: attributed(blocks: blocks, of: message), width: width)
      case let .code(code):
        total += PaletteCodeBlockView.height(for: code, width: width)
      case let .activity(activity):
        total += PaletteActivityRowView.height(
          for: activity, width: width, isExpanded: expanded.contains(activity.id)
        )
      case let .group(activities):
        total += PaletteActivityGroupView.height(
          for: activities, width: width, expanded: expanded)
      case .note:
        total += AgentPaletteMetrics.previewActivityRowHeight
      }
      guard index < units.count - 1 else { continue }
      total += gap(between: unit, and: units[index + 1])
    }
    return total
  }

  static func textHeight(
    _ text: String,
    width: CGFloat,
    weight: NSFont.Weight = .regular
  ) -> CGFloat {
    height(of: BolttyAIPreviewCard.bodyText(text, color: PaletteInk.primary, weight: weight), width: width)
  }

  fileprivate static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
    PaletteAnswerText.height(of: text, width: width)
  }
  static func height(
    for message: ConversationMessage, width: CGFloat, expanded: Set<String> = [],
    folded: Bool = false, offersCopy: Bool = false
  ) -> CGFloat {
    let user = message.role == .user
    let body = max(AgentPaletteMetrics.previewBodyLineHeight,
                   bodyHeight(for: message,
                              width: textWidth(for: message, in: width),
                              expanded: expanded, folded: folded))
    guard user else {
      let copy = offersCopy && !message.copyableText.isEmpty ? AgentPaletteMetrics.previewCopyRowHeight : 0
      return body + fileRowsHeight(for: message) + copy
    }
    let bubble = units(of: message, folded: folded).isEmpty && !message.resultFiles.isEmpty
      ? 0 : body + AgentPaletteMetrics.previewUserBubbleVerticalPadding * 2
    return userBubbleOffset(for: message, width: width) + bubble + questionMetaHeight(for: message)
  }

  static func userBubbleOffset(for message: ConversationMessage, width: CGFloat) -> CGFloat {
    if message.role == .user, let asked = message.askedRegion {
      let region = PaletteAskedRegionView.height(for: asked.region, width: askedRegionWidth(in: width))
      return units(of: message, folded: false).isEmpty
        ? region : region + AgentPaletteMetrics.previewSentFilesGap
    }
    let files = message.resultFiles
    guard !files.isEmpty else { return 0 }
    let cards = AgentPaletteMetrics.sentCardsHeight(
      widths: files.map(PromptAttachmentCard.width(forSentPath:)), width: width)
    return units(of: message, folded: false).isEmpty
      ? cards : cards + AgentPaletteMetrics.previewSentFilesGap
  }

  static func spacing(
    after message: ConversationMessage, before next: ConversationMessage?, offersCopy: Bool
  ) -> CGFloat {
    if message.role == .agent, let next, next.role == .agent {
      if let last = units(of: message, folded: false).last, !last.isText,
         let first = units(of: next, folded: false).first, !first.isText {
        return AgentPaletteMetrics.previewActivityRowSpacing
      }
      return AgentPaletteMetrics.previewAgentMessageSpacing
    }
    if message.role == .user {
      return max(0, AgentPaletteMetrics.previewQuestionAnswerSpacing - questionMetaHeight(for: message))
    }
    let gap = next?.role == .user
      ? AgentPaletteMetrics.previewTurnSpacing : AgentPaletteMetrics.previewMessageSpacing
    guard message.role == .agent, offersCopy, !message.copyableText.isEmpty else { return gap }
    return max(0, gap - AgentPaletteMetrics.previewCopyRowHeight)
  }

  static func fileRowsHeight(for message: ConversationMessage) -> CGFloat {
    let count = message.resultFiles.count
    guard count > 0, message.role != .user else { return 0 }
    return AgentPaletteMetrics.previewFileRowsTopMargin
      + CGFloat(count) * AgentPaletteMetrics.previewFileRowHeight
      + CGFloat(count - 1) * AgentPaletteMetrics.previewFileRowSpacing
  }
}

final class PaletteStreamingTailView: NSView {
  struct HandOff {
    let words: [String]
    let births: [CFTimeInterval]
    let light: [NSColor]
  }

  private let text = PaletteAnswerTextView()
  private var arrival: WordArrival { text.arrival }
  private(set) var textForTesting = ""
  private var raw: String { textForTesting }
  private var height: NSLayoutConstraint!
  private var agent: AgentId?
  private(set) var lightForTesting: [NSColor] = []
  var onHandOff: ((HandOff) -> Void)?

  init() {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    text.isSelectable = false
    addSubview(text)
    height = heightAnchor.constraint(equalToConstant: 0)
    NSLayoutConstraint.activate([
      text.leadingAnchor.constraint(equalTo: leadingAnchor),
      text.trailingAnchor.constraint(equalTo: trailingAnchor),
      text.topAnchor.constraint(equalTo: topAnchor),
      height,
    ])
  }
  required init?(coder: NSCoder) { nil }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func apply(_ newText: String, column: CGFloat, agent: AgentId) {
    defer { fit(column) }
    if agent != self.agent {
      self.agent = agent
      lightForTesting = MascotLook.face(for: agent).palette.arrivalLight
      arrival.light = lightForTesting
    }
    guard newText != raw else { return }
    let now = Motion.now
    let continues = !raw.isEmpty && newText.hasPrefix(raw)
    if !continues { handOff() }
    textForTesting = newText
    let rendered = Self.rendered(newText)
    text.attributedStringValue = rendered
    let ranges = Self.words(in: rendered.string)
    var births = continues ? Array(arrival.words.map(\.born).prefix(ranges.count)) : []
    births += Self.births(for: ranges.count - births.count, after: births.last, now: now)
    arrival.show(zip(ranges, births).map { WordArrival.Word(range: $0, born: $1) })
  }

  func clear() {
    handOff()
    arrival.finish()
    textForTesting = ""
    text.attributedStringValue = NSAttributedString()
  }

  private func handOff() {
    let settling = arrival.words.filter { Motion.now - $0.born < AgentPaletteMetrics.previewStreamingWordSettle }
    guard !settling.isEmpty else { return }
    let shown = text.string as NSString
    let words = arrival.words.filter { NSMaxRange($0.range) <= shown.length }
    onHandOff?(HandOff(
      words: words.map { shown.substring(with: $0.range) },
      births: words.map(\.born),
      light: lightForTesting))
    arrival.finish()
  }

  func arriveForTesting(every interval: TimeInterval) {
    let now = Motion.now
    let count = arrival.words.count
    arrival.show(arrival.words.enumerated().map { index, word in
      WordArrival.Word(range: word.range, born: now - Double(count - index) * interval)
    })
  }

  func suspend() { arrival.stop() }
  func resume() { arrival.resume() }

  static func rendered(_ text: String) -> NSAttributedString {
    PaletteAnswerText.growing(text, color: PaletteInk.primary)
  }

  static func height(of text: String, width: CGFloat) -> CGFloat {
    PaletteAnswerText.height(of: rendered(text), width: width)
  }

  private func fit(_ column: CGFloat) {
    let measured = Self.height(of: raw, width: column)
    text.fit(width: column)
    if abs(height.constant - measured) > 0.5 { height.constant = measured }
  }

  static func births(
    for count: Int, after last: CFTimeInterval?, now: CFTimeInterval
  ) -> [CFTimeInterval] {
    guard count > 0 else { return [] }
    let gap = AgentPaletteMetrics.previewStreamingWordGap
    let start = max(now, last.map { $0 + gap } ?? now)
    let room = max(gap, now + AgentPaletteMetrics.previewStreamingWordLag - start)
    let step = min(gap, room / Double(count))
    return (0..<count).map { start + step * Double($0) }
  }

  static func words(in text: String) -> [NSRange] {
    let ns = text as NSString
    var ranges: [NSRange] = []
    var start: Int?
    for index in 0..<ns.length {
      let isSpace = CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(ns.character(at: index)) ?? " ")
      if isSpace {
        if let s = start { ranges.append(NSRange(location: s, length: index - s)); start = nil }
      } else if start == nil {
        start = index
      }
    }
    if let s = start { ranges.append(NSRange(location: s, length: ns.length - s)) }
    return ranges
  }

  static func light(at progress: Double, through light: [NSColor], ink: NSColor) -> NSColor {
    let stops = light + [ink]
    guard stops.count >= 2 else { return ink }
    let scaled = CGFloat(min(1, max(0, progress))) * CGFloat(stops.count - 1)
    let index = min(Int(scaled), stops.count - 2)
    let local = smoothstep(Double(scaled - CGFloat(index)))
    return MascotPalette.mix(stops[index], stops[index + 1], local)
  }

  static func smoothstep(_ x: Double) -> CGFloat {
    let t = CGFloat(min(1, max(0, x)))
    return t * t * (3 - 2 * t)
  }
}

@MainActor
final class WordArrival: NSObject {
  struct Word {
    var range: NSRange
    var born: CFTimeInterval
  }

  private weak var text: NSTextView?
  private(set) var words: [Word] = []
  var light: [NSColor] = []
  private var link: CADisplayLink?

  init(text: NSTextView) {
    self.text = text
  }

  func show(_ words: [Word]) {
    self.words = words
    render(at: Motion.now)
    resume()
  }

  func add(_ more: [Word]) {
    let now = Motion.now
    let kept = words.filter { word in
      now - word.born < AgentPaletteMetrics.previewStreamingWordSettle
        && !more.contains { NSIntersectionRange($0.range, word.range).length > 0 }
    }
    show(kept + more)
  }

  func resume() {
    guard link == nil, let text, text.window != nil, isSettling else { return }
    let link = text.displayLink(target: self, selector: #selector(tick))
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  func stop() {
    link?.invalidate()
    link = nil
  }

  /// Setting the text drops temporary attributes; drawn again at once.
  func refresh() {
    if !words.isEmpty { render(at: Motion.now) }
  }

  func finish() {
    stop()
    words = []
    clearInk()
  }

  private var isSettling: Bool {
    let now = Motion.now
    return words.contains { now - $0.born < AgentPaletteMetrics.previewStreamingWordSettle }
  }

  @objc private func tick() {
    guard text?.window != nil else { return stop() }
    render(at: Motion.now)
    if !isSettling { finish() }
  }

  private func clearInk() {
    guard let text, let layout = text.layoutManager, let storage = text.textStorage else { return }
    layout.removeTemporaryAttribute(
      .foregroundColor, forCharacterRange: NSRange(location: 0, length: storage.length))
  }

  private func render(at now: CFTimeInterval) {
    guard let text, let layout = text.layoutManager, let storage = text.textStorage else { return }
    let length = storage.length
    let first = words.map(\.range.location).min() ?? length
    layout.removeTemporaryAttribute(
      .foregroundColor, forCharacterRange: NSRange(location: first, length: length - first))
    let settle = AgentPaletteMetrics.previewStreamingWordSettle
    let still = MotionPreferences.reduceMotion
    text.effectiveAppearance.performAsCurrentDrawingAppearance {
      for word in words where NSMaxRange(word.range) <= length {
        let age = now - word.born
        guard age < settle else { continue }
        let own = storage.attribute(.foregroundColor, at: word.range.location, effectiveRange: nil)
          as? NSColor ?? PaletteInk.primary
        let ink = own.usingColorSpace(.sRGB) ?? own
        let fade = PaletteStreamingTailView.smoothstep(age / AgentPaletteMetrics.previewStreamingWordFade)
        let colour = still || light.isEmpty
          ? ink : PaletteStreamingTailView.light(at: age / settle, through: light, ink: ink)
        layout.addTemporaryAttribute(
          .foregroundColor, value: colour.withAlphaComponent(ink.alphaComponent * fade),
          forCharacterRange: word.range)
      }
    }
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
    label.font = roundedAppFont(size: AgentPaletteMetrics.previewActivityNameFontSize)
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
    button.onHover = { [weak self] lit in
      self?.label.textColor = lit ? PaletteInk.primary : PaletteInk.secondary
      self?.chevron.contentTintColor = lit ? PaletteInk.secondary : PaletteInk.tertiary
    }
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
    label.textColor = PaletteInk.primary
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

  func say(_ words: String) {
    guard label.stringValue != words else { return }
    label.stringValue = words
    setAccessibilityLabel(words)
    maskedSize = .zero
    needsLayout = true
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
