import Foundation

enum ScrollEdgeFade {
  static let smoothstep: [(t: CGFloat, s: CGFloat)] = (0...12).map { step in
    let t = CGFloat(step) / 12
    return (t, t * t * (3 - 2 * t))
  }

  static func ramp(from: CGFloat, to: CGFloat, alpha a: CGFloat, _ b: CGFloat) -> [(y: CGFloat, alpha: CGFloat)] {
    smoothstep.map { (from + (to - from) * $0.t, a + (b - a) * $0.s) }
  }
}
