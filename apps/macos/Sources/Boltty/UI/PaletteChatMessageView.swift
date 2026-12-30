import AppKit

enum ChatMessageAction {
  case speak(ConversationMessage)
  case fork(after: ConversationMessage)
  case forkInto(after: ConversationMessage, AgentId)
  case undo(from: ConversationMessage)
  case edit(ConversationMessage)
  case regenerate(ConversationMessage)
  case sideChat(after: ConversationMessage, quoting: String)
}

enum ChatAction {
  case message(ChatMessageAction)
  case retry(String)
  case resume(at: Date?)
  case handOver(to: AgentId)
  case chooseModel
  case showMenu(NSMenu, under: NSView)
  case chooseFolder
  case rename(UUID, to: String)
  case stopBackgroundWork([String])
  case stopTurn
  case skipStep
  case steer(String)
  case check(with: AgentId)
  case fixChecked(UUID)
  case openChat(UUID)
  case stopCheck(UUID)
  case expand
  case toggleMember(AgentId)
  case stopMember(AgentId)
}

final class PaletteChatMessageView: NSView {
  private let bubble = MessageBubbleView()
  private let bodyStack = NSStackView()
  private var textViews: [NSTextField] = []
  private var answerViews: [PaletteAnswerTextView] = []
  private var codeViews: [PaletteCodeBlockView] = []
  private var activityRows: [PaletteActivityRowView] = []
  private var groupViews: [PaletteActivityGroupView] = []
  private var shownUnits: [Unit] = []
  var revealsNewContent = false
  var arrives = false
  private var userMaxWidth: NSLayoutConstraint?
  private var copyConstraints: [NSLayoutConstraint] = []
  private(set) var isFolded = false
  private var expandedActivities: Set<String> = []
  var onToggleActivity: ((String) -> Void)?
  var onOpenActivities: (([String], Bool) -> Void)?
  var onAskStep: ((String) -> Void)?
  var onAction: ((ChatMessageAction) -> Void)? {
    didSet { syncAnswerActions() }
  }
  var answerViewsForTesting: [PaletteAnswerTextView] { answerViews }
  var activityGroupsForTesting: [PaletteActivityGroupView] { groupViews }
  private var message: ConversationMessage
  var shownMessage: ConversationMessage { message }
  private var rowHeight: NSLayoutConstraint!
  private var restingHeight: CGFloat = 0
  private let fileStack = NSStackView()
  private var fileRowsTop: NSLayoutConstraint!
  private var userBubbleTop: NSLayoutConstraint?
  private var shownFiles: [String] = []
  var onUseFile: ((URL) -> Void)? {
    didSet {
      for row in fileRows { row.onUse = onUseFile }
      for card in sentCards { card.onUse = onUseFile }
      askedView?.onUse = onUseFile
      changeSummary?.onUseFile = onUseFile
    }
  }
  private(set) var changes: TurnChanges?
  private var changeSummary: PaletteChangeSummaryView?
  var folder: String? {
    didSet { changeSummary?.folder = folder }
  }
  private var fileRows: [PaletteFileRowView] = []
  private let fileCard = NSView()
  private let fileList = NSStackView()
  private var sentCards: [PromptAttachmentCard] = []
  private var askedView: PaletteAskedRegionView?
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
    guard message.role == .agent else {
      return BolttyAIPreviewCard.bodyText(
        Self.flat(blocks), color: AgentPaletteMetrics.previewUserBubbleInk,
        lineHeight: AgentPaletteMetrics.previewUserBubbleLineHeight)
    }
    let words = blocks.filter { block in
      if case let .attachment(attachment) = block { return attachment.url == nil }
      return true
    }
    return PaletteAnswerText.attributed(blocks: words, color: PaletteInk.primary)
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
  private lazy var copying = CopyConfirmation { [weak self] copied in
    guard let self else { return }
    self.applyCopyGlyph(copied ? .check : .copy)
    if !copied { self.setCopyRevealed(self.isHovered) }
  }
  private let speakButton = PaletteIconButton()
  private let regenerateButton = PaletteIconButton()
  private let editButton = PaletteIconButton()
  private let restoreButton = PaletteIconButton()
  private let checkButton = PaletteIconButton()
  private var checkAfter: [NSLayoutConstraint] = []
  private var regenerateAfterSpeak: NSLayoutConstraint?
  private var regenerateAfterCopy: NSLayoutConstraint?
  var offersEdit = false {
    didSet { if offersEdit != oldValue { setCopyRevealed(isHovered) } }
  }
  var offersRestore = false {
    didSet { if offersRestore != oldValue { setCopyRevealed(isHovered) } }
  }
  var offersRegenerate = false {
    didSet { if offersRegenerate != oldValue { syncAnswerActions() } }
  }
  var offersCheck = false {
    didSet { if offersCheck != oldValue { syncAnswerActions() } }
  }
  var canBeChecked = false
  var checkers: (() -> [AgentId])?
  var onCheck: ((AgentId) -> Void)?
  var onCheckMenu: ((NSMenu, NSView) -> Void)?
  var forks: (() -> Bool)?
  var forkAgents: (() -> [AgentId])?
  var undoes: (() -> Bool)?
  var repeats: ((String) -> NSMenuItem?)?

