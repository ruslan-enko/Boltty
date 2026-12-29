import AppKit

final class GradientFillView: NSView {
  override func makeBackingLayer() -> CALayer { CAGradientLayer() }
  var gradientLayer: CAGradientLayer? { layer as? CAGradientLayer }
}

final class BolttyAISessionRowView: NSView {
  enum Style { case list, now }

  struct Beside: Equatable {
    var step: String?
    var snippet: String?
    var folder: String?
    var query: String?
    var figure: RowFigure?
    /// Its step says it all: no word stands at the end.
    var saysWhy = false
    var retries = false
    var ticked: Bool?
  }

  var onActivate: (() -> Void)?
  var onContextMenu: ((NSEvent) -> Void)?
  var onHover: (() -> Void)?
  var onRetry: (() -> Void)?
  var onTick: ((Bool) -> Void)?
  private(set) var isHighlightedRow = false

  private(set) var item: BolttyAISessionItem
  let style: Style

  func setHighlighted(_ highlighted: Bool, animated: Bool) {
    guard highlighted != isHighlightedRow else { return }
    isHighlightedRow = highlighted
    renderHighlight(animated: animated)
  }

  private typealias M = AgentPaletteMetrics
  private let background = GradientFillView()
  private let titleLabel = NSTextField(labelWithString: "")
  private let stateLabel = NSTextField(labelWithString: "")
  private let besideLabel = NSTextField(labelWithString: "")
  private let face: ChatRingFaceView
  private let titleMark = SearchMarkView()
  private let besideMark = SearchMarkView()
  private var figureView: RowFigureView?
  private var retryButton: GlassPillLabelButton?
  private var tickBox: HistoryTickBox?
  private var strike: HistoryStrike?
  private(set) var beside = Beside()
  private let region = NSView()
  private var shownRegionPath: String?
  private let clock = NSImageView()
  private var isHovered = false
  var hoverIsQuiet = false {
    didSet { if hoverIsQuiet != oldValue, isHovered { renderHighlight(animated: false) } }
  }
  private var trackingArea: NSTrackingArea?

  var ring: ChatRing? { face.ring }
  var liveFace: MascotNSView? { face.liveFace }

  nonisolated static func height(_ style: Style) -> CGFloat {
    style == .list ? AgentPaletteMetrics.resultsRowHeight : HistoryListMetrics.ringRowHeight
  }

  private var corner: CGFloat {
    style == .list ? M.resultsRowCornerRadius : HistoryListMetrics.cardCorner
  }

  init(item: BolttyAISessionItem, style: Style = .list) {
    self.item = item
    self.style = style
    face = ChatRingFaceView(build: style == .list ? .row : .now, identity: item.id)
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true

    background.wantsLayer = true
    if let gradient = background.gradientLayer {
      gradient.isGeometryFlipped = false
      gradient.startPoint = CGPoint(x: 0.5, y: 1)
      gradient.endPoint = CGPoint(x: 0.5, y: 0)
      gradient.locations = [0, 1]
    }
    addSubview(background)

    for mark in [titleMark, besideMark] { background.addSubview(mark) }
    for (label, size, weight) in [
      (titleLabel, M.resultsTitleFontSize, NSFont.Weight.regular),
      (besideLabel, M.typeMeta, .regular),
      (stateLabel, M.typeMeta, .regular),
    ] {
      label.font = appFont(size: size, weight: weight)
      label.lineBreakMode = .byTruncatingTail
      background.addSubview(label)
    }
    titleLabel.textColor = M.historyRowRestingInk
    besideLabel.textColor = PaletteInk.secondary
    besideLabel.setAccessibilityElement(false)
    stateLabel.setAccessibilityElement(false)
    background.addSubview(face)
    region.wantsLayer = true
    region.layer?.paint(PaletteInk.fill)
    region.layer?.contentsGravity = .resizeAspectFill
    region.layer?.masksToBounds = true
    region.isHidden = true
    region.setAccessibilityElement(false)
    background.addSubview(region)
    clock.image = BolttyIcon.clock.image(size: M.iconSide(M.typeMeta + 2))
    clock.contentTintColor = M.historyRowRestingInk
    clock.isHidden = true
    clock.imageScaling = .scaleNone
    clock.setAccessibilityElement(false)
    background.addSubview(clock)

    heightAnchor.constraint(equalToConstant: Self.height(style)).isActive = true

    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityIdentifier("boltty.ask.session.\(item.id.uuidString)")

    apply(item: item)
    renderHighlight(animated: false)
  }

