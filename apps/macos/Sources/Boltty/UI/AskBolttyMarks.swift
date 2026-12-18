import AppKit

@MainActor
final class AskBolttyMarks {
  static let edgeMargin: CGFloat = 8
  static let boardSide: CGFloat = 300
  static let boardInset: CGFloat = 12
  static let boardGap: CGFloat = 16
  static let hintsGap: CGFloat = 10

  private var panel: PassivePanel?
  private let root = AskBolttyMarksRootView()
  private let marker = AskBolttyPointerMark()
  private let drawing = AskBolttyDrawingLayer()
  private var board: NSView?
  private let boardDrawing = AskBolttyDrawingLayer()
  private let keyHints = PaletteKeyHints()
  private var wantedHints: [PaletteKeyHints.Hint] = []
  private var drawnCount = 0
  private var screenFrame: CGRect = .zero
  private var backingScale: CGFloat = 2
  private var agent: AgentId?

  var region: CGRect?

  var isVisible: Bool { panel?.isVisible == true }

  func wear(_ agent: AgentId?) {
    build()
    guard agent != self.agent else { return }
    self.agent = agent
    let colours = MascotLook.face(for: agent).palette.light(atLeast: AgentPaletteMetrics.screenSelectionLightness)
    drawing.colours = colours
    boardDrawing.colours = colours
    marker.colours = colours
  }

  func point(at location: CGPoint) {
    show(on: location)
    let tip = CGPoint(x: snap(location.x - screenFrame.minX), y: snap(location.y - screenFrame.minY))
    let wasShown = !marker.isHidden
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    marker.position = tip
    marker.isHidden = false
    CATransaction.commit()
    if !MotionPreferences.reduceMotion { wasShown ? marker.tap() : marker.arrive() }
    layoutHints()
  }

  func release() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    marker.removeAllAnimations()
    marker.isHidden = true
    CATransaction.commit()
    layoutHints()
    hideIfEmpty()
  }

  func draw(_ strokes: [AskBolttyStroke]) {
    if strokes.count < drawnCount { clearDrawings() }
    for stroke in strokes.dropFirst(drawnCount) {
      if let frame = stroke.frame {
        show(on: CGPoint(x: frame.midX, y: frame.midY))
        let space = frame.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
        drawing.draw(stroke.shape, in: space)
      } else {
        guard let board = showBoard() else { continue }
        boardDrawing.draw(stroke.shape, in: board.bounds.insetBy(dx: Self.boardInset, dy: Self.boardInset))
      }
    }
    drawnCount = strokes.count
    hideIfEmpty()
  }

  func setHints(_ hints: [PaletteKeyHints.Hint]) {
    wantedHints = hints
    layoutHints()
  }

  func clear() {
    wantedHints = []
    clearDrawings()
    release()
    panel?.orderOut(nil)
  }

  private func clearDrawings() {
    drawing.clear()
    boardDrawing.clear()
    drawnCount = 0
    board?.isHidden = true
  }

  private func hideIfEmpty() {
    guard drawnCount == 0, marker.isHidden, board?.isHidden != false else { return }
    panel?.orderOut(nil)
  }

  private func show(on location: CGPoint) {
    build()
    guard let panel else { return }
    let screen = NSScreen.screens.first { NSMouseInRect(location, $0.frame, false) }
      ?? region.flatMap { region in NSScreen.screens.first { $0.frame.intersects(region) } }
      ?? NSScreen.main
    if let screen { place(on: screen) }
    if !panel.isVisible { panel.orderFrontRegardless() }
  }

  private func showBoard() -> NSView? {
    if let board, !board.isHidden { return board }
    let anchor = region ?? NSScreen.main?.frame ?? .zero
    show(on: CGPoint(x: anchor.midX, y: anchor.midY))
    let host: NSView
    if let board {
      host = board
    } else {
      host = NSView()
      host.wantsLayer = true
      host.layer?.masksToBounds = false
      host.layer?.addSublayer(boardDrawing)
      root.addSubview(host)
      board = host
    }
    let side = Self.boardSide
    let space = CGRect(origin: .zero, size: screenFrame.size)
    let around = anchor.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
    var x = around.maxX + Self.boardGap
    if x + side > space.maxX - Self.edgeMargin { x = around.minX - Self.boardGap - side }
    let frame = CGRect(
      x: min(max(x, Self.edgeMargin), space.maxX - Self.edgeMargin - side),
      y: min(max(around.midY - side / 2, Self.edgeMargin), space.maxY - Self.edgeMargin - side),
      width: side, height: side)
    host.frame = CGRect(x: snap(frame.minX), y: snap(frame.minY), width: side, height: side)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    boardDrawing.frame = CGRect(origin: .zero, size: frame.size)
    CATransaction.commit()
    host.isHidden = false
    return host
  }

  private func layoutHints() {
    guard !wantedHints.isEmpty, !marker.isHidden, panel?.isVisible == true else {
      keyHints.hide()
      return
    }
    keyHints.setHints(wantedHints)
    let size = keyHints.size
    let space = CGRect(origin: .zero, size: screenFrame.size)
    let tip = marker.position
    var origin = CGPoint(
      x: tip.x - size.width / 2, y: tip.y - AskBolttyPointerMark.side - Self.hintsGap - size.height)
    if origin.y < space.minY + Self.edgeMargin { origin.y = tip.y + Self.hintsGap }
    origin.x = min(max(origin.x, Self.edgeMargin), space.maxX - Self.edgeMargin - size.width)
    let frame = CGRect(x: snap(origin.x), y: snap(origin.y), width: size.width, height: size.height)
    if keyHints.frame != frame { keyHints.frame = frame }
    keyHints.show()
  }

  private func build() {
    guard panel == nil else { return }
    root.wantsLayer = true
    root.layer?.masksToBounds = false
    root.layer?.addSublayer(drawing)
    root.layer?.addSublayer(marker)
    keyHints.shadesRim = false
    root.addSubview(keyHints)
    let panel = PassivePanel(
      contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.contentView = root
    self.panel = panel
  }

  private func place(on screen: NSScreen) {
    guard let panel, screen.frame != screenFrame else { return }
    screenFrame = screen.frame
    backingScale = max(1, screen.backingScaleFactor)
    panel.setFrame(screen.frame, display: false)
    root.frame = CGRect(origin: .zero, size: screen.frame.size)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    marker.setScale(backingScale)
    drawing.frame = root.bounds
    drawing.contentsScale = backingScale
    boardDrawing.contentsScale = backingScale
    marker.isHidden = true
    CATransaction.commit()
    clearDrawings()
  }

  private func snap(_ value: CGFloat) -> CGFloat {
    (value * backingScale).rounded() / backingScale
  }
}

