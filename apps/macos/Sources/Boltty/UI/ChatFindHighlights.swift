import AppKit

@MainActor
final class ChatFindHighlights {
  enum Target {
    case text(NSTextView)
    case field(NSTextField)

    var view: NSView {
      switch self {
      case let .text(view): view
      case let .field(field): field
      }
    }
  }

  struct Match {
    let target: Target
    let range: NSRange
  }

  private(set) var matches: [Match] = []
  private var litTexts: [NSTextView] = []
  private var litFields: [(field: NSTextField, original: NSAttributedString, painted: NSAttributedString)] = []
  private var current: Int?

  static var matchFill: NSColor { PaletteInk.selectedFill }
  static var currentFill: NSColor { BolttyBrand.accent }
  static var currentInk: NSColor { .black }

  @discardableResult
  func light(_ targets: [Target], query: String) -> Int {
    clear()
    for target in targets {
      switch target {
      case let .text(view):
        let ranges = ChatFind.ranges(of: query, in: view.string)
        guard !ranges.isEmpty, let layout = view.layoutManager else { continue }
        for range in ranges {
          layout.addTemporaryAttribute(.backgroundColor, value: Self.matchFill, forCharacterRange: range)
          matches.append(Match(target: target, range: range))
        }
        litTexts.append(view)
      case let .field(field):
        let ranges = ChatFind.ranges(of: query, in: field.stringValue)
        guard !ranges.isEmpty else { continue }
        litFields.append((field, field.attributedStringValue, field.attributedStringValue))
        matches += ranges.map { Match(target: target, range: $0) }
      }
    }
    paintFields()
    return matches.count
  }

  func show(_ index: Int?) {
    let shown = index.flatMap { matches.indices.contains($0) ? $0 : nil }
    guard shown != current else { return }
    if let old = current, matches.indices.contains(old), case let .text(view) = matches[old].target {
      view.layoutManager?.removeTemporaryAttribute(.foregroundColor, forCharacterRange: matches[old].range)
      view.layoutManager?.addTemporaryAttribute(
        .backgroundColor, value: Self.matchFill, forCharacterRange: matches[old].range)
    }
    current = shown
    if let shown, case let .text(view) = matches[shown].target {
      view.layoutManager?.addTemporaryAttributes(
        [.backgroundColor: Self.currentFill, .foregroundColor: Self.currentInk],
        forCharacterRange: matches[shown].range)
    }
    paintFields()
  }

  func clear() {
    for view in litTexts {
      let whole = NSRange(location: 0, length: (view.string as NSString).length)
      view.layoutManager?.removeTemporaryAttribute(.backgroundColor, forCharacterRange: whole)
      for match in matches where match.target.view === view && NSMaxRange(match.range) <= whole.length {
        view.layoutManager?.removeTemporaryAttribute(.foregroundColor, forCharacterRange: match.range)
      }
    }
    for lit in litFields where lit.field.attributedStringValue == lit.painted {
      lit.field.attributedStringValue = lit.original
    }
    litTexts = []
    litFields = []
    matches = []
    current = nil
  }

  func rect(of index: Int, in view: NSView) -> NSRect? {
    guard matches.indices.contains(index) else { return nil }
    let match = matches[index]
    switch match.target {
    case let .text(text):
      guard let layout = text.layoutManager, let container = text.textContainer,
            NSMaxRange(match.range) <= (text.string as NSString).length
      else { return nil }
      let glyphs = layout.glyphRange(forCharacterRange: match.range, actualCharacterRange: nil)
      let local = layout.boundingRect(forGlyphRange: glyphs, in: container)
        .offsetBy(dx: text.textContainerOrigin.x, dy: text.textContainerOrigin.y)
      return view.convert(local, from: text)
    case let .field(field):
      return view.convert(field.bounds, from: field)
    }
  }

  private func paintFields() {
    for index in litFields.indices {
      let lit = litFields[index]
      guard lit.field.attributedStringValue == lit.painted else { continue }
      let painted = NSMutableAttributedString(attributedString: lit.original)
      for (place, match) in matches.enumerated() where match.target.view === lit.field {
        guard NSMaxRange(match.range) <= painted.length else { continue }
        if place == current {
          painted.addAttributes(
            [.backgroundColor: Self.currentFill, .foregroundColor: Self.currentInk], range: match.range)
        } else {
          painted.addAttribute(.backgroundColor, value: Self.matchFill, range: match.range)
        }
      }
      lit.field.attributedStringValue = painted
      litFields[index].painted = lit.field.attributedStringValue
    }
  }
}
