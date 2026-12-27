import AppKit

/// A row or a tile of the Automations page: lit while chosen, giving a little under a press.
class HistoryPressRow: NSView {
  let pill: NSView = HistoryRowPill()
  var onPress: (() -> Void)?
  var onHover: (() -> Void)?
  var hoverIsQuiet = false
  var isCoveredAt: ((NSPoint) -> Bool)?
  private(set) var isChosen = false
  private let corner: CGFloat
  private let inset: CGFloat
  private let restingFill: NSColor
  private var trackingArea: NSTrackingArea?
  private var isPressed = false

  override var isFlipped: Bool { true }

  init(corner: CGFloat, inset: CGFloat = AgentPaletteMetrics.resultsRowHorizontalInset, restingFill: NSColor = .clear) {
    (self.corner, self.inset, self.restingFill) = (corner, inset, restingFill)
    super.init(frame: .zero)
    wantsLayer = true
    pill.wantsLayer = true
    pill.layer?.paint(restingFill)
    addSubview(pill)
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func setChosen(_ chosen: Bool, animated: Bool) {
    guard chosen != isChosen else { return }
    isChosen = chosen
    CATransaction.begin()
    CATransaction.setDisableActions(!animated || MotionPreferences.reduceMotion)
    CATransaction.setAnimationDuration(AgentPaletteMetrics.hoverFadeDuration)
    pill.layer?.paint(chosen ? AgentPaletteMetrics.historyRowSelectedFill : restingFill)
    CATransaction.commit()
  }

  override func layout() {
    super.layout()
    let frame = NSRect(x: inset, y: 0, width: max(0, bounds.width - inset * 2), height: bounds.height)
    if pill.frame != frame { pill.frame = frame }
    pill.layer?.applyPaletteCorner(radius: corner)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea { removeTrackingArea(trackingArea) }
    let area = NSTrackingArea(
      rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect], owner: self)
    addTrackingArea(area)
    trackingArea = area
  }

  override func mouseEntered(with event: NSEvent) { pointerCame(event) }
  override func mouseMoved(with event: NSEvent) {
    if !isChosen || hoverIsQuiet { pointerCame(event) }
  }

  private func pointerCame(_ event: NSEvent) {
    guard !isOutOfSight, isCoveredAt?(event.locationInWindow) != true else { return }
    onHover?()
  }

  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

  override func mouseDown(with event: NSEvent) { press(true) }

  override func mouseDragged(with event: NSEvent) {
    press(bounds.contains(convert(event.locationInWindow, from: nil)))
  }

  override func mouseUp(with event: NSEvent) {
    press(false)
    if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress?() }
  }

  private func press(_ pressed: Bool) {
    guard pressed != isPressed, let layer = pill.layer else { return }
    isPressed = pressed
    MotionPreferences.springScale(layer, to: pressed ? AgentPaletteMetrics.rowPressedScale : 1)
  }

  override func accessibilityPerformPress() -> Bool {
    onPress?()
    return true
  }

  func place(_ label: NSTextField, x: CGFloat, width: CGFloat, y: CGFloat) {
    let height = ceil(label.intrinsicContentSize.height)
    let frame = label.frame(forAlignmentRect: NSRect(x: x, y: y.rounded(), width: max(0, width), height: height))
    if label.frame != frame { label.frame = frame }
  }
}

private final class HistoryRowPill: NSView {
  override var isFlipped: Bool { true }
}

/// One automation: who runs it in its ring, what the last run said, the number that matters now,
/// and the switch that pauses it.
final class HistoryAutomationRowView: HistoryPressRow {
  private typealias H = HistoryListMetrics
  private static let offWords: CGFloat = 0.6
  private static let offFigure: CGFloat = 0.45

  var onToggle: ((Bool) -> Void)?
  var onContextMenu: ((NSEvent) -> Void)?

  private(set) var row: AutomationListRow
  private let face: ChatRingFaceView
  private let name = historyLabel("", size: AgentPaletteMetrics.typeSecondary, weight: .semibold)
  private let says = historyLabel("", size: AgentPaletteMetrics.typeMeta, colour: PaletteInk.secondary)
  private let figure = RowFigureView()
  private let toggle = HistorySwitch()

