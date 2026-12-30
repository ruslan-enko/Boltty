import AppKit

final class PaletteNoticeView: NSView {
  struct Look: Equatable {
    var icon: BolttyIcon
    var tone: RingTone

    static let failure = Look(icon: .solidAlert, tone: .failed)
    static func waiting(_ icon: BolttyIcon) -> Look { Look(icon: icon, tone: .waiting) }
    static func info(_ icon: BolttyIcon) -> Look { Look(icon: icon, tone: .idle) }

    var mood: MascotEmotion {
      switch tone {
      case .failed: .sad
      case .waiting: .concerned
      default: .curious
      }
    }
  }

  var look = Look.failure {
    didSet { if look != oldValue { wear(look) } }
  }

  let label = NSTextField(wrappingLabelWithString: "")
  private let mark = BolttyMark()
  private let actionButton = GlassPillLabelButton(frame: .zero)
  private var action: (() -> Void)?
  private var labelToEdge: NSLayoutConstraint!
  private var labelToAction: NSLayoutConstraint!
  private let row = NSView()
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


  private func wear(_ look: Look) {
    let ink = SignalInk(look.tone)
    mark.wear(look)
    actionButton.signal = ink
    actionButton.isPrimary = true
    actionButton.height = AgentPaletteMetrics.noticeActionHeight
  }

  @objc private func performAction(_ sender: NSButton) { action?() }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.paint(AgentPaletteMetrics.helpSurface)
    label.textColor = PaletteInk.solid
    label.font = appFont(size: AgentPaletteMetrics.promptNoteFontSize, weight: .medium)
    label.isSelectable = false
    label.lineBreakMode = .byWordWrapping
    label.maximumNumberOfLines = 0
    label.setContentHuggingPriority(.required, for: .horizontal)
    label.setContentCompressionResistancePriority(.required, for: .horizontal)

    row.translatesAutoresizingMaskIntoConstraints = false
    mark.translatesAutoresizingMaskIntoConstraints = false
    label.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(mark)
    row.addSubview(label)
    actionButton.isHidden = true
    actionButton.target = self
    actionButton.action = #selector(performAction(_:))
    actionButton.setContentHuggingPriority(.required, for: .horizontal)
    actionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
    row.addSubview(actionButton)
    actionButton.translatesAutoresizingMaskIntoConstraints = false
    let horizontal = AgentPaletteMetrics.noticeHorizontalPadding
    let vertical = AgentPaletteMetrics.noticeVerticalPadding
    let inset = AgentPaletteMetrics.noticeMarkInset
    NSLayoutConstraint.activate([
      mark.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: inset),
      mark.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.noticeMark),
      mark.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.noticeMark),
      mark.centerYAnchor.constraint(equalTo: row.centerYAnchor),
      row.heightAnchor.constraint(greaterThanOrEqualToConstant: AgentPaletteMetrics.noticeHeight),
      label.leadingAnchor.constraint(
        equalTo: mark.trailingAnchor, constant: AgentPaletteMetrics.noticeGlyphSpacing),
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

    addSubview(row)
    NSLayoutConstraint.activate([
      row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
      row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    widthLimit.isActive = true
    wear(look)
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
    applyWrapWidth()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layout() {
    super.layout()
    layer?.applyPaletteCorner(radius: min(AgentPaletteMetrics.noticeCornerRadius, bounds.height / 2))
  }

  private func applyWrapWidth() {
    typealias M = AgentPaletteMetrics
    let trailing = actionButton.isHidden ? M.noticeHorizontalPadding
      : actionButton.intrinsicContentSize.width + M.noticeGlyphSpacing * 2 + M.noticeActionInset
    label.preferredMaxLayoutWidth = max(
      0, maximumWidth - M.noticeMarkInset - M.noticeMark - M.noticeGlyphSpacing - trailing)
    invalidateIntrinsicContentSize()
  }
}

/// Boltty's own face before what Boltty itself says, with the sign it says it under.
private final class BolttyMark: NSView {
  private let face = NSImageView()
  private let badge = RingBadge()

  init() {
    super.init(frame: .zero)
    face.imageScaling = .scaleNone
    face.setAccessibilityElement(false)
    addSubview(face)
    addSubview(badge)
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func wear(_ look: PaletteNoticeView.Look) {
    let side = AgentPaletteMetrics.noticeFaceStage
    face.image = MascotSnapshotCache.image(.boltty, mood: look.mood, size: side, scale: AgentHistoryFaces.scale)
      .map { NSImage(cgImage: $0, size: NSSize(width: side, height: side)) }
    badge.show(look.tone, .icon(look.icon), animated: false)
  }

  override func layout() {
    super.layout()
    let stage = AgentPaletteMetrics.noticeFaceStage, disc = AgentPaletteMetrics.noticeBadge
    face.frame = NSRect(x: (bounds.width - stage) / 2, y: (bounds.height - stage) / 2, width: stage, height: stage)
    let away = AgentPaletteMetrics.noticeBadgeReach
    badge.frame = NSRect(
      x: bounds.midX + away - disc / 2, y: bounds.midY - away - disc / 2, width: disc, height: disc)
  }
}
