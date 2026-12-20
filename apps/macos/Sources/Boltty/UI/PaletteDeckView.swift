import AppKit

final class PaletteDeckView: NSView {
  typealias M = AgentPaletteMetrics

  var onStop: (() -> Void)?
  var onSkip: (() -> Void)?
  var onResize: (() -> Void)?

  private(set) var deck = ChatDeck(work: [])
  private(set) var isDoneOpen = false
  private(set) var hostsQuestion = false
  private var agent: AgentId = .claude
  private var canStop = false
  private var said: String?
  private var expanded: Set<String> = []
  private var heightConstraint: NSLayoutConstraint!
  private var shownWidth: CGFloat = 0

  private let backEdge = DeckEdgeView()
  private let frontEdge = DeckEdgeView()
  private let edgesButton = PaletteDisclosureButton()
  private let toggleRow = DeckToggleRow()
  private let doneList = PaletteActivityGroupView(activities: [], expanded: [], showsHead: false)
  private let nowCard = DeckNowCard()

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.masksToBounds = false
    for view in [backEdge, frontEdge, edgesButton, toggleRow, doneList, nowCard] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = true
      addSubview(view)
    }
    edgesButton.isBordered = false
    edgesButton.title = ""
    edgesButton.target = self
    edgesButton.action = #selector(toggleDoneFromPress)
    edgesButton.setAccessibilityLabel(String(localized: "Show steps"))
    edgesButton.onHover = { [weak self] lit in
      self?.backEdge.isLit = lit
      self?.frontEdge.isLit = lit
    }
    toggleRow.onPress = { [weak self] in self?.toggleDone() }
    doneList.onToggle = { [weak self] id in self?.toggleStep(id) }
    nowCard.onStop = { [weak self] in self?.onStop?() }
    nowCard.onSkip = { [weak self] in self?.onSkip?() }
    heightConstraint = heightAnchor.constraint(equalToConstant: 0)
    heightConstraint.isActive = true
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel(String(localized: "Work in progress"))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(work: [AgentActivity], agent: AgentId, hostsQuestion: Bool, canStop: Bool, said: String? = nil) {
    let next = ChatDeck(work: work)
    let changed = next != deck || agent != self.agent || hostsQuestion != self.hostsQuestion
      || canStop != self.canStop || said != self.said
    self.said = said
    deck = next
    self.agent = agent
    self.hostsQuestion = hostsQuestion
    self.canStop = canStop
    if deck.past.isEmpty { isDoneOpen = false }
    guard changed else { return }
    applyContent()
  }

  func reset() {
    isDoneOpen = false
    expanded = []
    nowCard.forget()
  }

  @discardableResult
  func toggleDone() -> Bool {
    guard !deck.past.isEmpty else { return false }
    isDoneOpen.toggle()
    applyContent()
    return true
  }

  func tick() { nowCard.tick() }

  @objc private func toggleDoneFromPress() { toggleDone() }

  private func toggleStep(_ id: String) {
    if expanded.remove(id) == nil { expanded.insert(id) }
    applyContent()
  }

  private var edges: [ChatDeck.Edge] {
    hostsQuestion ? ChatDeck.edges(deck.past + workingStep) : deck.edges
  }

  private var workingStep: [AgentActivity] {
    if case let .working(step) = deck.now { return [step] }
    return []
  }

  private func applyContent() {
    let edges = edges
    let open = isDoneOpen
    backEdge.isHidden = open || edges.count < 2
    frontEdge.isHidden = open || edges.isEmpty
    edgesButton.isHidden = frontEdge.isHidden
    if let front = edges.last { frontEdge.show(front) }
    if edges.count > 1 { backEdge.show(edges[0]) }
    edgesButton.setAccessibilityLabel(edges.map(\.text).joined(separator: ", "))
    toggleRow.isHidden = !open
    toggleRow.show(count: deck.past.count)
    doneList.isHidden = !open
    if open { doneList.apply(deck.past, expanded: expanded) }
    nowCard.isHidden = hostsQuestion
    if !hostsQuestion {
      nowCard.show(deck.now, agent: agent, compact: open, canStop: canStop, said: said)
    }
    needsLayout = true
    fit(width: bounds.width > 0 ? bounds.width : shownWidth)
  }

  func fit(width: CGFloat) {
    guard width > 0 else { return }
    shownWidth = width
    let height = measure(width: width, placing: false)
    guard abs(heightConstraint.constant - height) > 0.5 else { return }
    heightConstraint.constant = height
    onResize?()
  }

  override func layout() {
    super.layout()
    if abs(bounds.width - shownWidth) > 0.5 { fit(width: bounds.width) }
    _ = measure(width: bounds.width, placing: true)
  }

  private func measure(width: CGFloat, placing: Bool) -> CGFloat {
    var y: CGFloat = 0
    if isDoneOpen {
      if placing { toggleRow.frame = NSRect(x: 0, y: y, width: width, height: M.deckToggleHeight) }
      y += M.deckToggleHeight + M.deckToggleGap
      let listHeight = PaletteActivityGroupView.height(
        for: deck.past, width: width, expanded: expanded, showsHead: false)
      if placing {
        doneList.frame = NSRect(x: 0, y: y, width: width, height: listHeight)
        doneList.setWidth(width, height: listHeight, expanded: expanded)
      }
      y += listHeight + M.deckDoneGap
    } else if !frontEdge.isHidden {
      let two = !backEdge.isHidden
      let frontTop = two ? M.deckEdgeFrontTop : 0
      if placing {
        if two {
          backEdge.frame = NSRect(
            x: M.deckEdgeBackInset, y: 0, width: width - 2 * M.deckEdgeBackInset, height: M.deckEdgeHeight)
        }
        frontEdge.frame = NSRect(
          x: M.deckEdgeFrontInset, y: frontTop,
          width: width - 2 * M.deckEdgeFrontInset, height: M.deckEdgeHeight)
        edgesButton.frame = NSRect(x: 0, y: 0, width: width, height: frontTop + M.deckEdgeZone - M.deckEdgeFrontTop)
      }
      y += frontTop + M.deckEdgeZone - M.deckEdgeFrontTop
    }
    guard !hostsQuestion else { return y }
    let cardHeight = nowCard.height(for: width)
    if placing { nowCard.frame = NSRect(x: 0, y: y, width: width, height: cardHeight) }
    return y + cardHeight
  }
}

