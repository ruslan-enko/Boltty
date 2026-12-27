import AppKit

enum NotchInk {
  static let primary = NSColor.white.withAlphaComponent(0.95)
  static let secondary = NSColor.white.withAlphaComponent(0.62)
  static let well = NSColor.white.withAlphaComponent(0.1)
  static let button = NSColor.white.withAlphaComponent(0.13)
  static let buttonHover = NSColor.white.withAlphaComponent(0.2)
  static let room = NSColor.white.withAlphaComponent(0.13)

  static func color(_ kind: NotchStep.Kind) -> NSColor {
    switch kind {
    case .read: ColorScale.blue.color(400)
    case .edit: ColorScale.green.color(300)
    case .run: ColorScale.yellow.color(300)
    case .think: NSColor(oklch: 0.64, 0.17, 300)
    }
  }

  static func color(_ tint: NotchRing.Tint, look: MascotLook) -> NSColor {
    switch tint {
    case .agent: name(look)
    case .waiting: ColorScale.orange.color(400)
    case .done: ColorScale.green.color(300)
    case .failed: ColorScale.red.color(400)
    case .stopped: ColorScale.neutral.color(400)
    }
  }

  static func hover(_ tint: NotchRing.Tint, look: MascotLook) -> NSColor {
    OklabGradient.mix(color(tint, look: look), .white, 0.2)
  }

  static func sweep(_ tint: NotchRing.Tint, look: MascotLook) -> NotchSweep {
    switch tint {
    case .agent:
      let stops = look.palette.stops
      return NotchSweep(lit(stops[0]), lit(stops[min(4, stops.count - 1)]))
    case .waiting: return NotchSweep(OKLCH(0.8, 0.165, 66), OKLCH(0.75, 0.185, 54))
    case .done: return NotchSweep(OKLCH(0.88, 0.17, 152), OKLCH(0.79, 0.19, 148))
    case .failed: return NotchSweep(OKLCH(0.74, 0.18, 28), OKLCH(0.64, 0.22, 24))
    case .stopped: return NotchSweep(OKLCH(0.78, 0, 0), OKLCH(0.6, 0, 0))
    }
  }

  static func sweep(_ gauge: NotchCard.Gauge.Tint) -> NotchSweep {
    switch gauge {
    case .limit: NotchSweep(OKLCH(0.8, 0.11, 240), OKLCH(0.66, 0.18, 256))
    case .context: NotchSweep(OKLCH(0.84, 0.1, 310), OKLCH(0.68, 0.16, 300))
    case .lines: NotchSweep(ColorScale.green.step(300), ColorScale.green.step(300))
    }
  }

  static let grown = OKLCH(0.88, 0.09, 235).color
  static let removed = ColorScale.red.color(400)

  private static func lit(_ stop: OKLCH) -> OKLCH {
    OKLCH(max(stop.l, 0.64), min(0.24, max(0.06, stop.c * 1.15)), stop.h)
  }

  private static func name(_ look: MascotLook) -> NSColor {
    let ends = sweep(.agent, look: look)
    let loud = ends.from.chroma > ends.to.chroma ? ends.from : ends.to
    return OKLCH(max(loud.l, 0.76), loud.chroma, loud.oklch.h).color
  }
}

struct NotchSweep: Equatable {
  var from: Oklab
  var to: Oklab

  init(_ from: OKLCH, _ to: OKLCH) { (self.from, self.to) = (from.oklab, to.oklab) }

  func at(_ place: Double) -> Oklab { Oklab.mix(from, to, min(1, max(0, place))) }

  func mixed(with other: NotchSweep, _ share: Double) -> NotchSweep {
    guard share > 0 else { return self }
    var mixed = self
    mixed.from = Oklab.mix(from, other.from, min(1, share))
    mixed.to = Oklab.mix(to, other.to, min(1, share))
    return mixed
  }
}

extension Oklab {
  var wide: NSColor { let place = oklch; return NSColor(oklch: place.l, place.c, place.h) }
}
