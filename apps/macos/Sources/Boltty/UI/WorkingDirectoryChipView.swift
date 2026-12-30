import AppKit

final class WorkingDirectoryChipView: PaletteIconButton {
  enum Part {
    case folder
    case branch
  }

  let part: Part
  var onChoose: (() -> Void)?
  private(set) var chip: WorkingDirectoryChip?
  private let icon = NSImageView()
  private let nameLabel = NSTextField(labelWithString: "")

  var isEditableForTesting: Bool { chip?.isEditable ?? false }
  var nameForTesting: String? { nameLabel.isHidden ? nil : nameLabel.stringValue }
  var nameFitsForTesting: Bool {
    nameLabel.frame.width + 0.5 >= ceil(nameLabel.fittingSize.width)
  }
  var showsPillForTesting: Bool { label != nil }
  var iconWidthForTesting: CGFloat { iconWidth }
  private(set) var isChatSized = false
  private lazy var widthConstraint =
    widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.voiceOrbDiameter)
  private lazy var heightConstraint =
    heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.voiceOrbDiameter)
  var diameter: CGFloat = AgentPaletteMetrics.voiceOrbDiameter {
    didSet { if diameter != oldValue { syncSize() } }
  }

  init(part: Part = .folder) {
    self.part = part
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    isBordered = false
    bezelStyle = .regularSquare
    imagePosition = .noImage
    title = ""
    focusRingType = .none
    target = self
    action = #selector(chooseFolder)
    opensMenuOnPress = true
    setAccessibilityIdentifier(part == .folder ? "boltty.ask.workingDirectory" : "boltty.ask.branch")

    icon.imageScaling = .scaleNone
    addSubview(icon)

    nameLabel.lineBreakMode = .byTruncatingTail
    nameLabel.maximumNumberOfLines = 1
    nameLabel.isSelectable = false
    nameLabel.isHidden = true
    addSubview(nameLabel)

    NSLayoutConstraint.activate([widthConstraint, heightConstraint])
    syncLook()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private var label: String? {
    switch part {
    case .folder: chip?.folderLabel
    case .branch: chip?.branchLabel
    }
  }

  func apply(_ chip: WorkingDirectoryChip) {
    guard self.chip != chip else { return }
    self.chip = chip
    isEnabled = true
    switch part {
    case .folder:
      toolTip = chip.tooltip
      setAccessibilityLabel(chip.accessibilityLabel)
    case .branch:
      toolTip = chip.branchLabel
      setAccessibilityLabel(String(localized: "Git branch"))
      setAccessibilityValue(chip.branchLabel)
    }
    syncLook()
  }

  func setChatSized(_ chat: Bool) {
    guard chat != isChatSized else { return }
    isChatSized = chat
    syncLook()
  }

  private func syncIcon() {
    let named = label != nil
    let size = named && !isChatSized ? ComposerControlGroup.glyph : ComposerControlGroup.iconSize(chat: isChatSized)
    guard size != iconPointSize else { return }
    iconPointSize = size
    switch part {
    case .folder:
      icon.image = BolttyIcon.folder.image(size: AgentPaletteMetrics.iconSide(size), description: String(localized: "Working folder"))
    case .branch:
      icon.image = BolttyIcon.gitBranch.image(size: AgentPaletteMetrics.iconSide(size), description: String(localized: "Git branch"))
    }
  }
  private var iconPointSize: CGFloat = 0

  var slotWidth: CGFloat {
    label == nil
      ? (part == .folder ? diameter : 0)
      : pillWidth + AgentPaletteMetrics.folderChipSlotMargin * 2
  }

  private var nameWidth: CGFloat {
    min(ceil(nameLabel.attributedStringValue.size().width),
        AgentPaletteMetrics.folderChipMaxNameWidth)
  }

  private var nameCellInset: CGFloat {
    max(0, (ceil(nameLabel.fittingSize.width)
      - ceil(nameLabel.attributedStringValue.size().width)) / 2)
  }

  private var iconWidth: CGFloat { ceil(icon.image?.size.width ?? ComposerControlGroup.glyph) }

  private var pillWidth: CGFloat {
    let chat = isChatSized
    return AgentPaletteMetrics.folderChipPadding(chat: chat) * 2
      + iconWidth
      + AgentPaletteMetrics.folderChipIconGap(chat: chat)
      + nameWidth
  }

  private func syncLook() {
    let chat = isChatSized
    syncIcon()
    if let name = label {
      nameLabel.font = appFont(size: AgentPaletteMetrics.folderChipFontSize(chat: chat))
      nameLabel.stringValue = name
      nameLabel.isHidden = false
      restingBackground = AgentPaletteMetrics.folderChipFill
      keyboardTargetFill = PaletteInk.selectedFill
      hoverBackground = AgentPaletteMetrics.folderChipFill
      disabledTint = ComposerControlGroup.restingInk
    } else {
      nameLabel.stringValue = ""
      nameLabel.isHidden = true
      restingBackground = .clear
      hoverBackground = .clear
      disabledTint = ComposerControlGroup.disabledInk
    }
    layer?.paint(restingBackground)
    syncSize()
    applyTint()
    needsLayout = true
  }

  private func syncSize() {
    let named = label != nil
    let width = named ? pillWidth : diameter
    let height = named ? AgentPaletteMetrics.folderChipHeight(chat: isChatSized) : diameter
    if widthConstraint.constant != width { widthConstraint.constant = width }
    if heightConstraint.constant != height { heightConstraint.constant = height }
  }

  override func applyTint() {
    super.applyTint()
    icon.contentTintColor = contentTintColor
    nameLabel.textColor = contentTintColor
  }

  override func layout() {
    super.layout()
    let chat = isChatSized
    let glyph = ComposerControlGroup.glyph(chat: chat)
    let iconSize = icon.image?.size ?? NSSize(width: glyph, height: glyph)
    if label != nil {
      layer?.applyPaletteCorner(radius: AgentPaletteMetrics.folderChipCornerRadius(chat: chat))
      let padding = AgentPaletteMetrics.folderChipPadding(chat: chat)
      icon.frame = NSRect(
        x: padding, y: (bounds.height - iconSize.height) / 2,
        width: iconSize.width, height: iconSize.height)
      let labelHeight = ceil(nameLabel.fittingSize.height)
      let inset = nameCellInset
      nameLabel.frame = NSRect(
        x: padding + iconWidth + AgentPaletteMetrics.folderChipIconGap(chat: chat) - inset,
        y: (bounds.height - labelHeight) / 2, width: nameWidth + inset * 2, height: labelHeight)
    } else {
      icon.frame = NSRect(
        x: (bounds.width - iconSize.width) / 2, y: (bounds.height - iconSize.height) / 2,
        width: iconSize.width, height: iconSize.height)
    }
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard !isHidden, frame.contains(point) else { return nil }
    return self
  }

  @objc private func chooseFolder() {
    guard chip != nil else { return }
    onChoose?()
  }

  override func accessibilityPerformPress() -> Bool {
    guard chip != nil else { return false }
    onChoose?()
    return true
  }
}