final class DeckGlassBack: NSView {
  private let glass = NSGlassEffectView()
  private let shadowLayer = CALayer()
  var cornerRadius: CGFloat = AgentPaletteMetrics.deckCardCornerRadius {
    didSet { needsLayout = true }
  }
  var casts = false {
    didSet { shadowLayer.isHidden = !casts }
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.masksToBounds = false
    shadowLayer.shadowColor = NSColor.black.cgColor
    shadowLayer.shadowOpacity = AgentPaletteMetrics.deckShadowOpacity
    shadowLayer.shadowRadius = AgentPaletteMetrics.deckShadowRadius / 2
    shadowLayer.shadowOffset = CGSize(width: 0, height: -AgentPaletteMetrics.deckShadowOffset)
    shadowLayer.isHidden = true
    layer?.addSublayer(shadowLayer)
    glass.style = .regular
    glass.contentView = NSView()
    addSubview(glass)
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    glass.frame = bounds
    if glass.cornerRadius != cornerRadius { glass.cornerRadius = cornerRadius }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    shadowLayer.frame = bounds
    shadowLayer.shadowPath = CGPath(
      roundedRect: bounds, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    CATransaction.commit()
  }
}

final class DeckEdgeView: NSView {
  private let back = DeckGlassBack()
  private let glyph = NSImageView()
  private let label = NSTextField(labelWithString: "")
  var isLit = false {
    didSet { label.textColor = isLit ? PaletteInk.primary : PaletteInk.secondary }
  }

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    back.cornerRadius = AgentPaletteMetrics.deckEdgeCornerRadius
    addSubview(back)
    glyph.imageScaling = .scaleProportionallyDown
    glyph.contentTintColor = PaletteInk.tertiary
    addSubview(glyph)
    label.font = roundedAppFont(size: AgentPaletteMetrics.typeMeta)
    label.textColor = PaletteInk.secondary
    label.lineBreakMode = .byTruncatingTail
    label.maximumNumberOfLines = 1
    addSubview(label)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ edge: ChatDeck.Edge) {
    label.stringValue = edge.text
    label.toolTip = edge.text
    let icon = edge.leadsWithThought ? BolttyIcon.brain : DeckIcons.icon(for: edge.kind)
    glyph.image = icon.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.deckEdgeGlyph))
  }

  override func layout() {
    super.layout()
    let m = AgentPaletteMetrics.self
    back.frame = bounds
    let side = m.iconSide(m.deckEdgeGlyph)
    let lineY = m.deckEdgeLabelTop
    glyph.frame = NSRect(
      x: m.deckEdgeLabelInset, y: lineY + (m.deckEdgeLabelHeight - side) / 2, width: side, height: side)
    let x = m.deckEdgeLabelInset + side + m.deckEdgeGap
    label.frame = NSRect(
      x: x, y: lineY - 1, width: max(0, bounds.width - x - m.deckEdgeLabelInset), height: m.deckEdgeLabelHeight + 2)
  }
}

enum DeckIcons {
  static func icon(for kind: AgentActivity.Kind) -> BolttyIcon {
    switch kind {
    case .edit: .pencil
    case .browse: .link
    case .read: .doc
    case .search: .magnifier
    case .command: .terminal
    case .agent: .sparkles
    case .other: .checkCircle
    }
  }
}

final class DeckToggleRow: NSView {
  var onPress: (() -> Void)?
  private let glyph = NSImageView()
  private let label = NSTextField(labelWithString: "")
  private let button = PaletteDisclosureButton()

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    glyph.image = BolttyIcon.chevronUp.image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.deckEdgeGlyph))
    glyph.contentTintColor = PaletteInk.tertiary
    glyph.imageScaling = .scaleProportionallyDown
    label.font = roundedAppFont(size: AgentPaletteMetrics.typeMeta)
    label.textColor = PaletteInk.secondary
    label.lineBreakMode = .byTruncatingTail
    button.isBordered = false
    button.title = ""
    button.target = self
    button.action = #selector(pressed)
    button.onHover = { [weak self] lit in
      self?.label.textColor = lit ? PaletteInk.primary : PaletteInk.secondary
    }
    for view in [glyph, label, button] as [NSView] { addSubview(view) }
    setAccessibilityElement(true)
    setAccessibilityRole(.disclosureTriangle)
    setAccessibilityValue(String(localized: "expanded"))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(count: Int) {
    label.stringValue = String(localized: "Done so far · \(count) steps")
    setAccessibilityLabel(label.stringValue)
  }

  @objc private func pressed() { onPress?() }

  override func accessibilityPerformPress() -> Bool {
    onPress?()
    return true
  }

  override func layout() {
    super.layout()
    let side = AgentPaletteMetrics.iconSide(AgentPaletteMetrics.deckEdgeGlyph)
    glyph.frame = NSRect(x: 0, y: (bounds.height - side) / 2, width: side, height: side)
    let x = side + AgentPaletteMetrics.deckEdgeGap
    label.frame = NSRect(x: x, y: (bounds.height - 18) / 2, width: max(0, bounds.width - x), height: 18)
    button.frame = bounds
  }
}

