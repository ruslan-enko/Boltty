import AppKit
import Combine

@MainActor
final class LimitsMenu: NSObject {
  var rows: () -> [UsageGlanceRow] = { [] }
  var refresh: () async -> Void = {}
  var changes: AnyPublisher<Void, Never>? {
    didSet { if menu != nil { watchChanges() } }
  }

  private weak var menu: NSMenu?
  private var shownItems: [NSMenuItem] = []
  private var shownRows: [UsageGlanceRow]?
  private var subscription: AnyCancellable?
  private var ticker: Timer?
  private var waitingPoll: Timer?
  private var reading: Task<Void, Never>?
  private var grown: Set<AgentId> = []

  static let minimumWidth: CGFloat = 200
  static let sideInset: CGFloat = 15
  static let columnGap: CGFloat = 12
  static let ringSize: CGFloat = 14
  static let ringLine: CGFloat = 2.5
  static let rowGap: CGFloat = 5
  static let nameSize: CGFloat = 13
  static let detailSize: CGFloat = 11

  static func nameWidth(_ names: [String]) -> CGFloat {
    names.map { measure($0, size: nameSize) }.max() ?? 0
  }

  static var percentWidth: CGFloat { measure("100%", size: detailSize, digits: true) }

  static func measure(_ text: String, size: CGFloat, digits: Bool = false) -> CGFloat {
    ceil(label(text, size: size, ink: .labelColor, digits: digits).fittingSize.width)
  }

  static func width(names: [String], times: [String]) -> CGFloat {
    let time = times.map { measure($0, size: detailSize, digits: true) }.max() ?? 0
    let line = nameWidth(names) + columnGap + ringSize + columnGap + percentWidth + columnGap + time
    return max(minimumWidth, ceil(sideInset * 2 + line))
  }

  static func percent(_ window: AgentUsageWindow) -> String {
    "\(min(100, max(0, window.usedPercent)))%"
  }

  static func remaining(_ window: AgentUsageWindow, now: Date = Date()) -> String {
    guard let date = window.resetsAt, date > now else { return "" }
    return AgentUsageWindow.countdown(to: date, now: now)
  }

  static func times(_ row: UsageGlanceRow) -> [String] {
    if case let .limits(usage) = row.content { usage.windows.map { remaining($0) } }
    else { [UsageGlanceText.waiting(isReading: true)] }
  }

  static func isShown(_ row: UsageGlanceRow) -> Bool {
    switch row.content {
    case let .limits(usage): !usage.windows.isEmpty
    case .waiting: row.showsBeforeReading
    case .signedOut, .noPlanLimit: false
    }
  }

  private var width = minimumWidth
  private var nameColumn: CGFloat = 0

