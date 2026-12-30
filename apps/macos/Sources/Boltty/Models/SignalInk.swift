import AppKit

/// The colours of a card that says something has happened. Its hue says what kind of thing it is, in the sign and, where
/// it waits for the person, in the button to press, Boltty's yellow; everything else is the panel's own ink.
struct SignalInk: Equatable {
  let tone: RingTone

  init(_ tone: RingTone) { self.tone = tone }

  var mark: NSColor { tone == .idle ? PaletteInk.solid : RingInk.of(tone).fill }
  var press: NSColor { tone == .waiting ? mark : PaletteInk.action }
  var pressHover: NSColor { tone == .waiting ? BolttyBrand.accentHover : PaletteInk.actionHover }
  var pressWords: NSColor { tone == .waiting ? RingInk.waiting.onFill : PaletteInk.onAction }
}
