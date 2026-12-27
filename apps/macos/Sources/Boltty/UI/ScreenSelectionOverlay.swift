import AppKit

final class ScreenSelectionOverlay: NSView {
  enum Handle: CaseIterable {
    case minXminY, midXminY, maxXminY, maxXmidY, maxXmaxY, midXmaxY, minXmaxY, minXmidY

    func point(on rect: CGRect) -> CGPoint {
      switch self {
      case .minXminY: CGPoint(x: rect.minX, y: rect.minY)
      case .midXminY: CGPoint(x: rect.midX, y: rect.minY)
      case .maxXminY: CGPoint(x: rect.maxX, y: rect.minY)
      case .maxXmidY: CGPoint(x: rect.maxX, y: rect.midY)
      case .maxXmaxY: CGPoint(x: rect.maxX, y: rect.maxY)
      case .midXmaxY: CGPoint(x: rect.midX, y: rect.maxY)
      case .minXmaxY: CGPoint(x: rect.minX, y: rect.maxY)
      case .minXmidY: CGPoint(x: rect.minX, y: rect.midY)
      }
    }

    var isCorner: Bool {
      switch self {
      case .minXminY, .maxXminY, .maxXmaxY, .minXmaxY: true
      case .midXminY, .maxXmidY, .midXmaxY, .minXmidY: false
      }
    }

    var resizePosition: NSCursor.FrameResizePosition {
      switch self {
      case .minXminY: .bottomLeft
      case .midXminY: .bottom
      case .maxXminY: .bottomRight
      case .maxXmidY: .right
      case .maxXmaxY: .topRight
      case .midXmaxY: .top
      case .minXmaxY: .topLeft
      case .minXmidY: .left
      }
    }

    func resizing(_ rect: CGRect, to point: CGPoint, minimum: CGFloat) -> CGRect {
      var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
      switch self {
      case .minXminY, .minXmidY, .minXmaxY: minX = min(point.x, maxX - minimum)
      case .maxXminY, .maxXmidY, .maxXmaxY: maxX = max(point.x, minX + minimum)
      case .midXminY, .midXmaxY: break
      }
      switch self {
      case .minXminY, .midXminY, .maxXminY: minY = min(point.y, maxY - minimum)
      case .minXmaxY, .midXmaxY, .maxXmaxY: maxY = max(point.y, minY + minimum)
      case .minXmidY, .maxXmidY: break
      }
      return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
  }

  var palette: [NSColor] = [] {
    didSet { if palette != oldValue { recolour() } }
  }
  var frozen: (image: CGImage, frame: CGRect)? {
    didSet { redrawFrozen() }
  }
  var selection: CGRect? {
    didSet { if selection != oldValue { redraw() } }
  }
  var showsHandles = false
  var isDimmed = false {
    didSet { if isDimmed != oldValue { redrawDim(arriving: isDimmed) } }
  }
  var outlines: [CGRect] = [] {
    didSet { if outlines != oldValue { redraw() } }
  }

  private let frozenView = OverlayLayerView()
  private let dimView = OverlayLayerView()
  private let dimLayer = CAShapeLayer()
  private let framesView = OverlayLayerView()
  private var frames: [ScreenSelectionFrame] = []

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    for view in [frozenView, dimView, framesView] {
      addSubview(view)
    }
    frozenView.layer?.contentsGravity = .resize
    frozenView.isHidden = true
    dimLayer.fillRule = .evenOdd
    dimLayer.fillColor = NSColor.black.withAlphaComponent(AgentPaletteMetrics.screenSelectionDim).cgColor
    dimLayer.opacity = 0
    dimView.layer?.addSublayer(dimLayer)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    for view in [dimView, framesView] where view.frame != bounds {
      view.frame = bounds
    }
    redrawDim(arriving: false)
  }

  func handle(at point: CGPoint) -> Handle? {
    guard showsHandles, let selection else { return nil }
    return Self.grips(on: selection).first { $0.area.contains(point) }?.handle
  }