  override func layout() {
    super.layout()
    let pill = NSRect(
      x: M.resultsRowHorizontalInset, y: M.resultsRowInset,
      width: max(0, bounds.width - M.resultsRowHorizontalInset * 2),
      height: max(0, bounds.height - M.resultsRowInset * 2)
    )
    if background.frame != pill { background.frame = pill }
    if style == .list { layoutLine(pill.size) } else { layoutNow(pill.size) }
    background.gradientLayer?.applyPaletteCorner(radius: corner)
  }

  private func place(_ label: NSTextField, x: CGFloat, width: CGFloat, middle: CGFloat) {
    let height = ceil(label.intrinsicContentSize.height)
    let frame = label.frame(forAlignmentRect: NSRect(
      x: x, y: (middle - height / 2).rounded(), width: max(0, width), height: height))
    if label.frame != frame { label.frame = frame }
  }

  private func layoutLine(_ pill: CGSize) {
    let middle = pill.height / 2
    let build = face.build.size
    let faceMiddle = M.resultsRowFaceInset + M.resultsMascotSize / 2
    face.frame = NSRect(
      x: faceMiddle - build.width / 2, y: middle - build.height / 2, width: build.width, height: build.height)

    var right = pill.width - M.historyRowWordsTrailing
    if item.askedRegionPath != nil || item.repeats {
      let side = M.resultsMascotSize
      let frame = NSRect(
        x: pill.width - M.resultsRowFaceInset - side, y: (middle - side / 2).rounded(), width: side, height: side)
      region.frame = frame
      clock.frame = frame
      region.layer?.applyPaletteCorner(radius: max(4, corner - M.resultsRowFaceInset))
      right = frame.minX - M.historyRowMarkGap
    }
    let gap = M.historyRowMarkGap
    if !stateLabel.isHidden {
      let width = PaletteChangeSummaryView.fullWidth(of: stateLabel)
      place(stateLabel, x: right - width, width: width, middle: middle)
      right -= width + gap
    }
    let leading = M.resultsRowFacedTextLeading
    let room = max(0, right - leading)
    let titleWidth = PaletteChangeSummaryView.fullWidth(of: titleLabel)
    defer { layoutMarks() }
    guard !besideLabel.isHidden else {
      return place(titleLabel, x: leading, width: room, middle: middle)
    }
    let besideWidth = PaletteChangeSummaryView.fullWidth(of: besideLabel)
    if beside.snippet != nil {
      let title = min(titleWidth, room)
      place(titleLabel, x: leading, width: title, middle: middle)
      let x = leading + title + gap
      place(besideLabel, x: x, width: max(0, right - x), middle: middle)
    } else {
      let shown = min(besideWidth, max(room - titleWidth - gap, (room * 0.4).rounded()))
      place(besideLabel, x: right - shown, width: shown, middle: middle)
      place(titleLabel, x: leading, width: room - shown - gap, middle: middle)
    }
  }

  private func layoutNow(_ pill: CGSize) {
    typealias H = HistoryListMetrics
    let middle = pill.height / 2
    let build = face.build
    face.frame = NSRect(
      x: H.ringColumnInset, y: (middle - build.size.height / 2).rounded(),
      width: build.size.width, height: build.size.height)
    let leading = H.ringTextLeading
    var right = pill.width - H.cardPaddingX
    defer { strike?.lie(on: titleLabel) }
    if let tickBox {
      let side = HistoryTickBox.frameSide
      tickBox.frame = NSRect(
        x: right - HistoryTickBox.side - HistoryTickBox.reach, y: ((pill.height - side) / 2).rounded(), width: side, height: side)
      right -= HistoryTickBox.side + H.tickGap
    }
    if let retryButton, !retryButton.isHidden {
      let size = retryButton.intrinsicContentSize
      retryButton.frame = NSRect(
        x: right - size.width, y: ((pill.height - size.height) / 2).rounded(), width: size.width, height: size.height)
      right = retryButton.frame.minX - H.figureGap
    }
    if let figureView {
      let width = figureView.width
      figureView.frame = NSRect(x: right - width, y: 0, width: width, height: pill.height)
      if width > 0 { right -= width + H.figureGap }
    }
    let width = max(0, right - leading)
    let title = ceil(titleLabel.intrinsicContentSize.height)
    guard !besideLabel.isHidden else {
      return place(titleLabel, x: leading, width: width, middle: middle)
    }
    let step = ceil(besideLabel.intrinsicContentSize.height)
    let top = middle + (title + step) / 2
    place(titleLabel, x: leading, width: width, middle: top - title / 2)
    place(besideLabel, x: leading, width: width, middle: top - title - step / 2)
  }