  static let undoTitle = String(localized: "Undo Changes from Here…")

  private func undoMenuItems() -> [NSMenuItem] {
    guard message.role == .user, message.carriedFrom == nil, undoes?() == true else { return [] }
    return [WorkingDirectoryMenuItem(title: Self.undoTitle) { [weak self] in
      guard let self else { return }
      self.onAction?(.undo(from: self.message))
    }]
  }

  private func repeatMenuItems() -> [NSMenuItem] {
    guard message.role == .user, message.carriedFrom == nil, let item = repeats?(message.id) else { return [] }
    return [item]
  }

  static let forkTitle = String(localized: "Fork from Here")

  private func forkMenuItems() -> [NSMenuItem] {
    guard message.role == .agent else { return [] }
    var items: [NSMenuItem] = []
    if canBeChecked, let check = ForkInMenu.check(by: checkers?() ?? [], choose: { [weak self] in self?.onCheck?($0) }) {
      items.append(check)
    }
    if forks?() == true {
      items.append(WorkingDirectoryMenuItem(title: Self.forkTitle) { [weak self] in
        guard let self else { return }
        self.onAction?(.fork(after: self.message))
      })
    }
    let into = ForkInMenu.item(fromHere: true, agents: forkAgents?() ?? []) { [weak self] agent in
      guard let self else { return }
      self.onAction?(.forkInto(after: self.message, agent))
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
  var bubbleFrameForFlight: NSRect {
    let live = convert(bubble.bounds, from: bubble)
    guard message.role == .user else { return live }
    let top = Self.userBubbleOffset(for: message, width: bounds.width)
    let height = max(0, bounds.height - top - Self.questionMetaHeight(for: message))
    return NSRect(
      x: live.minX, y: isFlipped ? top : bounds.height - top - height,
      width: live.width, height: height)
  }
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
    fileStack.spacing = 0
    fileList.orientation = .vertical
    fileList.alignment = .leading
    fileList.spacing = 0
    fileList.translatesAutoresizingMaskIntoConstraints = false
    fileCard.wantsLayer = true
    fileCard.layer?.paint(AgentPaletteMetrics.transcriptCardFill)
    fileCard.layer?.applyPaletteCorner(radius: AgentPaletteMetrics.transcriptCardCorner)
    fileCard.addSubview(fileList)
    let listInset = AgentPaletteMetrics.previewFileListInset
    NSLayoutConstraint.activate([
      fileList.leadingAnchor.constraint(equalTo: fileCard.leadingAnchor, constant: listInset),
      fileList.trailingAnchor.constraint(equalTo: fileCard.trailingAnchor, constant: -listInset),
      fileList.topAnchor.constraint(equalTo: fileCard.topAnchor, constant: listInset),
      fileList.bottomAnchor.constraint(equalTo: fileCard.bottomAnchor, constant: -listInset),
    ])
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
    let bodyLeading = bodyStack.leadingAnchor.constraint(
      equalTo: bubble.leadingAnchor, constant: side + Self.memberInset(of: message))
    showMember(of: message)
    bubbleBottom = bubble.bottomAnchor.constraint(
      equalTo: bottomAnchor, constant: -Self.questionMetaHeight(for: message))
    NSLayoutConstraint.activate([
      bubbleTop,
      bubbleBottom,
      userMaxWidth ?? bubble.widthAnchor.constraint(equalTo: widthAnchor),
      user
        ? bubble.trailingAnchor.constraint(equalTo: trailingAnchor)
        : bubble.leadingAnchor.constraint(equalTo: leadingAnchor),
      bodyLeading,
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

  static func memberInset(of message: ConversationMessage) -> CGFloat {
    message.role == .user && message.member != nil
      ? AgentPaletteMetrics.bubbleFace + AgentPaletteMetrics.bubbleFaceGap - 2 : 0
  }

  private func showMember(of message: ConversationMessage) {
    guard message.role == .user, let agent = message.member.flatMap(AgentId.init(rawValue:)) else { return }
    let side = AgentPaletteMetrics.bubbleFace
    let face = NSImageView(image: ForkInMenu.face(of: agent, side: side) ?? NSImage())
    face.translatesAutoresizingMaskIntoConstraints = false
    face.setAccessibilityElement(true)
    face.setAccessibilityLabel(String(localized: "To \(agent.shortDisplayName)"))
    bubble.addSubview(face)
    NSLayoutConstraint.activate([
      face.widthAnchor.constraint(equalToConstant: side), face.heightAnchor.constraint(equalToConstant: side),
      face.leadingAnchor.constraint(
        equalTo: bubble.leadingAnchor, constant: AgentPaletteMetrics.previewUserBubbleHorizontalPadding - 2),
      face.centerYAnchor.constraint(
        equalTo: bubble.topAnchor,
        constant: AgentPaletteMetrics.previewUserBubbleVerticalPadding + AgentPaletteMetrics.previewBodyLineHeight / 2 + 2),
    ])
  }

  private func setUpCopyButton(user: Bool) {
    copyButton.isHidden = true
    copyButton.translatesAutoresizingMaskIntoConstraints = false
    copyButton.isBordered = false
    copyButton.title = ""
    copyButton.imagePosition = .imageOnly
    copyButton.contentTintColor = PaletteInk.solid
    copyButton.restingTint = ComposerControlGroup.restingInk
    copyButton.hoverTint = PaletteInk.solid
    copyButton.hoverBackground = .clear
    copyButton.target = self
    copyButton.action = #selector(copyText(_:))
    copyButton.toolTip = String(localized: "Copy")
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
    speakButton.contentTintColor = PaletteInk.solid
    speakButton.restingTint = ComposerControlGroup.restingInk
    speakButton.hoverTint = PaletteInk.solid
    speakButton.hoverBackground = .clear
    speakButton.target = self
    speakButton.action = #selector(speak(_:))
    speakButton.setAccessibilityIdentifier("boltty.ask.chat.message.speak")
    Self.styleAction(regenerateButton, icon: .reload, label: Self.tryAgainTitle)
    regenerateButton.target = self
    regenerateButton.action = #selector(regenerate(_:))
    regenerateButton.isHidden = true
    bubble.addSubview(regenerateButton)
    Self.styleAction(checkButton, icon: .magnifier, label: String(localized: "Check with Another Agent"))
    checkButton.target = self
    checkButton.action = #selector(chooseChecker(_:))
    checkButton.isHidden = true
    checkButton.opensMenuOnPress = true
    checkButton.setAccessibilityIdentifier("boltty.ask.chat.message.check")
    bubble.addSubview(checkButton)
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
      regenerateButton.widthAnchor.constraint(equalTo: copyButton.widthAnchor),
      regenerateButton.heightAnchor.constraint(equalTo: copyButton.heightAnchor),
      regenerateButton.centerYAnchor.constraint(equalTo: copyButton.centerYAnchor),
      checkButton.widthAnchor.constraint(equalTo: copyButton.widthAnchor),
      checkButton.heightAnchor.constraint(equalTo: copyButton.heightAnchor),
      checkButton.centerYAnchor.constraint(equalTo: copyButton.centerYAnchor),
    ])
    checkAfter = [regenerateButton, speakButton, copyButton].map {
      checkButton.leadingAnchor.constraint(equalTo: $0.trailingAnchor)
    }
    regenerateAfterSpeak = regenerateButton.leadingAnchor.constraint(equalTo: speakButton.trailingAnchor)
    regenerateAfterCopy = regenerateButton.leadingAnchor.constraint(equalTo: copyButton.trailingAnchor)
    pinCopyButton()
    syncAnswerActions()
  }

  private func setUpQuestionMeta() {
    copyButton.toolTip = String(localized: "Copy")
    copyButton.setAccessibilityLabel(String(localized: "Copy this message"))
    copyButton.setAccessibilityIdentifier("boltty.ask.chat.message.copyQuestion")
    questionStatus.contentTintColor = ComposerControlGroup.restingInk
    questionStatus.imageScaling = .scaleNone
    questionTime.font = appFont(size: AgentPaletteMetrics.typeMeta)
    questionTime.textColor = ComposerControlGroup.restingInk
    questionTime.isSelectable = false
    questionTime.stringValue = Self.sentTime(message.createdAt)
    applyQuestionStatus()
    questionMeta.translatesAutoresizingMaskIntoConstraints = false
    questionMeta.orientation = .horizontal
    questionMeta.alignment = .centerY
    questionMeta.spacing = AgentPaletteMetrics.previewQuestionMetaSpacing
    Self.styleAction(editButton, icon: .pencil, label: Self.editTitle)
    editButton.target = self
    editButton.action = #selector(edit(_:))
    editButton.isHidden = true
    Self.styleAction(restoreButton, icon: .undoCircle, label: Self.undoTitle)
    restoreButton.target = self
    restoreButton.action = #selector(restore(_:))
    restoreButton.isHidden = true
    questionMeta.setViews([questionStatus, questionTime, restoreButton, editButton, copyButton], in: .leading)
    questionMeta.setCustomSpacing(0, after: questionTime)
    questionMeta.setCustomSpacing(0, after: restoreButton)
    questionMeta.setCustomSpacing(0, after: editButton)
    questionMeta.isHidden = true
    addSubview(questionMeta)
    let glyph = Self.copyImage(.copy)?.size.width ?? AgentPaletteMetrics.previewFileGlyphPointSize
    let inkInset = (AgentPaletteMetrics.previewCopyButtonSize - glyph) / 2
    NSLayoutConstraint.activate([
      copyButton.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewCopyButtonSize),
      copyButton.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewQuestionMetaRowHeight),
      editButton.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewCopyButtonSize),
      editButton.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewQuestionMetaRowHeight),
      restoreButton.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewCopyButtonSize),
      restoreButton.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewQuestionMetaRowHeight),
      questionMeta.topAnchor.constraint(
        equalTo: bubble.bottomAnchor, constant: AgentPaletteMetrics.previewQuestionMetaTopGap),
      questionMeta.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewQuestionMetaRowHeight),
      questionMeta.trailingAnchor.constraint(
        equalTo: bubble.trailingAnchor,
        constant: inkInset),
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
    let label = isAnswered ? String(localized: "Seen by the agent") : String(localized: "Sent")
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
    MotionPreferences.crossfade(copyButton)
    if icon == .check { copyButton.springImage(Self.copyImage(icon)) } else { copyButton.image = Self.copyImage(icon) }
  }

  private static func copyImage(_ icon: BolttyIcon) -> NSImage? {
    icon.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewFileGlyphPointSize), description: String(localized: "Copy this answer"))
  }

  override func mouseEntered(with event: NSEvent) { setCopyRevealed(true) }
  override func mouseExited(with event: NSEvent) { setCopyRevealed(false) }

  private func setCopyRevealed(_ revealed: Bool) {
    isHovered = revealed
    guard message.role == .user else { return }
    let shows = Self.questionMetaHeight(for: message) != 0 && (revealed || copying.isShowing)
    let views: [NSView] = [questionMeta, copyButton] + (offersEdit ? [editButton] : [])
      + (offersRestore ? [restoreButton] : [])
    if !offersEdit { editButton.isHidden = true }
    if !offersRestore { restoreButton.isHidden = true }
    let wasShown = !questionMeta.isHidden && questionMeta.alphaValue > 0.99
    guard shows != wasShown else { return }
    for view in views {
      if shows {
        view.isHidden = false
        MotionPreferences.fadeIn(view, over: Motion.quick)
      } else {
        MotionPreferences.fadeAway(view, over: 0.08)
      }
    }
  }

  private func syncAnswerActions() {
    guard message.role != .user else { return }
    let offered = offersCopy && !message.copyableText.isEmpty
    copyButton.isHidden = !offered
    speakButton.isHidden = !(offered && onAction != nil && speaksThisAnswer)
    regenerateButton.isHidden = !(offered && offersRegenerate)
    regenerateAfterSpeak?.isActive = !speakButton.isHidden
    regenerateAfterCopy?.isActive = speakButton.isHidden
    checkButton.isHidden = !(offered && offersCheck)
    let last = [regenerateButton, speakButton, copyButton].firstIndex { !$0.isHidden }
    checkAfter.forEach { $0.isActive = false }
    if let last, checkAfter.indices.contains(last) { checkAfter[last].isActive = true }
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
    let label = isSpeaking ? Self.stopReadingTitle : Self.readTitle
    speakButton.restingTint = isSpeaking ? PaletteInk.solid : ComposerControlGroup.restingInk
    speakButton.image = (isSpeaking ? BolttyIcon.stop : .speaker).image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewFileGlyphPointSize), description: label)
    speakButton.toolTip = label
    speakButton.setAccessibilityLabel(label)
  }

  @objc private func speak(_ sender: NSButton) {
    guard !message.copyableText.isEmpty else { return }
    onAction?(.speak(message))
  }

  @objc private func regenerate(_ sender: NSButton) { onAction?(.regenerate(message)) }

  @objc private func chooseChecker(_ sender: NSButton) {
    let agents = checkers?() ?? []
    guard !agents.isEmpty else { return NSSound.beep() }
    onCheckMenu?(ForkInMenu.checkers(agents) { [weak self] in self?.onCheck?($0) }, sender)
  }

  @objc private func edit(_ sender: NSButton) { onAction?(.edit(message)) }

  @objc private func restore(_ sender: NSButton) { onAction?(.undo(from: message)) }

  var isQuestion: Bool { message.role == .user }

  var findTargets: [ChatFindHighlights.Target] {
    bodyStack.arrangedSubviews.compactMap { view in
      switch view {
      case let field as PaletteBubbleField: .field(field)
      case let answer as PaletteAnswerTextView: .text(answer)
      case let code as PaletteCodeBlockView: .text(code.text)
      default: nil
      }
    }
  }

  private static func styleAction(_ button: PaletteIconButton, icon: BolttyIcon, label: String) {
    button.translatesAutoresizingMaskIntoConstraints = false
    button.isBordered = false
    button.title = ""
    button.imagePosition = .imageOnly
    button.contentTintColor = PaletteInk.solid
    button.restingTint = ComposerControlGroup.restingInk
    button.hoverTint = PaletteInk.solid
    button.hoverBackground = .clear
    button.image = icon.image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewFileGlyphPointSize), description: label)
    button.toolTip = label
    button.setAccessibilityLabel(label)
  }

  @objc private func copyText(_ sender: NSButton) { copyWords() }

  func copyWords() { copying.copy(message.copyableText) }

  func actionsMenu() -> NSMenu {
    let menu = NSMenu()
    func add(_ title: String, _ action: @escaping (PaletteChatMessageView) -> Void) {
      menu.addItem(WorkingDirectoryMenuItem(title: title) { [weak self] in self.map(action) })
    }
    if !message.copyableText.isEmpty {
      add(Self.copyTitle) { $0.copyWords() }
      if message.role == .agent {
        menu.items.last?.keyEquivalent = ChatChord.copyAnswer.key
        menu.items.last?.keyEquivalentModifierMask = ChatChord.copyAnswer.modifiers
      }
    }
    if message.role == .user {
      if offersEdit { add(Self.editTitle) { $0.onAction?(.edit($0.message)) } }
      (undoMenuItems() + repeatMenuItems()).forEach(menu.addItem)
      return menu
    }
    if !speakButton.isHidden {
      add(isSpeaking ? Self.stopReadingTitle : Self.readTitle) { $0.onAction?(.speak($0.message)) }
    }
    if !regenerateButton.isHidden { add(Self.tryAgainTitle) { $0.onAction?(.regenerate($0.message)) } }
    forkMenuItems().forEach(menu.addItem)
    return menu
  }

  static let copyTitle = String(localized: "Copy")
  static let copyLinkTitle = String(localized: "Copy Link")
  static let readTitle = String(localized: "Read Aloud")
  static let stopReadingTitle = String(localized: "Stop Reading")
  static let editTitle = String(localized: "message.edit", defaultValue: "Edit", comment: "Changes a question or a waiting message: a verb, not the Edit menu")
  static let tryAgainTitle = String(localized: "Try Again")

  private var questionStops: [KeyStop] {
    guard Self.questionMetaHeight(for: message) != 0 else { return [] }
    let offered = [offersRestore ? restoreButton : nil, offersEdit ? editButton : nil, copyButton].compactMap { $0 }
    return offered.enumerated().map { index, button in
      var stop = KeyStop(button: button) { [weak self] lit in
        self?.setCopyRevealed(lit)
        self?.layoutSubtreeIfNeeded()
      }
      stop.leads = button === copyButton
      stop.place = { [weak self] page in
        guard let self else { return .zero }
        let side = AgentPaletteMetrics.previewCopyButtonSize
        let row = self.questionMeta.frame
        return page.convert(NSRect(
          x: row.maxX - CGFloat(offered.count - index) * side, y: row.minY, width: side, height: row.height), from: self)
      }
      return stop
    }
  }

  func apply(
    _ value: ConversationMessage, folded: Bool = false, offersCopy: Bool = false, changes: TurnChanges? = nil
  ) {
    guard value != message || folded != isFolded || offersCopy != self.offersCopy || changes != self.changes
    else { return }
    if value.id != message.id { setAccessibilityIdentifier("boltty.ask.chat.message.\(value.id)") }
    message = value
    isFolded = folded
    self.offersCopy = offersCopy
    self.changes = value.role == .agent ? changes : nil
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
    if bounds.width > 0 { fit(width: bounds.width) }
    needsLayout = true
  }

  func setExpandedActivities(_ ids: Set<String>) {
    guard ids != expandedActivities else { return }
    expandedActivities = ids
    for row in activityRows { row.apply(row.activity, in: ids) }
    for group in groupViews { group.apply(group.activities, expanded: ids) }
    if let changes { changeSummary?.apply(changes, expanded: ids) }
    needsLayout = true
  }

  fileprivate enum Unit: Equatable {
    case field([PaletteMessageBlock])
    case answer([PaletteMessageBlock])
    case code(CodeBlock)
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

  private static var unitCache: [String: (message: ConversationMessage, units: [Unit])] = [:]

  fileprivate static func units(of message: ConversationMessage, folded: Bool) -> [Unit] {
    let key = folded ? message.id + "\u{1}folded" : message.id
    if let hit = unitCache[key], hit.message == message { return hit.units }
    let units = makeUnits(of: message, folded: folded)
    if unitCache.count > 800 { unitCache.removeAll(keepingCapacity: true) }
    unitCache[key] = (message, units)
    return units
  }

  private static func makeUnits(of message: ConversationMessage, folded: Bool) -> [Unit] {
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
    let shownKeys = shownUnits.map(\.key)
    if keys != shownKeys {
      let room = min(keys.count, shownKeys.count, bodyStack.arrangedSubviews.count)
      let tail = min(room, zip(units.reversed(), shownUnits.reversed()).prefix { $0 == $1 }.count)
      let kept = min(room - tail, zip(keys, shownKeys).prefix { $0 == $1 }.count)
      let before = bodyStack.arrangedSubviews
      for view in before[kept..<(before.count - tail)] {
        bodyStack.removeArrangedSubview(view)
        view.removeFromSuperview()
      }
      for (place, unit) in units.enumerated().dropFirst(kept).dropLast(tail) {
        switch unit {
        case .field:
          let field = PaletteBubbleField(wrappingLabelWithString: "")
          field.extraMenuItems = { [weak self] in (self?.undoMenuItems() ?? []) + (self?.repeatMenuItems() ?? []) }
          field.translatesAutoresizingMaskIntoConstraints = false
          field.isSelectable = true
          field.allowsEditingTextAttributes = true
          field.lineBreakMode = .byWordWrapping
          bodyStack.insertArrangedSubview(field, at: place)
          field.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
        case .answer:
          let view = PaletteAnswerTextView()
          view.extraMenuItems = { [weak self] in self?.forkMenuItems() ?? [] }
          bodyStack.insertArrangedSubview(view, at: place)
          view.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
        case .code:
          let view = PaletteCodeBlockView()
          bodyStack.insertArrangedSubview(view, at: place)
          view.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
        case .note:
          let note = NSTextField(labelWithString: "")
          note.translatesAutoresizingMaskIntoConstraints = false
          note.font = appFont(size: AgentPaletteMetrics.workLineFontSize)
          note.textColor = PaletteInk.secondary
          bodyStack.insertArrangedSubview(note, at: place)
          note.heightAnchor.constraint(
            equalToConstant: AgentPaletteMetrics.workLineHeight).isActive = true
        case let .activity(activity):
          let row = PaletteActivityRowView(activity: activity, toggled: expandedActivities)
          row.onToggle = { [weak self] id in self?.onToggleActivity?(id) }
          row.onAsk = { [weak self] words in self?.onAskStep?(words) }
          bodyStack.insertArrangedSubview(row, at: place)
          row.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
        case let .group(activities):
          let group = PaletteActivityGroupView(activities: activities, expanded: expandedActivities)
          group.onToggle = { [weak self] id in self?.onToggleActivity?(id) }
          group.onAsk = { [weak self] words in self?.onAskStep?(words) }
          bodyStack.insertArrangedSubview(group, at: place)
          group.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
        }
      }
      let shown = bodyStack.arrangedSubviews
      textViews = shown.compactMap { $0 as? PaletteBubbleField }
      answerViews = shown.compactMap { $0 as? PaletteAnswerTextView }
      codeViews = shown.compactMap { $0 as? PaletteCodeBlockView }
      activityRows = shown.compactMap { $0 as? PaletteActivityRowView }
      groupViews = shown.compactMap { $0 as? PaletteActivityGroupView }
      applyBodySpacing(units)
      pinCopyButton()
      let added = Array(shown.dropFirst(kept).dropLast(tail))
      Self.reveal(revealsNewContent ? added : added.filter { $0 is PaletteCodeBlockView })
    }
    shownUnits = units

    for (unit, view) in zip(units, bodyStack.arrangedSubviews) {
      switch unit {
      case let .field(blocks):
        (view as? NSTextField)?.attributedStringValue = Self.attributed(blocks: blocks, of: value)
      case let .answer(blocks):
        guard let text = view as? PaletteAnswerTextView else { break }
        let before = text.string
        text.attributedStringValue = Self.attributed(blocks: blocks, of: value)
        if arrives, !MotionPreferences.reduceMotion { Self.arrive(in: text, after: before) }
      case let .code(code):
        (view as? PaletteCodeBlockView)?.apply(code)
      case let .activity(activity):
        (view as? PaletteActivityRowView)?.apply(activity, in: expandedActivities)
      case let .group(activities):
        (view as? PaletteActivityGroupView)?.apply(activities, expanded: expandedActivities)
      case let .note(text):
        (view as? NSTextField)?.stringValue = text
      }
    }
    needsLayout = true
  }

  static func reveal(_ views: [NSView], staggers: Bool = true) {
    guard let window = views.first?.window, window.isVisible else { return }
    let starting = views.filter { view in
      view.alphaValue > 0 && (view.layer?.presentation()?.opacity ?? 1) >= 0.99
    }
    for (index, view) in starting.enumerated() {
      view.alphaValue = 0
      let beat = staggers ? min(index, AgentPaletteMetrics.previewRevealStaggerSteps) : 0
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

  private static func arrive(in text: PaletteAnswerTextView, after before: String) {
    let now = text.string as NSString
    let old = before as NSString
    var same = 0
    let limit = min(now.length, old.length)
    while same < limit, now.character(at: same) == old.character(at: same) { same += 1 }
    let fresh = ArrivingWords.words(in: text.string).filter { NSMaxRange($0) > same }
    guard !fresh.isEmpty else { return }
    let start = Motion.now
    let step = min(AgentPaletteMetrics.previewArrivalStep, AgentPaletteMetrics.previewArrivalSpread / Double(fresh.count))
    text.arrival.add(fresh.enumerated().map { WordArrival.Word(range: $1, born: start + step * Double($0)) })
  }

  func revealArrival(staggers: Bool) {
    Self.reveal(
      bodyStack.arrangedSubviews + (fileRows.isEmpty ? [] : [fileCard]) + [changeSummary].compactMap { $0 },
      staggers: staggers)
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
    if here.isText, next.isText { return AgentPaletteMetrics.answerParagraphSpacing }
    return here.isText || next.isText ? AgentPaletteMetrics.workRunGap : AgentPaletteMetrics.workListGap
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
    let paths = message.fileCards
    defer { syncChangeSummary() }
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
      fileList.removeArrangedSubview(row)
      row.removeFromSuperview()
    }
    fileRows = paths.map { path in
      let row = PaletteFileRowView(path: path, name: names[path])
      row.onUse = onUseFile
      fileList.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: fileList.widthAnchor).isActive = true
      return row
    }
    if fileRows.isEmpty {
      if fileCard.superview != nil {
        fileStack.removeArrangedSubview(fileCard)
        fileCard.removeFromSuperview()
      }
    } else if fileCard.superview == nil {
      fileStack.insertArrangedSubview(fileCard, at: 0)
      fileCard.widthAnchor.constraint(equalTo: fileStack.widthAnchor).isActive = true
    }
  }

  private func showSummaryHeight() {
    guard restingHeight > 0 else { return }
    let height = restingHeight + (changeSummary?.shownDelta ?? 0)
    guard abs(rowHeight.constant - height) > 0.01 else { return }
    rowHeight.constant = height
    superview?.needsLayout = true
  }

  private func syncChangeSummary() {
    guard message.role == .agent else { return }
    if let changes {
      if let changeSummary {
        changeSummary.apply(changes, expanded: expandedActivities)
      } else {
        let summary = PaletteChangeSummaryView(changes: changes, expanded: expandedActivities)
        summary.folder = folder
        summary.onUseFile = onUseFile
        summary.onToggle = { [weak self] id in self?.onToggleActivity?(id) }
        summary.onOpen = { [weak self] ids, open in self?.onOpenActivities?(ids, open) }
        summary.onUndo = { [weak self] request in self?.onAction?(.undo(from: request)) }
        summary.onShownHeight = { [weak self] in self?.showSummaryHeight() }
        fileStack.addArrangedSubview(summary)
        summary.widthAnchor.constraint(equalTo: fileStack.widthAnchor).isActive = true
        changeSummary = summary
      }
    } else if let changeSummary {
      fileStack.removeArrangedSubview(changeSummary)
      changeSummary.removeFromSuperview()
      self.changeSummary = nil
    }
    if !fileRows.isEmpty { fileStack.setCustomSpacing(AgentPaletteMetrics.previewChangesTopMargin, after: fileCard) }
    fileRowsTop.constant = Self.fileRowsTopMargin(cards: fileRows.count, changes: changes)
  }

  private static func fileRowsTopMargin(cards: Int, changes: TurnChanges?) -> CGFloat {
    if cards > 0 { return AgentPaletteMetrics.previewFileRowsTopMargin }
    return changes == nil ? 0 : AgentPaletteMetrics.previewChangesTopMargin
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
  override func layout() {
    super.layout()
    fit(width: bounds.width > 0 ? bounds.width : 464)
  }

  func fit(width: CGFloat) {
    let inner = Self.textWidth(for: message, in: width)
    for field in textViews { field.preferredMaxLayoutWidth = inner }
    for view in answerViews { view.fit(width: inner) }
    for view in codeViews { view.fit(width: inner) }
    userMaxWidth?.constant = AgentPaletteMetrics.previewBubbleMaxWidth(in: width)
    for row in activityRows {
      row.setWidth(inner, height: PaletteActivityRowView.height(
        for: row.activity, width: inner, toggled: expandedActivities))
    }
    for group in groupViews {
      group.setWidth(inner, height: PaletteActivityGroupView.height(
        for: group.activities, width: inner, expanded: expandedActivities))
    }
    changeSummary?.setWidth(inner)
    let height = Self.height(
      for: message, width: width, expanded: expandedActivities, folded: isFolded,
      offersCopy: offersCopy, changes: changes)
    restingHeight = height
    showSummaryHeight()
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
      - AgentPaletteMetrics.previewUserBubbleHorizontalPadding * 2 - memberInset(of: message)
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
        total += PaletteActivityRowView.height(for: activity, width: width, toggled: expanded)
      case let .group(activities):
        total += PaletteActivityGroupView.height(for: activities, width: width, expanded: expanded)
      case .note:
        total += AgentPaletteMetrics.workLineHeight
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
    folded: Bool = false, offersCopy: Bool = false, changes: TurnChanges? = nil
  ) -> CGFloat {
    let user = message.role == .user
    let body = max(AgentPaletteMetrics.previewBodyLineHeight,
                   bodyHeight(for: message,
                              width: textWidth(for: message, in: width),
                              expanded: expanded, folded: folded))
    guard user else {
      let copy = offersCopy && !message.copyableText.isEmpty ? AgentPaletteMetrics.previewCopyRowHeight : 0
      return body + fileRowsHeight(for: message, changes: changes, width: width, expanded: expanded) + copy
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
    after message: ConversationMessage, before next: ConversationMessage?, opensTurn: Bool, offersCopy: Bool
  ) -> CGFloat {
    if message.role == .agent, let next, next.role == .agent {
      if let last = units(of: message, folded: false).last, !last.isText,
         let first = units(of: next, folded: false).first, !first.isText {
        return AgentPaletteMetrics.workListGap
      }
      let isWork = units(of: message, folded: false).last?.isText == false || units(of: next, folded: false).first?.isText == false
      return isWork ? AgentPaletteMetrics.workRunGap : AgentPaletteMetrics.previewAgentMessageSpacing
    }
    if message.role == .user {
      let gap = opensTurn ? AgentPaletteMetrics.previewTurnSpacing : AgentPaletteMetrics.previewQuestionAnswerSpacing
      return max(0, gap - questionMetaHeight(for: message))
    }
    let gap = opensTurn ? AgentPaletteMetrics.previewTurnSpacing : AgentPaletteMetrics.previewMessageSpacing
    guard message.role == .agent, offersCopy, !message.copyableText.isEmpty else { return gap }
    if opensTurn { return AgentPaletteMetrics.previewTurnGapAfterCopy }
    return max(0, gap - AgentPaletteMetrics.previewCopyRowHeight)
  }

  static func fileRowsHeight(
    for message: ConversationMessage, changes: TurnChanges? = nil, width: CGFloat = 464, expanded: Set<String> = []
  ) -> CGFloat {
    guard message.role != .user else { return 0 }
    let count = message.fileCards.count
    let summary = changes.map { PaletteChangeSummaryView.height(for: $0, width: width, expanded: expanded) }
    var total = fileRowsTopMargin(cards: count, changes: changes)
    if count > 0 {
      total += AgentPaletteMetrics.previewFileListHeight(rows: count)
    }
    if let summary { total += summary + (count > 0 ? AgentPaletteMetrics.previewChangesTopMargin : 0) }
    return total
  }
}

extension PaletteChatMessageView: KeyStopping {
  var keyStops: [KeyStop] { message.role == .user ? questionStops : [] }
}
