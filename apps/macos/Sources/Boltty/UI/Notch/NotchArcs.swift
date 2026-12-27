import AppKit

struct NotchArcs {
  struct Part {
    var share: CGFloat
    var fill: CGFloat
    var color: NSColor?
    var track: NSColor?
  }

  static let openSpan: CGFloat = 280

  var centre: CGPoint
  var size: CGFloat
  var line: CGFloat
  var span = openSpan
  var gap: CGFloat = 2.5
  var track: CGFloat = 0.3
  var sweep: NotchSweep
  var parts: [Part]

  private var radius: CGFloat { (size - line) / 2 }

  func draw(in context: CGContext) {
    guard radius > 0, line > 0.2 else { return }
    let sum = parts.reduce(0) { $0 + max(0, $1.share) }
    guard sum > 0 else { return }
    let cap = degrees(line / 2), isWhole = span > 359
    let seams = gap < 0 || parts.count { $0.share > 0.002 } > 1
    let half = seams ? degrees(gap) / 2 : 0
    var start = -span / 2
    let tracks = CGMutablePath(), fills = CGMutablePath()
    var own: [(path: CGPath, color: NSColor)] = []
    for part in parts {
      let length = span * max(0, part.share) / sum
      defer { start += length }
      guard length > 0.05 else { continue }
      let from = start + cap + (isWhole || start > -span / 2 + 0.01 ? half : 0)
      let to = start + length - cap - (isWhole || start + length < span / 2 - 0.01 ? half : 0)
      let isUnbroken = isWhole && !seams
      let way = isUnbroken ? arc(-180, 180, room: length) : arc(from, to, room: length)
      if let color = part.track ?? part.color?.withAlphaComponent(track) { own.append((way, color)) } else { tracks.addPath(way) }
      guard part.fill > 0.004 else { continue }
      let reached = isUnbroken && part.fill > 0.995
        ? way : arc(from, from + (to - from) * min(1.02, part.fill), room: length)
      if let color = part.color { own.append((reached, color)) } else { fills.addPath(reached) }
    }
    pour(tracks, alpha: track, in: context)
    for (path, color) in own {
      context.addPath(path)
      context.setFillColor(color.cgColor)
      context.fillPath()
    }
    pour(fills, alpha: 1, in: context)
  }

  private func pour(_ path: CGPath, alpha: CGFloat, in context: CGContext) {
    guard !path.isEmpty else { return }
    let steps = 12
    // Closed and unbroken, the colours run up both sides alike: end to start they met in a seam at the foot.
    let folds = parts.count > 1 ? 0 : Double(max(0, span - Self.openSpan) / (360 - Self.openSpan))
    let colors = (0...steps).map { step in
      let place = Double(step) / Double(steps)
      return sweep.at(place + folds * (1 - abs(2 * place - 1) - place)).wide.withAlphaComponent(alpha).cgColor
    }
    let places = (0...steps).map { (360 - span) / 720 + CGFloat($0) / CGFloat(steps) * span / 360 }
    guard let gradient = CGGradient(
      colorsSpace: CGColorSpace(name: CGColorSpace.displayP3), colors: colors as CFArray, locations: places) else { return }
    context.saveGState()
    context.addPath(path)
    context.clip()
    CGContextDrawConicGradient(context, gradient, centre, .pi / 2)
    context.restoreGState()
  }

  func degrees(_ length: CGFloat) -> CGFloat { length / max(radius, 0.1) * 180 / .pi }

  func point(_ degrees: CGFloat, out: CGFloat = 0) -> CGPoint {
    let turn = degrees * .pi / 180
    return CGPoint(x: centre.x + (radius + out) * sin(turn), y: centre.y - (radius + out) * cos(turn))
  }

  private func arc(_ from: CGFloat, _ to: CGFloat, room: CGFloat) -> CGPath {
    let half = line / 2
    guard to - from > 0.05 else {
      let dot = half * min(1, room / max(0.1, degrees(line)))
      let middle = point((from + to) / 2)
      return CGPath(ellipseIn: CGRect(x: middle.x - dot, y: middle.y - dot, width: dot * 2, height: dot * 2), transform: nil)
    }
    let path = CGMutablePath()
    guard to - from < 359.5 else {
      path.addArc(center: centre, radius: radius + half, startAngle: 0, endAngle: .pi * 2, clockwise: false)
      path.closeSubpath()
      path.addArc(center: centre, radius: radius - half, startAngle: .pi * 2, endAngle: 0, clockwise: true)
      path.closeSubpath()
      return path
    }
    let first = (from - 90) * .pi / 180, last = (to - 90) * .pi / 180
    path.addArc(center: centre, radius: radius + half, startAngle: first, endAngle: last, clockwise: false)
    path.addArc(center: point(to), radius: half, startAngle: last, endAngle: last + .pi, clockwise: false)
    path.addArc(center: centre, radius: radius - half, startAngle: last, endAngle: first, clockwise: true)
    path.addArc(center: point(from), radius: half, startAngle: first + .pi, endAngle: first + .pi * 2, clockwise: false)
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
