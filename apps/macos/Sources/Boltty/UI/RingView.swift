import AppKit

/// A ring that says one share in one colour. Open, it leaves room for a badge; closed, it runs from twelve o'clock.
final class RingView: NSView {
  enum Shape { case open, closed }

  struct Look: Equatable {
    var ink: RingInk
    var share: Double
    var parts = 1
    /// An open ring with no badge to leave room for.
    var closes = false

    init(ink: RingInk, share: Double) { (self.ink, self.share) = (ink, share) }

    init(tone: RingTone, share: Double, parts: Int = 1, closes: Bool = false) {
      (ink, self.share, self.parts, self.closes) = (.of(tone), share, parts, closes)
    }
  }

  static let openSpan: CGFloat = 280
  /// Where an open ring's gap stands: at its lower right, as a badge does on a face.
  static let corner: CGFloat = -45
  static let foot: CGFloat = -90
  private static let mostParts = 3
  /// Closed, it begins at twelve o'clock, not in the gap.
  private static let closedTurn: CGFloat = .pi * 3 / 4
  private static let partGap: CGFloat = 1.8
  private static let spring = SpringParameters(duration: 0.55)
  private static let goneScale: CGFloat = 0.86
  private static let inkSteps = 6

  private let line: CGFloat
  private let shape: Shape
  private let gap: CGFloat
  private let ring = CALayer()
  private let turn = CALayer()
  private let track = CAShapeLayer()
  private let arc = CAShapeLayer()
  private(set) var look: Look?

  /// With `isBare` only the track is drawn: a ring that has nothing to say yet.
  init(line: CGFloat, shape: Shape = .open, gap: CGFloat = RingView.corner, isBare: Bool = false) {
    self.line = line
    self.gap = gap
    self.shape = shape
    super.init(frame: .zero)
    wantsLayer = true
    layer?.addSublayer(ring)
    for part in [track, arc] {
      part.fillColor = nil
      part.lineCap = .round
      part.lineWidth = line
    }
    arc.strokeEnd = 0
    ring.addSublayer(turn)
    turn.addSublayer(track)
    turn.addSublayer(arc)
    arc.isHidden = isBare
    ring.opacity = 0
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    guard ring.bounds.size != bounds.size else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    ring.bounds = CGRect(origin: .zero, size: bounds.size)
    ring.position = CGPoint(x: bounds.midX, y: bounds.midY)
    let path = path(for: look)
    (turn.bounds, turn.position) = (ring.bounds, CGPoint(x: ring.bounds.midX, y: ring.bounds.midY))
    for part in [track, arc] { part.frame = ring.bounds }
    (track.path, arc.path) = (path, path)
    CATransaction.commit()
  }

  /// Always the same number of arcs, touching while the ring is whole, so cutting it is one movement.
  private func path(for look: Look?) -> CGPath {
    let parts = look?.parts ?? 1, span = look?.closes == true ? 360 : Self.openSpan
    let radius = max(0, (min(bounds.width, bounds.height) - line) / 2)
    let centre = CGPoint(x: bounds.midX, y: bounds.midY)
    let path = CGMutablePath()
    guard shape == .open else {
      path.addRelativeArc(center: centre, radius: radius, startAngle: .pi / 2, delta: -.pi * 2)
      return path
    }
    let share = span / CGFloat(Self.mostParts)
    let cut = parts > 1 && radius > 0 ? line * Self.partGap / radius * 180 / .pi / 2 : 0
    for index in 0..<Self.mostParts {
      let start = gap + 180 + span / 2 - share * CGFloat(index)
      let from = (start - (index == 0 ? 0 : cut)) * .pi / 180
      let to = (start - share + (index == Self.mostParts - 1 ? 0 : cut)) * .pi / 180
      path.move(to: CGPoint(x: centre.x + radius * cos(from), y: centre.y + radius * sin(from)))
      for (first, last) in [(from, (from + to) / 2), ((from + to) / 2, to)] {
        path.addArc(center: centre, radius: radius, startAngle: first, endAngle: last, clockwise: true)
      }
    }
    return path
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    sharpen()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    sharpen()
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    if let look { paint(look.ink, from: nil) }
  }

  private func sharpen() {
    guard let scale = window?.backingScaleFactor else { return }
    for part in [ring, track, arc] { part.contentsScale = scale }
  }

  func show(_ next: Look?, animated: Bool = true) {
    guard next != look else { return }
    let moves = animated && window?.isVisible == true
    let old = look
    look = next
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if let next {
      if next.ink != old?.ink { paint(next.ink, from: moves ? old?.ink : nil) }
      if next.parts != old?.parts || next.closes != old?.closes { reshape(next, animated: moves && old != nil) }
      move(turn, "transform.rotation.z", to: next.closes ? Self.closedTurn : 0, animated: moves && old != nil)
      move(arc, "strokeEnd", to: min(1, max(0.004, CGFloat(next.share))), animated: moves)
    }
    move(ring, "opacity", to: next == nil ? 0 : 1, animated: moves)
    move(ring, "transform.scale", to: next == nil ? Self.goneScale : 1, animated: moves)
    CATransaction.commit()
  }

  private func reshape(_ look: Look, animated: Bool) {
    guard bounds.width > 0 else { return }
    let next = path(for: look)
    for part in [track, arc] {
      let from = (part.presentation() ?? part).path
      part.path = next
      guard animated, !MotionPreferences.reduceMotion else { continue }
      let spring = Self.spring(on: "path")
      spring.fromValue = from
      spring.toValue = next
      part.add(spring, forKey: "path")
    }
  }

  private func paint(_ next: RingInk, from old: RingInk?) {
    for (part, colour) in [(arc, \RingInk.fill), (track, \RingInk.track)] {
      part.removeAnimation(forKey: "ink")
      let to = next[keyPath: colour].resolved(in: effectiveAppearance)
      part.strokeColor = to.cgColor
      guard let from = old?[keyPath: colour].resolved(in: effectiveAppearance) else { continue }
      let turn = CAKeyframeAnimation(keyPath: "strokeColor")
      turn.values = (0...Self.inkSteps).map {
        OklabGradient.mix(from, to, CGFloat($0) / CGFloat(Self.inkSteps)).cgColor
      }
      turn.duration = Motion.scaled(0.3)
      part.add(turn, forKey: "ink")
    }
  }

  private static func spring(on key: String) -> CASpringAnimation {
    let made = CASpringAnimation(perceptualDuration: spring.duration, bounce: spring.bounce)
    made.keyPath = key
    made.duration = made.settlingDuration
    return made
  }

  private func move(_ part: CALayer, _ key: String, to value: CGFloat, animated: Bool) {
    let from = (part.presentation() ?? part).value(forKeyPath: key) as? CGFloat ?? value
    part.setValue(value, forKeyPath: key)
    part.removeAnimation(forKey: key)
    guard animated, abs(from - value) > 0.001 else { return }
    if MotionPreferences.reduceMotion {
      guard key == "opacity" else { return }
      let fade = CABasicAnimation(keyPath: key)
      fade.fromValue = from
      fade.duration = Motion.standard
      part.add(fade, forKey: key)
      return
    }
    let spring = Self.spring(on: key)
    spring.fromValue = from
    spring.toValue = value
    part.add(spring, forKey: key)
  }
}

private extension NSColor {
  func resolved(in appearance: NSAppearance) -> NSColor {
    var shown = self
    appearance.performAsCurrentDrawingAppearance { shown = usingColorSpace(.displayP3) ?? self }
    return shown
  }
}