  private func layoutMarks() {
    titleMark.show(beside.query, in: titleLabel)
    besideMark.show(beside.snippet == nil ? nil : beside.query, in: besideLabel)
  }

  func apply(item newItem: BolttyAISessionItem) {
    precondition(newItem.id == item.id, "a row is bound to one conversation")
    item = newItem
    if titleLabel.stringValue != newItem.title {
      if window != nil, !MotionPreferences.reduceMotion, !titleLabel.stringValue.isEmpty {
        let fade = CATransition()
        fade.type = .fade
        fade.duration = Motion.standard
        titleLabel.layer?.add(fade, forKey: "name")
      }
      titleLabel.stringValue = newItem.title
    }
    let old = face.ring
    let ring = ChatRing.of(newItem)
    face.show(ring, agent: newItem.agent, group: newItem.members)
    if old?.tone != ring?.tone, window != nil { MotionPreferences.crossfade(stateLabel, over: Motion.standard) }
    titleLabel.font = titleFont
    syncState()
    syncTitleInk(animated: false)
    syncRegion()
    setAccessibilityLabel(accessibilityText)
    needsLayout = true
  }

  private var titleFont: NSFont {
    let weight: NSFont.Weight = item.hasUnread || style == .now || ring != nil ? .medium : .regular
    return appFont(size: M.resultsTitleFontSize, weight: weight)
  }

  private func syncState() {
    let ring = face.ring
    let words = beside.saysWhy ? "" : ring?.words() ?? beside.folder ?? ""
    stateLabel.isHidden = style == .now || words.isEmpty
    if stateLabel.stringValue != words {
      if stateLabel.stringValue.count != words.count { needsLayout = true }
      stateLabel.stringValue = words
    }
    stateLabel.textColor = ring == nil ? PaletteInk.tertiary : PaletteInk.primary
    stateLabel.font = ring == nil
      ? appFont(size: M.typeMeta) : appFont(size: M.typeSecondary, weight: .medium).withMonospacedDigits
  }

  func setBeside(_ next: Beside) {
    guard next != beside else { return }
    beside = next
    let words = next.snippet ?? next.step ?? ""
    if besideLabel.stringValue != words { besideLabel.stringValue = words }
    besideLabel.isHidden = words.isEmpty
    besideLabel.textColor = next.snippet == nil ? PaletteInk.secondary : PaletteInk.tertiary
    syncState()
    syncFigure(next.figure)
    syncRetry(next.retries)
    syncTick(next.ticked)
    setAccessibilityCustomActions(customActions)
    setAccessibilityLabel(accessibilityText)
    needsLayout = true
  }

  private func syncFigure(_ figure: RowFigure?) {
    guard let figure else {
      figureView?.removeFromSuperview()
      figureView = nil
      return
    }
    let view = figureView ?? {
      let made = RowFigureView()
      background.addSubview(made)
      figureView = made
      if window != nil { MotionPreferences.fadeIn(made, over: Motion.standard) }
      return made
    }()
    view.show(figure, animated: window != nil)
  }

  private func syncRetry(_ retries: Bool) {
    guard retries || retryButton != nil else { return }
    let button = retryButton ?? {
      let made = GlassPillLabelButton(frame: .zero)
      made.title = String(localized: "Retry")
      made.cornerRadius = nil
      made.target = self
      made.action = #selector(retry)
      background.addSubview(made)
      retryButton = made
      return made
    }()
    button.isHidden = !retries
  }

  private func syncTick(_ ticked: Bool?) {
    let moves = window != nil && tickBox != nil
    guard let ticked else {
      tickBox?.removeFromSuperview()
      tickBox = nil
      strike?.draw(false, animated: moves)
      return syncTitleInk(animated: moves)
    }
    let box = tickBox ?? {
      let made = HistoryTickBox()
      made.onTick = { [weak self] in self?.onTick?($0) }
      background.addSubview(made)
      tickBox = made
      return made
    }()
    box.setAccessibilityLabel(HistoryTickBox.name(item.title))
    box.setTicked(ticked, animated: moves)
    if ticked, strike == nil {
      let line = HistoryStrike()
      background.addSubview(line)
      line.lie(on: titleLabel)
      strike = line
    }
    strike?.draw(ticked, animated: moves)
    syncTitleInk(animated: moves)
  }

