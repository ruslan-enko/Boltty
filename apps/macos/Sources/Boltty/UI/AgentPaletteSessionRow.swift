import AppKit

final class GradientFillView: NSView {
  override func makeBackingLayer() -> CALayer { CAGradientLayer() }
  var gradientLayer: CAGradientLayer? { layer as? CAGradientLayer }
}

final class BolttyAISessionRowView: NSView {
  var onActivate: (() -> Void)?
  var onContextMenu: ((NSEvent) -> Void)?
  var onHover: (() -> Void)?
  private(set) var isHighlightedRow = false

  private(set) var item: BolttyAISessionItem

  func setHighlighted(_ highlighted: Bool, animated: Bool) {
    guard highlighted != isHighlightedRow else { return }
    isHighlightedRow = highlighted
    renderHighlight(animated: animated)
  }

  private let background = GradientFillView()
  private let titleLabel = NSTextField(labelWithString: "")
  private let face = NSImageView()
  private(set) var showsFace = false
  private let region = NSView()
  private var shownRegionPath: String?
  private let clock = NSImageView()
  private let unreadDot = NSView()
  private let folderTag = NSView()
  private let folderLabel = NSTextField(labelWithString: "")
  private let stepSpinner = DeckSpinnerView()
  private var isHovered = false
  var hoverIsQuiet = false {
    didSet { if hoverIsQuiet != oldValue, isHovered { renderHighlight(animated: false) } }
  }
  private var trackingArea: NSTrackingArea?

