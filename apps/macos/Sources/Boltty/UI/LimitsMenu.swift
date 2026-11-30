import AppKit
import Combine

@MainActor
final class LimitsMenu: NSObject {
  var rows: () -> [UsageGlanceRow] = { [] }
  var refresh: () async -> Void = {}
  var changes: AnyPublisher<Void, Never>? {
    didSet { if menu != nil { watchChanges() } }
  }
  var onOpenAgents: (() -> Void)?

  private weak var menu: NSMenu?
  private var shownItems: [NSMenuItem] = []
  private var shownRows: [UsageGlanceRow]?
  private var subscription: AnyCancellable?
  private var ticker: Timer?
  private var waitingPoll: Timer?
  private var reading: Task<Void, Never>?
  private var grown: Set<AgentId> = []

  static let minimumWidth: CGFloat = 240
  static let sideInset: CGFloat = 15
  static let lineGap: CGFloat = 2
  static let columnGap: CGFloat = 12
  static let slotGap: CGFloat = 10
  static let meterWidth: CGFloat = 40
  static let meterHeight: CGFloat = 4
  static let meterGap: CGFloat = 6
  static let nameSize: CGFloat = 13
  static let percentSize: CGFloat = 11
  static let detailSize: CGFloat = 11

  static var percentWidth: CGFloat {
    let font = NSFont.menuFont(ofSize: percentSize).withMonospacedDigits
    return ceil(("100%" as NSString).size(withAttributes: [.font: font]).width)
  }

  static var slotWidth: CGFloat { meterWidth + meterGap + percentWidth }

  static func width(names: [String], slots: Int) -> CGFloat {
    let font = NSFontManager.shared.convert(NSFont.menuFont(ofSize: nameSize), toHaveTrait: .boldFontMask)
    let name = names.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) }.max() ?? 0
    let meters = CGFloat(max(slots, 1)) * slotWidth + CGFloat(max(slots - 1, 0)) * slotGap
    return max(minimumWidth, ceil(sideInset * 2 + name + columnGap + meters))
  }

  static func isShown(_ row: UsageGlanceRow) -> Bool {
    switch row.content {
    case let .limits(usage): !usage.windows.isEmpty
    case .waiting: row.showsBeforeReading
    case .signedOut, .noPlanLimit: false
    }
  }

  private var width = minimumWidth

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
    width = Self.width(names: shown.map(\.agent.shortDisplayName), slots: shown.map(Self.slots).max() ?? 1)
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
    let agents = NSMenuItem(
      title: String(localized: "Agents in Settings"), action: #selector(openAgents), keyEquivalent: "")
    agents.target = self
    agents.image = SettingsPage.agents.icon.image(size: 16)
    items.append(agents)
    items.append(.separator())
    return items
  }

  private static func slots(_ row: UsageGlanceRow) -> Int {
    if case let .limits(usage) = row.content { usage.windows.count } else { 1 }
  }

  @objc private func openAgents() { onOpenAgents?() }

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
    let name = Self.label(
      row.agent.shortDisplayName, size: Self.nameSize, ink: .labelColor,
      weight: row.takesNextChat ? .semibold : .regular)
    name.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let line = NSStackView(views: [name])
    line.orientation = .horizontal
    line.alignment = .centerY
    line.spacing = Self.slotGap
    line.edgeInsets = NSEdgeInsets(top: 0, left: Self.sideInset, bottom: 0, right: Self.sideInset)
    line.toolTip = row.takesNextChat ? UsageGlanceText.takesNextChat : nil
    line.setCustomSpacing(Self.columnGap, after: name)

    let below: [NSView]
    if case let .limits(usage) = row.content {
      let windows = usage.windows.sorted { $0.kind.order < $1.kind.order }
      let grows = !grown.contains(row.agent)
      for window in windows { line.addArrangedSubview(meter(for: window, grows: grows)) }
      let resets = windows.compactMap { window in
        UsageGlanceText.reset(window).map { "\(window.title) · \($0)" }
      }
      below = (resets.isEmpty ? [] : [note(resets.joined(separator: "\n"))]) + usage.notes.map { note($0) }
    } else {
      line.addArrangedSubview(emptyMeter())
      below = [note(UsageGlanceText.waiting(isReading: true))]
    }

    let stack = NSStackView(views: [line] + below)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = Self.lineGap
    for view in stack.arrangedSubviews {
      view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    return stack
  }

  private func meter(for window: AgentUsageWindow, grows: Bool) -> NSView {
    let used = min(100, max(0, window.usedPercent))
    let pair = slot(segments: UsageSegments.count(for: window.kind), used: used, grows: grows)
    let phrase = [UsageGlanceText.used(window), UsagePillText.resetDetail(window)]
      .compactMap { $0 }.joined(separator: ", ")
    pair.toolTip = "\(window.title): \(phrase)"
    pair.setAccessibilityElement(true)
    pair.setAccessibilityLabel(window.title)
    pair.setAccessibilityValue(phrase)
    return pair
  }

  private func emptyMeter() -> NSView {
    let pair = slot(segments: 1, used: nil, grows: false)
    pair.setAccessibilityElement(true)
    pair.setAccessibilityLabel(UsageGlanceText.waiting(isReading: true))
    return pair
  }

  private func slot(segments: Int, used: Int?, grows: Bool) -> NSStackView {
    let meter = SegmentedUsageMeter()
    meter.segments = segments
    meter.growsOnAppear = grows
    meter.used = Double(used ?? 0) / 100
    meter.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      meter.widthAnchor.constraint(equalToConstant: Self.meterWidth),
      meter.heightAnchor.constraint(equalToConstant: Self.meterHeight),
    ])
    let percent = Self.label(used.map { "\($0)%" } ?? "", size: Self.percentSize, ink: .secondaryLabelColor, digits: true)
    percent.alignment = .right
    percent.widthAnchor.constraint(equalToConstant: Self.percentWidth).isActive = true
    percent.setContentCompressionResistancePriority(.required, for: .horizontal)
    let pair = NSStackView(views: [meter, percent])
    pair.orientation = .horizontal
    pair.alignment = .centerY
    pair.spacing = Self.meterGap
    pair.setContentHuggingPriority(.required, for: .horizontal)
    return pair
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
    _ text: String, size: CGFloat, ink: NSColor, weight: NSFont.Weight = .regular, digits: Bool = false
  ) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    let base = NSFont.menuFont(ofSize: size)
    let font = weight == .regular ? base : NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask)
    label.font = digits ? font.withMonospacedDigits : font
    label.textColor = ink
    label.lineBreakMode = .byTruncatingTail
    label.isSelectable = false
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return label
  }
}

private extension NSFont {
  var withMonospacedDigits: NSFont {
    let descriptor = fontDescriptor.addingAttributes([
      .featureSettings: [[
        NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
        NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
      ]],
    ])
    return NSFont(descriptor: descriptor, size: pointSize) ?? self
  }
}
