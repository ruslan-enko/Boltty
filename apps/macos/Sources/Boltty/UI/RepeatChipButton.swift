import AppKit

final class RepeatChipButton: PaletteIconButton {
  private let glyph = NSImageView()
  private let words = NSTextField(labelWithString: "")
  private static var chipFont: NSFont { roundedAppFont(size: AgentPaletteMetrics.folderChipFontSize(chat: true)) }
  private static let glyphSide: CGFloat = 15
  private static let glyphGap: CGFloat = 5

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    isBordered = false
    bezelStyle = .regularSquare
    imagePosition = .noImage
    title = ""
    opensMenuOnPress = true
    glyph.image = BolttyIcon.clock.image(size: Self.glyphSide)
    glyph.imageScaling = .scaleProportionallyUpOrDown
    addSubview(glyph)
    words.font = Self.chipFont
    words.maximumNumberOfLines = 1
    words.isSelectable = false
    words.lineBreakMode = .byClipping
    addSubview(words)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ text: String) {
    words.stringValue = text
    needsLayout = true
  }

  static func width(of text: String) -> CGFloat {
    let measured = ceil(NSAttributedString(string: text, attributes: [.font: chipFont]).size().width)
    return measured + glyphSide + glyphGap + AgentPaletteMetrics.modelChipPadding * 2
  }

  override func applyTint() {
    super.applyTint()
    glyph.contentTintColor = contentTintColor
    words.textColor = contentTintColor
  }

  override func layout() {
    super.layout()
    let padding = AgentPaletteMetrics.modelChipPadding
    glyph.frame = NSRect(
      x: padding, y: ((bounds.height - Self.glyphSide) / 2).rounded(),
      width: Self.glyphSide, height: Self.glyphSide)
    let height = ceil(words.fittingSize.height)
    let x = padding + Self.glyphSide + Self.glyphGap
    words.frame = NSRect(
      x: x, y: ((bounds.height - height) / 2).rounded(),
      width: max(0, bounds.width - x - padding), height: height)
  }
}
