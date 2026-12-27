import AppKit

@MainActor
final class MeterMotion {
  static let response = 0.7

  private(set) var shown: Double = 0
  private(set) var target: Double = 0
  private var velocity: Double = 0
  private var timer: Timer?
  private var lastTick: CFTimeInterval = 0
  private weak var window: NSWindow?
  private var occlusion: NSObjectProtocol?
  private var reducesMotion: Bool { MotionPreferences.reduceMotion }
  let redraw: () -> Void

  init(redraw: @escaping () -> Void) {
    self.redraw = redraw
  }

  var isSettled: Bool { abs(shown - target) < 0.0005 && abs(velocity) < 0.0005 }

  func set(_ share: Double) {
    let share = min(max(share, 0), 1)
    guard share != target else { return }
    target = share
    if reducesMotion || !isVisible {
      shown = share
      velocity = 0
    }
    redraw()
    tickIfNeeded()
  }

  func appear() {
    shown = reducesMotion ? target : 0
    velocity = 0
    redraw()
    tickIfNeeded()
  }

  func attach(to window: NSWindow?) {
    if let occlusion { NotificationCenter.default.removeObserver(occlusion) }
    occlusion = nil
    self.window = window
    guard let window else {
      stopTicking()
      return
    }
    occlusion = NotificationCenter.default.addObserver(
      forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.visibilityChanged() }
    }
    if isVisible { appear() }
  }

  private var isVisible: Bool {
    guard let window else { return false }
    return window.isVisible && window.occlusionState.contains(.visible)
  }

  private func visibilityChanged() {
    if isVisible { appear() } else { stopTicking() }
  }

  func step(_ delta: Double) {
    let omega = 2 * .pi / Self.response
    let pull = -omega * omega * (shown - target) - 2 * omega * velocity
    velocity += pull * delta
    shown += velocity * delta
    if isSettled {
      shown = target
      velocity = 0
    }
  }

  private func tickIfNeeded() {
    guard timer == nil, isVisible, !isSettled else { return }
    lastTick = Motion.now
    let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  private func tick() {
    let now = Motion.now
    let delta = min(now - lastTick, 1.0 / 30.0)
    lastTick = now
    guard !isSettled, isVisible else { return stopTicking() }
    step(delta)
    redraw()
  }

  private func stopTicking() {
    timer?.invalidate()
    timer = nil
  }

  isolated deinit {
    timer?.invalidate()
    if let occlusion { NotificationCenter.default.removeObserver(occlusion) }
  }
}

/// What is left of a plan's window, in the colour of how much that is.
final class SegmentedUsageMeter: NSView {
  private(set) lazy var motion = MeterMotion { [weak self] in self?.needsDisplay = true }
  private(set) var ink = RingInk.idle
  var segments = 1 { didSet { if segments != oldValue { needsDisplay = true } } }

  func show(_ window: AgentUsageWindow) {
    ink = LimitRing(left: window.leftPercent).ink
    motion.set(Double(window.leftPercent) / 100)
    needsDisplay = true
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    motion.attach(to: window)
  }

  override func draw(_ dirtyRect: NSRect) {
    Self.draw(in: bounds, segments: segments, share: motion.shown, fill: ink.fill, track: ink.track)
  }

  static func draw(in rect: NSRect, segments: Int, share: Double, fill: NSColor, track: NSColor) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let shapes = UsageSegments.rects(in: rect, count: segments).map { piece in
      CGPath(
        roundedRect: piece, cornerWidth: UsageSegments.cornerRadius(of: piece),
        cornerHeight: UsageSegments.cornerRadius(of: piece), transform: nil)
    }
    context.setFillColor(track.cgColor)
    for shape in shapes {
      context.addPath(shape)
      context.fillPath()
    }
    let fraction = CGFloat(min(max(share, 0), 1))
    guard fraction > 0.001 else { return }
    let reach = max(rect.width * fraction, rect.height)
    let run = CGPath(
      roundedRect: CGRect(x: rect.minX, y: rect.minY, width: reach, height: rect.height),
      cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil)
    context.saveGState()
    for shape in shapes { context.addPath(shape) }
    context.clip()
    context.addPath(run)
    context.clip()
    context.setFillColor(fill.cgColor)
    context.fill(rect)
    context.restoreGState()
  }

  static func drawRing(
    center: NSPoint, radius: CGFloat, stroke: CGFloat, flipped: Bool,
    share: Double, fill: NSColor, track: NSColor
  ) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let circumference = 2 * .pi * radius
    let visualTop: CGFloat = flipped ? -.pi / 2 : .pi / 2
    let turn: CGFloat = flipped ? 1 : -1
    func angle(_ along: CGFloat) -> CGFloat { visualTop + turn * along / radius }

    context.setFillColor(track.cgColor)
    context.addPath(CGPath(
      ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius),
      transform: nil
    ).copy(strokingWithWidth: stroke, lineCap: .butt, lineJoin: .round, miterLimit: 1))
    context.fillPath()
    let fraction = CGFloat(min(max(share, 0), 1))
    guard fraction > 0.001 else { return }
    let reach = max(circumference * fraction, stroke)
    let arc = CGMutablePath()
    let whole = fraction >= 0.999
    if whole {
      arc.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
    } else {
      arc.addArc(
        center: center, radius: radius,
        startAngle: angle(stroke / 2), endAngle: angle(max(reach - stroke / 2, stroke / 2 + 0.01)),
        clockwise: !flipped)
    }
    context.saveGState()
    context.addPath(arc.copy(
      strokingWithWidth: stroke, lineCap: whole ? .butt : .round, lineJoin: .round, miterLimit: 1))
    context.clip()
    context.setFillColor(fill.cgColor)
    context.fill(CGRect(
      x: center.x - radius - stroke, y: center.y - radius - stroke,
      width: 2 * (radius + stroke), height: 2 * (radius + stroke)))
    context.restoreGState()
  }
}