final class DeckSpinnerView: NSView {
  private let arc = CAShapeLayer()

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    arc.fillColor = nil
    arc.lineWidth = 1.5
    arc.lineCap = .round
    layer?.addSublayer(arc)
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    effectiveAppearance.performAsCurrentDrawingAppearance {
      arc.strokeColor = PaletteInk.primary.cgColor
    }
    arc.frame = bounds
    let inset: CGFloat = 2
    let radius = min(bounds.width, bounds.height) / 2 - inset
    let path = CGMutablePath()
    path.addArc(
      center: CGPoint(x: bounds.midX, y: bounds.midY), radius: max(0, radius),
      startAngle: 0, endAngle: .pi * 1.5, clockwise: false)
    arc.path = path
    CATransaction.commit()
    turn()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    turn()
  }

  override func viewDidHide() {
    super.viewDidHide()
    arc.removeAnimation(forKey: "turn")
  }

  override func viewDidUnhide() {
    super.viewDidUnhide()
    turn()
  }

  private func turn() {
    guard window != nil, !isHiddenOrHasHiddenAncestor, !MotionPreferences.reduceMotion else {
      arc.removeAnimation(forKey: "turn")
      return
    }
    guard arc.animation(forKey: "turn") == nil else { return }
    let spin = CABasicAnimation(keyPath: "transform.rotation.z")
    spin.fromValue = 0
    spin.toValue = -2 * Double.pi
    spin.duration = Motion.scaled(AgentPaletteMetrics.deckSpinnerPeriod)
    spin.repeatCount = .infinity
    spin.timingFunction = CAMediaTimingFunction(name: .linear)
    arc.add(spin, forKey: "turn")
  }
}

final class ShimmerLabel: NSView {
  let label = NSTextField(labelWithString: "")
  private let shine = NSView()
  private let shimmer = ShimmerBand()
  private var cut: (text: String, size: NSSize)?
  private var paint: (light: [NSColor], still: Bool)?
  var light: [NSColor] = [] {
    didSet { if light != oldValue { needsLayout = true } }
  }
  var shimmers = true {
    didSet {
      guard shimmers != oldValue else { return }
      shine.isHidden = !shimmers
      needsLayout = true
    }
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    label.lineBreakMode = .byTruncatingTail
    label.maximumNumberOfLines = 1
    addSubview(label)
    shine.wantsLayer = true
    shine.layer?.addSublayer(shimmer)
    addSubview(shine, positioned: .above, relativeTo: label)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  var stringValue: String {
    get { label.stringValue }
    set {
      guard label.stringValue != newValue else { return }
      label.stringValue = newValue
      needsLayout = true
    }
  }

  override func layout() {
    super.layout()
    label.frame = bounds
    shine.frame = bounds
    layoutShimmer()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil { shimmer.stopSweep() } else { needsLayout = true }
  }

  override func viewDidHide() {
    super.viewDidHide()
    shimmer.stopSweep()
  }

  override func viewDidUnhide() {
    super.viewDidUnhide()
    needsLayout = true
  }

  private func layoutShimmer() {
    guard shimmers, !light.isEmpty, label.frame.width > 0 else {
      shimmer.stopSweep()
      return
    }
    let still = MotionPreferences.reduceMotion
    if paint?.light != light || paint?.still != still {
      paint = (light, still)
      shimmer.paint(light, still: still)
    }
    let words = min(label.frame.width, ceil(label.attributedStringValue.size().width) + 4)
    let travel = shimmer.lay(in: shine.bounds, wordsWidth: words, still: still)
    cutWords()
    if still || window == nil || isHiddenOrHasHiddenAncestor {
      shimmer.stopSweep()
    } else {
      shimmer.sweep(across: travel)
    }
  }

  private func cutWords() {
    let size = label.bounds.size
    let text = label.stringValue
    guard size.width > 0, size.height > 0,
          cut?.text != text || cut?.size != size,
          let rep = label.bitmapImageRepForCachingDisplay(in: label.bounds)
    else { return }
    let ink = label.textColor
    label.textColor = .white
    label.cacheDisplay(in: label.bounds, to: rep)
    label.textColor = ink
    shimmer.cut(rep.cgImage, scale: window?.backingScaleFactor ?? 2)
    cut = (text, size)
  }
}

final class DeckNowCard: NSView {
  typealias M = AgentPaletteMetrics

  var onStop: (() -> Void)?
  var onSkip: (() -> Void)?

  private let back = DeckGlassBack()
  private let spinner = DeckSpinnerView()
  private let glyph = NSImageView()
  private let title = ShimmerLabel()
  private let time = NSTextField(labelWithString: "")
  private let prose = NSTextField(wrappingLabelWithString: "")
  private let well = DeckFlippedView()
  private var wellLines: [NSTextField] = []
  private var diffRows: [DeckDiffRow] = []
  private let more = NSTextField(labelWithString: "")
  private let note = NSTextField(wrappingLabelWithString: "")
  private let stop = GlassPillLabelButton(frame: .zero)
  private let skip = GlassPillLabelButton(frame: .zero)

