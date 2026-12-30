import AppKit

/// A ring's colour says what is so, never whose it is: the face in it says that.
enum RingTone: Equatable, Sendable, CaseIterable {
  case idle, working, waiting, done, failed
}

struct RingInk: Equatable, Sendable {
  struct Shades: Equatable, Sendable {
    /// The track is the island's, on its black. The panel's is see-through.
    let fill, track: OKLCH

    init(_ fill: OKLCH, track: OKLCH) { (self.fill, self.track) = (fill, track) }
  }

  let dark: Shades
  let light: OKLCH
  /// A plain measure's track is grey, and so are yellow's and orange's: darkened, they are brown.
  private var hasPlainTrack = false

  private static let trackAlpha: CGFloat = 0.24

  private init(dark: Shades, light: OKLCH, hasPlainTrack: Bool = false) {
    (self.dark, self.light, self.hasPlainTrack) = (dark, light, hasPlainTrack)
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
    dark: Shades(OKLCH(0.94, 0, 0), track: OKLCH(0.36, 0, 0)), light: OKLCH(0.42, 0, 0), hasPlainTrack: true)
  static let working = RingInk(
    dark: Shades(OKLCH(0.76, 0.14, 240), track: OKLCH(0.36, 0.07, 245)), light: OKLCH(0.62, 0.17, 248))
  static let waiting = RingInk(
    dark: Shades(BolttyBrand.accentOnDark, track: idle.dark.track), light: BolttyBrand.accentOnLight, hasPlainTrack: true)
  static let done = RingInk(
    dark: Shades(OKLCH(0.87, 0.21, 142), track: OKLCH(0.38, 0.095, 145)), light: OKLCH(0.61, 0.17, 146))
  static let failed = RingInk(
    dark: Shades(OKLCH(0.69, 0.2, 22), track: OKLCH(0.34, 0.11, 22)), light: OKLCH(0.6, 0.225, 25))

  var fill: NSColor { .themed(light: light.color, dark: dark.fill.color) }
  var track: NSColor {
    hasPlainTrack
      ? PaletteInk.track : .themed(light: light.color(alpha: Self.trackAlpha), dark: dark.fill.color(alpha: Self.trackAlpha))
  }

  /// What stands on a disc of the ring's colour: black on a light one, as on Boltty's yellow.
  var onFill: NSColor {
    func ink(on shade: OKLCH) -> NSColor { shade.l > 0.65 ? .black : .white }
    return .themed(light: ink(on: light), dark: ink(on: dark.fill))
  }

  private static let nearly = RingInk(
    dark: Shades(OKLCH(0.735, 0.185, 53), track: idle.dark.track), light: OKLCH(0.735, 0.185, 53))
  private static let half = RingInk(dark: Shades(OKLCH(0.91, 0.18, 103), track: idle.dark.track), light: OKLCH(0.82, 0.17, 92))
  private static let full = RingInk(dark: done.dark, light: OKLCH(0.7, 0.2, 143))
  private static let scale: [(share: Double, ink: RingInk)] = [(0, failed), (0.2, nearly), (0.35, half), (0.5, full)]

  /// How much of a limit is left, as a battery says it but with no step between: green, yellow, orange, red.
  static func left(_ share: Double) -> RingInk {
    let above = scale.firstIndex { $0.share >= share } ?? scale.count - 1
    let (low, high) = (scale[max(0, above - 1)], scale[above])
    let place = high.share > low.share ? min(1, max(0, (share - low.share) / (high.share - low.share))) : 1
    func mix(_ a: OKLCH, _ b: OKLCH) -> OKLCH {
      OKLCH(a.l + (b.l - a.l) * place, a.c + (b.c - a.c) * place, a.h + (b.h - a.h) * place)
    }
    return RingInk(
      dark: Shades(mix(low.ink.dark.fill, high.ink.dark.fill), track: idle.dark.track),
      light: mix(low.ink.light, high.ink.light), hasPlainTrack: true)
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