  func flipTick() -> Bool {
    guard let tickBox else { return false }
    tickBox.tick()
    return true
  }

  private var customActions: [NSAccessibilityCustomAction]? {
    var actions: [NSAccessibilityCustomAction] = []
    if beside.retries {
      actions.append(NSAccessibilityCustomAction(name: String(localized: "Retry")) { [weak self] in
        self?.onRetry?()
        return true
      })
    }
    if beside.ticked != nil {
      actions.append(NSAccessibilityCustomAction(name: HistoryTickBox.name(item.title)) { [weak self] in
        self?.flipTick() ?? false
      })
    }
    return actions.isEmpty ? nil : actions
  }

  @objc private func retry() { onRetry?() }

  func tick() {
    face.tick()
    if face.ring?.beat != nil { syncState() }
    figureView?.tick()
  }

  private func syncRegion() {
    let shows = style == .list
    clock.isHidden = !shows || !item.repeats || item.askedRegionPath != nil
    let path = shows ? item.askedRegionPath : nil
    guard path != shownRegionPath else { return }
    shownRegionPath = path
    region.isHidden = path == nil
    region.layer?.contents = nil
    needsLayout = true
    guard let path else { return }
    FileThumbnails.shared.thumbnail(
      of: URL(fileURLWithPath: path), side: M.resultsMascotSize,
      done: { [weak self] image in
        guard let self, self.shownRegionPath == path else { return }
        self.region.layer?.contents = image
      })
  }

  private var accessibilityText: String {
    let said = [item.title, beside.figure?.spoken() ?? ring?.words(), beside.snippet ?? beside.step ?? item.subtitle]
    return said.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
      + (item.repeats ? String(localized: ", repeats") : "")
      + (item.hasUnread ? String(localized: ", unread") : "")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea {
      removeTrackingArea(trackingArea)
    }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.activeInKeyWindow, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingArea = area
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    renderHighlight(animated: false)
  }

