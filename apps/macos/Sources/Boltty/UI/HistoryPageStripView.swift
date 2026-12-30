import AppKit

/// Active · Up Next · Chats · Groups over the list: a glass capsule of the limits' height, each page
/// an icon or a ring with what it has to say, and a lens of brighter glass that opens to the chosen
/// page's name.
@MainActor
final class HistoryPageStripView: NSView {
  private typealias H = HistoryListMetrics

  var onSelect: ((HistoryPage) -> Void)?
  private(set) var page: HistoryPage = .chats
  private(set) var reading = HistoryPagesReading()
  var offered = HistoryPage.allCases {
    didSet {
      guard offered != oldValue else { return }
      for tab in tabs { tab.isHidden = !offered.contains(tab.page) }
      needsLayout = true
    }
  }

  private let track = PaletteGlassCircle.makeCapsule(height: HistoryListMetrics.stripHeight, interactive: false)
  private let lens = PaletteGlassCircle.makeCapsule(height: HistoryListMetrics.tabHeight, interactive: false)
  private let tabs = HistoryPage.allCases.map { HistoryPageTab(page: $0) }
  private lazy var change = GlassGrowth(host: self, value: Self.whole) { [weak self] in
    self?.place(at: $0 / Self.whole)
  }
  /// The spring counts in points and rests within a quarter of one.
  private static let whole: CGFloat = 100
  private var leaves: (openness: [CGFloat], lens: ClosedRange<CGFloat>)?

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    addSubview(track)
    addSubview(lens)
    for tab in tabs {
      tab.target = self
      tab.action = #selector(press(_:))
      addSubview(tab)
    }
    setAccessibilityElement(true)
    setAccessibilityRole(.tabGroup)
    setAccessibilityLabel(String(localized: "history.pages", defaultValue: "Pages",
                                 comment: "VoiceOver name of the Active, Up Next, Chats and Groups strip"))
    heightAnchor.constraint(equalToConstant: H.stripAreaHeight).isActive = true
    for tab in tabs { tab.show(reading, isChosen: tab.page == page, animated: false) }
    place(at: 1)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func setVisible(_ visible: Bool) { isHidden = !visible }

  func apply(page next: HistoryPage, reading newReading: HistoryPagesReading, animated: Bool) {
    let moves = animated && window?.isVisible == true && !isHidden
    let turns = next != page
    guard turns || newReading != reading else { return }
    if turns { leaves = (tabs.map(\.openness), lens.frame.minX...max(lens.frame.minX, lens.frame.maxX)) }
    (page, reading) = (next, newReading)
    for tab in tabs { tab.show(newReading, isChosen: tab.page == next, animated: moves) }
    guard turns else { return }
    let slides = moves && !MotionPreferences.reduceMotion
    change.snap(to: slides ? 0 : Self.whole)
    change.move(to: Self.whole, animated: slides)
  }

  func tick() {
    for tab in tabs { tab.tick() }
  }

  @objc private func press(_ sender: HistoryPageTab) { onSelect?(sender.page) }

  override func layout() {
    super.layout()
    place(at: change.spring.value / Self.whole)
  }

  /// A drop of glass, not a slide: the lens reaches the new page with its near edge first, and
  /// the far one follows.
  private func place(at done: CGFloat) {
    for (index, tab) in tabs.enumerated() {
      let target: CGFloat = tab.page == page ? 1 : 0
      let from = leaves?.openness[index] ?? target
      tab.openness = from + (target - from) * done
    }
    let shown = tabs.filter { !$0.isHidden }
    let widths = shown.map { $0.width }
    let whole = widths.reduce(0, +) + H.stripGap * CGFloat(shown.count - 1) + 2 * H.stripPadding
    let left = (bounds.width - whole) / 2
    track.frame = NSRect(x: left, y: H.stripTopInset, width: whole, height: H.stripHeight)
    var x = left + H.stripPadding
    let y = H.stripTopInset + (H.stripHeight - H.tabHeight) / 2
    for (tab, width) in zip(shown, widths) {
      tab.frame = NSRect(x: x, y: y, width: width, height: H.tabHeight)
      x += width + H.stripGap
    }
    guard let chosen = tabs.first(where: { $0.page == page })?.frame else { return }
    let from = leaves?.lens ?? chosen.minX...chosen.maxX
    let near = 1 - pow(1 - min(1, max(0, done)), 2.4), far = pow(min(1, max(0, done)), 1.8)
    let goesRight = chosen.midX > (from.lowerBound + from.upperBound) / 2
    let start = from.lowerBound + (chosen.minX - from.lowerBound) * (goesRight ? far : near)
    let end = from.upperBound + (chosen.maxX - from.upperBound) * (goesRight ? near : far)
    lens.frame = NSRect(x: start, y: y, width: max(H.tabHeight, end - start), height: H.tabHeight)
  }
}

