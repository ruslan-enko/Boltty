import AppKit

final class GlassPillLabelButton: PaletteIconButton {
  static var horizontalInset: CGFloat { AgentPaletteMetrics.paletteWordButtonInset }

  var isPrimary = false {
    didSet { if isPrimary != oldValue { applyChrome() } }
  }

  var leadingIcon: BolttyIcon? {
    didSet {
      applyTitle()
      invalidateIntrinsicContentSize()
    }
  }

  var trailingIcon: BolttyIcon? {
    didSet {
      applyTitle()
      invalidateIntrinsicContentSize()
    }
  }

  /// On a card that says something happened: a grey capsule, or the quiet step of the card's hue under words in it.
  var signal: SignalInk? {
    didSet {
      guard signal != oldValue else { return }
      cornerRadius = signal == nil ? AgentPaletteMetrics.paletteWordButtonCorner : nil
      horizontalPadding = signal == nil ? Self.horizontalInset : AgentPaletteMetrics.signalButtonInset
      height = signal == nil ? AgentPaletteMetrics.paletteWordButtonHeight : AgentPaletteMetrics.signalButtonHeight
      applyChrome()
    }
  }

  var isBare = false {
    didSet { if isBare != oldValue { applyChrome() } }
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

  private static let bareHoverFill = PaletteInk.tint(dark: 0.06, light: 0.06)
  private static let quietFill = PaletteInk.tint(dark: 0.08, light: 0.05)
  private static let quietHoverFill = PaletteInk.tint(dark: 0.13, light: 0.09)
  private static let disabledActionFill = PaletteInk.tint(dark: 0.4, light: 0.3, contrasts: false)
  private static let disabledActionInk = NSColor.themed(
    light: NSColor.white.withAlphaComponent(0.8), dark: NSColor.black.withAlphaComponent(0.35))

  private func applyChrome() {
    if let signal {
      restingBackground = isPrimary ? signal.dim : SignalInk.button
      hoverBackground = isPrimary ? signal.dimHover : SignalInk.buttonHover
      restingTint = isPrimary ? signal.buttonWords : SignalInk.words
      hoverTint = restingTint
    } else if isPrimary {
      restingBackground = PaletteInk.action
      hoverBackground = PaletteInk.actionHover
      restingTint = PaletteInk.onAction
      hoverTint = PaletteInk.onAction
    } else if isBare {
      restingBackground = .clear
      hoverBackground = Self.bareHoverFill
      restingTint = PaletteInk.secondary
      hoverTint = PaletteInk.solid
    } else {
      restingBackground = Self.quietFill
      hoverBackground = Self.quietHoverFill
      restingTint = PaletteInk.solid
      hoverTint = PaletteInk.solid
    }
    applyTitle()
  }

  override var title: String {
    get { word }
    set {
      guard newValue != word else { return }
      word = newValue
      applyTitle()
      invalidateIntrinsicContentSize()
      superview?.invalidateIntrinsicContentSize()
      superview?.needsLayout = true
    }
  }
  private var word = ""

  override func applyTint() {
    if signal != nil {
      alphaValue = isEnabled ? 1 : 0.5
    } else if isPrimary {
      let fill = isEnabled ? PaletteInk.action : Self.disabledActionFill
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
    if !isEnabled, signal == nil {
      colour = isPrimary ? Self.disabledActionInk : PaletteInk.tertiary
    } else {
      colour = isHovered ? hoverTint : restingTint
    }
    let words = NSMutableAttributedString()
    let font = roundedAppFont(size: titleFontSize, weight: signal == nil ? .medium : .semibold)
    if let icon = leadingIcon.flatMap({ Self.picture(of: $0, colour: colour, font: font) }) {
      words.append(icon)
      if !word.isEmpty { words.append(Self.gap) }
    }
    words.append(NSAttributedString(string: word, attributes: [.font: font, .foregroundColor: colour]))
    if let icon = trailingIcon.flatMap({ Self.picture(of: $0, colour: colour, font: font) }) {
      words.append(Self.gap)
      words.append(icon)
    }
    attributedTitle = words
  }

  private static func picture(of icon: BolttyIcon, colour: NSColor, font: NSFont) -> NSAttributedString? {
    guard let picture = icon.image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.deckActionIcon), colour: colour) else { return nil }
    let attachment = NSTextAttachment()
    attachment.image = picture
    let side = picture.size.height
    attachment.bounds = NSRect(x: 0, y: (font.capHeight - side) / 2, width: picture.size.width, height: side)
    return NSAttributedString(attachment: attachment)
  }

  private static var gap: NSAttributedString {
    let gap = NSTextAttachment()
    gap.image = NSImage(size: NSSize(width: AgentPaletteMetrics.deckActionIconGap, height: 1))
    gap.bounds = NSRect(x: 0, y: 0, width: AgentPaletteMetrics.deckActionIconGap, height: 1)
    return NSAttributedString(attachment: gap)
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
