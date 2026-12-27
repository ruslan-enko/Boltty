import AppKit

final class NotchGaugeView: NSView {
  static let canvas: CGFloat = 78
  private static let line: CGFloat = 5.5
  private static let pace = NotchSpring.Pace(0.7, 0.9)
  private static let captionDrop: CGFloat = 0.5

  private var gauge: NotchCard.Gauge?
  private var fills: [NotchSpring] = []
  private var shares: [NotchSpring] = []

  override var isFlipped: Bool { true }

  init() {
    super.init(frame: CGRect(x: 0, y: 0, width: Self.canvas, height: Self.canvas))
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  var rests: Bool { fills.allSatisfy(\.rests) && shares.allSatisfy(\.rests) }

  func show(_ next: NotchCard.Gauge) {
    guard next != gauge else { return }
    if gauge?.tint != next.tint || fills.count != next.parts.count {
      fills = next.parts.map { _ in NotchSpring(0) }
      shares = next.parts.map { NotchSpring($0.share) }
    }
    for (index, part) in next.parts.enumerated() {
      fills[index].goal = part.fill
      shares[index].goal = part.share
    }
    gauge = next
    needsDisplay = true
  }

  func advance(by elapsed: CGFloat) {
    guard !rests else { return }
    for index in fills.indices {
      fills[index].advance(elapsed, Self.pace)
      shares[index].advance(elapsed, Self.pace)
    }
    needsDisplay = true
  }

  func settle() {
    for index in fills.indices {
      fills[index].settle()
      shares[index].settle()
    }
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext, let gauge else { return }
    let centre = CGPoint(x: bounds.midX, y: bounds.midY)
    var arcs = NotchArcs(
      centre: centre, size: NotchCardLayout.gaugeSide, line: Self.line, sweep: NotchInk.sweep(gauge.tint), parts: [])
    switch gauge.tint {
    case .lines:
      arcs.parts = zip(shares, fills).enumerated().map { index, part in
        NotchArcs.Part(share: part.0.value, fill: part.1.value, color: index == 0 ? NotchInk.color(.edit) : NotchInk.removed)
      }
      arcs.draw(in: context)
    case .limit, .context:
      let used = max(0, fills.first?.value ?? 0), grew = min(used, max(0, fills.count > 1 ? fills[1].value : 0))
      arcs.parts = [.init(share: 1, fill: used)]
      if grew > 0.004 { arcs.parts[0].color = NotchInk.color(.read).withAlphaComponent(0.62) }
      arcs.draw(in: context)
      if grew > 0.004 { light(from: used - grew, to: used, arcs, in: context) }
    }
    write(gauge, centre)
  }

  private func light(from: CGFloat, to: CGFloat, _ arcs: NotchArcs, in context: CGContext) {
    let cap = arcs.degrees(Self.line / 2), room = arcs.span - cap * 2, first = -arcs.span / 2 + cap
    let start = first + room * from, end = first + room * to
    var lit = arcs
    lit.parts = [
      .init(share: start - cap + arcs.span / 2, fill: 0, track: .clear),
      .init(share: end - start + cap * 2, fill: 1, color: NotchInk.grown, track: .clear),
      .init(share: arcs.span / 2 - end - cap, fill: 0, track: .clear),
    ]
    lit.gap = 0
    lit.draw(in: context)
  }

  private func write(_ gauge: NotchCard.Gauge, _ centre: CGPoint) {
    let value = NSMutableAttributedString(string: gauge.value, attributes: [
      .font: gauge.tint == .lines ? NotchType.wing : NotchType.value, .foregroundColor: NotchInk.primary,
    ])
    if !gauge.unit.isEmpty {
      value.append(NSAttributedString(string: gauge.unit, attributes: [
        .font: NotchType.unit, .foregroundColor: NotchInk.primary.withAlphaComponent(0.7),
      ]))
    }
    let ink = switch gauge.tint {
    case .limit: gauge.parts.count > 1 && gauge.parts[1].fill > 0 ? NotchInk.grown : NotchInk.color(.read)
    case .context: NotchInk.sweep(.context).at(0.4).wide
    case .lines: NotchInk.color(.edit)
    }
    let caption = NSAttributedString(string: gauge.caption, attributes: [.font: NotchType.caption, .foregroundColor: ink])
    for (text, y) in [(value, centre.y), (caption, centre.y + NotchCardLayout.gaugeSide * Self.captionDrop)] {
      let size = text.size()
      text.draw(at: CGPoint(x: centre.x - size.width / 2, y: y - size.height / 2))
    }
  }
}

final class NotchChipView: NSView {
  static let canvas = CGSize(width: 84, height: 62)
  private static let icon: CGFloat = 17
  private static let captionDrop: CGFloat = 27
  private var chip: NotchCard.Chip?

