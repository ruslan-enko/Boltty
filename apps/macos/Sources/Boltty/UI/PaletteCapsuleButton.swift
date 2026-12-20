import AppKit

final class GlassPillLabelButton: PaletteIconButton {
  static var horizontalInset: CGFloat { AgentPaletteMetrics.paletteWordButtonInset }

  var isPrimary = false {
    didSet { if isPrimary != oldValue { applyChrome() } }
  }

  var isAccent = false {
    didSet { if isAccent != oldValue { applyChrome() } }
  }

  var leadingIcon: BolttyIcon? {
    didSet {
      applyTitle()
      invalidateIntrinsicContentSize()
    }
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    configure()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func configure() {
    isBordered = false
    bezelStyle = .regularSquare
    focusRingType = .none
    imagePosition = .noImage
    wantsLayer = true
    cornerRadius = AgentPaletteMetrics.paletteWordButtonCorner
    pressScale = AgentPaletteMetrics.controlPressedScale
    applyChrome()
  }

  private func applyChrome() {
    if isPrimary, isAccent {
      restingBackground = BolttyBrand.accentOnGlass
      hoverBackground = BolttyBrand.accentOnGlassHover
      restingTint = .black
      hoverTint = .black
    } else if isPrimary {
      restingBackground = .white
      hoverBackground = NSColor.white.withAlphaComponent(0.85)
      restingTint = .black
      hoverTint = .black
    } else {
      restingBackground = NSColor.white.withAlphaComponent(PaletteInk.contrasted(0.04))
      hoverBackground = NSColor.white.withAlphaComponent(PaletteInk.contrasted(0.09))
      restingTint = .white
      hoverTint = .white
    }
    applyTitle()
  }

  override var title: String {
    get { word }
    set { word = newValue; applyTitle() }
  }
  private var word = ""

  override func applyTint() {
    if isPrimary {
      let full: NSColor = isAccent ? BolttyBrand.accentOnGlass : .white
      let fill: NSColor = isEnabled ? full : full.withAlphaComponent(0.4)
      if restingBackground != fill { restingBackground = fill }
    }
    super.applyTint()
    applyTitle()
  }

  override var isEnabled: Bool {
    didSet { applyTint() }
  }

  var titleFontSize: CGFloat = AgentPaletteMetrics.glassButtonFontSize {
    didSet { applyTitle(); invalidateIntrinsicContentSize() }
  }
  var horizontalPadding: CGFloat = GlassPillLabelButton.horizontalInset {
    didSet { invalidateIntrinsicContentSize() }
  }
  var height: CGFloat = AgentPaletteMetrics.paletteWordButtonHeight {
    didSet { invalidateIntrinsicContentSize() }
  }

  private func applyTitle() {
    let colour: NSColor
    if !isEnabled {
      colour = isPrimary ? NSColor.black.withAlphaComponent(0.35) : PaletteInk.tertiary
    } else {
      colour = isHovered ? hoverTint : restingTint
    }
    let words = NSMutableAttributedString()
    let font = roundedAppFont(size: titleFontSize, weight: .medium)
    if let leadingIcon,
       let picture = leadingIcon.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.deckActionIcon), colour: colour) {
      let attachment = NSTextAttachment()
      attachment.image = picture
      let side = picture.size.height
      attachment.bounds = NSRect(x: 0, y: (font.capHeight - side) / 2, width: picture.size.width, height: side)
      words.append(NSAttributedString(attachment: attachment))
      let gap = NSTextAttachment()
      gap.bounds = NSRect(x: 0, y: 0, width: AgentPaletteMetrics.deckActionIconGap, height: 1)
      words.append(NSAttributedString(attachment: gap))
    }
    words.append(NSAttributedString(
      string: word,
      attributes: [.font: roundedAppFont(size: titleFontSize, weight: .medium), .foregroundColor: colour]
    ))
    attributedTitle = words
  }

  override var intrinsicContentSize: NSSize {
    NSSize(
      width: super.intrinsicContentSize.width + horizontalPadding * 2,
      height: height
    )
  }

}


@MainActor
final class GlassPillButton: NSView {
  let button = GlassPillLabelButton(frame: .zero)

  static func titled(_ title: String) -> GlassPillButton {
    let wrapper = GlassPillButton(frame: .zero)
    wrapper.title = title
    return wrapper
  }

  var title: String {
    get { button.title }
    set { button.title = newValue }
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    button.translatesAutoresizingMaskIntoConstraints = false
    addSubview(button)
    NSLayoutConstraint.activate([
      button.leadingAnchor.constraint(equalTo: leadingAnchor),
      button.trailingAnchor.constraint(equalTo: trailingAnchor),
      button.topAnchor.constraint(equalTo: topAnchor),
      button.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var intrinsicContentSize: NSSize { button.intrinsicContentSize }
}
