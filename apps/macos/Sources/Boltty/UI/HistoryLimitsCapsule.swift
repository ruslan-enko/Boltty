import AppKit

struct HistoryLimit: Equatable {
  let agent: AgentId
  let usage: AgentUsage

  /// The listed agents whose plan has a reading, in their own order.
  static func shown(among agents: [AgentId], usage: (AgentId) -> AgentUsage?) -> [HistoryLimit] {
    agents.compactMap { agent in
      usage(agent).flatMap { $0.windows.isEmpty ? nil : HistoryLimit(agent: agent, usage: $0) }
    }
  }

  var look: RingView.Look {
    let ring = LimitRing(left: usage.pressing?.leftPercent ?? 0)
    return RingView.Look(ink: ring.ink, share: ring.share)
  }

  func detail(now: Date = Date()) -> String {
    "\(agent.displayName)\n\(UsagePillText.windowDetails(for: usage, now: now))"
  }
}

/// Every listed agent's plan at the list's foot: its face in a ring of what is left, on one glass
/// capsule as high as the discs beside it. The numbers are on each face's help tag.
@MainActor
final class HistoryLimitsCapsule: NSView {
  private typealias M = AgentPaletteMetrics

  private let glass = PaletteGlassCircle.makeCapsule(height: AgentPaletteMetrics.previewCloseDiameter, interactive: false)
  private lazy var width = widthAnchor.constraint(equalToConstant: 0)
  private(set) var limits: [HistoryLimit] = []
  private(set) var faces: [HistoryLimitButton] = []
  private var ticker: Timer?
  var hasReading: Bool { !limits.isEmpty }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.masksToBounds = false
    addSubview(glass)
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel(String(localized: "Plan limits"))
    NSLayoutConstraint.activate([width, heightAnchor.constraint(equalToConstant: M.previewCloseDiameter)])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    ticker?.invalidate()
    ticker = nil
    guard window != nil else { return }
    let ticker = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
    ticker.tolerance = 5
    RunLoop.main.add(ticker, forMode: .common)
    self.ticker = ticker
  }

  private func tick() {
    guard !isHidden, window?.isVisible == true else { return }
    for (face, limit) in zip(faces, limits) { face.show(limit) }
  }

  func apply(_ next: [HistoryLimit]) {
    guard next != limits else { return }
    limits = next
    var kept = Dictionary(faces.map { ($0.agent, $0) }, uniquingKeysWith: { first, _ in first })
    faces = next.map { limit in
      if let face = kept.removeValue(forKey: limit.agent) { return face }
      let made = HistoryLimitButton(agent: limit.agent)
      addSubview(made)
      return made
    }
    for gone in kept.values { gone.removeFromSuperview() }
    for (face, limit) in zip(faces, next) { face.show(limit) }
    width.constant = next.isEmpty ? 0 : CGFloat(next.count) * (M.historyLimitsRing + M.historyLimitsGap)
      - M.historyLimitsGap + 2 * M.historyLimitsPadding
    needsLayout = true
  }

  override func layout() {
    super.layout()
    glass.frame = bounds
    let side = M.historyLimitsRing
    for (index, face) in faces.enumerated() {
      face.frame = NSRect(
        x: M.historyLimitsPadding + CGFloat(index) * (side + M.historyLimitsGap),
        y: (bounds.height - side) / 2, width: side, height: side)
    }
  }
}

final class HistoryLimitButton: PaletteIconButton {
  private typealias M = AgentPaletteMetrics

  private static let spentFace: CGFloat = 0.45

  let agent: AgentId
  private let ring = RingView(line: AgentPaletteMetrics.historyLimitsRingLine, shape: .closed)
  private let face = NSImageView()

  init(agent: AgentId) {
    self.agent = agent
    super.init(frame: .zero)
    title = ""
    imagePosition = .noImage
    isBordered = false
    focusRingType = .none
    hoverBackground = .clear
    face.imageScaling = .scaleProportionallyUpOrDown
    face.setAccessibilityElement(false)
    addSubview(face)
    addSubview(ring)
    target = self
    action = #selector(pinDetail)
    setAccessibilityLabel(String(localized: "\(agent.displayName) plan limits"))
  }

  override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

  func show(_ limit: HistoryLimit) {
    let isSpent = limit.usage.pressing?.leftPercent == 0
    face.image = ChatRingFaceView.image(of: agent, mood: isSpent ? .sleeping : .curious, side: M.historyLimitsFace)
    ring.show(limit.look)
    let alpha = isSpent ? Self.spentFace : 1
    if face.alphaValue != alpha {
      NSAnimationContext.runAnimationGroup { context in
        context.duration = window?.isVisible == true ? Motion.scaled(Motion.standard) : 0
        face.animator().alphaValue = alpha
      }
    }
    let detail = limit.detail()
    guard toolTip != detail else { return }
    toolTip = detail
    setAccessibilityValue(UsagePillText.windowDetails(for: limit.usage))
    if PaletteHelpPresenter.shared.isPinned(for: self) { pinDetail() }
  }

  @objc private func pinDetail() {
    PaletteHelpPresenter.shared.show(for: self, text: toolTip ?? "", pinned: true)
  }

  override func layout() {
    super.layout()
    ring.frame = bounds
    let side = M.historyLimitsFace
    face.frame = NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
  }
}
