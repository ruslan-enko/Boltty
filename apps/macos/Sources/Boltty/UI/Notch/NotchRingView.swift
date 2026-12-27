import AppKit

final class NotchRingView: NSView {
  static let canvas: CGFloat = 116
  private static let ground: CGFloat = 1.5
  private static let share = NotchSpring.Pace(0.45, 0.9), tone = NotchSpring.Pace(0.3)
  private static let iconIn = NotchSpring.Pace(0.24), iconOut = NotchSpring.Pace(0.12)
  private static let bareFace: CGFloat = 0.84
  private static let restBadge: CGFloat = 13

  let badge = NotchBadgeView()
  private var share = NotchSpring(0)
  /// One where nothing is measured: no ring, and the face takes its room.
  private var bare = NotchSpring(0)
  /// The state on the drop, where no ring of its colour says it.
  private var mark = NotchSpring(0)
  private var tone = NotchSpring(1)
  private var before: NotchShades?
  private var shades = NotchShades(RingTone.idle)
  private var swap = NotchSpring(1)
  private var nextIcon: BolttyIcon?
  private var seat = NotchPose.Seat()
  private(set) var ring: NotchRing?

  var onPress: (() -> Void)?

  override var isFlipped: Bool { true }

  override func accessibilityPerformPress() -> Bool {
    onPress?()
    return onPress != nil
  }

  init() {
    super.init(frame: CGRect(x: 0, y: 0, width: Self.canvas, height: Self.canvas))
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
    setAccessibilityRole(.button)
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  var rests: Bool { tone.rests && share.rests && bare.rests && mark.rests && swap.rests && badge.icon == nextIcon }

  @discardableResult
  func show(_ next: NotchRing) -> Bool {
    guard next != ring else { return false }
    let isFirst = ring == nil, nextShades = NotchShades(next.tone)
    if nextShades != shades {
      before = isFirst ? nil : shown
      tone = NotchSpring(isFirst ? 1 : 0, goal: 1)
      shades = nextShades
    }
    if let goal = next.share { share.goal = goal }
    bare.goal = next.share == nil ? 1 : 0
    mark.goal = next.share == nil && next.tone != .working ? 1 : 0
    nextIcon = next.icon
    if isFirst {
      for spring in [\NotchRingView.share, \.bare, \.mark] { self[keyPath: spring].settle() }
      badge.icon = nextIcon
    } else if badge.icon != nextIcon {
      swap.goal = 0
    }
    ring = next
    redraw()
    return !rests
  }

  private var shown: NotchShades { before.map { $0.mixed(with: shades, Double(tone.value)) } ?? shades }

  func advance(by elapsed: CGFloat) {
    guard !rests else { return }
    tone.advance(elapsed, Self.tone)
    share.advance(elapsed, Self.share)
    bare.advance(elapsed, Self.share)
    mark.advance(elapsed, Self.share)
    swap.advance(elapsed, swap.goal > 0 ? Self.iconIn : Self.iconOut)
    if swap.goal == 0, swap.value < 0.04 {
      badge.icon = nextIcon
      swap = NotchSpring(0, goal: 1)
    }
    if tone.rests { before = nil }
    redraw()
  }

  func settle() {
    tone.settle()
    for spring in [\NotchRingView.share, \.bare, \.mark] { self[keyPath: spring].settle() }
    swap = NotchSpring(1)
    badge.icon = nextIcon
    before = nil
    redraw()
  }

  func face(in seat: NotchPose.Seat) -> CGFloat {
    seat.face + (seat.ring * Self.bareFace - seat.face) * bare.value
  }

  private func redraw() {
    needsDisplay = true
    placeBadge()
  }

  private func placeBadge() {
    let rests = 1 - min(1, max(0, (360 - seat.span) / (360 - NotchArc.openSpan)))
    let away = (seat.ring - seat.line) / 2 * 0.7071
    badge.show(
      side: seat.badge + Self.restBadge * rests * min(1.1, max(0, mark.value)),
      at: CGPoint(x: seat.x + away, y: seat.y + away), ink: shown.fill, shade: swap.value)
  }

  func sit(_ next: NotchPose.Seat) {
    if next.ring != seat.ring || next.line != seat.line || next.span != seat.span || next.badge != seat.badge {
      needsDisplay = true
    }
    seat = next
    placeBadge()
    frame.origin = CGPoint(x: next.x - Self.canvas / 2, y: next.y - Self.canvas / 2)
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext, seat.ring > 2 else { return }
    let centre = CGPoint(x: bounds.midX, y: bounds.midY), reach = seat.ring / 2 * (1 + (Self.bareFace - 1) * bare.value) + Self.ground
    context.setFillColor(NSColor.black.cgColor)
    context.fillEllipse(in: CGRect(x: centre.x - reach, y: centre.y - reach, width: reach * 2, height: reach * 2))
    guard bare.value < 0.99 else { return }
    context.saveGState()
    context.setAlpha(min(1, max(0, 1 - bare.value)))
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    NotchArc(centre: centre, size: seat.ring, line: seat.line, span: seat.span, share: share.value, shades: shown)
      .draw(in: context)
    context.endTransparencyLayer()
    context.restoreGState()
  }
}

/// What is so, on a disc of its colour at the face's lower right, cut out of what is under it.
final class NotchBadgeView: NSView {
  private static let rim: CGFloat = 0.075
  private static let sign: CGFloat = 0.66

  var icon: BolttyIcon? { didSet { if icon != oldValue { needsDisplay = true } } }
  private var side: CGFloat = 0
  private var ink = Oklab(l: 0, a: 0, b: 0)
  private var shade: CGFloat = 1

  override var isFlipped: Bool { true }

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  private static let canvas: CGFloat = 40

  func show(side: CGFloat, at middle: CGPoint, ink: Oklab, shade: CGFloat) {
    let box = CGRect(
      x: middle.x - Self.canvas / 2, y: middle.y - Self.canvas / 2, width: Self.canvas, height: Self.canvas)
    if frame != box { frame = box }
    guard side != self.side || ink != self.ink || shade != self.shade else { return }
    (self.side, self.ink, self.shade) = (side, ink, shade)
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext, side > 1 else { return }
    func box(_ side: CGFloat) -> CGRect {
      CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
    }
    context.setFillColor(NSColor.black.cgColor)
    context.fillEllipse(in: box(side + 2 * max(1.5, side * Self.rim)))
    context.setFillColor(ink.wide.cgColor)
    context.fillEllipse(in: box(side))
    let shade = min(1, max(0, shade)), sign = side * Self.sign
    icon.flatMap { RingBadge.image(of: $0, side: sign.rounded()) }?.draw(
      in: box(sign * (0.8 + 0.2 * shade)), from: .zero, operation: .sourceOver, fraction: shade, respectFlipped: true,
      hints: nil)
  }
}