/// One page: a disc with a count, a ring with a clock in it, else its icon alone, and its name as it opens.
final class HistoryPageTab: PaletteIconButton {
  private typealias H = HistoryListMetrics

  let page: HistoryPage
  var openness: CGFloat = 0 {
    didSet { if openness != oldValue { needsLayout = true } }
  }

  private let ring = RingView(line: HistoryListMetrics.tabRingLine, shape: .closed)
  private let glyph = NSImageView()
  private let count = RingBadge()
  private var counted: HistoryPagesReading.Count?
  private let clip = NSView()
  private let name: NSTextField
  private var next: ChatRing.Share?
  private var isChosen = false

  init(page: HistoryPage) {
    self.page = page
    name = historyLabel(page.title, size: AgentPaletteMetrics.typeSecondary, weight: .medium)
    super.init(frame: .zero)
    title = ""
    imagePosition = .noImage
    isBordered = false
    focusRingType = .none
    hoverBackground = .clear
    glyph.imageScaling = .scaleNone
    glyph.wantsLayer = true
    clip.wantsLayer = true
    clip.layer?.masksToBounds = true
    clip.addSubview(name)
    [ring, glyph, count, clip].forEach(addSubview)
    for part in [glyph, name] { part.setAccessibilityElement(false) }
    setAccessibilityRole(.radioButton)
    setAccessibilityIdentifier("boltty.ask.history.page.\(page)")
  }

  override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

  private var nameWidth: CGFloat { PaletteChangeSummaryView.fullWidth(of: name) }

  var width: CGFloat { H.tabHeight + openness * (H.tabNameGap + nameWidth + H.tabNameTrailing) }

  private var icon: BolttyIcon {
    switch page {
    case .active: .bolt
    case .upNext: .clock
    case .chats: .ask
    case .groups: .agents
    }
  }

  func show(_ reading: HistoryPagesReading, isChosen chosen: Bool, animated: Bool) {
    isChosen = chosen
    counted = page == .active ? reading.active : nil
    next = page == .upNext ? reading.next : nil
    ring.show(look, animated: animated)
    count.show(counted?.tone, counted.map { .count($0.chats) }, animated: animated)
    let picture = counted == nil ? icon.image(size: next == nil ? H.tabIcon : H.tabRingIcon) : nil
    if glyph.image?.size != picture?.size {
      if animated { MotionPreferences.crossfade(glyph, over: Motion.standard) }
      glyph.image = picture
    }
    restingTint = chosen || next != nil ? PaletteInk.primary : PaletteInk.secondary
    hoverTint = PaletteInk.primary

    toolTip = chosen ? nil : page.title
    setAccessibilityValue(chosen ? 1 : 0)
    setAccessibilityLabel(spoken)
    needsLayout = true
  }

  private var look: RingView.Look? { next.map { RingView.Look(tone: .idle, share: $0.value(now: Date())) } }

  private var spoken: String {
    if let counted {
      return String(localized: "history.page.active.count", defaultValue: "Active, \(counted.chats) to check",
                    comment: "VoiceOver name of the Active page with a count of chats that want the person")
    }
    if case let .left(_, to) = next { return "\(page.title), \(AutomationWords.next(to))" }
    return page.title
  }

  func tick() {
    if next != nil { ring.show(look) }
  }

  override func applyTint() {
    super.applyTint()
    glyph.contentTintColor = contentTintColor
  }

  override func layout() {
    super.layout()
    let box = NSRect(x: 0, y: 0, width: H.tabHeight, height: H.tabHeight)
    let side = H.tabRing
    ring.frame = NSRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
    glyph.frame = box
    let disc = H.tabCount
    count.frame = NSRect(x: box.midX - disc / 2, y: box.midY - disc / 2, width: disc, height: disc)
    let start = H.tabHeight + H.tabNameGap
    clip.frame = NSRect(x: start, y: 0, width: max(0, bounds.width - start), height: bounds.height)
    let height = ceil(name.intrinsicContentSize.height)
    name.frame = name.frame(forAlignmentRect: NSRect(
      x: 0, y: ((bounds.height - height) / 2).rounded(), width: nameWidth, height: height))
    clip.alphaValue = openness * openness
  }
}