  override var isFlipped: Bool { true }

  init() {
    super.init(frame: CGRect(origin: .zero, size: Self.canvas))
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  static let middle = CGPoint(x: canvas.width / 2, y: NotchCardLayout.chipSide / 2)

  func show(_ next: NotchCard.Chip) {
    guard next != chip else { return }
    chip = next
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let chip else { return }
    let ink = NotchInk.color(chip.kind), side = NotchCardLayout.chipSide, middle = Self.middle
    ink.withAlphaComponent(0.26).setFill()
    NSBezierPath(ovalIn: CGRect(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side)).fill()
    chip.icon.image(size: Self.icon, colour: ink)?.draw(
      in: CGRect(x: middle.x - Self.icon / 2, y: middle.y - Self.icon / 2, width: Self.icon, height: Self.icon),
      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    let caption = NSAttributedString(string: chip.caption, attributes: [
      .font: NotchType.caption, .foregroundColor: NotchInk.secondary,
    ])
    let size = caption.size()
    caption.draw(at: CGPoint(x: middle.x - size.width / 2, y: middle.y + Self.captionDrop - size.height / 2))
  }
}

final class NotchBeatView: NSView {
  private static let bar: CGFloat = 4
  private static let gap: CGFloat = 2
  static let height: CGFloat = 22
  private static let pace = NotchSpring.Pace(0.36, 0.86)

  private var steps: [NotchStep] = []
  private var heights: [NotchSpring] = []
  private var shift = NotchSpring(0)
  private var made = 0

  override var isFlipped: Bool { true }

  static func width(_ count: Int) -> CGFloat { count == 0 ? 0 : CGFloat(count) * (bar + gap) - gap }

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  var rests: Bool { shift.rests && heights.allSatisfy(\.rests) }

  func show(_ next: [NotchStep], made count: Int, now: Date = Date()) {
    let tall = next.map { CGFloat($0.weight(now: now) / NotchStep.longest) }
    if heights.count == next.count, count == made {
      for index in tall.indices { heights[index].goal = tall[index] }
    } else {
      let new = made == 0 ? 0 : min(next.count, max(0, count - made))
      heights = tall.enumerated().map { index, height in
        NotchSpring(index >= next.count - new ? 0 : height, goal: height)
      }
      shift = NotchSpring(steps.count == next.count ? CGFloat(new) : 0, goal: 0)
    }
    steps = next
    made = count
    needsDisplay = true
  }

  func advance(by elapsed: CGFloat) {
    guard !rests else { return }
    shift.advance(elapsed, Self.pace)
    for index in heights.indices { heights[index].advance(elapsed, Self.pace) }
    needsDisplay = true
  }

  func settle() {
    shift.settle()
    for index in heights.indices { heights[index].settle() }
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    for (index, step) in steps.enumerated() {
      let height = max(Self.bar, bounds.height * heights[index].value)
      let x = (CGFloat(index) + shift.value) * (Self.bar + Self.gap)
      NotchInk.color(step.kind).setFill()
      NSBezierPath(
        roundedRect: CGRect(x: x, y: bounds.height - height, width: Self.bar, height: height),
        xRadius: Self.bar / 2, yRadius: Self.bar / 2).fill()
    }
  }
}
