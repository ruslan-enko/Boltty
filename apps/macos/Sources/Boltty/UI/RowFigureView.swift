import AppKit

/// A number and what it counts, one over the other, at a row's end.
final class RowFigureView: NSView {
  private let value = NSTextField(labelWithString: "")
  private let caption = NSTextField(labelWithString: "")
  private let sign = NSImageView()
  private(set) var figure: RowFigure?

  private static let signSide: CGFloat = 13
  private static let signGap: CGFloat = 4

  override var isFlipped: Bool { true }

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    value.font = appFont(size: AgentPaletteMetrics.typeSecondary, weight: .medium).withMonospacedDigits
    caption.font = appFont(size: AgentPaletteMetrics.typeMeta).withMonospacedDigits
    caption.textColor = PaletteInk.secondary
    for label in [value, caption] {
      label.alignment = .right
      label.lineBreakMode = .byTruncatingTail
      label.setAccessibilityElement(false)
      addSubview(label)
    }
    sign.image = BolttyIcon.sync.image(size: Self.signSide)
    sign.contentTintColor = PaletteInk.secondary
    sign.imageScaling = .scaleNone
    sign.isHidden = true
    sign.setAccessibilityElement(false)
    addSubview(sign)
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func show(_ next: RowFigure, animated: Bool) {
    guard next != figure else { return }
    if figure != nil, animated { MotionPreferences.crossfade(self, over: Motion.standard) }
    figure = next
    if sign.isHidden == next.repeats {
      sign.isHidden = !next.repeats
      needsLayout = true
      superview?.needsLayout = true
    }
    value.textColor = next.isAdded ? RingInk.done.fill : PaletteInk.primary
    say()
  }

  func tick() {
    if figure?.beat != nil { say() }
  }

  private func say() {
    guard let figure else { return }
    let now = Date()
    for (label, words) in [(value, figure.value.said(now: now)), (caption, figure.caption.said(now: now))]
    where label.stringValue != words {
      if label.stringValue.count != words.count { superview?.needsLayout = true }
      label.stringValue = words
      needsLayout = true
    }
  }

  private var labels: [NSTextField] { [value, caption].filter { !$0.stringValue.isEmpty } }

  var width: CGFloat { labels.map(width(of:)).max() ?? 0 }

  private func width(of label: NSTextField) -> CGFloat {
    PaletteChangeSummaryView.fullWidth(of: label)
      + (label === caption && !sign.isHidden ? Self.signSide + Self.signGap : 0)
  }

  override func layout() {
    super.layout()
    let heights = labels.map { ceil($0.intrinsicContentSize.height) }
    var y = ((bounds.height - heights.reduce(0, +)) / 2).rounded()
    for (label, height) in zip(labels, heights) {
      label.frame = label.frame(forAlignmentRect: NSRect(x: 0, y: y, width: bounds.width, height: height))
      if label === caption {
        let words = PaletteChangeSummaryView.fullWidth(of: caption)
        sign.frame = NSRect(
          x: bounds.width - words - Self.signGap - Self.signSide + 5,
          y: (y + (height - Self.signSide) / 2).rounded(), width: Self.signSide, height: Self.signSide)
      }
      y += height
    }
  }
}