  init(row: AutomationListRow) {
    self.row = row
    face = ChatRingFaceView(build: .now, identity: row.id)
    super.init(corner: H.cardCorner)
    for label in [name, says] {
      label.wantsLayer = true
      label.setAccessibilityElement(false)
    }
    [face, name, says, figure, toggle].forEach(pill.addSubview)
    toggle.onFlip = { [weak self] isOn in self?.onToggle?(isOn) }
    setAccessibilityIdentifier("boltty.ask.automation.\(row.id.uuidString)")
    draw(animated: false)
  }

  func apply(row newRow: AutomationListRow) {
    guard newRow != row else { return }
    row = newRow
    draw(animated: window != nil)
  }

  /// Space on the chosen row, as a press on its switch.
  func flip() { toggle.flip() }

  func tick() {
    face.tick()
    figure.tick()
  }

  private func draw(animated: Bool) {
    let isOff = !row.isOn && row.ring == nil
    face.show(row.ring, agent: row.agent, isFaint: isOff, animated: animated)
    say(row.name, in: name, animated: animated)
    say(row.says, in: says, animated: animated)
    fade(name, to: isOff ? Self.offWords : 1, animated: animated)
    figure.show(row.figure, animated: animated)
    fade(figure, to: isOff ? Self.offFigure : 1, animated: animated)
    toggle.setOn(row.isOn, animated: animated)
    let flips = row.isOn
      ? String(localized: "history.automation.pause", defaultValue: "Pause \(row.name)", comment: "VoiceOver: the switch that pauses an automation")
      : String(localized: "history.automation.resume", defaultValue: "Resume \(row.name)", comment: "VoiceOver: the switch that resumes an automation")
    toggle.setAccessibilityLabel(flips)
    setAccessibilityLabel([row.name, row.says, row.figure.spoken()].filter { !$0.isEmpty }.joined(separator: ", "))
    setAccessibilityCustomActions([NSAccessibilityCustomAction(name: flips) { [weak self] in
      self?.flip()
      return true
    }])
    needsLayout = true
  }

  private func say(_ words: String, in label: NSTextField, animated: Bool) {
    guard label.stringValue != words else { return }
    if animated { MotionPreferences.crossfade(label, over: Motion.standard) }
    label.stringValue = words
  }

  private func fade(_ view: NSView, to alpha: CGFloat, animated: Bool) {
    guard view.alphaValue != alpha else { return }
    guard animated else { return view.alphaValue = alpha }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Motion.scaled(Motion.standard)
      view.animator().alphaValue = alpha
    }
  }

  override func layout() {
    super.layout()
    let size = pill.bounds.size, build = face.build.size
    face.frame = NSRect(
      x: H.ringColumnInset, y: ((size.height - build.height) / 2).rounded(), width: build.width, height: build.height)
    toggle.frame = NSRect(
      x: size.width - H.cardPaddingX - HistorySwitch.size.width,
      y: ((size.height - HistorySwitch.size.height) / 2).rounded(),
      width: HistorySwitch.size.width, height: HistorySwitch.size.height)
    let wide = figure.width, right = toggle.frame.minX - H.switchGap
    figure.frame = NSRect(x: right - wide, y: 0, width: wide, height: size.height)
    let width = right - wide - H.figureGap - H.ringTextLeading
    let title = ceil(name.intrinsicContentSize.height), words = ceil(says.intrinsicContentSize.height)
    let top = (size.height - title - words) / 2
    place(name, x: H.ringTextLeading, width: width, y: top)
    place(says, x: H.ringTextLeading, width: width, y: top + title)
  }

  override func rightMouseDown(with event: NSEvent) { onContextMenu?(event) }
}

/// A ready-made automation: a ring still empty and the plus that turns it on. A press opens the first
/// screen with its words and schedule, and only the send makes it repeat (`AgentPaletteController.startAutomation`).
final class HistorySuggestionTile: HistoryPressRow {
  private typealias H = HistoryListMetrics

