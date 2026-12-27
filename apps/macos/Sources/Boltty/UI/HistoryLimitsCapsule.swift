import AppKit

enum HistoryLimitsReading {
  static func bars(_ usage: AgentUsage?) -> [AgentUsageWindow] {
    guard let windows = usage?.windows, !windows.isEmpty else { return [] }
    var groups: [(label: String?, windows: [AgentUsageWindow])] = []
    for window in windows {
      if let index = groups.firstIndex(where: { $0.label == window.label }) {
        groups[index].windows.append(window)
      } else {
        groups.append((window.label, [window]))
      }
    }
    return groups.prefix(AgentPaletteMetrics.historyLimitsMaxBars).compactMap {
      AgentUsage(windows: $0.windows).pressing
    }
  }

  static func shown(among order: [AgentId], usage: (AgentId) -> AgentUsage?) -> AgentId? {
    order.first { !bars(usage($0)).isEmpty } ?? order.first
  }

  static func detail(_ usage: AgentUsage, agent: AgentId?) -> String {
    let heading = agent.map { String(localized: "\($0.displayName) plan limits") } ?? String(localized: "Plan limits")
    return "\(heading)\n\(UsagePillText.windowDetails(for: usage))"
  }

  static func detail(everyone: [(agent: AgentId, usage: AgentUsage)]) -> String {
    let shown = everyone.filter { !$0.usage.windows.isEmpty }
    return ([String(localized: "Plan limits")] + shown.map {
      "\($0.agent.displayName)\n\(UsagePillText.windowDetails(for: $0.usage))"
    }).joined(separator: "\n\n")
  }
}

@MainActor
final class HistoryLimitsCapsule: NSView {
  let button = PaletteIconButton()
  private let rings = HistoryLimitsRings()
  private lazy var width = widthAnchor.constraint(equalToConstant: rings.preferredWidth)
  private(set) var usage: AgentUsage?
  private var agent: AgentId?
  private var everyone: [AgentId: AgentUsage] = [:]
  private var ticker: Timer?
  var hasReading: Bool { !rings.windows.isEmpty }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.masksToBounds = false
    button.translatesAutoresizingMaskIntoConstraints = false
    button.title = ""
    button.imagePosition = .noImage
    button.isBordered = true
    button.bezelStyle = .glass
    button.borderShape = .capsule
    button.controlSize = .extraLarge
    button.restingBackground = .clear
    button.hoverBackground = .clear
    button.pressScale = 1
    button.focusRingType = .none
    button.target = self
    button.action = #selector(showDetail)
    button.setAccessibilityLabel(String(localized: "Plan limits"))
    rings.translatesAutoresizingMaskIntoConstraints = false
    addSubview(button)
    addSubview(rings)
    NSLayoutConstraint.activate([
      button.leadingAnchor.constraint(equalTo: leadingAnchor),
      button.trailingAnchor.constraint(equalTo: trailingAnchor),
      button.topAnchor.constraint(equalTo: topAnchor),
      button.bottomAnchor.constraint(equalTo: bottomAnchor),
      rings.leadingAnchor.constraint(equalTo: leadingAnchor),
      rings.trailingAnchor.constraint(equalTo: trailingAnchor),
      rings.topAnchor.constraint(equalTo: topAnchor),
      rings.bottomAnchor.constraint(equalTo: bottomAnchor),
      width,
      heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewCloseDiameter),
    ])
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
    guard !isHidden, hasReading, window?.isVisible == true else { return }
    rings.tick()
    let wanted = rings.preferredWidth
    if width.constant != wanted { width.constant = wanted }
  }

  func apply(_ usage: AgentUsage?, agent: AgentId?, everyone: [(agent: AgentId, usage: AgentUsage)] = []) {
    let byAgent = Dictionary(everyone.map { ($0.agent, $0.usage) }, uniquingKeysWith: { first, _ in first })
    guard self.usage != usage || self.agent != agent || self.everyone != byAgent else { return }
    self.usage = usage
    self.agent = agent
    self.everyone = byAgent
    rings.face = everyone.isEmpty ? nil : agent.flatMap(Self.face(for:))
    rings.windows = HistoryLimitsReading.bars(usage)
    let wanted = rings.preferredWidth
    if width.constant != wanted { width.constant = wanted }
    let readings = everyone.filter { !$0.usage.windows.isEmpty }
    let detail = usage == nil ? nil
      : readings.count > 1 ? HistoryLimitsReading.detail(everyone: readings)
      : usage.map { HistoryLimitsReading.detail($0, agent: agent) }
    button.toolTip = detail
    button.setAccessibilityValue(detail)
    if PaletteHelpPresenter.shared.isPinned(for: button) { showDetail() }
  }

  private static func face(for agent: AgentId) -> NSImage? {
    let side = AgentPaletteMetrics.historyLimitsFaceSide
    guard let image = MascotSnapshotCache.image(
      MascotLook.face(for: agent), size: side, scale: AgentHistoryFaces.scale
    ) else { return nil }
    return NSImage(cgImage: image, size: NSSize(width: side, height: side))
  }

  @objc private func showDetail() {
    guard let text = button.toolTip else { return }
    PaletteHelpPresenter.shared.show(for: button, text: text, pinned: true)
  }
}

