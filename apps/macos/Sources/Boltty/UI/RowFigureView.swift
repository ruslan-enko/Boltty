import AppKit

/// A number and what it counts, one over the other, at a row's end.
final class RowFigureView: NSView {
  private let value = NSTextField(labelWithString: "")
  private let caption = NSTextField(labelWithString: "")
  private(set) var figure: RowFigure?

  override var isFlipped: Bool { true }

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    value.font = roundedAppFont(size: AgentPaletteMetrics.typeSecondary, weight: .semibold).withMonospacedDigits
    caption.font = roundedAppFont(size: AgentPaletteMetrics.typeMeta).withMonospacedDigits
    caption.textColor = PaletteInk.secondary
    for label in [value, caption] {
      label.alignment = .right
      label.lineBreakMode = .byTruncatingTail
      label.setAccessibilityElement(false)
      addSubview(label)
    }
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func show(_ next: RowFigure, animated: Bool) {
    guard next != figure else { return }
    if figure != nil, animated { MotionPreferences.crossfade(self, over: Motion.standard) }
    figure = next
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

  var width: CGFloat { labels.map(PaletteChangeSummaryView.fullWidth).max() ?? 0 }

  override func layout() {
    super.layout()
    let heights = labels.map { ceil($0.intrinsicContentSize.height) }
    var y = ((bounds.height - heights.reduce(0, +)) / 2).rounded()
    for (label, height) in zip(labels, heights) {
      label.frame = label.frame(forAlignmentRect: NSRect(x: 0, y: y, width: bounds.width, height: height))
      y += height
    }
  }
}
