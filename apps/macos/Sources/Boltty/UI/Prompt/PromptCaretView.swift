import AppKit
import QuartzCore

@MainActor
final class PromptCaretView: NSView {
  struct Look: Equatable {
    var barSize: CGSize
  }

  private let blinkLayer = CALayer()
  private let barLayer = CALayer()
  private var look: Look?

  var color: NSColor = .white {
    didSet { barLayer.backgroundColor = color.cgColor }
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.masksToBounds = false
    for sublayer in [blinkLayer, barLayer] {
      sublayer.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull(),
                          "opacity": NSNull(), "backgroundColor": NSNull()]
    }
    blinkLayer.addSublayer(barLayer)
    layer?.addSublayer(blinkLayer)
    barLayer.backgroundColor = color.cgColor
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func apply(_ look: Look) {
    guard look != self.look else { return }
    self.look = look
    needsLayout = true
  }

  override func layout() {
    super.layout()
    guard let look else { return }
    blinkLayer.frame = bounds
    barLayer.frame = CGRect(origin: .zero, size: look.barSize)
    barLayer.cornerRadius = look.barSize.width / 2
  }

  func restartBlink(delay: TimeInterval, period: TimeInterval) {
    blinkLayer.removeAnimation(forKey: "blink")
    blinkLayer.opacity = 1
    let blink = CAKeyframeAnimation(keyPath: "opacity")
    blink.values = [1, 1, 0, 0, 1]
    blink.keyTimes = [0, 0.5, 0.62, 0.88, 1]
    blink.calculationMode = .linear
    blink.duration = period
    blink.repeatCount = .infinity
    blink.beginTime = blinkLayer.convertTime(CACurrentMediaTime(), from: nil) + delay
    blink.fillMode = .backwards
    blink.isRemovedOnCompletion = false
    blinkLayer.add(blink, forKey: "blink")
  }
}
