import AppKit

enum NotchInk {
  static let primary = NSColor.white.withAlphaComponent(0.95)
  static let secondary = NSColor.white.withAlphaComponent(0.62)
  /// On pure black the panel's own fills are not seen.
  static let fill = NSColor.white.withAlphaComponent(0.2)
  static let fillHover = NSColor.white.withAlphaComponent(0.28)
}

/// The island is black on either theme, so its rings are always the dark ones.
struct NotchShades: Equatable {
  var fill, track: Oklab

  init(_ tone: RingTone) { self.init(RingInk.of(tone)) }

  init(_ ink: RingInk) {
    let ink = ink.dark
    (fill, track) = (ink.fill.oklab, ink.track.oklab)
  }

  func mixed(with other: NotchShades, _ share: Double) -> NotchShades {
    var mixed = self
    for part in [\NotchShades.fill, \.track] {
      mixed[keyPath: part] = Oklab.mix(self[keyPath: part], other[keyPath: part], min(1, max(0, share)))
    }
    return mixed
  }
}

extension Oklab {
  var wide: NSColor { let place = oklch; return NSColor(oklch: place.l, place.c, place.h) }
}
