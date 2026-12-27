import AppKit

/// A ring's colour says what is so, never whose it is: the face in it says that.
enum RingTone: Equatable, Sendable, CaseIterable {
  case idle, working, waiting, done, failed
}

struct RingInk: Equatable, Sendable {
  struct Shades: Equatable, Sendable {
    let fill, track: OKLCH

    init(_ fill: OKLCH, track: OKLCH) { (self.fill, self.track) = (fill, track) }
  }

  let dark, light: Shades
  /// A plain measure's track is see-through, and so is orange's: a dark orange is brown.
  private var hasClearTrack = false

  private init(dark: Shades, light: Shades, hasClearTrack: Bool = false) {
    (self.dark, self.light, self.hasClearTrack) = (dark, light, hasClearTrack)
  }

  static func of(_ tone: RingTone) -> RingInk {
    switch tone {
    case .idle: idle
    case .working: working
    case .waiting: waiting
    case .done: done
    case .failed: failed
    }
  }

  static let idle = RingInk(
    dark: Shades(OKLCH(0.94, 0, 0), track: OKLCH(0.36, 0, 0)),
    light: Shades(OKLCH(0.42, 0, 0), track: OKLCH(0.89, 0, 0)), hasClearTrack: true)
  static let working = RingInk(
    dark: Shades(OKLCH(0.86, 0.145, 200), track: OKLCH(0.38, 0.065, 205)),
    light: Shades(OKLCH(0.62, 0.125, 220), track: OKLCH(0.9, 0.045, 210)))
  static let waiting = RingInk(
    dark: Shades(OKLCH(0.73, 0.185, 51), track: idle.dark.track),
    light: Shades(OKLCH(0.67, 0.19, 47), track: idle.light.track), hasClearTrack: true)
  static let done = RingInk(
    dark: Shades(OKLCH(0.87, 0.21, 142), track: OKLCH(0.38, 0.095, 145)),
    light: Shades(OKLCH(0.61, 0.17, 146), track: OKLCH(0.91, 0.07, 146)))
  static let failed = RingInk(
    dark: Shades(OKLCH(0.69, 0.2, 22), track: OKLCH(0.34, 0.11, 22)),
    light: Shades(OKLCH(0.6, 0.225, 25), track: OKLCH(0.92, 0.04, 22)))

  var fill: NSColor { .themed(light: light.fill.color, dark: dark.fill.color) }
  var track: NSColor {
    hasClearTrack ? AgentPaletteMetrics.planRingTrack : .themed(light: light.track.color, dark: dark.track.color)
  }

  /// What stands on a disc of the ring's colour.
  static let mark = NSColor.themed(light: .white, dark: .black)

  func shades(in appearance: NSAppearance) -> Shades { appearance.isDark ? dark : light }

  private static let half = RingInk(
    dark: Shades(OKLCH(0.91, 0.18, 103), track: idle.dark.track),
    light: Shades(OKLCH(0.82, 0.17, 92), track: idle.light.track))
  private static let full = RingInk(
    dark: done.dark, light: Shades(OKLCH(0.7, 0.2, 143), track: idle.light.track))
  private static let scale: [(share: Double, ink: RingInk)] = [(0, failed), (0.2, waiting), (0.5, half), (0.8, full)]

  /// How much of a limit is left, as a battery says it but with no step between: green, yellow, orange, red.
  static func left(_ share: Double) -> RingInk {
    let above = scale.firstIndex { $0.share >= share } ?? scale.count - 1
    let (low, high) = (scale[max(0, above - 1)], scale[above])
    let place = high.share > low.share ? min(1, max(0, (share - low.share) / (high.share - low.share))) : 1
    func mix(_ from: Shades, _ to: Shades, track: OKLCH) -> Shades {
      func shade(_ a: OKLCH, _ b: OKLCH) -> OKLCH {
        OKLCH(a.l + (b.l - a.l) * place, a.c + (b.c - a.c) * place, a.h + (b.h - a.h) * place)
      }
      return Shades(shade(from.fill, to.fill), track: track)
    }
    return RingInk(
      dark: mix(low.ink.dark, high.ink.dark, track: idle.dark.track),
      light: mix(low.ink.light, high.ink.light, track: idle.light.track), hasClearTrack: true)
  }
}

/// A plan's limit as every ring says it: what is left, in the colour of how much that is. Spent, it is whole and red.
struct LimitRing: Equatable, Sendable {
  let ink: RingInk
  let share: Double

  init(left percent: Int) {
    let left = min(1, max(0, Double(percent) / 100))
    (ink, share) = (.left(left), left > 0 ? left : 1)
  }
}
