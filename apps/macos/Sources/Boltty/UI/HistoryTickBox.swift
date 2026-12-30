import AppKit

@MainActor
final class HistoryTickBox: NSView {
  static let side: CGFloat = 22
  static let reach: CGFloat = 7
  static var frameSide: CGFloat { side + 2 * reach }
  private static let corner: CGFloat = 7
  private static let iconSide: CGFloat = 16
  private static let goneScale: CGFloat = 0.4

  var onTick: ((Bool) -> Void)?
  private(set) var isTicked = false
  private let ground = NSView()
  private let check = NSImageView()
  private var isHovered = false { didSet { if isHovered != oldValue { paint(animated: true) } } }
  private var isPressed = false
  private var trackingArea: NSTrackingArea?

  override var isFlipped: Bool { true }

  init() {
    super.init(frame: NSRect(x: 0, y: 0, width: Self.frameSide, height: Self.frameSide))
    wantsLayer = true
    ground.wantsLayer = true
    addSubview(ground)
    check.wantsLayer = true
    check.image = BolttyIcon.solidCheck.image(size: Self.iconSide)
    check.contentTintColor = RingInk.done.onFill
    check.imageScaling = .scaleNone
    check.alphaValue = 0
    check.setAccessibilityElement(false)
    addSubview(check)
    setAccessibilityElement(true)
    setAccessibilityRole(.checkBox)
    setAccessibilityValue(0)
    paint(animated: false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func setTicked(_ ticked: Bool, animated: Bool) {
    guard ticked != isTicked else { return }
    isTicked = ticked
    setAccessibilityValue(ticked ? 1 : 0)
    paint(animated: animated)
    let scale = ticked ? 1 : Self.goneScale
    guard animated, !MotionPreferences.reduceMotion, let layer = check.layer else {
      check.alphaValue = ticked ? 1 : 0
      check.layer?.transform = Motion.centredScale(scale, size: CGSize(width: Self.side, height: Self.side))
      return
    }
    MotionPreferences.springScale(layer, to: scale)
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Motion.scaled(Motion.quick)
      check.animator().alphaValue = ticked ? 1 : 0
    }
  }

  func place(in row: NSSize, before right: CGFloat) -> CGFloat {
    let side = Self.frameSide
    frame = NSRect(
      x: right - Self.side - Self.reach, y: ((row.height - side) / 2).rounded(), width: side, height: side)
    return right - Self.side - HistoryListMetrics.tickGap
  }

  func name(for title: String) {
    setAccessibilityLabel(
      String(localized: "todo.tick", defaultValue: "Tick off \(title)", comment: "VoiceOver: the box that marks a to-do or chat as done"))
  }

  var accessibilityAction: NSAccessibilityCustomAction {
    NSAccessibilityCustomAction(name: accessibilityLabel() ?? "") { [weak self] in
      self?.tick()
      return self != nil
    }
  }

  func tick() {
    setTicked(!isTicked, animated: true)
    onTick?(isTicked)
  }

  private func paint(animated: Bool) {
    let fill = isTicked ? RingInk.done.fill : isHovered ? PaletteInk.selectedFill : PaletteInk.fill
    guard let layer = ground.layer else { return }
    let from = layer.presentation()?.backgroundColor ?? layer.backgroundColor
    layer.paint(fill)
    guard animated, !MotionPreferences.reduceMotion else { return }
    let fade = CABasicAnimation(keyPath: "backgroundColor")
    fade.fromValue = from
    fade.toValue = layer.backgroundColor
    fade.duration = Motion.scaled(Motion.quick)
    layer.add(fade, forKey: "fill")
  }

  override func layout() {
    super.layout()
    let box = bounds.insetBy(dx: Self.reach, dy: Self.reach)
    if ground.frame != box { ground.frame = box }
    ground.layer?.applyPaletteCorner(radius: Self.corner)
    guard check.frame != box else { return }
    check.frame = box
    check.layer?.transform = Motion.centredScale(isTicked ? 1 : Self.goneScale, size: box.size)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea { removeTrackingArea(trackingArea) }
    let area = NSTrackingArea(
      rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self)
    addTrackingArea(area)
    trackingArea = area
  }

  override func mouseEntered(with event: NSEvent) { isHovered = !isOutOfSight }
  override func mouseExited(with event: NSEvent) { isHovered = false }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

  private func press(_ pressed: Bool) {
    guard pressed != isPressed, let layer = ground.layer else { return }
    isPressed = pressed
    MotionPreferences.springScale(layer, to: pressed ? AgentPaletteMetrics.controlPressedScale : 1)
  }

  override func mouseDown(with event: NSEvent) { press(true) }

  override func mouseDragged(with event: NSEvent) {
    press(bounds.contains(convert(event.locationInWindow, from: nil)))
  }

  override func mouseUp(with event: NSEvent) {
    press(false)
    if bounds.contains(convert(event.locationInWindow, from: nil)) { tick() }
  }

  override func accessibilityPerformPress() -> Bool {
    tick()
    return true
  }
}

extension HistoryTickBox: KeyStopping {
  var keyStops: [KeyStop] { [KeyStop(self)] }
}

@MainActor
final class HistoryStrike: NSView {
  private static let thickness: CGFloat = 1
  private let line = CALayer()
  private(set) var isDrawn = false
  private var width: CGFloat = 0

  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    line.paint(PaletteInk.secondary)
    layer?.addSublayer(line)
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func draw(_ drawn: Bool, animated: Bool) {
    guard drawn != isDrawn else { return }
    isDrawn = drawn
    place(animated: animated && !MotionPreferences.reduceMotion)
  }

  func lie(on label: NSTextField) {
    let words = label.alignmentRect(forFrame: label.frame)
    if frame != words { frame = words }
    width = min(ceil(label.attributedStringValue.size().width), words.width)
    let font = label.font ?? appFont(size: AgentPaletteMetrics.typeSecondary)
    middle = AgentPaletteMetrics.onPixelGrid(font.ascender - font.xHeight / 2)
    place(animated: false)
  }
  private var middle: CGFloat = 0

  private func place(animated: Bool) {
    let next = CGRect(
      x: 0, y: middle - Self.thickness / 2, width: isDrawn ? width : 0, height: Self.thickness)
    guard line.frame != next else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(!animated)
    CATransaction.setAnimationDuration(Motion.scaled(Motion.standard))
    CATransaction.setAnimationTimingFunction(Motion.standardCurve)
    line.frame = next
    CATransaction.commit()
  }
}