  init(item: BolttyAISessionItem) {
    self.item = item
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true

    background.wantsLayer = true
    if let gradient = background.gradientLayer {
      gradient.cornerRadius = AgentPaletteMetrics.resultsRowCornerRadius
      gradient.isGeometryFlipped = false
      gradient.startPoint = CGPoint(x: 0.5, y: 1)
      gradient.endPoint = CGPoint(x: 0.5, y: 0)
      gradient.locations = [0, 1]
    }
    addSubview(background)

    titleLabel.font = roundedAppFont(
      size: AgentPaletteMetrics.resultsTitleFontSize, weight: .regular
    )
    titleLabel.textColor = AgentPaletteMetrics.historyRowRestingInk
    titleLabel.lineBreakMode = .byTruncatingTail


    background.addSubview(titleLabel)
    face.imageScaling = .scaleProportionallyUpOrDown
    face.isHidden = true
    face.setAccessibilityElement(false)
    background.addSubview(face)
    region.wantsLayer = true
    region.layer?.backgroundColor = PaletteInk.fill.cgColor
    region.layer?.contentsGravity = .resizeAspectFill
    region.layer?.masksToBounds = true
    region.isHidden = true
    region.setAccessibilityElement(false)
    background.addSubview(region)
    clock.image = BolttyIcon.clock.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.typeMeta + 2))
    clock.contentTintColor = AgentPaletteMetrics.historyRowRestingInk
    clock.isHidden = true
    clock.imageScaling = .scaleNone
    clock.setAccessibilityElement(false)
    background.addSubview(clock)
    unreadDot.wantsLayer = true
    unreadDot.layer?.backgroundColor = AgentPaletteMetrics.resultsUnreadDotFill.cgColor
    unreadDot.isHidden = true
    unreadDot.setAccessibilityElement(false)
    background.addSubview(unreadDot)
    folderTag.wantsLayer = true
    folderTag.isHidden = true
    folderTag.setAccessibilityElement(false)
    background.addSubview(folderTag)
    folderLabel.font = roundedAppFont(size: AgentPaletteMetrics.typeMeta, weight: .medium)
    folderLabel.textColor = PaletteInk.secondary
    folderLabel.lineBreakMode = .byTruncatingTail
    folderLabel.setAccessibilityElement(false)
    folderTag.addSubview(folderLabel)
    stepSpinner.isHidden = true
    folderTag.addSubview(stepSpinner)

    heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.resultsRowHeight).isActive = true

    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityIdentifier("boltty.ask.session.\(item.id.uuidString)")

    apply(item: item)
    syncUnread()
    renderHighlight(animated: false)
  }

  override func layout() {
    super.layout()
    layoutContent()
    background.gradientLayer?.applyPaletteCorner(
      radius: AgentPaletteMetrics.resultsRowCornerRadius
    )
    layoutShimmer()
  }

  private func layoutContent() {
    let pill = NSRect(
      x: AgentPaletteMetrics.resultsRowHorizontalInset,
      y: AgentPaletteMetrics.resultsRowInset,
      width: max(0, bounds.width - AgentPaletteMetrics.resultsRowHorizontalInset * 2),
      height: max(0, bounds.height - AgentPaletteMetrics.resultsRowInset * 2)
    )
    if background.frame != pill { background.frame = pill }

    let padding = AgentPaletteMetrics.resultsRowTextLeading
    let leading = showsFace ? AgentPaletteMetrics.resultsRowFacedTextLeading : padding
    let showsUnread = item.hasUnread
    let regionSide = AgentPaletteMetrics.resultsMascotSize
    let faceInset = AgentPaletteMetrics.resultsRowFaceInset
    let marked = item.askedRegionPath != nil || item.repeats
    let regionRoom = !marked ? 0
      : faceInset - AgentPaletteMetrics.resultsRowTextTrailing + regionSide + AgentPaletteMetrics.resultsUnreadDotGap
    if marked {
      let regionFrame = NSRect(
        x: pill.width - faceInset - regionSide,
        y: ((pill.height - regionSide) / 2).rounded(), width: regionSide, height: regionSide)
      if region.frame != regionFrame { region.frame = regionFrame }
      if clock.frame != regionFrame { clock.frame = regionFrame }
      region.layer?.applyPaletteCorner(radius: max(
        4, AgentPaletteMetrics.resultsRowCornerRadius - faceInset))
    }
    let trailing = AgentPaletteMetrics.resultsRowTextTrailing + regionRoom
      + (showsUnread || !folderTag.isHidden
        ? AgentPaletteMetrics.resultsUnreadDotDiameter + AgentPaletteMetrics.resultsUnreadDotGap
        : 0)
    let folderShown = !folderTag.isHidden
    let tag = AgentPaletteMetrics.self
    let iconSide = AgentPaletteMetrics.historyStepSpinnerSide
    let textWidth = folderShown ? ceil(folderLabel.intrinsicContentSize.width) + 4 : 0
    let folderWidth = folderShown
      ? min(iconSide + tag.historyFolderTagIconGap + textWidth,
            tag.historyStepMaxWidth, (pill.width * 0.4).rounded())
      : 0
    let folderRoom = folderShown ? folderWidth + tag.historyFolderTagGap : 0
    let width = max(0, pill.width - leading - trailing - folderRoom)
    if folderShown {
      let height = tag.historyFolderTagHeight
      let tagFrame = NSRect(
        x: pill.width - trailing - folderWidth, y: ((pill.height - height) / 2).rounded(),
        width: folderWidth, height: height)
      if folderTag.frame != tagFrame {
        folderTag.frame = tagFrame
        folderTag.layer?.applyPaletteCorner(radius: height / 2)
      }
      let iconFrame = NSRect(
        x: 0, y: ((height - iconSide) / 2).rounded(), width: iconSide, height: iconSide)
      if stepSpinner.frame != iconFrame { stepSpinner.frame = iconFrame }
      let labelHeight = ceil(folderLabel.intrinsicContentSize.height)
      let labelX = iconFrame.maxX + tag.historyFolderTagIconGap
      let labelFrame = NSRect(
        x: labelX, y: ((height - labelHeight) / 2).rounded(),
        width: max(0, folderWidth - labelX + 2), height: labelHeight)
      if folderLabel.frame != labelFrame { folderLabel.frame = labelFrame }
    }
    if showsFace {
      let side = AgentPaletteMetrics.resultsMascotSize
      let faceFrame = NSRect(
        x: AgentPaletteMetrics.resultsRowFaceInset, y: ((pill.height - side) / 2).rounded(),
        width: side, height: side
      )
      if face.frame != faceFrame { face.frame = faceFrame }
      if let liveFace, liveFace.frame != faceFrame { liveFace.frame = faceFrame }
    }
    let titleHeight = ceil(titleLabel.intrinsicContentSize.height)
    let bottom = ((pill.height - titleHeight) / 2).rounded()
    let titleFrame = titleLabel.frame(
      forAlignmentRect: NSRect(x: leading, y: bottom, width: width, height: titleHeight)
    )
    if titleLabel.frame != titleFrame { titleLabel.frame = titleFrame }
    if showsUnread {
      let side = AgentPaletteMetrics.resultsUnreadDotDiameter
      let dotFrame = NSRect(
        x: background.bounds.width - AgentPaletteMetrics.resultsRowTextTrailing - regionRoom - side,
        y: (bottom + titleHeight / 2 - side / 2).rounded(),
        width: side, height: side)
      if unreadDot.frame != dotFrame { unreadDot.frame = dotFrame }
      unreadDot.layer?.cornerRadius = side / 2
    }
  }

  func apply(item newItem: BolttyAISessionItem) {
    precondition(newItem.id == item.id, "a row is bound to one conversation")
    let agentChanged = newItem.agent != item.agent
    let unreadChanged = newItem.hasUnread != item.hasUnread
    item = newItem
    if showsFace, agentChanged {
      face.image = Self.faceImage(for: newItem.agent)
      liveFace?.apply(look: MascotLook.face(for: newItem.agent))
    }

    if titleLabel.stringValue != newItem.title {
      if window != nil, !MotionPreferences.reduceMotion {
        let fade = CATransition()
        fade.type = .fade
        fade.duration = Motion.standard
        titleLabel.layer?.add(fade, forKey: "name")
      }
      titleLabel.stringValue = newItem.title
    }
    setAccessibilityLabel(accessibilityText(for: newItem))
    if unreadChanged { syncUnread() }
    syncRegion()
    syncWorking()
  }

  /// What a working chat is doing, on Now, beside a turning arc.
  func setStep(_ step: String?) {
    let words = step ?? ""
    guard words != folderLabel.stringValue || folderTag.isHidden != (step == nil) else { return }
    folderLabel.stringValue = words
    folderLabel.font = roundedAppFont(size: AgentPaletteMetrics.typeMeta)
    stepSpinner.isHidden = step == nil
    folderTag.isHidden = step == nil
    needsLayout = true
  }


  private func syncRegion() {
    clock.isHidden = !item.repeats || item.askedRegionPath != nil
    guard item.askedRegionPath != shownRegionPath else { return }
    shownRegionPath = item.askedRegionPath
    region.isHidden = shownRegionPath == nil
    region.layer?.contents = nil
    needsLayout = true
    guard let path = shownRegionPath else { return }
    FileThumbnails.shared.thumbnail(
      of: URL(fileURLWithPath: path), side: AgentPaletteMetrics.resultsMascotSize,
      done: { [weak self] image in
        guard let self, self.shownRegionPath == path else { return }
        self.region.layer?.contents = image
      })
  }


  private func accessibilityText(for item: BolttyAISessionItem) -> String {
    "\(item.title), \(item.subtitle)"
      + (item.repeats ? String(localized: ", repeats") : "")
      + (item.hasUnread ? String(localized: ", unread") : "")
  }

  private func syncUnread() {
    titleLabel.font = roundedAppFont(
      size: AgentPaletteMetrics.resultsTitleFontSize,
      weight: item.hasUnread ? .semibold : .regular
    )
    unreadDot.isHidden = !item.hasUnread
    syncTitleInk(animated: false)
    setAccessibilityLabel(accessibilityText(for: item))
    needsLayout = true
  }

  private let shimmer = ShimmerBand()
  private var shimmerCut: (text: String, size: NSSize)?
  private var shimmerPaint: (agent: AgentId, still: Bool)?
  private(set) var isShowingWorking = false

  private func syncWorking() {
    let working = item.state == .running
    guard working != isShowingWorking else {
      if working { needsLayout = true }
      return
    }
    isShowingWorking = working
    if working {
      if shimmer.superlayer == nil, let host = background.layer { host.addSublayer(shimmer) }
      shimmer.isHidden = false
      needsLayout = true
    } else {
      shimmer.isHidden = true
      shimmer.stopSweep()
    }
    syncLiveFace()
  }

  private(set) var liveFace: MascotNSView?
  private var liveFaceToken = 0
  private static let faceSettleDuration = 0.3

  private func syncLiveFace() {
    let live = isShowingWorking && showsFace && !MotionPreferences.reduceMotion
    guard live || liveFace != nil else { return }
    liveFaceToken += 1
    let token = liveFaceToken
    if live {
      let view = liveFace ?? makeLiveFace()
      view.emotion = .thinking
      view.transition(toAwake: 1, over: window == nil ? 0 : Self.faceSettleDuration)
      DispatchQueue.main.asyncAfter(deadline: .now() + Motion.scaled(0.06)) { [weak self] in
        guard let self, self.liveFaceToken == token else { return }
        self.face.isHidden = true
      }
    } else if window != nil, showsFace, let view = liveFace {
      view.emotion = .curious
      view.transition(toAwake: 0, over: Self.faceSettleDuration) { [weak self] in
        self?.dropLiveFace(token)
      }
      DispatchQueue.main.asyncAfter(
        deadline: .now() + Motion.scaled(Self.faceSettleDuration * 2 + 0.2)
      ) { [weak self] in self?.dropLiveFace(token) }
    } else {
      dropLiveFace(token)
    }
  }

  private func makeLiveFace() -> MascotNSView {
    let view = MascotNSView(conversationID: item.id, look: MascotLook.face(for: item.agent))
    view.setAccessibilityElement(false)
    view.restAsPicture(of: MascotSnapshotCache.identity)
    background.addSubview(view, positioned: .above, relativeTo: face)
    liveFace = view
    needsLayout = true
    return view
  }

  private func dropLiveFace(_ token: Int) {
    guard token == liveFaceToken, let view = liveFace else { return }
    face.isHidden = !showsFace
    view.leaveClock()
    view.removeFromSuperview()
    liveFace = nil
  }

  private func layoutShimmer() {
    guard isShowingWorking else { return }
    let frame = titleLabel.frame
    let words = min(frame.width, ceil(titleLabel.attributedStringValue.size().width) + 4)
    let still = MotionPreferences.reduceMotion
    if shimmerPaint?.agent != item.agent || shimmerPaint?.still != still {
      shimmerPaint = (item.agent, still)
      shimmer.paint(MascotPalette.face(for: item.agent).arrivalLight, still: still)
    }
    let travel = shimmer.lay(in: frame, wordsWidth: words, still: still)
    cutShimmerWords()
    if still {
      shimmer.stopSweep()
    } else if window != nil {
      shimmer.sweep(across: travel, phase: shimmerPhase())
    }
  }

  private func cutShimmerWords() {
    let size = titleLabel.bounds.size
    let text = titleLabel.stringValue
    guard size.width > 0, size.height > 0,
          shimmerCut?.text != text || shimmerCut?.size != size,
          let rep = titleLabel.bitmapImageRepForCachingDisplay(in: titleLabel.bounds)
    else { return }
    let ink = titleLabel.textColor
    titleLabel.textColor = .white
    titleLabel.cacheDisplay(in: titleLabel.bounds, to: rep)
    titleLabel.textColor = ink
    shimmer.cut(rep.cgImage, scale: window?.backingScaleFactor ?? 2)
    shimmerCut = (text, size)
  }

  private func shimmerPhase() -> Double {
    Double(UInt(bitPattern: item.id.hashValue) % 1000) / 1000
  }

  func setShowsFace(_ shows: Bool) {
    guard shows != showsFace else { return }
    showsFace = shows
    face.isHidden = !shows
    if shows { face.image = Self.faceImage(for: item.agent) }
    syncLiveFace()
    needsLayout = true
  }

  private static func faceImage(for agent: AgentId) -> NSImage? {
    let side = AgentPaletteMetrics.resultsMascotSize
    guard let image = MascotSnapshotCache.image(
      MascotLook.face(for: agent), size: side, scale: AgentHistoryFaces.scale
    ) else { return nil }
    return NSImage(cgImage: image, size: NSSize(width: side, height: side))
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

  /// A row is kept while a history tab hides it, and a row taken out from
  /// under the pointer never hears `mouseExited` — so it would come back lit.
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil { renderHighlight(animated: false) }
    if window != nil, isShowingWorking { layoutShimmer() }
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
    let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    func flat(_ dark: NSColor) -> [CGColor] {
      let color = isDark
        ? dark
        : NSColor.black.withAlphaComponent(dark.alphaComponent * 0.6)
      return [color.cgColor, color.cgColor]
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
    let ink = lit ? PaletteInk.primary : AgentPaletteMetrics.historyRowRestingInk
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

  var showsUnreadDotForTesting: Bool { !unreadDot.isHidden }
  var titleFontForTesting: NSFont {
    titleLabel.font ?? roundedAppFont(size: AgentPaletteMetrics.resultsTitleFontSize)
  }

}
