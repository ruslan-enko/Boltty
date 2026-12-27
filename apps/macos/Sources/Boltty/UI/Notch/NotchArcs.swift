import AppKit

/// A share of a ring as filled shapes. Open at the lower right in a card; closed it runs from twelve
/// o'clock, and it turns to there as it closes.
struct NotchArc {
  static let openSpan: CGFloat = 280

  var centre: CGPoint
  var size: CGFloat
  var line: CGFloat
  var span: CGFloat
  var share: CGFloat
  var shades: NotchShades

  private var radius: CGFloat { (size - line) / 2 }
  private var start: CGFloat { -(45 + Self.openSpan / 2) * max(0, 360 - span) / (360 - Self.openSpan) }

  func draw(in context: CGContext) {
    guard radius > 0, line > 0.2 else { return }
    context.addPath(arc(span))
    context.setFillColor(shades.track.wide.cgColor)
    context.fillPath()
    context.addPath(arc(span * min(1, max(0.004, share))))
    context.setFillColor(shades.fill.wide.cgColor)
    context.fillPath()
  }

  private func point(_ degrees: CGFloat) -> CGPoint {
    let turn = degrees * .pi / 180
    return CGPoint(x: centre.x + radius * sin(turn), y: centre.y - radius * cos(turn))
  }

  private func arc(_ length: CGFloat) -> CGPath {
    let path = CGMutablePath(), half = line / 2
    guard length < 359.5 else {
      path.addArc(center: centre, radius: radius + half, startAngle: 0, endAngle: .pi * 2, clockwise: false)
      path.closeSubpath()
      path.addArc(center: centre, radius: radius - half, startAngle: .pi * 2, endAngle: 0, clockwise: true)
      path.closeSubpath()
      return path
    }
    let end = start + length
    let first = (start - 90) * .pi / 180, last = (end - 90) * .pi / 180
    path.addArc(center: centre, radius: radius + half, startAngle: first, endAngle: last, clockwise: false)
    path.addArc(center: point(end), radius: half, startAngle: last, endAngle: last + .pi, clockwise: false)
    path.addArc(center: centre, radius: radius - half, startAngle: last, endAngle: first, clockwise: true)
    path.addArc(center: point(start), radius: half, startAngle: first + .pi, endAngle: first + .pi * 2, clockwise: false)
    path.closeSubpath()
    return path
  }
}

struct NotchSpring: Equatable {
  struct Pace {
    let response, damping: CGFloat
    init(_ response: CGFloat, _ damping: CGFloat = 1) { (self.response, self.damping) = (response, damping) }
  }

  var value: CGFloat
  var goal: CGFloat
  private var speed: CGFloat = 0

  init(_ value: CGFloat, goal: CGFloat? = nil) {
    self.value = value
    self.goal = goal ?? value
  }

  var rests: Bool { abs(goal - value) < 0.002 && abs(speed) < 0.02 }

  mutating func advance(_ elapsed: CGFloat, _ pace: Pace) {
    guard !rests else { return settle() }
    (value, speed) = Self.advance(value, speed, to: goal, pace, elapsed)
  }

  mutating func settle() {
    value = goal
    speed = 0
  }

  static func advance(
    _ value: CGFloat, _ speed: CGFloat, to goal: CGFloat, _ pace: Pace, _ elapsed: CGFloat
  ) -> (CGFloat, CGFloat) {
    let omega = 2 * .pi / pace.response
    let next = speed + (omega * omega * (goal - value) - 2 * pace.damping * omega * speed) * elapsed
    return (value + next * elapsed, next)
  }
}