  // A row taken out from under the pointer never hears `mouseExited`.
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil { renderHighlight(animated: false) }
    guard window == nil, isHovered || isPressed else { return }
    isHovered = false
    setPressed(false)
    renderHighlight(animated: false)
  }

  override func viewDidHide() {
    super.viewDidHide()
    guard isHovered || isPressed else { return }
    isHovered = false
    setPressed(false)
    renderHighlight(animated: false)
  }

  func syncHover(pointerInWindow point: NSPoint?) {
    // `visibleRect` alone can reach past the row's own bounds (measured: a
    // 60pt row reported 200pt visible), so it is cut to them.
    let inside = point.map { point in
      !isHiddenOrHasHiddenAncestor
        && bounds.intersection(visibleRect).contains(convert(point, from: nil))
    } ?? false
    guard inside != isHovered else { return }
    isHovered = inside
    renderHighlight(animated: true)
  }

  var isHoveredForTesting: Bool { isHovered }

  var isCoveredAt: ((NSPoint) -> Bool)?

  override func mouseEntered(with event: NSEvent) {
    guard isCoveredAt?(event.locationInWindow) != true else { return }
    isHovered = true
    renderHighlight(animated: true)
    onHover?()
  }

  override func mouseMoved(with event: NSEvent) {
    let covered = isCoveredAt?(event.locationInWindow) == true
    if covered == isHovered {
      isHovered = !covered
      renderHighlight(animated: true)
      if !covered { onHover?() }
      return
    }
    if hoverIsQuiet, !covered { onHover?() }
  }

  override func mouseExited(with event: NSEvent) {
    isHovered = false
    renderHighlight(animated: true)
  }

  func setHoveredForTesting(_ hovered: Bool) {
    isHovered = hovered
    renderHighlight(animated: false)
  }

  override func mouseDown(with event: NSEvent) {
    if event.modifierFlags.contains(.control), onContextMenu != nil {
      isControlClick = true
      onContextMenu?(event)
      return
    }
    setPressed(true)
  }

  override func rightMouseDown(with event: NSEvent) {
    guard let onContextMenu else { return super.rightMouseDown(with: event) }
    onContextMenu(event)
  }

  override func mouseDragged(with event: NSEvent) {
    guard !isControlClick else { return }
    let local = convert(event.locationInWindow, from: nil)
    setPressed(bounds.contains(local))
  }

  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

  override func mouseUp(with event: NSEvent) {
    if isControlClick {
      isControlClick = false
      return
    }
    setPressed(false)
    let local = convert(event.locationInWindow, from: nil)
    if bounds.contains(local) {
      onActivate?()
    }
  }

  private var isControlClick = false

  private var isPressed = false

  private func setPressed(_ pressed: Bool) {
    guard pressed != isPressed, let layer = background.layer else { return }
    isPressed = pressed
    let scale: CGFloat = pressed ? AgentPaletteMetrics.rowPressedScale : 1
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    MotionPreferences.springScale(layer, to: scale)
    CATransaction.commit()
  }


  private func highlightColors() -> [CGColor] {
    func flat(_ fill: NSColor) -> [CGColor] {
      var color = fill.cgColor
      effectiveAppearance.performAsCurrentDrawingAppearance { color = fill.cgColor }
      return [color, color]
    }
    if isHighlightedRow {
      return flat(AgentPaletteMetrics.historyRowSelectedFill)
    }
    if isHovered, !hoverIsQuiet {
      return flat(AgentPaletteMetrics.historyRowHoverFill)
    }
    return [NSColor.clear.cgColor, NSColor.clear.cgColor]
  }

  private func syncTitleInk(animated: Bool) {
    let lit = isHighlightedRow || (isHovered && !hoverIsQuiet) || item.hasUnread
    let ink = beside.ticked == true ? PaletteInk.secondary : lit ? PaletteInk.primary : AgentPaletteMetrics.historyRowRestingInk
    guard titleLabel.textColor != ink else { return }
    if animated, window != nil, !MotionPreferences.reduceMotion {
      let fade = CATransition()
      fade.type = .fade
      fade.duration = AgentPaletteMetrics.hoverFadeDuration
      fade.timingFunction = Motion.standardCurve
      titleLabel.layer?.add(fade, forKey: "ink")
    }
    titleLabel.textColor = ink
  }

  private func renderHighlight(animated: Bool) {
    syncTitleInk(animated: animated)
    guard let layer = background.gradientLayer else { return }
    let colors = highlightColors()
    let previous = layer.colors as? [CGColor] ?? []
    let unchanged = previous.count == colors.count
      && zip(previous, colors).allSatisfy { $0 == $1 }
    guard !unchanged else { return }
    layer.colors = colors

    guard animated, !MotionPreferences.reduceMotion else { return }
    let fade = CABasicAnimation(keyPath: "colors")
    fade.fromValue = previous.isEmpty ? nil : previous
    fade.toValue = colors
    fade.duration = AgentPaletteMetrics.hoverFadeDuration
    fade.timingFunction = Motion.standardCurve
    fade.preferringHighFrameRate()
    layer.add(fade, forKey: "highlight")
  }

  var highlightFillAlphaForTesting: CGFloat {
    (background.gradientLayer?.colors as? [CGColor])?.first?.alpha ?? 0
  }

  var titleFontForTesting: NSFont {
    titleLabel.font ?? appFont(size: AgentPaletteMetrics.resultsTitleFontSize)
  }

}

final class SearchMarkView: NSView {
  private static let reach = CGSize(width: 2, height: 1)

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.paint(PaletteInk.selectedFill)
    isHidden = true
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ query: String?, in label: NSTextField) {
    let words = label.stringValue
    guard let query, !label.isHidden, let found = words.range(of: query, options: .caseInsensitive) else {
      isHidden = true
      return
    }
    let font = label.font ?? appFont(size: AgentPaletteMetrics.typeSecondary)
    func width(_ part: some StringProtocol) -> CGFloat { (String(part) as NSString).size(withAttributes: [.font: font]).width }
    let line = label.alignmentRect(forFrame: label.frame)
    let start = line.minX + width(words[..<found.lowerBound])
    let end = min(start + width(words[found]), line.maxX)
    isHidden = end - start < 4
    let height = ceil(font.ascender - font.descender)
    frame = NSRect(
      x: start - Self.reach.width, y: line.midY - height / 2 - Self.reach.height,
      width: end - start + 2 * Self.reach.width, height: height + 2 * Self.reach.height)
    layer?.applyPaletteCorner(radius: AgentPaletteMetrics.historySearchMarkCorner)
  }
}
