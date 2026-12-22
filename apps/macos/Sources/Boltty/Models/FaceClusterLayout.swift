import CoreGraphics

enum FaceClusterLayout {
  static let capacity = 5

  static func frames(count: Int, front: CGFloat) -> [CGRect] {
    guard count > 0, front > 0 else { return [] }
    let count = min(count, capacity)
    let behind = shoulders(count: count)
    let minX = behind.map(\.x).min() ?? 0
    let minY = behind.map(\.y).min() ?? 0
    func grid(_ value: CGFloat) -> CGFloat { (value * 2).rounded() / 2 }
    let placed = behind.map { place in
      CGRect(
        x: grid((place.x - minX) * front), y: grid((place.y - minY) * front),
        width: grid(place.side * front), height: grid(place.side * front))
    }
    let hero = CGRect(
      x: grid(-minX * front), y: grid(-minY * front),
      width: front, height: front)
    return placed + [hero]
  }

  private static func shoulders(count: Int) -> [(x: CGFloat, y: CGFloat, side: CGFloat)] {
    switch count {
    case 2:
      return [(x: -0.40, y: -0.04, side: 0.72)]
    case 3:
      return [
        (x: -0.28, y: -0.14, side: 0.60),
        (x: 0.68, y: -0.14, side: 0.60),
      ]
    case 4:
      return [
        (x: -0.26, y: 0.08, side: 0.56),
        (x: 0.70, y: 0.08, side: 0.56),
        (x: 0.22, y: -0.16, side: 0.50),
      ]
    case 5...:
      return [
        (x: -0.20, y: -0.16, side: 0.50),
        (x: 0.70, y: -0.16, side: 0.50),
        (x: -0.24, y: 0.36, side: 0.54),
        (x: 0.70, y: 0.36, side: 0.54),
      ]
    default:
      return []
    }
  }
}