  /// Large while they are the whole page, small under automations.
  struct Build: Equatable {
    let ring, line, icon, badge, top, nameGap, bottom: CGFloat

    static let large = Build(ring: 80, line: 6.5, icon: 34, badge: 28, top: 22, nameGap: 14, bottom: 20)
    static let small = Build(ring: 56, line: 5, icon: 24, badge: 23, top: 14, nameGap: 8, bottom: 14)

    var ringFoot: CGFloat { top + (ring * 66 / 56).rounded() }
  }

  private static let badgeIcon: CGFloat = 0.7
  private static let iconLift: CGFloat = 2

  let build: Build
  /// The most room a name takes in any tile, so every schedule stands on one line.
  var tallest: CGFloat = 0 { didSet { if tallest != oldValue { needsLayout = true } } }
  private var isNarrow = false { didSet { if isNarrow != oldValue { syncFonts() } } }
  private let ring: RingView
  private let icon = NSImageView()
  private let badge = NSView()
  private let plus = NSImageView()
  private let name: NSTextField
  private let when: NSTextField

  init(_ suggestion: AutomationSuggestion, build: Build) {
    self.build = build
    ring = RingView(line: build.line, gap: RingView.foot, isBare: true)
    let unbroken = suggestion.name.replacingOccurrences(of: "-", with: "\u{2011}")
    name = historyLabel(unbroken, size: AgentPaletteMetrics.typeSecondary, weight: .semibold)
    when = historyLabel(
      AutomationWords.chip(suggestion.schedule), size: AgentPaletteMetrics.typeMeta, colour: PaletteInk.secondary)
    super.init(corner: H.cardCorner, inset: 0, restingFill: PaletteInk.surface)
    ring.show(RingView.Look(tone: .idle, share: 0), animated: false)
    icon.image = suggestion.icon.image(size: build.icon)
    icon.contentTintColor = PaletteInk.primary
    badge.wantsLayer = true
    badge.layer?.paint(BolttyBrand.accent)
    plus.image = BolttyIcon.plus.heavyImage(size: (build.badge * Self.badgeIcon).rounded())
    plus.contentTintColor = .black
    badge.addSubview(plus)
    for label in [name, when] {
      label.alignment = .center
      label.setAccessibilityElement(false)
    }
    name.lineBreakMode = .byWordWrapping
    name.maximumNumberOfLines = 4
    for picture in [icon, plus] {
      picture.imageScaling = .scaleNone
      picture.setAccessibilityElement(false)
    }
    [ring, icon, badge, name, when].forEach(pill.addSubview)
    toolTip = suggestion.says
    setAccessibilityIdentifier("boltty.ask.suggestion.\(suggestion.id)")
    setAccessibilityLabel(String(localized: "history.suggestion.try", defaultValue: "Try \(suggestion.name)",
                                 comment: "VoiceOver: starts a ready-made automation from the chat list"))
    setAccessibilityHelp(suggestion.says)
  }

  private func syncFonts() {
    name.font = roundedAppFont(
      size: isNarrow ? AgentPaletteMetrics.typeMeta : AgentPaletteMetrics.typeSecondary, weight: .semibold)
    when.font = roundedAppFont(
      size: isNarrow ? AgentPaletteMetrics.typeFootnote : AgentPaletteMetrics.typeMeta)
  }

  func nameHeight(at width: CGFloat) -> CGFloat {
    isNarrow = width < H.suggestionNarrow
    let room = max(1, width - 2 * H.suggestionTilePadding)
    return ceil(name.sizeThatFits(NSSize(width: room, height: .greatestFiniteMagnitude)).height)
  }

  func height(name: CGFloat) -> CGFloat {
    build.ringFoot + build.nameGap + name + H.suggestionWhenGap + ceil(when.intrinsicContentSize.height) + build.bottom
  }

