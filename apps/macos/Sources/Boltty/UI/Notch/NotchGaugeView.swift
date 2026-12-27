import AppKit

/// A small closed ring of what is left, its number inside and its name under it.
final class NotchGaugeView: NSView {
  static let canvas = CGSize(width: 104, height: 84)
  static let middle = CGPoint(x: canvas.width / 2, y: 34)
  private static let pace = NotchSpring.Pace(0.7, 0.9)
  private static let captionDrop: CGFloat = 36

  private var gauge: NotchCard.Gauge?
  private var left = NotchSpring(0)

  override var isFlipped: Bool { true }

  init() {
    super.init(frame: CGRect(origin: .zero, size: Self.canvas))
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  var rests: Bool { left.rests }

  func show(_ next: NotchCard.Gauge) {
    guard next != gauge else { return }
    if gauge?.caption != next.caption { left = NotchSpring(0) }
    left.goal = CGFloat(next.share)
    gauge = next
    needsDisplay = true
  }

  func advance(by elapsed: CGFloat) {
    guard !rests else { return }
    left.advance(elapsed, Self.pace)
    needsDisplay = true
  }

  func settle() {
    left.settle()
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext, let gauge else { return }
    NotchArc(
      centre: Self.middle, size: NotchCardLayout.gaugeSide, line: NotchCardLayout.gaugeLine, span: 360,
      share: left.value, shades: NotchShades(gauge.ink)
    ).draw(in: context)
    write("\(gauge.left)%", NotchType.value, NotchInk.primary, at: Self.middle.y)
    write(gauge.caption, NotchType.caption, NotchInk.secondary, at: Self.middle.y + Self.captionDrop)
  }

  private func write(_ words: String, _ font: NSFont, _ ink: NSColor, at y: CGFloat) {
    let text = NSAttributedString(string: words, attributes: [.font: font, .foregroundColor: ink])
    let size = text.size()
    text.draw(at: CGPoint(x: Self.middle.x - size.width / 2, y: y - size.height / 2))
  }
}