enum UsagePillText {
  static func title(for usage: AgentUsage, now: Date = Date()) -> String? {
    guard let window = usage.pressing else { return nil }
    if window.severity == .exhausted {
      guard let reset = window.resetsAt else { return String(localized: "Limit used up") }
      return String(localized: "Limit used up, back \(when(reset, now: now))")
    }
    return left(window)
  }

  static func left(_ window: AgentUsageWindow) -> String {
    String(localized: "\(window.title) \(window.leftPercent)% left")
  }

  static func windowDetails(for usage: AgentUsage, now: Date = Date()) -> String {
    usage.windows.map { window in
      guard let reset = window.resetsAt, reset > now else { return left(window) }
      let time = AgentUsageWindow.countdown(to: reset, now: now)
      return String(localized: "\(window.title) \(window.leftPercent)% left, resets in \(time)")
    }.joined(separator: "\n")
  }

  static func resetDetail(_ window: AgentUsageWindow, now: Date = Date()) -> String? {
    guard let reset = window.resetsAt else { return nil }
    guard reset > now else { return String(localized: "resets \(when(reset, now: now))") }
    let left = AgentUsageWindow.countdown(to: reset, now: now)
    return String(localized: "resets \(when(reset, now: now)), in \(left)")
  }

  static func when(_ date: Date, now: Date) -> String {
    AgentUsageWindow.resetPhrase(date, now: now)
  }
}

