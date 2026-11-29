import AppKit

struct MeterLight: Equatable {
  var sweep: CGFloat?
  var glow: CGFloat = 0

  static let none = MeterLight()
}

@MainActor
final class MeterMotion {
  static let response = 0.7
  static let sweepDelay = 0.35
  static let sweepDuration = 1.3
  static let sweepPause = 2.2
  static let sweeps = 2
  static let glowFrom = 0.8
  static let glowPeriod = 2.2
  static let glowResting: CGFloat = 0.45

  private(set) var shown: Double = 0
  private(set) var target: Double = 0
  private var velocity: Double = 0
  private var sweepStart: CFTimeInterval?
  private var timer: Timer?
  private var lastTick: CFTimeInterval = 0
  private var skipsGlowFrame = false
  private weak var window: NSWindow?
  private var occlusion: NSObjectProtocol?
  private var reducesMotion: Bool { MotionPreferences.reduceMotion }
  var growsOnAppear = true
  let redraw: () -> Void

  init(redraw: @escaping () -> Void) {
    self.redraw = redraw
  }

  var isSettled: Bool { abs(shown - target) < 0.0005 && abs(velocity) < 0.0005 }

  func set(_ used: Double) {
    let used = min(max(used, 0), 1)
    guard used != target else { return }
    target = used
    if reducesMotion || !isVisible {
      shown = used
      velocity = 0
    }
    redraw()
    tickIfNeeded()
  }