  private var now: ChatDeck.Now = .thinking(id: nil, title: nil, prose: nil)
  private var compact = false
  private var showsActions = false
  private var firstSeen: [String: Date] = [:]
  private var stepID = ""
  private var startedAt: Date?

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.masksToBounds = false
    back.casts = true
    addSubview(back)
    glyph.imageScaling = .scaleProportionallyDown
    title.label.font = roundedAppFont(size: M.typeSecondary, weight: .semibold)
    title.label.textColor = PaletteInk.primary
    title.label.setAccessibilityElement(false)
    time.font = roundedAppFont(size: M.typeMeta).withMonospacedDigits
    time.textColor = PaletteInk.secondary
    time.alignment = .right
    prose.textColor = PaletteInk.secondary
    prose.maximumNumberOfLines = M.deckProseLines
    prose.lineBreakMode = .byWordWrapping
    prose.cell?.truncatesLastVisibleLine = true
    prose.isSelectable = false
    well.wantsLayer = true
    well.layer?.backgroundColor = M.deckWellFill.cgColor
    more.font = roundedAppFont(size: M.typeMeta)
    more.textColor = PaletteInk.secondary
    more.lineBreakMode = .byTruncatingTail
    note.font = roundedAppFont(size: M.deckActionFontSize)
    note.textColor = PaletteInk.secondary
    note.maximumNumberOfLines = 2
    note.cell?.truncatesLastVisibleLine = true
    note.isSelectable = false
    for (button, word, icon, action) in [
      (stop, String(localized: "Stop"), BolttyIcon.stop as BolttyIcon?, #selector(stopPressed)),
      (skip, String(localized: "Skip this step"), nil, #selector(skipPressed)),
    ] {
      button.title = word
      button.leadingIcon = icon
      button.height = M.deckActionHeight
      button.titleFontSize = M.deckActionFontSize
      button.horizontalPadding = M.deckActionInset
      button.cornerRadius = M.deckActionHeight / 2
      button.restingBackground = NSColor.white.withAlphaComponent(PaletteInk.contrasted(0.12))
      button.hoverBackground = NSColor.white.withAlphaComponent(PaletteInk.contrasted(0.18))
      button.target = self
      button.action = action
    }
    for view in [spinner, glyph, title, time, prose, well, note, stop, skip] as [NSView] {
      addSubview(view)
    }
    well.addSubview(more)
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func stopPressed() { onStop?() }
  @objc private func skipPressed() { onSkip?() }

  func forget() {
    firstSeen = [:]
    stepID = ""
  }

  func show(_ now: ChatDeck.Now, agent: AgentId, compact: Bool, canStop: Bool, said: String? = nil) {
    self.now = now
    self.compact = compact
    let light = MascotLook.face(for: agent).palette.arrivalLight
    title.light = light
    let id: String
    var failed = false
    var lines: [(String, NSColor)] = []
    var diff: FileDiff?
    var proseText: String?
    var noteText: String?
    switch now {
    case let .thinking(thoughtID, heading, words):
      id = thoughtID ?? "thinking"
      title.stringValue = said
        ?? heading.map { String(localized: "Thinking · \($0)") } ?? String(localized: "Thinking")
      proseText = words
      startedAt = nil
    case let .working(step):
      id = step.id
      title.stringValue = ChatDeck.title(of: step)
      startedAt = step.startedAt
      if PaletteActivityRowView.showsDiff(step), let made = step.diff {
        diff = made
      } else {
        lines = Self.wellLines(for: step)
      }
    case let .failed(step):
      id = step.id
      failed = true
      title.stringValue = ChatDeck.title(of: step)
      startedAt = step.startedAt
      lines = Self.wellLines(for: step)
      noteText = String(localized: "\(agent.displayName) is reading the error and will try again.")
    }
    if firstSeen[id] == nil { firstSeen[id] = Date() }
    stepID = id
    title.shimmers = !failed
    title.label.textColor = PaletteInk.primary
    spinner.isHidden = failed
    glyph.isHidden = !failed
    glyph.image = BolttyIcon.warning.image(size: M.iconSide(M.deckGlyph))
    glyph.contentTintColor = M.failureCardAccent

    if compact {
      proseText = nil
      noteText = nil
      lines = Array(lines.prefix(1))
      diff = nil
    }
    prose.isHidden = (proseText ?? "").isEmpty
    prose.attributedStringValue = Self.proseText(proseText ?? "")
    applyWell(lines)
    applyDiff(diff)
    note.isHidden = noteText == nil
    note.stringValue = noteText ?? ""
    showsActions = !compact && !failed && canStop
    stop.isHidden = !showsActions
    if case .working = now {
      skip.isHidden = !showsActions
    } else {
      skip.isHidden = true
    }
    if case let .failed(step) = now {
      time.attributedStringValue = PaletteActivityRowView.facts(step)
    } else {
      tick()
    }
    setAccessibilityLabel(title.stringValue)
    needsLayout = true
  }

  func tick() {
    if case .failed = now { return }
    let start = startedAt ?? firstSeen[stepID] ?? Date()
    let seconds = max(1, Int(Date().timeIntervalSince(start).rounded()))
    let words = PaletteTurnHeader.duration(seconds)
    if time.stringValue != words { time.stringValue = words }
  }

  private static func wellLines(for step: AgentActivity) -> [(String, NSColor)] {
    var lines: [(String, NSColor)] = []
    if let input = step.input?.split(whereSeparator: \.isNewline).first {
      let kind = AgentActivityGroup.kind(of: step)
      lines.append((kind == .command ? "$ " + input : String(input), PaletteInk.primary))
    }
    let failed = step.state == .failed
    for line in ChatDeck.outputLines(of: step, count: M.deckOutputLines) {
      lines.append((line, failed ? M.failureCardAccent : PaletteInk.secondary))
    }
    return lines
  }

  private static func proseText(_ text: String) -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.minimumLineHeight = M.deckProseLineHeight
    paragraph.maximumLineHeight = M.deckProseLineHeight
    paragraph.lineBreakMode = .byWordWrapping
    let plain = text.replacingOccurrences(of: "**", with: "")
      .split(whereSeparator: \.isNewline).joined(separator: " ")
    return NSAttributedString(string: plain, attributes: [
      .font: roundedAppFont(size: M.typeSecondary),
      .foregroundColor: PaletteInk.secondary,
      .paragraphStyle: paragraph,
    ])
  }

  private static var monoFont: NSFont {
    NSFont.monospacedSystemFont(ofSize: M.previewActivityDetailFontSize, weight: .regular)
  }

  private func applyWell(_ lines: [(String, NSColor)]) {
    while wellLines.count < lines.count {
      let field = NSTextField(labelWithString: "")
      field.font = Self.monoFont
      field.lineBreakMode = .byTruncatingTail
      field.maximumNumberOfLines = 1
      well.addSubview(field)
      wellLines.append(field)
    }
    for (index, field) in wellLines.enumerated() {
      field.isHidden = index >= lines.count
      guard index < lines.count else { continue }
      field.stringValue = lines[index].0
      field.textColor = lines[index].1
      field.toolTip = lines[index].0
    }
    well.isHidden = lines.isEmpty
  }

  private func applyDiff(_ diff: FileDiff?) {
    let changed = (diff?.lines ?? "").split(separator: "\n", omittingEmptySubsequences: false)
      .filter { $0.hasPrefix("+") || $0.hasPrefix("-") }
    let shown = changed.prefix(M.deckDiffRows)
    while diffRows.count < shown.count {
      let row = DeckDiffRow()
      well.addSubview(row)
      diffRows.append(row)
    }
    for (index, row) in diffRows.enumerated() {
      row.isHidden = index >= shown.count
      if index < shown.count { row.show(String(shown[shown.startIndex + index])) }
    }
    let rest = changed.count - shown.count + (diff?.hiddenLines ?? 0)
    more.isHidden = diff == nil || rest <= 0
    more.stringValue = String(localized: "\(rest) more changes in this file")
    if diff != nil { well.isHidden = shown.isEmpty }
  }

  private var showsDiff: Bool { diffRows.contains { !$0.isHidden } }

  func height(for width: CGFloat) -> CGFloat {
    place(width: width, placing: false)
  }

  override func layout() {
    super.layout()
    back.frame = bounds
    _ = place(width: bounds.width, placing: true)
  }

  private func place(width: CGFloat, placing: Bool) -> CGFloat {
    let pad = compact ? M.deckCardCompactPadding : M.deckCardPadding
    var y = pad
    let glyphSide = M.iconSide(M.deckGlyph)
    let bodyX = pad + M.deckBodyIndent
    let bodyWidth = max(0, width - bodyX - pad)
    if placing {
      let glyphFrame = NSRect(x: pad, y: y + (M.deckHeadHeight - glyphSide) / 2, width: glyphSide, height: glyphSide)
      spinner.frame = glyphFrame
      glyph.frame = glyphFrame
      let timeWidth = ceil(time.attributedStringValue.size().width) + 2
      time.frame = NSRect(x: width - pad - timeWidth, y: y + 1, width: timeWidth, height: M.deckHeadHeight - 2)
      title.frame = NSRect(
        x: bodyX, y: y - 1, width: max(0, width - bodyX - pad - timeWidth - 8), height: M.deckHeadHeight + 2)
    }
    y += M.deckHeadHeight
    if !prose.isHidden {
      y += M.deckProseTop
      let lines = min(M.deckProseLines, max(1, Int(ceil(
        prose.attributedStringValue.boundingRect(
          with: NSSize(width: bodyWidth, height: .greatestFiniteMagnitude),
          options: [.usesLineFragmentOrigin]).height / M.deckProseLineHeight - 0.01))))
      let height = CGFloat(lines) * M.deckProseLineHeight
      if placing {
        prose.preferredMaxLayoutWidth = bodyWidth
        prose.frame = NSRect(x: bodyX, y: y, width: bodyWidth, height: height)
      }
      y += height
    }
    if !well.isHidden {
      y += M.deckWellTop
      var inner: CGFloat
      if showsDiff {
        let rows = diffRows.filter { !$0.isHidden }
        inner = M.deckDiffPadding
        for row in rows {
          if placing {
            row.frame = NSRect(
              x: M.deckDiffPadding, y: inner, width: bodyWidth - 2 * M.deckDiffPadding, height: M.deckDiffRowHeight)
          }
          inner += M.deckDiffRowHeight + M.deckDiffRowGap
        }
        inner -= M.deckDiffRowGap
        if !more.isHidden {
          inner += M.deckDiffPadding
          if placing {
            more.frame = NSRect(x: M.deckDiffPadding + 4, y: inner, width: bodyWidth - 2 * M.deckDiffPadding - 4, height: M.deckDiffMoreHeight)
          }
          inner += M.deckDiffMoreHeight
        }
        inner += M.deckDiffPadding
      } else {
        let lineHeight = M.previewActivityDetailLineHeight
        let shown = wellLines.filter { !$0.isHidden }
        inner = M.deckWellPadding.top
        for field in shown {
          if placing {
            field.frame = NSRect(
              x: M.deckWellPadding.left, y: inner,
              width: bodyWidth - M.deckWellPadding.left - M.deckWellPadding.right, height: lineHeight)
          }
          inner += lineHeight
        }
        inner += M.deckWellPadding.bottom
      }
      if placing {
        well.frame = NSRect(x: bodyX, y: y, width: bodyWidth, height: inner)
        well.layer?.applyPaletteCorner(radius: M.deckWellCornerRadius)
      }
      y += inner
    }
    if !note.isHidden {
      y += M.deckNoteTop
      let lines = note.attributedStringValue.boundingRect(
        with: NSSize(width: bodyWidth, height: .greatestFiniteMagnitude),
        options: [.usesLineFragmentOrigin]).height > M.deckNoteLineHeight * 1.5 ? 2 : 1
      let height = CGFloat(lines) * M.deckNoteLineHeight
      if placing {
        note.preferredMaxLayoutWidth = bodyWidth
        note.frame = NSRect(x: bodyX, y: y, width: bodyWidth, height: height)
      }
      y += height
    }
    if showsActions {
      y += M.deckActionsTop
      if placing {
        let stopWidth = stop.intrinsicContentSize.width
        stop.frame = NSRect(x: bodyX, y: y, width: stopWidth, height: M.deckActionHeight)
        if !skip.isHidden { skip.frame = NSRect(
          x: bodyX + stopWidth + M.deckActionGap, y: y,
          width: skip.intrinsicContentSize.width, height: M.deckActionHeight) }
      }
      y += M.deckActionHeight
    }
    return y + pad
  }
}

final class DeckDiffRow: NSView {
  private let sign = NSTextField(labelWithString: "")
  private let code = NSTextField(labelWithString: "")

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    let font = NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.previewActivityDetailFontSize, weight: .regular)
    sign.font = font
    code.font = font
    code.textColor = PaletteInk.primary
    code.lineBreakMode = .byTruncatingTail
    addSubview(sign)
    addSubview(code)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ line: String) {
    let added = line.hasPrefix("+")
    let ink = added ? AgentPaletteMetrics.previewDiffAddedInk : AgentPaletteMetrics.previewDiffRemovedInk
    sign.stringValue = added ? "+" : "\u{2212}"
    sign.textColor = ink
    code.stringValue = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
    code.toolTip = code.stringValue
    layer?.backgroundColor = ink.withAlphaComponent(0.12).cgColor
  }

