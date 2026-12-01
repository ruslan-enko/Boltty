import AppKit

final class PaletteSelectionBar: NSView {
  enum Action { case sideChat, quote, dictate }

  static let sideChatTitle = String(localized: "Start a Side Chat")
  static let quoteTitle = String(localized: "Quote")
  static let dictateHelp = String(localized: "Quote and Dictate")

  var onAction: ((Action) -> Void)?
  private let row = NSStackView()
  private let sideChat: PaletteIconButton
  private let quote: PaletteIconButton
  private let dictate: PaletteIconButton

  init() {
    sideChat = Self.wordButton(Self.sideChatTitle)
    quote = Self.wordButton(Self.quoteTitle)
    dictate = Self.iconButton()
    super.init(frame: .zero)
    wantsLayer = true
    PaletteHelpBackdrop.install(in: self)
    sideChat.target = self
    sideChat.action = #selector(pressSideChat)
    quote.target = self
    quote.action = #selector(pressQuote)
    dictate.target = self
    dictate.action = #selector(pressDictate)
    dictate.toolTip = Self.dictateHelp
    dictate.setAccessibilityLabel(Self.dictateHelp)
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = AgentPaletteMetrics.selectionBarSpacing
    row.translatesAutoresizingMaskIntoConstraints = false
    row.setViews([sideChat, quote, dictate], in: .leading)
    addSubview(row)
    let inset = AgentPaletteMetrics.selectionBarInset
    NSLayoutConstraint.activate([
      row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
      row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
      row.topAnchor.constraint(equalTo: topAnchor, constant: inset),
      row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
    ])
    setAccessibilityRole(.toolbar)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  var offersSideChat: Bool {
    get { !sideChat.isHidden }
    set { sideChat.isHidden = !newValue }
  }

  var offersDictation: Bool {
    get { !dictate.isHidden }
    set { dictate.isHidden = !newValue }
  }

  func press(_ action: Action) { onAction?(action) }

  @objc private func pressSideChat() { press(.sideChat) }
  @objc private func pressQuote() { press(.quote) }
  @objc private func pressDictate() { press(.dictate) }

  override func mouseDown(with event: NSEvent) {}

  private static func wordButton(_ title: String) -> PaletteIconButton {
    let button = styled(PaletteIconButton())
    button.title = title
    button.font = roundedAppFont(size: AgentPaletteMetrics.selectionBarFontSize)
    button.imagePosition = .noImage
    let height = AgentPaletteMetrics.selectionBarButtonHeight
    let width = ceil(button.intrinsicContentSize.width) + AgentPaletteMetrics.selectionBarWordPadding * 2
    NSLayoutConstraint.activate([
      button.heightAnchor.constraint(equalToConstant: height),
      button.widthAnchor.constraint(equalToConstant: width),
    ])
    return button
  }

  private static func iconButton() -> PaletteIconButton {
    let button = styled(PaletteIconButton())
    button.title = ""
    button.image = BolttyIcon.mic.image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.selectionBarFontSize + 2))
    button.imagePosition = .imageOnly
    let side = AgentPaletteMetrics.selectionBarButtonHeight
    NSLayoutConstraint.activate([
      button.heightAnchor.constraint(equalToConstant: side),
      button.widthAnchor.constraint(equalToConstant: side),
    ])
    return button
  }

  private static func styled(_ button: PaletteIconButton) -> PaletteIconButton {
    button.translatesAutoresizingMaskIntoConstraints = false
    button.isBordered = false
    button.restingTint = PaletteInk.primary
    button.hoverTint = PaletteInk.primary
    button.hoverBackground = PaletteInk.fill
    button.cornerRadius = AgentPaletteMetrics.selectionBarButtonCorner
    return button
  }
}
