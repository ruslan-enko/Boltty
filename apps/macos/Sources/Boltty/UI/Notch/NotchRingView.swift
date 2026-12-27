import AppKit

final class NotchRingView: NSView {
  static let canvas: CGFloat = 116
  private static let ground: CGFloat = 1.5
  private static let share = NotchSpring.Pace(0.4), fill = NotchSpring.Pace(0.35), tone = NotchSpring.Pace(0.3)
  private static let labelIn = NotchSpring.Pace(0.24), labelOut = NotchSpring.Pace(0.12)
  private static let ticks = 48
  private static let tickLength: CGFloat = 3
  private static let tickInset: CGFloat = 4.5
  private static let labelDrop: CGFloat = 0.425
  private static let icon: CGFloat = 17

  private struct Part {
    var share: NotchSpring
    var fill: NotchSpring
    var color: NSColor?
    var isRoom: Bool
  }

  private var parts: [Part] = []
  private var tone = NotchSpring(1)
  private var close = NotchSpring(0)
  private var own = NotchSpring(1)
  private var before: NotchSweep?
  private var sweep = NotchSweep(OKLCH(1, 0, 0), OKLCH(1, 0, 0))
  private var words = NotchSpring(1)
  private var label = NotchRing.Label.none
  private var nextLabel = NotchRing.Label.none
  private var labelInk = NSColor.white
  private var nextInk = NSColor.white
  private var seat = NotchPose.Seat()
  private(set) var ring: NotchRing?
  var litTicks = 0 { didSet { if litTicks != oldValue, seat.ticks > 0.01 { needsDisplay = true } } }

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

  var rests: Bool {
    tone.rests && close.rests && own.rests && words.rests && label == nextLabel
      && parts.allSatisfy { $0.share.rests && $0.fill.rests }
  }

  @discardableResult
  func show(_ next: NotchRing, look: MascotLook) -> Bool {
    let nextSweep = NotchInk.sweep(next.tint, look: look)
    let isFirst = ring == nil
    guard next != ring || nextSweep != sweep else { return false }
    if nextSweep != sweep {
      before = isFirst ? nil : shown
      tone = NotchSpring(isFirst ? 1 : 0, goal: 1)
      sweep = nextSweep
    }
    let keepsParts = next.isClosed && !parts.isEmpty
    if !keepsParts { cut(into: next.parts, isFirst: isFirst) }
    close.goal = next.isClosed ? 1 : 0
    own.goal = next.tint == .agent ? 1 : 0
    nextInk = NotchInk.color(next.tint, look: look)
    nextLabel = next.label
    if isFirst {
      (close, own) = (NotchSpring(close.goal), NotchSpring(own.goal))
      swapLabel()
    } else if case .words = label, case .words = next.label {
      swapLabel()
    } else if label != next.label {
      words.goal = 0
    }
    ring = next
    needsDisplay = true
    return !rests
  }

  private var shown: NotchSweep { before.map { $0.mixed(with: sweep, Double(tone.value)) } ?? sweep }

  private func cut(into next: [NotchRing.Part], isFirst: Bool) {
    for (index, part) in next.enumerated() {
      if index >= parts.count {
        parts.append(Part(
          share: NotchSpring(isFirst ? part.share : 0), fill: NotchSpring(isFirst ? part.fill : 0),
          color: nil, isRoom: part.isRoom))
      }
      parts[index].share.goal = part.share
      if parts[index].isRoom, !part.isRoom { parts[index].fill = NotchSpring(0) }
      parts[index].fill.goal = part.fill
      parts[index].isRoom = part.isRoom
      parts[index].color = part.kind.map(NotchInk.color)
    }
    for index in next.count..<max(next.count, parts.count) { parts[index].share.goal = 0 }
  }

  private func swapLabel() {
    label = nextLabel
    labelInk = nextInk
  }

  func advance(by elapsed: CGFloat) {
    guard !rests else { return }
    tone.advance(elapsed, Self.tone)
    close.advance(elapsed, Self.tone)
    own.advance(elapsed, Self.tone)
    for index in parts.indices {
      parts[index].share.advance(elapsed, Self.share)
      parts[index].fill.advance(elapsed, Self.fill)
    }
    words.advance(elapsed, words.goal > 0 ? Self.labelIn : Self.labelOut)
    if words.goal == 0, words.value < 0.04 {
      swapLabel()
      words = NotchSpring(0, goal: 1)
    }
    if rests { tidy() }
    needsDisplay = true
  }

