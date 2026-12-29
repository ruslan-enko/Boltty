import AppKit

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

final class HistoryAutomationRowView: HistoryPressRow {
  private typealias H = HistoryListMetrics
  private static let offWords: CGFloat = 0.6
  private static let offFigure: CGFloat = 0.45

  var onTick: ((Bool) -> Void)?
  var onAct: ((AutomationListRow.Press) -> Void)?
  var onContextMenu: ((NSEvent) -> Void)?

  private(set) var row: AutomationListRow
  private(set) var isTicked = false
  private let face: ChatRingFaceView
  private let name = historyLabel("", size: AgentPaletteMetrics.typeSecondary, weight: .medium)
  private let says = historyLabel("", size: AgentPaletteMetrics.typeMeta, colour: PaletteInk.secondary)
  private let figure = RowFigureView()
  private let box = HistoryTickBox()
  private let strike = HistoryStrike()
  private let button = GlassPillLabelButton(frame: .zero)

  init(row: AutomationListRow, isTicked: Bool) {
    self.row = row
    self.isTicked = isTicked
    face = ChatRingFaceView(build: .now, identity: row.id)
    super.init(corner: H.cardCorner)
    for label in [name, says] {
      label.wantsLayer = true
      label.setAccessibilityElement(false)
    }
    [face, name, strike, says, figure, button, box].forEach(pill.addSubview)
    box.onTick = { [weak self] in self?.onTick?($0) }
    button.cornerRadius = nil
    button.target = self
    button.action = #selector(act)
    setAccessibilityIdentifier("boltty.ask.automation.\(row.id.uuidString)")
    draw(animated: false)
  }

  func apply(row newRow: AutomationListRow, isTicked ticked: Bool) {
    guard newRow != row || ticked != isTicked else { return }
    (row, isTicked) = (newRow, ticked)
    draw(animated: window != nil)
  }

  func flip() {
    if box.isHidden { NSSound.beep() } else { box.tick() }
  }

  func tick() {
    face.tick()
    figure.tick()
  }

  @objc private func act() {
    if let press = row.press { onAct?(press) }
  }

  private func draw(animated: Bool) {
    let isOff = row.isPaused && row.ring == nil
    let back = isTicked ? row.next : nil
    face.show(isTicked ? nil : row.ring, agent: row.agent, isFaint: isOff, animated: animated)
    say(row.name, in: name, animated: animated)
    say(back.map { AutomationWords.back($0) } ?? row.says, in: says, animated: animated)
    fade(name, to: isOff || isTicked ? Self.offWords : 1, animated: animated)
    strike.draw(isTicked, animated: animated)
    figure.show(isTicked ? RowFigure("") : row.figure, animated: animated)
    fade(figure, to: isOff ? Self.offFigure : 1, animated: animated)
    box.isHidden = row.isPaused
    box.setTicked(isTicked, animated: animated)
    box.name(for: row.name)
    button.isHidden = row.press == nil || isTicked
    switch row.press {
    case .start: button.title = AutomationWords.start
    case .resume: button.title = AutomationWords.resume
    case .chooseFolder: button.title = String(localized: "Choose Folder…")
    case nil: break
    }
    setAccessibilityLabel([row.name, says.stringValue, isTicked ? "" : row.figure.spoken()].filter { !$0.isEmpty }.joined(separator: ", "))
    var actions: [NSAccessibilityCustomAction] = []
    if !button.isHidden {
      actions.append(NSAccessibilityCustomAction(name: button.title) { [weak self] in
        self?.act()
        return true
      })
    }
    if !box.isHidden { actions.append(box.accessibilityAction) }
    setAccessibilityCustomActions(actions)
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
    var right = size.width - H.cardPaddingX
    if !box.isHidden { right = box.place(in: size, before: right) }
    if !button.isHidden {
      let wide = button.intrinsicContentSize
      button.frame = NSRect(
        x: right - wide.width, y: ((size.height - wide.height) / 2).rounded(), width: wide.width, height: wide.height)
      right = button.frame.minX - H.figureGap
    }
    let wide = figure.width
    figure.frame = NSRect(x: right - wide, y: 0, width: wide, height: size.height)
    if wide > 0 { right -= wide + H.figureGap }
    let width = right - H.ringTextLeading
    let title = ceil(name.intrinsicContentSize.height)
    let words = says.stringValue.isEmpty ? 0 : ceil(says.intrinsicContentSize.height)
    let top = (size.height - title - words) / 2
    place(name, x: H.ringTextLeading, width: width, y: top)
    place(says, x: H.ringTextLeading, width: width, y: top + title)
    strike.lie(on: name)
  }