  /// Where a region is taken hold of: along its four arcs, then along the edges between them.
  static func grips(on rect: CGRect) -> [(handle: Handle, area: CGRect)] {
    typealias M = AgentPaletteMetrics
    let arm = ScreenSelectionFrame.arm(on: rect.size), reach = M.screenSelectionHandleReach
    let edge = M.screenSelectionEdgeReach
    let corners = Handle.allCases.filter(\.isCorner).flatMap { handle -> [(handle: Handle, area: CGRect)] in
      let spot = handle.point(on: rect)
      let x = spot.x < rect.midX ? spot.x - reach : spot.x - arm
      let y = spot.y < rect.midY ? spot.y - reach : spot.y - arm
      return [
        (handle, CGRect(x: x, y: spot.y - reach, width: arm + reach, height: reach * 2)),
        (handle, CGRect(x: spot.x - reach, y: y, width: reach * 2, height: arm + reach)),
      ]
    }
    let along = rect.insetBy(dx: arm, dy: arm)
    let edges: [(handle: Handle, area: CGRect)] = [
      (.midXminY, CGRect(x: along.minX, y: rect.minY - edge, width: along.width, height: edge * 2)),
      (.midXmaxY, CGRect(x: along.minX, y: rect.maxY - edge, width: along.width, height: edge * 2)),
      (.minXmidY, CGRect(x: rect.minX - edge, y: along.minY, width: edge * 2, height: along.height)),
      (.maxXmidY, CGRect(x: rect.maxX - edge, y: along.minY, width: edge * 2, height: along.height)),
    ]
    return corners + edges
  }

  var drawnRectsForTesting: [CGRect] { outlines + (selection.map { [$0] } ?? []) }

  private func redrawFrozen() {
    frozenView.layer?.contents = frozen?.image
    frozenView.frame = frozen?.frame ?? .zero
    frozenView.isHidden = frozen == nil
  }

  private func redrawDim(arriving: Bool) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let path = CGMutablePath()
    path.addRect(bounds)
    if let selection {
      path.addPath(Self.roundedPath(selection))
    }
    dimLayer.frame = bounds
    dimLayer.path = path
    CATransaction.commit()
    let target: Float = isDimmed ? 1 : 0
    guard dimLayer.opacity != target else { return }
    if arriving, !MotionPreferences.reduceMotion {
      let fade = CABasicAnimation(keyPath: "opacity")
      fade.fromValue = dimLayer.presentation()?.opacity ?? dimLayer.opacity
      fade.toValue = target
      fade.duration = Motion.scaled(Motion.quick)
      dimLayer.add(fade, forKey: "fade")
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    dimLayer.opacity = target
    CATransaction.commit()
  }

  private func redraw() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    redrawDim(arriving: false)

    let rects = outlines + (selection.map { [$0] } ?? [])
    while frames.count > rects.count { frames.removeLast().removeFromSuperlayer() }
    while frames.count < rects.count {
      let frame = ScreenSelectionFrame()
      framesView.layer?.addSublayer(frame)
      frame.wear(palette, animated: false)
      frames.append(frame)
    }
    for (frame, rect) in zip(frames, rects) { frame.stand(around: rect) }
  }

  private func recolour() {
    for frame in frames { frame.wear(palette, animated: window?.isVisible == true) }
  }

  private static func roundedPath(_ rect: CGRect) -> CGPath {
    let corner = min(AgentPaletteMetrics.screenSelectionCornerRadius, rect.width / 2, rect.height / 2)
    return CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
  }
}

/// A region's four corners, each an arc in the colours of the agent that will answer: filled, not stroked
/// (AGENTS.md, Core Animation's wide lines), and just outside, so nothing selected is covered.
private final class ScreenSelectionFrame: CALayer {
  private typealias M = AgentPaletteMetrics
  private let shade = CAShapeLayer()
  private let light = CAGradientLayer()
  private let shape = CAShapeLayer()

  static func arm(on size: CGSize) -> CGFloat {
    min(AgentPaletteMetrics.screenSelectionArm, min(size.width, size.height) * 0.4)
  }