  func appear(now: CFTimeInterval = Motion.now) {
    if growsOnAppear && !reducesMotion {
      shown = 0
      velocity = 0
      sweepStart = now + Self.sweepDelay
    } else {
      shown = target
      velocity = 0
      sweepStart = nil
    }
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

  func light(at now: CFTimeInterval = Motion.now) -> MeterLight {
    MeterLight(sweep: sweep(at: now), glow: glow(at: now))
  }

  func sweep(at now: CFTimeInterval) -> CGFloat? {
    guard let sweepStart, target > 0, now >= sweepStart else { return nil }
    let lap = Self.sweepDuration + Self.sweepPause
    let elapsed = now - sweepStart
    guard elapsed < lap * Double(Self.sweeps - 1) + Self.sweepDuration else { return nil }
    let into = elapsed.truncatingRemainder(dividingBy: lap)
    guard into < Self.sweepDuration else { return nil }
    let t = into / Self.sweepDuration
    return CGFloat(t * t * (3 - 2 * t)) * 1.3 - 0.15
  }

  func glow(at now: CFTimeInterval) -> CGFloat {
    guard target >= Self.glowFrom else { return 0 }
    guard !reducesMotion else { return Self.glowResting }
    let phase = (now / Self.glowPeriod).truncatingRemainder(dividingBy: 1)
    return CGFloat(0.25 + 0.45 * (0.5 - 0.5 * cos(2 * .pi * phase)))
  }

  private func isSweeping(at now: CFTimeInterval) -> Bool {
    guard let sweepStart else { return false }
    let lap = Self.sweepDuration + Self.sweepPause
    if now - sweepStart >= lap * Double(Self.sweeps - 1) + Self.sweepDuration {
      self.sweepStart = nil
      return false
    }
    return true
  }

  private var pulses: Bool { target >= Self.glowFrom && !reducesMotion }

  private func tickIfNeeded() {
    guard timer == nil, isVisible else { return }
    guard !isSettled || sweepStart != nil || pulses else { return }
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
    let moving = !isSettled
    if moving { step(delta) }
    let sweeping = isSweeping(at: now)
    guard moving || sweeping || pulses, isVisible else {
      stopTicking()
      redraw()
      return
    }
    if !moving && !sweeping {
      skipsGlowFrame.toggle()
      if skipsGlowFrame { return }
    }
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

final class SegmentedUsageMeter: NSView {
  var segments = 1 { didSet { if segments != oldValue { needsDisplay = true } } }
  var used: Double = 0 { didSet { if used != oldValue { motion.set(used) } } }
  var fill: NSColor = BolttyBrand.accent { didSet { needsDisplay = true } }
  var track: NSColor = .quaternaryLabelColor { didSet { needsDisplay = true } }
  var growsOnAppear: Bool {
    get { motion.growsOnAppear }
    set { motion.growsOnAppear = newValue }
  }
  private lazy var motion = MeterMotion { [weak self] in self?.needsDisplay = true }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    motion.attach(to: window)
  }

  override func draw(_ dirtyRect: NSRect) {
    Self.draw(
      in: bounds, segments: segments, used: motion.shown, fill: fill, track: track,
      light: motion.light())
  }

  static func draw(
    in rect: NSRect, segments: Int, used: Double, fill: NSColor, track: NSColor, light: MeterLight = .none
  ) {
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
    let fraction = CGFloat(min(max(used, 0), 1))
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
    if let sweep = light.sweep, let band = bandGradient {
      let width = max(rect.height * sweepThickness, sweepMinimum)
      let centre = rect.minX + reach * sweep
      context.drawLinearGradient(
        band,
        start: CGPoint(x: centre - width / 2, y: rect.midY),
        end: CGPoint(x: centre + width / 2, y: rect.midY),
        options: [])
    }
    if light.glow > 0, let glow = glowGradient(light.glow) {
      let tip = CGPoint(x: rect.minX + reach - rect.height / 2, y: rect.midY)
      context.drawRadialGradient(
        glow, startCenter: tip, startRadius: 0, endCenter: tip,
        endRadius: rect.height * glowReach, options: [])
    }
    context.restoreGState()
  }

  static func drawRing(
    center: NSPoint, radius: CGFloat, stroke: CGFloat, flipped: Bool,
    segments: Int, used: Double, fill: NSColor, track: NSColor, light: MeterLight = .none
  ) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let circumference = 2 * .pi * radius
    let pieces = UsageSegments.rects(
      in: CGRect(x: 0, y: 0, width: circumference, height: stroke), count: segments, closed: true)
    let whole = pieces.count == 1
    let visualTop: CGFloat = flipped ? -.pi / 2 : .pi / 2
    let turn: CGFloat = flipped ? 1 : -1
    func angle(_ along: CGFloat) -> CGFloat { visualTop + turn * along / radius }
    func point(_ along: CGFloat) -> CGPoint {
      CGPoint(x: center.x + radius * cos(angle(along)), y: center.y + radius * sin(angle(along)))
    }

    let shapes: [CGPath] = pieces.map { piece in
      if whole {
        return CGPath(
          ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius),
          transform: nil
        ).copy(strokingWithWidth: stroke, lineCap: .butt, lineJoin: .round, miterLimit: 1)
      }
      let inset = min(stroke / 2, piece.width / 2 - 0.01)
      let path = CGMutablePath()
      path.addArc(
        center: center, radius: radius,
        startAngle: angle(piece.minX + inset), endAngle: angle(piece.maxX - inset),
        clockwise: !flipped)
      return path.copy(strokingWithWidth: stroke, lineCap: .round, lineJoin: .round, miterLimit: 1)
    }
    context.setFillColor(track.cgColor)
    for shape in shapes {
      context.addPath(shape)
      context.fillPath()
    }
    let fraction = CGFloat(min(max(used, 0), 1))
    guard fraction > 0.001 else { return }
    let reach = max(circumference * fraction, stroke)
    let arc = CGMutablePath()
    arc.addArc(
      center: center, radius: radius,
      startAngle: angle(stroke / 2), endAngle: angle(max(reach - stroke / 2, stroke / 2 + 0.01)),
      clockwise: !flipped)
    context.saveGState()
    for shape in shapes { context.addPath(shape) }
    context.clip()
    context.addPath(arc.copy(strokingWithWidth: stroke, lineCap: .round, lineJoin: .round, miterLimit: 1))
    context.clip()
    context.setFillColor(fill.cgColor)
    context.fill(CGRect(
      x: center.x - radius - stroke, y: center.y - radius - stroke,
      width: 2 * (radius + stroke), height: 2 * (radius + stroke)))
    if let sweep = light.sweep {
      let width = max(stroke * sweepThickness, sweepMinimum)
      let centre = reach * sweep
      let steps = max(Int((width / ringSweepStep).rounded(.up)), 1)
      let step = width / CGFloat(steps)
      let outer = radius + stroke
      context.setShouldAntialias(false)
      for index in 0..<steps {
        let from = centre - width / 2 + CGFloat(index) * step
        let t = (CGFloat(index) + 0.5) / CGFloat(steps)
        let path = CGMutablePath()
        path.move(to: center)
        path.addArc(
          center: center, radius: outer, startAngle: angle(from), endAngle: angle(from + step), clockwise: !flipped)
        path.closeSubpath()
        context.setFillColor(NSColor.white.withAlphaComponent(sweepPeak * bandProfile(t)).cgColor)
        context.addPath(path)
        context.fillPath()
      }
      context.setShouldAntialias(true)
    }
    if light.glow > 0, let glow = glowGradient(light.glow) {
      let tip = point(reach - stroke / 2)
      context.drawRadialGradient(
        glow, startCenter: tip, startRadius: 0, endCenter: tip,
        endRadius: stroke * glowReach, options: [])
    }
    context.restoreGState()
  }

  static let sweepThickness: CGFloat = 5
  static let sweepMinimum: CGFloat = 10
  static let sweepPeak: CGFloat = 0.6
  static let glowReach: CGFloat = 2.6
  static let ringSweepStep: CGFloat = 0.5
  static let bandStops = 16

  static func bandProfile(_ t: CGFloat) -> CGFloat {
    let t = min(max(t, 0), 1)
    return 0.5 - 0.5 * cos(2 * .pi * t)
  }

  private static let bandGradient: CGGradient? = {
    let locations = (0...bandStops).map { CGFloat($0) / CGFloat(bandStops) }
    let colors = locations.map { NSColor.white.withAlphaComponent(sweepPeak * bandProfile($0)).cgColor }
    return CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: locations)
  }()

  private static func glowGradient(_ strength: CGFloat) -> CGGradient? {
    let colors = [
      NSColor.white.withAlphaComponent(strength).cgColor,
      NSColor.white.withAlphaComponent(0).cgColor,
    ]
    return CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: [0, 1])
  }
}
