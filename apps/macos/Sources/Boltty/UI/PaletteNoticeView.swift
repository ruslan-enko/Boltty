import AppKit

final class PaletteNoticeView: NSView {
  struct Look: Equatable {
    var icon: BolttyIcon
    var tint: NSColor

    static var failure: Look { Look(icon: .warning, tint: AgentPaletteMetrics.failureCardAccent) }
    static func waiting(_ icon: BolttyIcon = .warning) -> Look {
      Look(icon: icon, tint: AgentPaletteMetrics.waitingAccent)
    }
    static func info(_ icon: BolttyIcon) -> Look { Look(icon: icon, tint: PaletteInk.secondary) }

    init(icon: BolttyIcon, tint: NSColor) {
      self.icon = icon
      self.tint = tint
    }

    init(_ kind: AgentFailureReport.Kind) {
      switch kind {
      case .broke: self = .failure
      case .limit: self = .waiting(.clock)
      case .signIn: self = .waiting(.lock)
      case .folder: self = .waiting(.folder)
      case .model: self = .waiting()
      case .quit: self = .info(.reload)
      }
    }
  }

  var look = Look.failure {
    didSet {
      guard look != oldValue else { return }
      glyph.image = look.icon.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.promptNoteFontSize + 3))
      glyph.contentTintColor = look.tint
    }
  }

  var lookForTesting: Look { look }

  let label = NSTextField(wrappingLabelWithString: "")
  private let glyph = NSImageView()
  private let actionButton = GlassPillButton.titled("")
  private var action: (() -> Void)?
  private var labelToEdge: NSLayoutConstraint!
  private var labelToAction: NSLayoutConstraint!
  private let row = NSView()
  private lazy var host = PaletteGlassHost(
    content: row,
    cornerRadius: AgentPaletteMetrics.noticeCornerRadius,
    style: .bolttyAIControl
  )
  private lazy var widthLimit = widthAnchor.constraint(lessThanOrEqualToConstant: 520)

  var maximumWidth: CGFloat = 520 {
    didSet {
      guard maximumWidth != oldValue else { return }
      widthLimit.constant = maximumWidth
      applyWrapWidth()
    }
  }

  var message: String {
    get { label.stringValue }
    set {
      label.stringValue = newValue
      setAccessibilityLabel(newValue)
      invalidateIntrinsicContentSize()
    }
  }

  func setAction(_ title: String?, perform: (() -> Void)? = nil) {
    action = title == nil ? nil : perform
    actionButton.title = title ?? ""
    actionButton.isHidden = title == nil
    labelToEdge.isActive = title == nil
    labelToAction.isActive = title != nil
    applyWrapWidth()
  }

  var actionTitleForTesting: String? { actionButton.isHidden ? nil : actionButton.title }
  func performActionForTesting() { performAction(actionButton.button) }

  @objc private func performAction(_ sender: NSButton) { action?() }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.masksToBounds = false

    glyph.image = BolttyIcon.warning.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.promptNoteFontSize + 3))
    glyph.contentTintColor = AgentPaletteMetrics.failureCardAccent
    glyph.setContentHuggingPriority(.required, for: .horizontal)
    glyph.setContentCompressionResistancePriority(.required, for: .horizontal)

    label.font = roundedAppFont(size: AgentPaletteMetrics.promptNoteFontSize)
    label.textColor = PaletteInk.primary
    label.isSelectable = false
    label.lineBreakMode = .byWordWrapping
    label.maximumNumberOfLines = 0
    label.setContentHuggingPriority(.required, for: .horizontal)
    label.setContentCompressionResistancePriority(.required, for: .horizontal)

    row.translatesAutoresizingMaskIntoConstraints = false
    glyph.translatesAutoresizingMaskIntoConstraints = false
    label.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(glyph)
    row.addSubview(label)
    actionButton.isHidden = true
    actionButton.button.target = self
    actionButton.button.action = #selector(performAction(_:))
    actionButton.setContentHuggingPriority(.required, for: .horizontal)
    actionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
    row.addSubview(actionButton)
    let horizontal = AgentPaletteMetrics.noticeHorizontalPadding
    let vertical = AgentPaletteMetrics.noticeVerticalPadding
    NSLayoutConstraint.activate([
      glyph.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: horizontal),
      glyph.centerYAnchor.constraint(
        equalTo: label.firstBaselineAnchor,
        constant: -(label.font?.capHeight ?? 0) / 2),
      label.leadingAnchor.constraint(
        equalTo: glyph.trailingAnchor, constant: AgentPaletteMetrics.noticeGlyphSpacing),
      label.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor, constant: vertical),
      label.centerYAnchor.constraint(equalTo: row.centerYAnchor),
      actionButton.trailingAnchor.constraint(
        equalTo: row.trailingAnchor, constant: -AgentPaletteMetrics.noticeActionInset),
      actionButton.centerYAnchor.constraint(equalTo: row.centerYAnchor),
      actionButton.topAnchor.constraint(
        greaterThanOrEqualTo: row.topAnchor, constant: AgentPaletteMetrics.noticeActionInset),
    ])
    let hug = label.topAnchor.constraint(equalTo: row.topAnchor, constant: vertical)
    hug.priority = .defaultHigh
    hug.isActive = true
    labelToEdge = label.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -horizontal)
    labelToAction = label.trailingAnchor.constraint(
      equalTo: actionButton.leadingAnchor, constant: -AgentPaletteMetrics.noticeGlyphSpacing * 2)
    labelToEdge.isActive = true

    addSubview(host)
    NSLayoutConstraint.activate([
      host.leadingAnchor.constraint(equalTo: leadingAnchor),
      host.trailingAnchor.constraint(equalTo: trailingAnchor),
      host.topAnchor.constraint(equalTo: topAnchor),
      host.bottomAnchor.constraint(equalTo: bottomAnchor),
      widthLimit,
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
    applyWrapWidth()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private func applyWrapWidth() {
    let glyphWidth = glyph.image?.size.width ?? 0
    let actionWidth = actionButton.isHidden ? 0
      : actionButton.fittingSize.width + AgentPaletteMetrics.noticeGlyphSpacing * 2
        + AgentPaletteMetrics.noticeActionInset - AgentPaletteMetrics.noticeHorizontalPadding
    label.preferredMaxLayoutWidth = max(
      0,
      maximumWidth - AgentPaletteMetrics.noticeHorizontalPadding * 2
        - glyphWidth - AgentPaletteMetrics.noticeGlyphSpacing - actionWidth)
    invalidateIntrinsicContentSize()
  }

  override func layout() {
    super.layout()
    host.cornerRadius = min(AgentPaletteMetrics.noticeCornerRadius, bounds.height / 2)
  }
}
