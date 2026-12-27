import AppKit

struct NotchOutline {
  private static let notchCorner: CGFloat = 10
  private static let flare: CGFloat = 8
  private static let stick: CGFloat = 5
  private static let snap: CGFloat = 3

  let pose: NotchPose
  let geometry: NotchGeometry

  var island: CGPath {
    let body = pose.body
    guard body.width > 1, body.height > 1 else { return CGMutablePath() }
    guard geometry.hasNotch else {
      let corner = min(NotchGeometry.cardCorner, body.height / 2, body.width / 2)
      return CGPath(roundedRect: body, cornerWidth: corner, cornerHeight: corner, transform: nil)
    }
    let notch = geometry.localNotch
    let grown = max(0, body.height - notch.height)
    let corner = min(NotchGeometry.cardCorner, Self.notchCorner + grown * 0.6, body.width / 2 / Self.reach)
    let flare = min(Self.flare, max(0, notch.minX - body.minX))
    let path = CGMutablePath()
    path.move(to: CGPoint(x: body.minX - flare, y: 0))
    path.addArc(
      tangent1End: CGPoint(x: body.minX, y: 0), tangent2End: CGPoint(x: body.minX, y: flare + 1), radius: flare)
    Self.turn(path, at: CGPoint(x: body.minX, y: body.maxY), corner, isLeft: true)
    Self.turn(path, at: CGPoint(x: body.maxX, y: body.maxY), corner, isLeft: false)
    path.addLine(to: CGPoint(x: body.maxX, y: flare))
    path.addArc(
      tangent1End: CGPoint(x: body.maxX, y: 0), tangent2End: CGPoint(x: body.maxX + flare + 1, y: 0), radius: flare)
    path.closeSubpath()
    return path
  }

  private static let reach: CGFloat = 1.528665

  /// The system's continuous corner, as `cornerCurve` draws it: a path has none of its own.
  private static func turn(_ path: CGMutablePath, at corner: CGPoint, _ radius: CGFloat, isLeft: Bool) {
    let side: CGFloat = isLeft ? 1 : -1
    func place(_ along: CGFloat, _ up: CGFloat) -> CGPoint {
      CGPoint(x: corner.x + side * along * radius, y: corner.y - up * radius)
    }
    let down = [
      (0, reach), (0, 1.088493), (0, 0.868407), (0.074911, 0.631494), (0.169060, 0.372824),
      (0.372824, 0.169060), (0.631494, 0.074911), (0.868407, 0), (1.088493, 0), (reach, 0),
    ].map { place($0.0, $0.1) }
    let way = isLeft ? down : down.reversed()
    path.addLine(to: way[0])
    for part in stride(from: 1, to: way.count, by: 3) {
      path.addCurve(to: way[part + 2], control1: way[part], control2: way[part + 1])
    }
  }

  static func drop(_ beads: [NotchPose.Seat], ground: (CGFloat) -> CGFloat) -> CGPath? {
    guard let front = beads.first else { return nil }
    let radius = ground(front.ring)
    var points = [CGPoint(x: front.x, y: front.y)]
    for bead in beads.dropFirst() {
      let last = points[points.count - 1]
      let share = min(1, max(0, bead.bead))
      points.append(CGPoint(x: last.x + (bead.x - last.x) * share, y: last.y + (bead.y - last.y) * share))
    }
    var path = CGPath(
      ellipseIn: CGRect(x: front.x - radius, y: front.y - radius, width: radius * 2, height: radius * 2), transform: nil)
    for (from, to) in zip(points, points.dropFirst()) where hypot(to.x - from.x, to.y - from.y) > 0.1 {
      let line = CGMutablePath()
      line.move(to: from)
      line.addLine(to: to)
      path = path.union(line.copy(strokingWithWidth: radius * 2, lineCap: .round, lineJoin: .round, miterLimit: 1))
    }
    return path
  }

  func neck(_ front: NotchPose.Seat) -> CGPath? {
    let wall = pose.minX, radius = geometry.ground(front.ring)
    let away = wall - front.x - radius
    guard away > -radius * 2, away < Self.snap, front.y + radius < pose.bottom + 1 else { return nil }
    let stick = Self.stick * min(1, (away + radius * 2) / radius) * (away > 0 ? 1 - away / Self.snap : 1)
    let across = radius + away - stick, slant = radius + stick
    let height = (slant * slant - across * across).squareRoot()
    guard height.isFinite, height > stick else { return nil }
    let turn = atan2(height, -across)
    let path = CGMutablePath()
    path.move(to: CGPoint(x: wall + 1, y: front.y - height))
    path.addArc(
      center: CGPoint(x: wall - stick, y: front.y - height), radius: stick, startAngle: 0, endAngle: turn, clockwise: false)
    path.addArc(
      center: CGPoint(x: wall - stick, y: front.y + height), radius: stick, startAngle: -turn, endAngle: 0, clockwise: false)
    path.addLine(to: CGPoint(x: wall + 1, y: front.y + height))
    path.closeSubpath()
    return path
  }
}