  override func layout() {
    super.layout()
    layer?.applyPaletteCorner(radius: AgentPaletteMetrics.deckDiffRowCornerRadius)
    let lineHeight: CGFloat = 18
    let y = (bounds.height - lineHeight) / 2
    sign.frame = NSRect(x: 10, y: y, width: 12, height: lineHeight)
    code.frame = NSRect(x: 30, y: y, width: max(0, bounds.width - 40), height: lineHeight)
  }
}

final class PaletteDeckPlanView: NSView {
  typealias M = AgentPaletteMetrics

  var onSteer: ((String) -> Void)?
  var onChoose: ((String?) -> Void)?
  var onResize: (() -> Void)?

  private(set) var plan: DeckPlan?
  private(set) var chosen: String?
  private var agent: AgentId = .claude
  private var heightConstraint: NSLayoutConstraint!
  private var shownWidth: CGFloat = 0
  private let title = NSTextField(labelWithString: "")
  private let hint = NSTextField(labelWithString: String(localized: "Type below to change it"))
  private let more = NSTextField(labelWithString: "")
  private var rows: [String: DeckPlanRow] = [:]
  private var dragging: (step: String, startY: CGFloat, offset: CGFloat)?

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    title.font = roundedAppFont(size: M.typeMeta, weight: .semibold)
    title.textColor = PaletteInk.secondary
    title.lineBreakMode = .byTruncatingTail
    hint.font = roundedAppFont(size: M.headerAgentLineFontSize)
    hint.textColor = PaletteInk.tertiary
    hint.alignment = .right
    more.font = roundedAppFont(size: M.typeMeta)
    more.textColor = PaletteInk.tertiary
    for view in [title, hint, more] { addSubview(view) }
    heightConstraint = heightAnchor.constraint(equalToConstant: 0)
    heightConstraint.isActive = true
    setAccessibilityElement(true)
    setAccessibilityRole(.list)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(steps: [PlanStep]?, agent: AgentId) {
    self.agent = agent
    guard let steps else {
      plan = nil
      chosen = nil
      applyContent()
      return
    }
    let next = DeckPlan(steps: steps)
    plan = plan?.carriedOver(to: next) ?? next
    if let chosen, plan?.order.contains(chosen) != true { choose(nil) }
    applyContent()
  }