  override init() {
    super.init()
    shade.fillColor = .black
    shade.shadowOpacity = 0.35
    shade.shadowRadius = 2
    shade.shadowOffset = .zero
    light.startPoint = CGPoint(x: 0.5, y: 1)
    light.endPoint = CGPoint(x: 0.5, y: 0)
    light.mask = shape
    addSublayer(shade)
    addSublayer(light)
  }

  override init(layer: Any) { super.init(layer: layer) }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func stand(around rect: CGRect) {
    let line = M.screenSelectionLineWidth
    frame = rect.insetBy(dx: -line, dy: -line)
    for part in [shade, light, shape] { part.frame = bounds }
    let path = Self.arcs(on: bounds.insetBy(dx: line / 2, dy: line / 2), arm: Self.arm(on: rect.size))
      .copy(strokingWithWidth: line, lineCap: .round, lineJoin: .round, miterLimit: 1)
    shape.path = path
    shade.path = path
  }

  func wear(_ palette: [NSColor], animated: Bool) {
    let colours = OklabGradient.cgColors(palette.isEmpty ? [.white, .white] : palette)
    if animated, !MotionPreferences.reduceMotion, colours.count == light.colors?.count {
      let turn = CABasicAnimation(keyPath: "colors")
      turn.fromValue = (light.presentation() ?? light).colors
      turn.toValue = colours
      turn.duration = Motion.scaled(Motion.standard)
      light.add(turn, forKey: "colors")
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    light.colors = colours
    CATransaction.commit()
  }

  private static func arcs(on rect: CGRect, arm: CGFloat) -> CGPath {
    let radius = min(M.screenSelectionCornerRadius, arm)
    let path = CGMutablePath()
    for (x, across) in [(rect.minX, 1.0), (rect.maxX, -1.0)] {
      for (y, up) in [(rect.minY, 1.0), (rect.maxY, -1.0)] {
        let corner = CGPoint(x: x, y: y), end = CGPoint(x: x, y: y + up * arm)
        path.move(to: CGPoint(x: x + across * arm, y: y))
        path.addArc(tangent1End: corner, tangent2End: end, radius: radius)
        path.addLine(to: end)
      }
    }
    return path
  }
}

private final class OverlayLayerView: NSView {
  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class ScreenSelectionPointerHint: NSView {
  private let label = NSTextField(labelWithString: AgentPaletteMetrics.screenSelectionHintText)

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    PaletteHelpBackdrop.install(in: self)
    label.font = roundedAppFont(size: AgentPaletteMetrics.typeMeta)
    label.textColor = PaletteInk.primary
    label.isSelectable = false
    addSubview(label)
    setAccessibilityElement(false)
    alphaValue = 0
    isHidden = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  var isShowing: Bool { !isHidden }

  func setText(_ text: String) {
    if label.stringValue != text { label.stringValue = text }
  }

  func place(at pointer: NSPoint, in room: NSRect) {
    let text = label.intrinsicContentSize
    let size = NSSize(
      width: ceil(text.width) + AgentPaletteMetrics.helpHorizontalPadding * 2,
      height: ceil(text.height) + AgentPaletteMetrics.helpVerticalPadding * 2
    )
    let offset = AgentPaletteMetrics.screenSelectionHintOffset
    var origin = NSPoint(x: pointer.x + offset.width, y: pointer.y - offset.height - size.height)
    if origin.x + size.width > room.maxX { origin.x = pointer.x - offset.width - size.width }
    if origin.y < room.minY { origin.y = pointer.y + offset.width }
    let scale = window?.backingScaleFactor ?? 2
    origin.x = (origin.x * scale).rounded() / scale
    origin.y = (origin.y * scale).rounded() / scale
    frame = NSRect(origin: origin, size: size)
    label.frame = NSRect(
      x: AgentPaletteMetrics.helpHorizontalPadding,
      y: AgentPaletteMetrics.helpVerticalPadding,
      width: ceil(text.width),
      height: ceil(text.height)
    )
  }

  func show() {
    guard isHidden else { return }
    isHidden = false
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Motion.quick
      animator().alphaValue = 1
    }
  }

  func hide() {
    guard !isHidden else { return }
    alphaValue = 0
    isHidden = true
  }
}