  func settle() {
    for spring in [\NotchRingView.tone, \.close, \.own] { self[keyPath: spring].settle() }
    for index in parts.indices {
      parts[index].share.settle()
      parts[index].fill.settle()
    }
    swapLabel()
    words = NotchSpring(1)
    tidy()
    needsDisplay = true
  }

  private func tidy() {
    parts.removeAll { $0.share.goal == 0 }
    before = nil
  }

  func sit(_ next: NotchPose.Seat) {
    if next.ring != seat.ring || next.line != seat.line || next.span != seat.span || next.gap != seat.gap
      || next.label != seat.label || next.ticks != seat.ticks { needsDisplay = true }
    seat = next
    frame.origin = CGPoint(x: next.x - Self.canvas / 2, y: next.y - Self.canvas / 2)
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext, seat.ring > 2 else { return }
    let centre = CGPoint(x: bounds.midX, y: bounds.midY), reach = seat.ring / 2 + Self.ground
    context.setFillColor(NSColor.black.cgColor)
    context.fillEllipse(in: CGRect(x: centre.x - reach, y: centre.y - reach, width: reach * 2, height: reach * 2))
    let closed = min(1, max(0, close.value)), sweep = shown
    let arcs = NotchArcs(
      centre: centre, size: seat.ring, line: seat.line, span: seat.span,
      gap: seat.gap * (1 - closed) - seat.line * 1.02 * closed, sweep: sweep,
      parts: parts.enumerated().map { index, part in
        let color = part.color.flatMap { mine -> NSColor? in
          guard own.value > 0.004 else { return nil }
          return OklabGradient.mix(sweep.at(Double(index) / Double(max(1, parts.count - 1))).wide, mine, own.value)
        }
        return NotchArcs.Part(
          share: part.share.value, fill: part.fill.value + (1 - part.fill.value) * closed,
          color: color, track: part.isRoom ? NotchInk.room : nil)
      })
    arcs.draw(in: context)
    drawTicks(arcs, in: context)
    drawLabel(centre)
  }

  private func drawTicks(_ arcs: NotchArcs, in context: CGContext) {
    guard seat.ticks > 0.01 else { return }
    let first = -arcs.span / 2 + 4, step = (arcs.span - 8) / CGFloat(Self.ticks - 1)
    for isLit in [true, false] {
      let path = CGMutablePath()
      for index in 0..<Self.ticks where (index < litTicks) == isLit {
        let out = -seat.line / 2 - Self.tickInset, turn = first + step * CGFloat(index)
        let place = arcs.point(turn, out: out - Self.tickLength / 2)
        path.addRoundedRect(
          in: CGRect(x: -0.5, y: -Self.tickLength / 2, width: 1, height: Self.tickLength), cornerWidth: 0.5, cornerHeight: 0.5,
          transform: CGAffineTransform(translationX: place.x, y: place.y).rotated(by: turn * .pi / 180))
      }
      context.addPath(path)
      context.setFillColor(NSColor.white.withAlphaComponent((isLit ? 0.8 : 0.18) * min(1, seat.ticks)).cgColor)
      context.fillPath()
    }
  }

  private func drawLabel(_ centre: CGPoint) {
    let shade = min(1, max(0, words.value)) * min(1, max(0, seat.label))
    guard shade > 0.01 else { return }
    let middle = CGPoint(x: centre.x, y: centre.y + seat.ring * Self.labelDrop)
    switch label {
    case .none: break
    case let .words(text):
      let line = NSAttributedString(string: text, attributes: [
        .font: NotchType.caption, .foregroundColor: labelInk.withAlphaComponent(shade),
      ])
      let size = line.size()
      line.draw(at: CGPoint(x: middle.x - size.width / 2, y: middle.y - size.height / 2))
    case let .icon(icon):
      let side = Self.icon * (0.8 + 0.2 * shade)
      icon.image(size: Self.icon, colour: labelInk)?.draw(
        in: CGRect(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side),
        from: .zero, operation: .sourceOver, fraction: shade, respectFlipped: true, hints: nil)
    }
  }
}