  func reset() {
    plan = nil
    chosen = nil
    applyContent()
  }

  var isEmpty: Bool { plan?.order.isEmpty ?? true }

  func note(_ words: String, delivered: Bool) -> String? {
    guard let chosen, let message = plan?.note(words, on: chosen, delivered: delivered) else { return nil }
    applyContent()
    return message
  }

  private func choose(_ step: String?) {
    chosen = step
    onChoose?(step)
  }

  private func drop(_ step: String) {
    guard let message = plan?.drop(step) else { return }
    if chosen == step { choose(nil) }
    onSteer?(message)
    applyContent()
    DispatchQueue.main.asyncAfter(deadline: .now() + Motion.scaled(M.deckPlanDropLinger)) { [weak self] in
      guard let self, self.plan?.dropped.contains(step) == true else { return }
      self.plan?.forget(step)
      self.applyContent(fading: step)
    }
  }

  private func applyContent(fading gone: String? = nil) {
    title.stringValue = String(localized: "Next in \(agent.displayName)’s plan")
    let shown = plan?.shown ?? []
    for (step, row) in rows where !shown.contains(step) {
      rows[step] = nil
      if step == gone, !MotionPreferences.reduceMotion {
        NSAnimationContext.runAnimationGroup({ context in
          context.duration = Motion.standard
          row.animator().alphaValue = 0
        }, completionHandler: { row.removeFromSuperview() })
      } else {
        row.removeFromSuperview()
      }
    }
    for (index, step) in shown.enumerated() {
      let row = rows[step] ?? {
        let made = DeckPlanRow()
        made.onPress = { [weak self] in
          guard let self else { return }
          self.choose(self.chosen == step ? nil : step)
          self.applyContent()
        }
        made.onRemove = { [weak self] in self?.drop(step) }
        made.onDrag = { [weak self] phase, y in self?.drag(step, phase: phase, y: y) }
        addSubview(made)
        rows[step] = made
        if plan != nil, window != nil { MotionPreferences.fadeIn(made, over: Motion.standard) }
        return made
      }()
      row.show(
        step, isFirst: index == 0, isChosen: chosen == step,
        isDropped: plan?.dropped.contains(step) == true, note: plan?.notes[step], agent: agent)
    }
    let hidden = plan?.hiddenCount ?? 0
    more.isHidden = hidden == 0
    more.stringValue = String(localized: "+\(hidden) more")
    isHidden = shown.isEmpty
    setAccessibilityLabel(title.stringValue)
    needsLayout = true
    fit(width: bounds.width > 0 ? bounds.width : shownWidth)
  }

