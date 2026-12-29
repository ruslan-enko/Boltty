import AppKit

/// The colours of a card that says something has happened: a dark grey, on light a pale one, with one flat hue
/// that says what kind of thing it is, and a quiet step of that hue under the button to press.
struct SignalInk: Equatable {
  let tone: RingTone

  init(_ tone: RingTone) { self.tone = tone }

  static let ground = grey(light: 0.945, dark: 0.275)
  static let groundLit = grey(light: 0.88, dark: 0.35)
  static let words = NSColor.themed(light: .black, dark: .white)
  static let detail = NSColor.themed(light: .black.withAlphaComponent(0.6), dark: .white.withAlphaComponent(0.64))
  static let rest = grey(light: 0.79, dark: 0.47)
  static let button = grey(light: 0.88, dark: 0.385)
  static let buttonHover = grey(light: 0.835, dark: 0.455)
  static let option = grey(light: 0.915, dark: 0.32)

  /// The ticks, the bright button and what a person is to see first.
  var mark: NSColor { tone == .idle ? Self.words : RingInk.of(tone).fill }
  /// The sign and words in the hue, on light a step deeper: read, not only seen.
  var accent: NSColor {
    switch tone {
    case .idle: Self.words
    case .working: .themed(light: OKLCH(0.52, 0.11, 226).color, dark: mark)
    case .waiting: .themed(light: OKLCH(0.56, 0.17, 43).color, dark: mark)
    case .done: .themed(light: OKLCH(0.51, 0.145, 147).color, dark: mark)
    case .failed: .themed(light: OKLCH(0.55, 0.21, 25).color, dark: mark)
    }
  }
  var buttonWords: NSColor {
    switch tone {
    case .idle: Self.words
    case .working: .themed(light: OKLCH(0.46, 0.095, 228).color, dark: mark)
    case .waiting: .themed(light: OKLCH(0.51, 0.15, 42).color, dark: mark)
    case .done: .themed(light: OKLCH(0.46, 0.13, 147).color, dark: mark)
    case .failed: .themed(light: OKLCH(0.5, 0.195, 25).color, dark: mark)
    }
  }

  /// The button to press: on a card that waits for the person it is the brightest thing there, elsewhere a quiet step.
  var press: NSColor { tone == .waiting ? mark : dim }
  var pressHover: NSColor {
    tone == .waiting ? .themed(light: OKLCH(0.62, 0.19, 46).color, dark: OKLCH(0.79, 0.165, 56).color) : dimHover
  }
  var pressWords: NSColor { tone == .waiting ? .black : buttonWords }

  var dim: NSColor { shade(0) }
  var dimHover: NSColor { shade(1) }

  private static func grey(light: Double, dark: Double) -> NSColor {
    .themed(light: OKLCH(light, 0, 0).color, dark: OKLCH(dark, 0.012, 75).color)
  }

  private func shade(_ step: Double) -> NSColor {
    func pair(_ light: OKLCH, _ dark: OKLCH) -> NSColor {
      .themed(
        light: OKLCH(light.l - 0.04 * step, light.c * (1 + 0.5 * step), light.h).color,
        dark: OKLCH(dark.l + 0.07 * step, dark.c, dark.h).color)
    }
    return switch tone {
    case .idle: pair(OKLCH(0.88, 0, 0), OKLCH(0.39, 0.012, 75))
    case .working: pair(OKLCH(0.89, 0.045, 215), OKLCH(0.38, 0.065, 205))
    case .waiting: pair(OKLCH(0.885, 0.055, 62), OKLCH(0.36, 0.09, 48))
    case .done: pair(OKLCH(0.89, 0.065, 147), OKLCH(0.39, 0.095, 145))
    case .failed: pair(OKLCH(0.88, 0.05, 20), OKLCH(0.335, 0.105, 20))
    }
  }
}
