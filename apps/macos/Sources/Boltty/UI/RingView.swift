import AppKit

/// A ring's colour and its words': on light the words are darker, to be read at 11 points.
struct RingInk: Equatable {
  let arc: NSColor
  let words: NSColor

  init(_ dark: NSColor, light: NSColor, words: NSColor) {
    arc = .themed(light: light, dark: dark)
    self.words = .themed(light: words, dark: dark)
  }

  static let track = PaletteInk.tint(dark: 0.15, light: 0.1)
  static let waiting = RingInk(
    ColorScale.orange.color(400), light: ColorScale.orange.color(400), words: BolttyBrand.waitingLight)
  static let done = RingInk(
    ColorScale.green.color(300), light: ColorScale.green.color(400), words: ColorScale.green.color(500))
  static let failed = RingInk(
    ColorScale.red.color(400), light: ColorScale.red.color(400), words: ColorScale.red.color(500))
  static let stopped = RingInk(
    ColorScale.neutral.color(400), light: ColorScale.neutral.color(400), words: ColorScale.neutral.color(500))
  static let limit = RingInk(
    ColorScale.blue.color(400), light: ColorScale.blue.color(400), words: ColorScale.blue.color(500))
  static let context = RingInk(
    NSColor(oklch: 0.78, 0.125, 303), light: NSColor(oklch: 0.66, 0.16, 303), words: NSColor(oklch: 0.52, 0.18, 303))
  static let time = RingInk(
    ColorScale.yellow.color(300), light: ColorScale.yellow.color(300), words: NSColor(oklch: 0.52, 0.12, 82.7))

  static let count = RingInk(
    NSColor.white.withAlphaComponent(0.85), light: NSColor.black.withAlphaComponent(0.85),
    words: NSColor.black.withAlphaComponent(0.85))

  static func limit(used percent: Int) -> RingInk {
    percent >= AgentPaletteMetrics.planRingWarningPercent ? waiting : limit
  }

  @MainActor private static var agents: [String: RingInk] = [:]

  @MainActor
  static func working(_ agent: AgentId) -> RingInk {
    let palette = MascotPalette.face(for: agent)
    if let known = agents[palette.id] { return known }
    let hue = palette.leadHue
    let made = RingInk(
      NSColor(oklch: max(hue.l, 0.76), min(0.18, max(hue.c, 0.1)), hue.h),
      light: NSColor(oklch: min(max(hue.l, 0.62), 0.72), max(hue.c, 0.12), hue.h),
      words: NSColor(oklch: min(hue.l, 0.54), max(hue.c, 0.12), hue.h))
    agents[palette.id] = made
    return made
  }

  @MainActor
  static func of(_ tone: ChatRing.Tone) -> RingInk {
    switch tone {
    case .working(let agent): working(agent)
    case .waiting: waiting
    case .done: done
    case .failed: failed
    case .stopped: stopped
    }
  }
}

final class RingView: NSView {
  enum Fill: Equatable { case share(Double), beads }

  struct Look: Equatable {
    var fill: Fill
    var ink: NSColor
  }

  static let span: CGFloat = 280
  private static let spring = SpringParameters(duration: 0.55)
  private static let goneScale: CGFloat = 0.86
  private static let beadWidth: CGFloat = 0.74
  private static let beadPitch: CGFloat = 1.95

  private let line: CGFloat
  private let ring = CALayer()
  private let track = CAShapeLayer()
  private let arc = CAShapeLayer()
  private let beads = CAShapeLayer()
  private(set) var look: Look?

  init(line: CGFloat) {
    self.line = line
    super.init(frame: .zero)
    wantsLayer = true
    layer?.addSublayer(ring)
    for part in [track, arc, beads] {
      part.fillColor = nil
      part.lineCap = .round
      part.lineWidth = line
      ring.addSublayer(part)
    }
    ring.opacity = 0
    arc.strokeEnd = 0
    beads.lineWidth = 0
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
    let radius = max(0, (min(bounds.width, bounds.height) - line) / 2)
    let path = CGMutablePath()
    let half = Self.span / 2
    path.addArc(
      center: CGPoint(x: bounds.midX, y: bounds.midY), radius: radius,
      startAngle: (90 + half) * .pi / 180, endAngle: (90 - half) * .pi / 180, clockwise: true)
    for part in [track, arc, beads] {
      part.frame = ring.bounds
      part.path = path
    }
    let beaded = CGMutablePath()
    beaded.addArc(
      center: CGPoint(x: bounds.midX, y: bounds.midY), radius: radius,
      startAngle: (90 + half) * .pi / 180, endAngle: (90 - half - 0.5) * .pi / 180, clockwise: true)
    beads.path = beaded
    let length = radius * Self.span * .pi / 180
    let count = max(1, (length / (line * Self.beadPitch)).rounded())
    beads.lineDashPattern = [0, NSNumber(value: Double(length / count))]
    CATransaction.commit()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    sharpen()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    sharpen()
  }

  private func sharpen() {
    guard let scale = window?.backingScaleFactor else { return }
    for part in [ring, track, arc, beads] { part.contentsScale = scale }
  }

  func show(_ next: Look?, animated: Bool = true) {
    guard next != look else { return }
    let moves = animated && window?.isVisible == true
    let wasShown = look != nil
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if let next {
      let share: CGFloat
      switch next.fill {
      case .share(let part): share = min(1, max(0.004, CGFloat(part)))
      case .beads: share = 0
      }
      let isBeads = next.fill == .beads
      if !wasShown { paint(next.ink, from: nil) } else if next.ink != look?.ink { paint(next.ink, from: moves ? look?.ink : nil) }
      move(track, "opacity", to: isBeads ? 0 : 1, animated: moves && wasShown)
      move(beads, "lineWidth", to: isBeads ? line * Self.beadWidth : 0, animated: moves && wasShown)
      move(beads, "opacity", to: isBeads ? 1 : 0, animated: moves && wasShown)
      move(arc, "opacity", to: isBeads ? 0 : 1, animated: moves && wasShown)
      move(arc, "strokeEnd", to: share, animated: moves)
    }
    move(ring, "opacity", to: next == nil ? 0 : 1, animated: moves)
    move(ring, "transform.scale", to: next == nil ? Self.goneScale : 1, animated: moves)
    CATransaction.commit()
    look = next
  }

  private func paint(_ ink: NSColor, from old: NSColor?) {
    track.paint(RingInk.track, .strokeColor)
    for part in [arc, beads] {
      part.removeAnimation(forKey: "ink")
      part.paint(ink, .strokeColor)
      guard let old else { continue }
      let turn = CAKeyframeAnimation(keyPath: "strokeColor")
      effectiveAppearance.performAsCurrentDrawingAppearance {
        turn.values = (0...6).map { OklabGradient.mix(old, ink, CGFloat($0) / 6).cgColor }
      }
      turn.duration = Motion.scaled(0.3)
      part.add(turn, forKey: "ink")
    }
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
    let spring = CASpringAnimation(perceptualDuration: Self.spring.duration, bounce: Self.spring.bounce)
    spring.keyPath = key
    spring.fromValue = from
    spring.toValue = value
    spring.duration = spring.settlingDuration
    part.add(spring, forKey: key)
  }
}