  func fit(width: CGFloat) {
    guard width > 0 else { return }
    shownWidth = width
    let height = place(width: width, placing: false)
    guard abs(heightConstraint.constant - height) > 0.5 else { return }
    heightConstraint.constant = height
    onResize?()
  }

  override func layout() {
    super.layout()
    if abs(bounds.width - shownWidth) > 0.5 { fit(width: bounds.width) }
    _ = place(width: bounds.width, placing: true)
  }

  private func place(width: CGFloat, placing: Bool) -> CGFloat {
    guard !isEmpty else { return 0 }
    let inset = M.deckPlanInset
    var y = M.deckPlanTop
    if placing {
      let hintWidth = ceil(hint.attributedStringValue.size().width) + 2
      hint.frame = NSRect(x: width - inset - hintWidth, y: y + 1, width: hintWidth, height: M.deckPlanTitleHeight)
      title.frame = NSRect(x: inset, y: y, width: max(0, width - 2 * inset - hintWidth - 8), height: M.deckPlanTitleHeight)
    }
    y += M.deckPlanTitleHeight + M.deckPlanTitleGap
    for step in plan?.shown ?? [] {
      guard let row = rows[step] else { continue }
      let height = row.height
      if placing {
        var frame = NSRect(x: 0, y: y, width: width, height: height)
        if let dragging, dragging.step == step { frame.origin.y += dragging.offset }
        row.frame = frame
      }
      y += height
    }
    if !more.isHidden {
      if placing { more.frame = NSRect(x: inset + M.deckBodyIndent + 2, y: y + 3, width: width - 2 * inset, height: 18) }
      y += M.deckPlanMoreHeight
    }
    return y
  }

  private func drag(_ step: String, phase: DeckPlanRow.DragPhase, y: CGFloat) {
    switch phase {
    case .began:
      dragging = (step, y, 0)
      if let row = rows[step] { row.layer?.zPosition = 1 }
    case .moved:
      guard let start = dragging?.startY else { return }
      dragging?.offset = y - start
      needsLayout = true
    case .ended:
      defer {
        dragging = nil
        rows[step]?.layer?.zPosition = 0
        applyContent()
      }
      guard let dragging, let row = rows[step], var plan else { return }
      let middle = row.frame.midY
      let others = plan.shown.filter { $0 != step }
      guard let target = others.first(where: { (rows[$0]?.frame.midY ?? 0) > middle }) else {
        if let last = others.last, let message = plan.move(step, after: last), dragging.offset > 4 {
          self.plan = plan
          onSteer?(message)
        }
        return
      }
      guard plan.order.firstIndex(of: target).map({ $0 - 1 }) != plan.order.firstIndex(of: step),
            let message = plan.move(step, before: target) else { return }
      self.plan = plan
      onSteer?(message)
    }
  }
}

final class DeckPlanRow: NSView {
  typealias M = AgentPaletteMetrics
  enum DragPhase { case began, moved, ended }

  var onPress: (() -> Void)?
  var onRemove: (() -> Void)?
  var onDrag: ((DragPhase, CGFloat) -> Void)?

  private let fill = NSView()
  private let mark = NSImageView()
  private let label = NSTextField(labelWithString: "")
  private let remove = PaletteIconButton()
  private let caption = NSTextField(labelWithString: String(localized: "You dropped this step"))
  private let bar = NSView()
  private let noteLabel = NSTextField(labelWithString: "")
  private let noteState = NSTextField(labelWithString: "")
  private var isDropped = false
  private var hasNote = false
  private var pressedAt: NSPoint?
  private var dragged = false

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    fill.wantsLayer = true
    fill.layer?.backgroundColor = M.deckPlanChosenFill.cgColor
    fill.isHidden = true
    mark.image = BolttyIcon.circle.image(size: M.iconSide(M.deckGlyph))
    mark.imageScaling = .scaleProportionallyDown
    label.font = roundedAppFont(size: M.typeSecondary)
    label.lineBreakMode = .byTruncatingTail
    label.maximumNumberOfLines = 1
    remove.image = BolttyIcon.xmark.image(size: M.iconSide(M.deckPlanRemoveGlyph))
    remove.title = ""
    remove.isBordered = false
    remove.imagePosition = .imageOnly
    remove.restingTint = PaletteInk.tertiary
    remove.hoverTint = PaletteInk.primary
    remove.cornerRadius = M.deckPlanRemoveSide / 2
    remove.toolTip = String(localized: "Drop This Step")
    remove.target = self
    remove.action = #selector(removePressed)
    caption.font = roundedAppFont(size: M.headerAgentLineFontSize)
    caption.textColor = PaletteInk.tertiary
    bar.wantsLayer = true
    bar.layer?.backgroundColor = BolttyBrand.accentOnGlass.cgColor
    noteLabel.lineBreakMode = .byTruncatingTail
    noteState.font = roundedAppFont(size: M.headerAgentLineFontSize)
    noteState.textColor = PaletteInk.secondary
    noteState.alignment = .right
    for view in [fill, mark, label, remove, caption, bar, noteLabel, noteState] as [NSView] { addSubview(view) }
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func removePressed() { onRemove?() }