  override func rightMouseDown(with event: NSEvent) { onContextMenu?(event) }
}

final class HistorySuggestionRowView: HistoryPressRow {
  private typealias H = HistoryListMetrics
  static let addTitle = String(localized: "todo.add", defaultValue: "Add", comment: "Button that adds a to-do; also the hint after its typed words, where Return adds it")

  private let icon = NSImageView()
  private let name: NSTextField
  private let says: NSTextField
  private let add = GlassPillLabelButton(frame: .zero)

  init(_ suggestion: AutomationSuggestion) {
    name = historyLabel(suggestion.name, size: AgentPaletteMetrics.typeSecondary, weight: .medium)
    says = historyLabel(suggestion.says, size: AgentPaletteMetrics.typeMeta, colour: PaletteInk.secondary)
    super.init(corner: H.suggestionCorner)
    icon.image = suggestion.icon.image(size: H.suggestionIcon)
    icon.contentTintColor = PaletteInk.secondary
    icon.imageScaling = .scaleNone
    for part in [icon, name, says] { part.setAccessibilityElement(false) }
    add.title = Self.addTitle
    add.cornerRadius = nil
    add.target = self
    add.action = #selector(pressAdd)
    add.setAccessibilityElement(false)
    [icon, name, says, add].forEach(pill.addSubview)
    setAccessibilityIdentifier("boltty.ask.suggestion.\(suggestion.id)")
    setAccessibilityLabel(String(
      localized: "todo.add.named", defaultValue: "Add \(suggestion.name)", comment: "VoiceOver: a ready-made to-do; a press opens it to be added"))
    setAccessibilityHelp(suggestion.says)
  }

  @objc private func pressAdd() { onPress?() }

  override func layout() {
    super.layout()
    let size = pill.bounds.size
    icon.frame = NSRect(x: H.suggestionIconInset, y: 0, width: H.suggestionIcon, height: size.height)
    let wide = add.intrinsicContentSize
    add.frame = NSRect(
      x: size.width - H.cardPaddingX - wide.width, y: ((size.height - wide.height) / 2).rounded(),
      width: wide.width, height: wide.height)
    let leading = icon.frame.maxX + H.suggestionIconInset
    let width = add.frame.minX - H.figureGap - leading
    let title = ceil(name.intrinsicContentSize.height), words = ceil(says.intrinsicContentSize.height)
    let top = (size.height - title - words) / 2
    place(name, x: leading, width: width, y: top)
    place(says, x: leading, width: width, y: top + title)
  }
}

final class HistorySuggestionsPage: NSView, FillsResultsViewport {
  private typealias H = HistoryListMetrics
  let ids: [String]
  let rows: [HistorySuggestionRowView]
  private let title: NSTextField

  var words: String { title.stringValue }

  static func title(hasToDos: Bool) -> String {
    hasToDos
      ? String(localized: "todo.empty.next", defaultValue: "Nothing up next",
               comment: "Title of the empty Up Next page while to-dos stand on Active")
      : String(localized: "todo.empty", defaultValue: "Nothing to do yet",
               comment: "Title of the Up Next page while there is no to-do, over ready-made ones")
  }

  override var isFlipped: Bool { true }

  init(_ suggestions: [AutomationSuggestion], title words: String) {
    title = historyLabel(words, size: AgentPaletteMetrics.typePrimary, weight: .medium)
    ids = suggestions.map(\.id)
    rows = suggestions.map(HistorySuggestionRowView.init)
    super.init(frame: .zero)
    let hug = heightAnchor.constraint(equalToConstant: 0)
    hug.priority = .defaultLow
    NSLayoutConstraint.activate([heightAnchor.constraint(greaterThanOrEqualToConstant: contentHeight), hug])
    title.alignment = .center
    ([title] + rows).forEach(addSubview)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private var titleHeight: CGFloat { ceil(title.intrinsicContentSize.height) }
  private var contentHeight: CGFloat {
    titleHeight + H.suggestionsGap + CGFloat(rows.count) * H.suggestionRowHeight
  }

  override func layout() {
    super.layout()
    var y = max(0, ((bounds.height - contentHeight) / 2).rounded())
    title.frame = NSRect(x: 0, y: y, width: bounds.width, height: titleHeight)
    y += titleHeight + H.suggestionsGap
    for row in rows {
      row.frame = NSRect(x: 0, y: y, width: bounds.width, height: H.suggestionRowHeight)
      y += H.suggestionRowHeight
    }
  }
}
