import AppKit

final class PaletteSelectionBar: NSView, NSTextFieldDelegate {
  enum Action: Equatable { case sideChat, quote, dictate, ask(String) }

  static let sideChatTitle = String(localized: "Start a Side Chat")
  static let quoteTitle = String(localized: "Quote")
  static let dictateHelp = String(localized: "Quote and Dictate")
  static let askPlaceholder = String(
    localized: "selection.ask", defaultValue: "Ask about this…", comment: "The field over words selected in an answer")

  var onAction: ((Action) -> Void)?
  private let row = NSStackView()
  private let sideChat: GlassPillLabelButton
  private let quote: GlassPillLabelButton
  private let dictate: PaletteIconButton
  private let ask = NSTextField()
  var onCancel: (() -> Void)?

  var isAsking: Bool { ask.currentEditor() != nil }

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
    ask.placeholderString = Self.askPlaceholder
    ask.font = roundedAppFont(size: AgentPaletteMetrics.selectionBarFontSize)
    ask.textColor = PaletteInk.primary
    ask.isBordered = false
    ask.drawsBackground = false
    ask.focusRingType = .none
    ask.cell?.isScrollable = true
    ask.cell?.wraps = false
    ask.delegate = self
    ask.translatesAutoresizingMaskIntoConstraints = false
    ask.setAccessibilityLabel(Self.askPlaceholder)
    ask.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.selectionBarAskWidth).isActive = true
    let askWell = AskWell(field: ask)
    askWell.translatesAutoresizingMaskIntoConstraints = false
    askWell.addSubview(ask)
    NSLayoutConstraint.activate([
      askWell.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.selectionBarButtonHeight),
      ask.leadingAnchor.constraint(equalTo: askWell.leadingAnchor, constant: AgentPaletteMetrics.selectionBarAskInset),
      ask.trailingAnchor.constraint(equalTo: askWell.trailingAnchor, constant: -AgentPaletteMetrics.selectionBarAskInset),
      ask.centerYAnchor.constraint(equalTo: askWell.centerYAnchor),
    ])
    row.setViews([askWell, sideChat, quote, dictate], in: .leading)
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

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    switch selector {
    case #selector(NSResponder.insertNewline(_:)):
      let words = ask.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !words.isEmpty else { NSSound.beep(); return true }
      press(.ask(words))
    case #selector(NSResponder.cancelOperation(_:)):
      onCancel?()
    default:
      return false
    }
    return true
  }

  override func resetCursorRects() {
    addCursorRect(bounds, cursor: .arrow)
  }

  private static func wordButton(_ title: String) -> GlassPillLabelButton {
    let button = GlassPillLabelButton(frame: .zero)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.title = title
    button.titleFontSize = AgentPaletteMetrics.selectionBarFontSize
    button.height = AgentPaletteMetrics.selectionBarButtonHeight
    button.cornerRadius = AgentPaletteMetrics.selectionBarButtonCorner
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

private final class AskWell: NSView {
  private let field: NSTextField

  init(field: NSTextField) {
    self.field = field
    super.init(frame: .zero)
    wantsLayer = true
    layer?.cornerCurve = .continuous
    layer?.cornerRadius = AgentPaletteMetrics.selectionBarButtonCorner
    layer?.backgroundColor = NSColor.white.withAlphaComponent(PaletteInk.contrasted(0.04)).cgColor
    layer?.borderWidth = AgentPaletteMetrics.wordButtonHairline
    layer?.borderColor = NSColor.white.withAlphaComponent(PaletteInk.contrasted(0.16)).cgColor
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let hit = super.hitTest(point) else { return nil }
    return hit === self ? field : hit
  }

  override func resetCursorRects() {
    addCursorRect(bounds, cursor: .iBeam)
  }
}