  override func layout() {
    super.layout()
    let size = pill.bounds.size, middle = size.width / 2
    ring.frame = NSRect(x: middle - build.ring / 2, y: build.top, width: build.ring, height: build.ring)
    icon.frame = NSRect(
      x: middle - build.icon / 2, y: ring.frame.midY - build.icon / 2 - Self.iconLift, width: build.icon, height: build.icon)
    badge.frame = NSRect(
      x: middle - build.badge / 2, y: build.ringFoot - build.badge, width: build.badge, height: build.badge)
    badge.layer?.applyPaletteCorner(radius: build.badge / 2)
    plus.frame = badge.bounds
    let nameTop = build.ringFoot + build.nameGap
    place(name, height: nameHeight(at: size.width), y: nameTop)
    place(when, height: ceil(when.intrinsicContentSize.height), y: nameTop + tallest + H.suggestionWhenGap)
  }

  private func place(_ label: NSTextField, height: CGFloat, y: CGFloat) {
    let inset = H.suggestionTilePadding
    label.frame = NSRect(x: inset, y: y.rounded(), width: max(0, pill.bounds.width - 2 * inset), height: height)
  }
}

/// The suggestions side by side: a third of the page each, half of it when two are left.
final class HistorySuggestionTiles: NSView {
  private static let columns = 3

  let ids: [String]
  let tiles: [HistorySuggestionTile]

  override var isFlipped: Bool { true }

  init(_ suggestions: [AutomationSuggestion], build: HistorySuggestionTile.Build) {
    ids = suggestions.map(\.id)
    tiles = suggestions.map { HistorySuggestionTile($0, build: build) }
    super.init(frame: .zero)
    tiles.forEach(addSubview)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private func tileWidth(in width: CGFloat) -> CGFloat {
    let columns = CGFloat(tiles.count == 1 ? Self.columns : tiles.count), gap = HistoryListMetrics.cardSpacing
    return max(0, (width - 2 * AgentPaletteMetrics.resultsRowHorizontalInset - gap * (columns - 1)) / columns)
  }

  private func nameHeight(at width: CGFloat) -> CGFloat {
    tiles.map { $0.nameHeight(at: width) }.max() ?? 0
  }

  func height(in width: CGFloat) -> CGFloat {
    tiles.first?.height(name: nameHeight(at: tileWidth(in: width))) ?? 0
  }

  override func layout() {
    super.layout()
    let width = tileWidth(in: bounds.width), gap = HistoryListMetrics.cardSpacing, name = nameHeight(at: width)
    let count = CGFloat(tiles.count), height = tiles.first?.height(name: name) ?? 0
    var x = (bounds.width - count * width - (count - 1) * gap) / 2
    for tile in tiles {
      tile.tallest = name
      tile.frame = NSRect(x: x, y: bounds.height - height, width: width, height: height)
      x += width + gap
    }
  }
}

/// The Automations page while nothing repeats: a title and the suggestions, in the middle of the page.
final class HistorySuggestionsPage: NSView, FillsResultsViewport {
  private typealias H = HistoryListMetrics
  let tiles: HistorySuggestionTiles
  private let title = historyLabel(
    String(localized: "history.automations.empty", defaultValue: "No automations yet",
           comment: "Title of the Automations page while there is no automation, over ready-made ones"),
    size: AgentPaletteMetrics.typePrimary, weight: .semibold)
  private lazy var least = heightAnchor.constraint(greaterThanOrEqualToConstant: 0)

  override var isFlipped: Bool { true }

  init(_ suggestions: [AutomationSuggestion]) {
    tiles = HistorySuggestionTiles(suggestions, build: .large)
    super.init(frame: .zero)
    let hug = heightAnchor.constraint(equalToConstant: 0)
    hug.priority = .defaultLow
    NSLayoutConstraint.activate([least, hug])
    title.alignment = .center
    [title, tiles].forEach(addSubview)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layout() {
    super.layout()
    let name = ceil(title.intrinsicContentSize.height), tall = tiles.height(in: bounds.width)
    let head = name + H.suggestionTilesGap
    if least.constant != head + tall { least.constant = head + tall }
    let top = max(0, ((bounds.height - head - tall) / 2).rounded())
    title.frame = NSRect(x: 0, y: top, width: bounds.width, height: name)
    tiles.frame = NSRect(x: 0, y: top + head, width: bounds.width, height: tall)
  }
}