  func open(in menu: NSMenu) {
    self.menu = menu
    shownItems = []
    grown = []
    rebuild(force: true)
    watchChanges()
    let ticker = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.rebuild(force: true) }
    }
    RunLoop.main.add(ticker, forMode: .common)
    self.ticker = ticker
    read()
  }

  func close() {
    subscription = nil
    ticker?.invalidate()
    ticker = nil
    waitingPoll?.invalidate()
    waitingPoll = nil
    if let menu {
      for item in shownItems where item.menu === menu { menu.removeItem(item) }
    }
    menu = nil
    shownItems = []
    shownRows = nil
  }

  private func read() {
    guard reading == nil else { return }
    reading = Task { [weak self] in
      await self?.refresh()
      guard let self else { return }
      reading = nil
      rebuild(force: true)
    }
  }

  private func watchChanges() {
    subscription = changes?.sink { [weak self] in self?.rebuild(force: false) }
  }

  private func rebuild(force: Bool) {
    guard let menu else { return }
    let rows = rows()
    guard force || rows != shownRows else { return }
    shownRows = rows
    for item in shownItems where item.menu === menu { menu.removeItem(item) }
    shownItems = items(for: rows)
    for (index, item) in shownItems.enumerated() { menu.insertItem(item, at: index) }
    pollWhileReading(rows)
  }

  // An open menu holds the run loop in its tracking mode, where the changes publisher does not deliver.
  private func pollWhileReading(_ rows: [UsageGlanceRow]) {
    let waits = rows.contains { row in
      if case .waiting = row.content { Self.isShown(row) } else { false }
    }
    guard waits != (waitingPoll != nil) else { return }
    waitingPoll?.invalidate()
    waitingPoll = nil
    guard waits else { return }
    let poll = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.rebuild(force: false) }
    }
    RunLoop.main.add(poll, forMode: .common)
    waitingPoll = poll
  }

  private func items(for rows: [UsageGlanceRow]) -> [NSMenuItem] {
    let shown = rows.filter(Self.isShown)
    let names = shown.map(\.agent.shortDisplayName)
    width = Self.width(names: names, times: shown.flatMap(Self.times))
    nameColumn = Self.nameWidth(names)
    var items: [NSMenuItem] = []
    if !shown.isEmpty { items.append(.sectionHeader(title: String(localized: "Limits"))) }
    for row in shown {
      let item = viewItem(agentView(for: row))
      item.view?.setAccessibilityElement(true)
      item.view?.setAccessibilityRole(.group)
      item.view?.setAccessibilityLabel(row.agent.displayName)
      item.view?.setAccessibilityIdentifier("boltty.limits.\(row.agent.rawValue)")
      items.append(item)
    }
    for row in shown { if case .limits = row.content { grown.insert(row.agent) } }
    if !shown.isEmpty { items.append(.separator()) }
    return items
  }

  private func viewItem(_ content: NSView) -> NSMenuItem {
    let container = NSView()
    content.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(content)
    NSLayoutConstraint.activate([
      content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      content.topAnchor.constraint(equalTo: container.topAnchor, constant: 3),
      content.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -5),
      container.widthAnchor.constraint(equalToConstant: width),
    ])
    container.layoutSubtreeIfNeeded()
    container.frame = NSRect(x: 0, y: 0, width: width, height: container.fittingSize.height.rounded(.up))
    let item = NSMenuItem()
    item.view = container
    item.isEnabled = false
    return item
  }

  private func agentView(for row: UsageGlanceRow) -> NSView {
    var lines: [NSView] = []
    var notes: [NSView] = []
    if case let .limits(usage) = row.content {
      let windows = usage.windows.sorted { $0.kind.order < $1.kind.order }
      let grows = !grown.contains(row.agent)
      for (index, window) in windows.enumerated() {
        let ring = RingMeter()
        ring.growsOnAppear = grows
        ring.used = Double(min(100, max(0, window.usedPercent))) / 100
        if window.severity == .exhausted { ring.fill = BolttyBrand.waitingOnGlass }
        let phrase = [UsageGlanceText.used(window), UsagePillText.resetDetail(window)]
          .compactMap { $0 }.joined(separator: ", ")
        let item = line(
          name: index == 0 ? row.agent.shortDisplayName : "", ring: ring,
          percent: Self.percent(window), time: Self.remaining(window))
        let next = index == 0 && row.takesNextChat ? "\n\(UsageGlanceText.takesNextChat)" : ""
        item.toolTip = "\(window.title): \(phrase)\(next)"
        ring.setAccessibilityElement(true)
        ring.setAccessibilityLabel(window.title)
        ring.setAccessibilityValue(phrase)
        lines.append(item)
      }
      notes = usage.notes.map { note($0) }
    } else {
      lines.append(line(
        name: row.agent.shortDisplayName, ring: RingMeter(), percent: "",
        time: UsageGlanceText.waiting(isReading: true)))
    }

    let stack = NSStackView(views: lines + notes)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = Self.rowGap
    for view in stack.arrangedSubviews {
      view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    return stack
  }

  private func line(name: String, ring: RingMeter, percent: String, time: String) -> NSView {
    let label = Self.label(name, size: Self.nameSize, ink: .labelColor)
    label.widthAnchor.constraint(equalToConstant: nameColumn).isActive = true
    let figure = Self.label(percent, size: Self.detailSize, ink: .labelColor, digits: true)
    figure.alignment = .right
    figure.widthAnchor.constraint(equalToConstant: Self.percentWidth).isActive = true
    figure.setContentCompressionResistancePriority(.required, for: .horizontal)
    let when = Self.label(time, size: Self.detailSize, ink: .secondaryLabelColor, digits: true)
    when.setContentHuggingPriority(.defaultLow, for: .horizontal)
    ring.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      ring.widthAnchor.constraint(equalToConstant: Self.ringSize),
      ring.heightAnchor.constraint(equalToConstant: Self.ringSize),
    ])
    let line = NSStackView(views: [label, ring, figure, when])
    line.orientation = .horizontal
    line.alignment = .centerY
    line.spacing = Self.columnGap
    line.edgeInsets = NSEdgeInsets(top: 0, left: Self.sideInset, bottom: 0, right: Self.sideInset)
    return line
  }

  private func note(_ text: String) -> NSView {
    let leading = Self.sideInset
    let trailing = Self.sideInset
    let words = NSAttributedString(
      string: text,
      attributes: [.font: NSFont.menuFont(ofSize: Self.detailSize), .foregroundColor: NSColor.secondaryLabelColor]
    )
    let label = NSTextField(labelWithAttributedString: words)
    label.isSelectable = false
    label.maximumNumberOfLines = 0
    label.lineBreakMode = .byWordWrapping
    label.preferredMaxLayoutWidth = width - leading - trailing
    let holder = NSView()
    label.translatesAutoresizingMaskIntoConstraints = false
    holder.addSubview(label)
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: leading),
      label.trailingAnchor.constraint(lessThanOrEqualTo: holder.trailingAnchor, constant: -trailing),
      label.topAnchor.constraint(equalTo: holder.topAnchor),
      label.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
    ])
    return holder
  }

  private static func label(
    _ text: String, size: CGFloat, ink: NSColor, digits: Bool = false
  ) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    let font = NSFont.menuFont(ofSize: size)
    label.font = digits ? font.withMonospacedDigits : font
    label.textColor = ink
    label.lineBreakMode = .byTruncatingTail
    label.isSelectable = false
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return label
  }
}


final class RingMeter: NSView {
  var used: Double = 0 { didSet { if used != oldValue { motion.set(used) } } }
  var fill: NSColor = BolttyBrand.accent { didSet { needsDisplay = true } }
  var track: NSColor = .quaternaryLabelColor { didSet { needsDisplay = true } }
  var growsOnAppear: Bool {
    get { motion.growsOnAppear }
    set { motion.growsOnAppear = newValue }
  }
  private lazy var motion = MeterMotion { [weak self] in self?.needsDisplay = true }

  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    motion.attach(to: window)
  }

  override func draw(_ dirtyRect: NSRect) {
    let stroke = LimitsMenu.ringLine
    SegmentedUsageMeter.drawRing(
      center: NSPoint(x: bounds.midX, y: bounds.midY),
      radius: min(bounds.width, bounds.height) / 2 - stroke / 2, stroke: stroke, flipped: true,
      used: motion.shown, fill: fill, track: track, light: motion.light())
  }
}
