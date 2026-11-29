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
  private let bars = HistoryLimitsBars()
  private lazy var width = widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.historyLimitsWidth)
  private(set) var usage: AgentUsage?
  private var agent: AgentId?
  private var everyone: [AgentId: AgentUsage] = [:]
  private var ticker: Timer?
  var hasReading: Bool { !bars.windows.isEmpty }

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
    bars.translatesAutoresizingMaskIntoConstraints = false
    addSubview(button)
    addSubview(bars)
    NSLayoutConstraint.activate([
      button.leadingAnchor.constraint(equalTo: leadingAnchor),
      button.trailingAnchor.constraint(equalTo: trailingAnchor),
      button.topAnchor.constraint(equalTo: topAnchor),
      button.bottomAnchor.constraint(equalTo: bottomAnchor),
      bars.leadingAnchor.constraint(equalTo: leadingAnchor),
      bars.trailingAnchor.constraint(equalTo: trailingAnchor),
      bars.topAnchor.constraint(equalTo: topAnchor),
      bars.bottomAnchor.constraint(equalTo: bottomAnchor),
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
    bars.needsDisplay = true
    let wanted = bars.preferredWidth
    if width.constant != wanted { width.constant = wanted }
  }

  func apply(_ usage: AgentUsage?, agent: AgentId?, everyone: [(agent: AgentId, usage: AgentUsage)] = []) {
    let byAgent = Dictionary(everyone.map { ($0.agent, $0.usage) }, uniquingKeysWith: { first, _ in first })
    guard self.usage != usage || self.agent != agent || self.everyone != byAgent else { return }
    self.usage = usage
    self.agent = agent
    self.everyone = byAgent
    bars.windows = HistoryLimitsReading.bars(usage)
    let wanted = bars.preferredWidth
    if width.constant != wanted { width.constant = wanted }
    let readings = everyone.filter { !$0.usage.windows.isEmpty }
    let detail = usage == nil ? nil
      : readings.count > 1 ? HistoryLimitsReading.detail(everyone: readings)
      : usage.map { HistoryLimitsReading.detail($0, agent: agent) }
    button.toolTip = detail
    button.setAccessibilityValue(detail)
    if PaletteHelpPresenter.shared.isPinned(for: button) { showDetail() }
  }

  @objc private func showDetail() {
    guard let text = button.toolTip else { return }
    PaletteHelpPresenter.shared.show(for: button, text: text, pinned: true)
  }
}

@MainActor
private final class HistoryLimitsBars: NSView {
  var windows: [AgentUsageWindow] = [] {
    didSet {
      guard windows != oldValue else { return }
      if motions.count != windows.count {
        motions = windows.map { _ in MeterMotion { [weak self] in self?.needsDisplay = true } }
        for motion in motions { motion.attach(to: window) }
      }
      for (motion, shown) in zip(motions, windows) { motion.set(Self.used(shown)) }
      needsDisplay = true
    }
  }
  private var motions: [MeterMotion] = []

  static func used(_ window: AgentUsageWindow) -> Double {
    Double(min(100, max(0, window.usedPercent))) / 100
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    for motion in motions { motion.attach(to: window) }
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  static func caption(_ window: AgentUsageWindow, now: Date = Date()) -> String {
    let used = "\(min(100, max(0, window.usedPercent)))%"
    guard let reset = window.resetsAt, reset > now else { return used }
    return "\(used) · \(AgentUsageWindow.countdown(to: reset, now: now))"
  }

  private var font: NSFont {
    roundedAppFont(size: AgentPaletteMetrics.historyLimitsFontSize, weight: .medium)
  }

  private func words(_ window: AgentUsageWindow) -> NSAttributedString {
    NSAttributedString(string: Self.caption(window), attributes: [
      .font: font, .foregroundColor: AgentPaletteMetrics.historyLimitsTextColor,
    ])
  }

  var preferredWidth: CGFloat {
    guard !windows.isEmpty else { return AgentPaletteMetrics.historyLimitsWidth }
    let text = windows.map { ceil(words($0).size().width) }.max() ?? 0
    let whole = 2 * AgentPaletteMetrics.historyLimitsPadding + AgentPaletteMetrics.historyLimitsBarWidth
      + AgentPaletteMetrics.historyLimitsTextGap + text
    return AgentPaletteMetrics.onPixelGrid(whole)
  }

  override func draw(_ dirtyRect: NSRect) {
    guard !windows.isEmpty else { return }
    let width = AgentPaletteMetrics.historyLimitsBarWidth
    let height = AgentPaletteMetrics.historyLimitsBarHeight
    let line = ceil(font.ascender - font.descender)
    let gap = AgentPaletteMetrics.historyLimitsRowGap
    let whole = CGFloat(windows.count) * line + CGFloat(windows.count - 1) * gap
    let x = AgentPaletteMetrics.onPixelGrid(bounds.minX + AgentPaletteMetrics.historyLimitsPadding)
    var y = bounds.midY - whole / 2
    let paired = Array(zip(windows, motions))
    let ordered = isFlipped ? paired : paired.reversed()
    for (window, motion) in ordered {
      let middle = y + line / 2
      SegmentedUsageMeter.draw(
        in: NSRect(x: x, y: AgentPaletteMetrics.onPixelGrid(middle - height / 2), width: width, height: height),
        segments: UsageSegments.count(for: window.kind),
        used: motion.shown,
        fill: BolttyBrand.accentOnGlass,
        track: AgentPaletteMetrics.planRingTrack,
        light: motion.light()
      )
      let text = words(window)
      let size = text.size()
      text.draw(at: NSPoint(
        x: x + width + AgentPaletteMetrics.historyLimitsTextGap,
        y: AgentPaletteMetrics.onPixelGrid(middle - size.height / 2)))
      y += line + gap
    }
  }
}