final class AskBolttyPointerMark: CALayer {
  static let side: CGFloat = 18
  static let edgeWidth: CGFloat = 3

  private let edge = CAShapeLayer()
  private let fill = CAGradientLayer()
  private let fillShape = CAShapeLayer()

  var colours: [NSColor] = [] {
    didSet {
      let shades = colours.isEmpty ? [NSColor.white] : colours
      fill.colors = OklabGradient.cgColors(shades.count > 1 ? shades : shades + shades)
    }
  }

  override init() {
    super.init()
    let side = Self.side
    bounds = CGRect(x: 0, y: 0, width: side, height: side)
    anchorPoint = CGPoint(x: 0, y: 1)
    let outline = Self.outline(side: side)
    edge.frame = bounds
    edge.path = outline.copy(
      strokingWithWidth: Self.edgeWidth, lineCap: .round, lineJoin: .round, miterLimit: 1)
    edge.fillColor = NSColor.white.cgColor
    edge.shadowPath = edge.path
    edge.shadowColor = NSColor.black.cgColor
    edge.shadowOpacity = 0.35
    edge.shadowRadius = 3
    edge.shadowOffset = CGSize(width: 0, height: -1)
    addSublayer(edge)
    fillShape.frame = bounds
    fillShape.path = outline
    fill.frame = bounds
    fill.mask = fillShape
    fill.startPoint = CGPoint(x: 0, y: 1)
    fill.endPoint = CGPoint(x: 1, y: 0)
    addSublayer(fill)
    isHidden = true
  }

  override init(layer: Any) { super.init(layer: layer) }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func setScale(_ scale: CGFloat) {
    for layer in [self, edge, fill, fillShape] { layer.contentsScale = scale }
  }

  func arrive() {
    let grow = CABasicAnimation(keyPath: "transform.scale")
    grow.fromValue = 0.4
    grow.toValue = 1
    grow.duration = Motion.standard
    grow.timingFunction = Motion.emphasizedCurve
    add(grow, forKey: "arrive")
  }

  func tap() {
    let press = CAKeyframeAnimation(keyPath: "transform.scale")
    press.values = [1, 0.84, 1]
    press.keyTimes = [0, 0.4, 1]
    press.duration = Motion.scaled(0.26)
    press.timingFunction = Motion.standardCurve
    add(press, forKey: "tap")
  }

  static func outline(side: CGFloat) -> CGPath {
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * side, y: (1 - y) * side) }
    let corners: [(at: CGPoint, radius: CGFloat)] = [
      (point(0, 0), 2),
      (point(1, 0.38), 1.6),
      (point(0.46, 0.46), 1.5),
      (point(0.38, 1), 1.6),
    ]
    let path = CGMutablePath()
    let last = corners[corners.count - 1].at
    path.move(to: CGPoint(x: (last.x + corners[0].at.x) / 2, y: (last.y + corners[0].at.y) / 2))
    for (index, corner) in corners.enumerated() {
      let next = corners[(index + 1) % corners.count].at
      path.addArc(tangent1End: corner.at, tangent2End: next, radius: corner.radius)
    }
    path.closeSubpath()
    return path
  }
}

final class AskBolttyMarksRootView: NSView {
  override var isFlipped: Bool { false }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