enum PlanUsageRingReading {
  static func left(_ usage: AgentUsage?) -> Int { usage?.pressing?.leftPercent ?? 0 }
  static func detail(
    usage: AgentUsage?, agent: AgentId?, context: AgentContextUsage?, chatIsOpen: Bool, isReading: Bool = false
  ) -> String {
    let heading = agent.map { String(localized: "\($0.displayName) plan limits") } ?? String(localized: "Plan limits")
    let plan = usage.flatMap { $0.windows.isEmpty ? nil : $0 }.map {
      UsagePillText.windowDetails(for: $0)
    } ?? (isReading ? UsageGlanceText.waiting(isReading: true) : String(localized: "Usage isn't available from this agent."))
    let contextText = (chatIsOpen ? context : nil).map {
      let used = AgentCompaction.tokens($0.usedTokens), limit = AgentCompaction.tokens($0.limitTokens)
      return String(localized: "Chat context: \($0.leftPercent)% left\n\(used) of \(limit) tokens used")
    } ?? (chatIsOpen ? String(localized: "Chat context: usage isn't available.") : String(localized: "Chat context: available after a chat starts."))
    return "\(heading)\n\(plan)\n\n\(contextText)"
  }
}

final class PlanUsageRingView: PaletteIconButton {
  private lazy var diameterConstraint =
    heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.voiceOrbDiameter)
  private lazy var widthConstraint =
    widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.voiceOrbDiameter)
  var diameter: CGFloat {
    get { diameterConstraint.constant }
    set {
      if diameterConstraint.constant != newValue { diameterConstraint.constant = newValue }
      syncWidth()
    }
  }
  var ringOuterDiameter: CGFloat = AgentPaletteMetrics.planRingDiameter + AgentPaletteMetrics.planRingStroke {
    didSet { if ringOuterDiameter != oldValue { needsDisplay = true } }
  }
  var hasReading: Bool { !(usage?.windows.isEmpty ?? true) || context != nil }
  var holdsSlot: Bool { hasReading || awaitsReading }
  private(set) var awaitsReading = false
  private func syncWidth() {
    let width = holdsSlot ? diameterConstraint.constant : 0
    if widthConstraint.constant != width { widthConstraint.constant = width }
  }
  private(set) var usage: AgentUsage?
  private var agent: AgentId?
  private(set) var context: AgentContextUsage?
  private var canCompact = false
  var chatIsOpen = false {
    didSet { if chatIsOpen != oldValue { refreshHelp() } }
  }
  var onCompact: (() -> Void)?
  private lazy var motion = MeterMotion { [weak self] in self?.needsDisplay = true }
  private var isNearlySpent: Bool { hasReading && shownPercent <= 100 - AgentUsageWindow.highThreshold }
  var percentForTesting: Int { PlanUsageRingReading.left(usage) }
  var showsContext: Bool { usage?.windows.isEmpty == true && context != nil }
  var shownPercent: Int {
    showsContext ? context?.leftPercent ?? 0 : PlanUsageRingReading.left(usage)
  }
  var titleForTesting: String { usage.flatMap { UsagePillText.title(for: $0) } ?? String(localized: "Plan usage unavailable") }
  var detailForTesting: String { toolTip ?? "" }
  private var cacheIsCold = false
  var offersCompactForTesting: Bool {
    canCompact && chatIsOpen
      && AgentContextUsage.offersCompact(percent: context?.percent ?? 0, cacheIsCold: cacheIsCold)
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    isBordered = false
    bezelStyle = .regularSquare
    imagePosition = .imageOnly
    title = ""
    focusRingType = .none
    target = self
    action = #selector(showLimits)
    setAccessibilityIdentifier("boltty.ask.usage")
    setAccessibilityLabel(String(localized: "Plan limits and chat context"))
    NSLayoutConstraint.activate([diameterConstraint, widthConstraint])
    syncWidth()
    refreshHelp()
  }
  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var contentTintColor: NSColor? {
    didSet { if contentTintColor != oldValue { needsDisplay = true } }
  }

  func apply(_ usage: AgentUsage?, agent: AgentId?, awaiting: Bool = false) {
    guard self.usage != usage || self.agent != agent || awaitsReading != awaiting else { return }
    self.usage = usage
    self.agent = agent
    awaitsReading = awaiting
    syncMotion()
    syncWidth()
    refreshHelp()
  }
  private var limit: LimitRing? { hasReading && !showsContext ? LimitRing(left: shownPercent) : nil }
  private func syncMotion() {
    motion.set(limit?.share ?? Double(shownPercent) / 100)
    needsDisplay = true
  }
  func apply(context: AgentContextUsage?, canCompact: Bool, cacheIsCold: Bool = false) {
    guard self.context != context || self.canCompact != canCompact || self.cacheIsCold != cacheIsCold
    else { return }
    self.context = context
    self.canCompact = canCompact
    self.cacheIsCold = cacheIsCold
    syncMotion()
    syncWidth()
    refreshHelp()
  }
  private func refreshHelp() {
    toolTip = PlanUsageRingReading.detail(
      usage: usage, agent: agent, context: context, chatIsOpen: chatIsOpen, isReading: awaitsReading)
      + (cacheIsCold && offersCompactForTesting
        ? String(localized: "\n\nThe cache has expired: compacting makes the next message cheaper")
        : "")
    setAccessibilityValue(showsContext
      ? String(localized: "Chat context: \(shownPercent)% left") : titleForTesting)
    if PaletteHelpPresenter.shared.isPinned(for: self) { showLimits() }
  }
  @objc private func showLimits() {
    let offers = offersCompactForTesting
    PaletteHelpPresenter.shared.show(
      for: self, text: detailForTesting, pinned: true,
      actionTitle: offers ? String(localized: "Compact Chat") : nil,
      action: offers ? { [weak self] in
        guard let self, self.offersCompactForTesting else { return }
        self.onCompact?()
      } : nil)
  }
  func compactForTesting() {
    guard offersCompactForTesting else { return }
    onCompact?()
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    motion.attach(to: window)
  }

  override func draw(_ dirtyRect: NSRect) {
    let stroke = ringOuterDiameter * AgentPaletteMetrics.planRingStrokeRatio
    let diameter = ringOuterDiameter - stroke
    let center = NSPoint(x: bounds.midX, y: bounds.midY)
    let ink = limit?.ink ?? (isNearlySpent ? .left(Double(shownPercent) / 100) : nil)
    SegmentedUsageMeter.drawRing(
      center: center, radius: diameter / 2, stroke: stroke, flipped: isFlipped,
      share: motion.shown,
      fill: ink?.fill ?? contentTintColor ?? AgentPaletteMetrics.planRingInk,
      track: PaletteInk.track)
    guard isNearlySpent, let ink, NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor else { return }
    let dot = stroke * 1.8
    ink.fill.setFill()
    NSBezierPath(ovalIn: NSRect(x: center.x - dot / 2, y: center.y - dot / 2, width: dot, height: dot)).fill()
  }
}