  var height: CGFloat {
    var height = M.deckPlanRowHeight
    if isDropped { height += M.deckPlanCaptionHeight }
    if hasNote { height += M.deckPlanNoteHeight + 6 }
    return height
  }

  func show(_ step: String, isFirst: Bool, isChosen: Bool, isDropped: Bool, note: DeckPlan.Note?, agent: AgentId) {
    self.isDropped = isDropped
    hasNote = note != nil && !isDropped
    fill.isHidden = !isChosen
    mark.contentTintColor = isFirst ? PaletteInk.secondary : PaletteInk.tertiary
    let ink: NSColor = isDropped ? PaletteInk.tertiary : isFirst ? PaletteInk.primary : PaletteInk.secondary
    var attributes: [NSAttributedString.Key: Any] = [.font: roundedAppFont(size: M.typeSecondary), .foregroundColor: ink]
    if isDropped {
      attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
      attributes[.strikethroughColor] = PaletteInk.tertiary
    }
    label.attributedStringValue = NSAttributedString(string: step, attributes: attributes)
    label.toolTip = step
    remove.isHidden = isDropped
    caption.isHidden = !isDropped
    bar.isHidden = !hasNote
    noteLabel.isHidden = !hasNote
    noteState.isHidden = !hasNote
    if let note, hasNote {
      let words = NSMutableAttributedString(
        string: String(localized: "Your note:") + "  ",
        attributes: [.font: roundedAppFont(size: M.typeMeta), .foregroundColor: PaletteInk.secondary])
      words.append(NSAttributedString(
        string: note.text, attributes: [.font: roundedAppFont(size: M.typeMeta), .foregroundColor: PaletteInk.primary]))
      noteLabel.attributedStringValue = words
      noteLabel.toolTip = note.text
      noteState.stringValue = note.delivered
        ? String(localized: "\(agent.displayName) has it")
        : String(localized: "Sends when this step starts")
    }
    setAccessibilityLabel(step)
    setAccessibilityValue(isChosen ? String(localized: "selected") : nil)
    needsLayout = true
  }

  override func layout() {
    super.layout()
    let inset = M.deckPlanInset
    let width = bounds.width
    fill.frame = NSRect(x: 0, y: 0, width: width, height: M.deckPlanRowHeight)
    fill.layer?.applyPaletteCorner(radius: M.deckPlanRowCornerRadius)
    let side = M.iconSide(M.deckGlyph)
    mark.frame = NSRect(x: inset, y: (M.deckPlanRowHeight - side) / 2, width: side, height: side)
    let textX = inset + M.deckBodyIndent
    let removeX = width - inset - M.deckPlanRemoveSide
    remove.frame = NSRect(
      x: removeX, y: (M.deckPlanRowHeight - M.deckPlanRemoveSide) / 2,
      width: M.deckPlanRemoveSide, height: M.deckPlanRemoveSide)
    label.frame = NSRect(x: textX, y: 5, width: max(0, removeX - textX - 8), height: 22)
    var y = M.deckPlanRowHeight
    if isDropped {
      caption.frame = NSRect(x: textX, y: y - 4, width: width - textX - inset, height: M.deckPlanCaptionHeight)
      y += M.deckPlanCaptionHeight
    }
    if hasNote {
      bar.frame = NSRect(x: textX, y: y, width: M.deckPlanNoteBar, height: M.deckPlanNoteHeight)
      let stateWidth = ceil(noteState.attributedStringValue.size().width) + 2
      noteState.frame = NSRect(
        x: width - inset - M.deckPlanRemoveSide - stateWidth, y: y + 2, width: stateWidth, height: 16)
      let noteX = textX + M.deckPlanNoteBar + M.deckPlanNoteInset
      noteLabel.frame = NSRect(x: noteX, y: y + 1, width: max(0, noteState.frame.minX - noteX - 8), height: 18)
    }
  }

  override func resetCursorRects() {
    addCursorRect(NSRect(x: 0, y: 0, width: remove.frame.minX, height: M.deckPlanRowHeight), cursor: .pointingHand)
  }

  override func mouseDown(with event: NSEvent) {
    guard !isDropped else { return }
    pressedAt = convert(event.locationInWindow, from: nil)
    dragged = false
  }

  override func mouseDragged(with event: NSEvent) {
    guard let pressedAt, let parent = superview else { return }
    let point = convert(event.locationInWindow, from: nil)
    let inParent = parent.convert(event.locationInWindow, from: nil)
    if !dragged, abs(point.y - pressedAt.y) > 3 {
      dragged = true
      onDrag?(.began, inParent.y)
    }
    if dragged { onDrag?(.moved, inParent.y) }
  }

  override func mouseUp(with event: NSEvent) {
    defer { pressedAt = nil }
    guard pressedAt != nil else { return }
    if dragged {
      let inParent = superview?.convert(event.locationInWindow, from: nil).y ?? 0
      onDrag?(.ended, inParent)
    } else {
      onPress?()
    }
  }

  override func accessibilityPerformPress() -> Bool {
    onPress?()
    return true
  }
}

final class DeckFlippedView: NSView {
  override var isFlipped: Bool { true }
}