@MainActor
private final class HistoryLimitsRings: NSView {
  private typealias M = AgentPaletteMetrics
  private struct Reading {
    let ring: RingView
    let words: NSTextField
  }

  var windows: [AgentUsageWindow] = [] {
    didSet { if windows != oldValue { sync() } }
  }
  var face: NSImage? {
    didSet { picture.image = face }
  }
  private let picture = NSImageView()
  private var readings: [Reading] = []

  init() {
    super.init(frame: .zero)
    picture.imageScaling = .scaleProportionallyUpOrDown
    addSubview(picture)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  private func sync() {
    while readings.count > windows.count {
      let gone = readings.removeLast()
      gone.ring.removeFromSuperview()
      gone.words.removeFromSuperview()
    }
    while readings.count < windows.count {
      let made = Reading(ring: RingView(line: M.historyLimitsRingLine), words: NSTextField(labelWithString: ""))
      addSubview(made.ring)
      addSubview(made.words)
      readings.append(made)
    }
    tick()
  }

  func tick() {
    for (window, reading) in zip(windows, readings) {
      let used = min(100, max(0, window.usedPercent)), ink = RingInk.limit(used: used)
      reading.ring.show(RingView.Look(fill: .share(Double(used) / 100), ink: ink.arc))
      let words = NSMutableAttributedString(string: "\(used)%", attributes: [
        .font: roundedAppFont(size: M.typeMeta, weight: .semibold).withMonospacedDigits, .foregroundColor: ink.words,
      ])
      if let reset = window.resetsAt, reset > Date() {
        words.append(NSAttributedString(string: " · \(AgentUsageWindow.countdown(to: reset))", attributes: [
          .font: roundedAppFont(size: M.typeMeta).withMonospacedDigits, .foregroundColor: M.historyLimitsTextColor,
        ]))
      }
      reading.words.attributedStringValue = words
    }
    needsLayout = true
  }

  private func width(of reading: Reading) -> CGFloat {
    M.historyLimitsRingSide + M.historyLimitsGap + PaletteChangeSummaryView.fullWidth(of: reading.words)
  }

  private var faceRoom: CGFloat { face == nil ? 0 : M.historyLimitsFaceSide + M.historyLimitsGap }

  var preferredWidth: CGFloat {
    let gaps = CGFloat(max(0, readings.count - 1)) * M.historyLimitsReadingGap
    return M.onPixelGrid(2 * M.historyLimitsPadding + faceRoom + readings.map(width(of:)).reduce(0, +) + gaps)
  }

  override func layout() {
    super.layout()
    var x = M.historyLimitsPadding
    func side(_ side: CGFloat) -> NSRect {
      NSRect(x: x, y: M.onPixelGrid(bounds.midY - side / 2), width: side, height: side)
    }
    picture.frame = side(M.historyLimitsFaceSide)
    x += faceRoom
    for reading in readings {
      reading.ring.frame = side(M.historyLimitsRingSide)
      let size = reading.words.intrinsicContentSize
      reading.words.frame = NSRect(
        x: x + M.historyLimitsRingSide + M.historyLimitsGap, y: M.onPixelGrid(bounds.midY - size.height / 2),
        width: PaletteChangeSummaryView.fullWidth(of: reading.words), height: ceil(size.height))
      x += width(of: reading) + M.historyLimitsReadingGap
    }
  }
}
