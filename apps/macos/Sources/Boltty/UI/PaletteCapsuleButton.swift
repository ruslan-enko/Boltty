import AppKit

final class GlassPillLabelButton: PaletteIconButton {
  static var horizontalInset: CGFloat { AgentPaletteMetrics.wordButtonInset }

  var isPrimary = false {
    didSet { if isPrimary != oldValue { applyChrome() } }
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
    cornerRadius = AgentPaletteMetrics.wordButtonCorner
    pressScale = AgentPaletteMetrics.controlPressedScale
    applyChrome()
  }

  private func applyChrome() {
    if isPrimary {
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
    applyEdge()
    applyTitle()
  }

  override func layout() {
    super.layout()
    applyEdge()
  }

  private func applyEdge() {
    layer?.borderWidth = isPrimary ? 0 : AgentPaletteMetrics.wordButtonHairline
    layer?.borderColor = NSColor.white.withAlphaComponent(
      PaletteInk.contrasted(isEnabled ? 0.16 : 0.08)
    ).cgColor
  }

  override var title: String {
    get { word }
    set { word = newValue; applyTitle() }
  }
  private var word = ""

  override func applyTint() {
    if isPrimary {
      let fill: NSColor = isEnabled ? .white : NSColor.white.withAlphaComponent(0.4)
      if restingBackground != fill { restingBackground = fill }
    }
    super.applyTint()
    applyTitle()
    applyEdge()
  }

  override var isEnabled: Bool {
    didSet { applyTint() }
  }

  var titleFontSize: CGFloat = AgentPaletteMetrics.glassButtonFontSize {
    didSet { applyTitle(); invalidateIntrinsicContentSize() }
  }
  var height: CGFloat = AgentPaletteMetrics.glassButtonHeight {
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
    words.append(NSAttributedString(
      string: word,
      attributes: [.font: roundedAppFont(size: titleFontSize, weight: .medium), .foregroundColor: colour]
    ))
    attributedTitle = words
  }

  override var intrinsicContentSize: NSSize {
    NSSize(
      width: super.intrinsicContentSize.width + Self.horizontalInset * 2,
      height: height
    )
  }

}


@MainActor
final class GlassPillButton: NSView {
  let button = GlassPillLabelButton(frame: .zero)
  var usesSystemGlassForTesting: Bool { button.isBordered && button.bezelStyle == .glass }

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
