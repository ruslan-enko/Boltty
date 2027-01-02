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

  var frozen: (image: CGImage, frame: CGRect)? {
    didSet { redrawFrozen() }
  }
  var selection: CGRect? {
    didSet { if selection != oldValue { redrawDim(arriving: false) } }
  }
  var showsHandles = false
  var isDimmed = false {
    didSet { if isDimmed != oldValue { redrawDim(arriving: isDimmed) } }
  }
  private let frozenView = OverlayLayerView()
  private let dimView = OverlayLayerView()
  private let dimLayer = CAShapeLayer()
  private var lit: CGRect?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    addSubview(frozenView)
    addSubview(dimView)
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
    if dimView.frame != bounds { dimView.frame = bounds }
    redrawDim(arriving: false)
  }

  func handle(at point: CGPoint) -> Handle? {
    guard showsHandles, let selection else { return nil }
    return Self.grips(on: selection).first { $0.area.contains(point) }?.handle
  }

  /// Where a region is taken hold of: by its four corners, then along the edges between them.
  static func grips(on rect: CGRect) -> [(handle: Handle, area: CGRect)] {
    typealias M = AgentPaletteMetrics
    let arm = min(M.screenSelectionArm, min(rect.width, rect.height) * 0.4), reach = M.screenSelectionHandleReach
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
    // Let go of, the region stays lit while the dim fades, or it would flash dark.
    if selection != nil || isDimmed { lit = selection }
    if let lit {
      path.addPath(Self.roundedPath(lit))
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

  private static func roundedPath(_ rect: CGRect) -> CGPath {
    let corner = min(AgentPaletteMetrics.screenSelectionCornerRadius, min(rect.width, rect.height) * 0.3)
    return CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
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
    label.font = appFont(size: AgentPaletteMetrics.typeMeta)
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
