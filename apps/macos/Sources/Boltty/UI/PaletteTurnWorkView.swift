import AppKit

final class PaletteTurnWorkView: NSView {
  var onToggle: ((String) -> Void)?
  private(set) var work: PaletteTurnWork?
  private let line = PaletteWorkLine()

  var turnID: String { work?.id ?? "" }
  var textForTesting: String { line.content.words }
  func pressForTesting() { pressed() }

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    line.onPress = { [weak self] in self?.pressed() }
    addSubview(line)
    heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.workLineHeight).isActive = true
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private func pressed() {
    guard let work else { return }
    onToggle?(work.id)
  }

  func apply(_ value: PaletteTurnWork) {
    work = value
    guard let turn = value.turn else {
      return line.show(PaletteWorkLine.Content(words: value.text, isOpen: value.isOpen))
    }
    line.show(PaletteWorkLine.Content(
      agent: turn.agent, wearsFace: true, name: turn.agent.shortDisplayName, words: value.text,
      fact: turn.state == .works
        ? PaletteActivityRowView.quietFact(PaletteTurnWork.duration(max(1, Int(Date().timeIntervalSince(value.startedAt))))) : NSAttributedString(),
      opens: value.opens, isOpen: value.isOpen))
  }

  func tick() {
    guard let work, work.turn?.state == .works else { return }
    apply(work)
  }

  override func layout() {
    super.layout()
    line.frame = bounds
  }
}

@MainActor
final class GlassGrowth: NSObject {
  private(set) var spring: GlassSpring
  private weak var host: NSView?
  private let show: (CGFloat) -> Void
  private var link: CADisplayLink?
  private var lastTick: CFTimeInterval = 0

  init(host: NSView, value: CGFloat, show: @escaping (CGFloat) -> Void) {
    self.host = host
    self.show = show
    spring = GlassSpring(value: value)
  }

  func move(to target: CGFloat, animated: Bool) {
    if animated {
      spring.target = target
      start()
    } else if link == nil {
      snap(to: target)
    } else {
      spring.target = target
    }
  }

  func snap(to target: CGFloat) {
    stop()
    spring = GlassSpring(value: target)
    show(target)
  }

  func settle() {
    guard link != nil else { return }
    snap(to: spring.target)
  }

  static func reveal(_ views: [NSView], upTo shown: CGFloat, full: CGFloat, over fade: CGFloat) {
    for view in views where !view.isHidden {
      let uncovered = (shown - view.frame.minY) / fade
      view.alphaValue = shown >= full - 0.5 ? 1 : min(1, max(0, uncovered))
    }
  }

  private func start() {
    guard link == nil, let host else { return }
    lastTick = Motion.now
    let made = host.displayLink(target: self, selector: #selector(tick))
    made.preferredFrameRateRange = MotionPreferences.highFrameRateRange
    made.add(to: .main, forMode: .common)
    link = made
  }

  private func stop() {
    link?.invalidate()
    link = nil
  }

  @objc private func tick() {
    let now = Motion.now
    let step = min(max(now - lastTick, 0), 1.0 / 30)
    lastTick = now
    spring.advance(by: step, response: AgentPaletteMetrics.surfaceResponse)
    if spring.isAtRest {
      spring = GlassSpring(value: spring.target)
      stop()
    }
    show(spring.value)
  }
}

struct GlassSpring {
  var value: CGFloat
  var velocity: CGFloat = 0
  var origin: CGFloat
  var target: CGFloat {
    didSet { if target != oldValue { origin = value } }
  }

  init(value: CGFloat) {
    self.value = value
    origin = value
    target = value
  }

  var isAtRest: Bool { abs(value - target) < 0.25 && abs(velocity) < 2 }

  mutating func advance(by time: CFTimeInterval, response: CGFloat) {
    let omega = 2 * .pi / response
    let shift = value - target
    let carry = velocity + omega * shift
    let decay = CGFloat(exp(-Double(omega) * time))
    value = target + (shift + carry * CGFloat(time)) * decay
    velocity = (velocity - omega * carry * CGFloat(time)) * decay
  }
}
