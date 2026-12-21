import AppKit

final class PaletteTurnWorkView: NSView {
  typealias M = AgentPaletteMetrics

  var onToggle: ((String) -> Void)?
  var onOpenStep: ((String, String?) -> Void)?
  var onAsk: ((String) -> Void)?

  private(set) var work: PaletteTurnWork?
  private(set) var openStep: String?
  private let spinner = DeckSpinnerView()
  private let headButton = PaletteDisclosureButton()
  private let label = NSTextField(labelWithString: "")
  private let chevron = NSImageView()
  private let panel = DeckFlippedView()
  private var stepRows: [String: TurnStepRow] = [:]
  private var rules: [CALayer] = []
  private let card = TurnStepCard()
  private var heightConstraint: NSLayoutConstraint!
  private var shownWidth: CGFloat = 0

  var turnID: String { work?.id ?? "" }
  var fittingHeight: CGFloat { heightConstraint.constant }
  var textForTesting: String { label.stringValue }
  func pressForTesting() { pressed() }

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    spinner.isHidden = true
    addSubview(spinner)
    label.font = roundedAppFont(size: M.turnWorkFontSize).withMonospacedDigits
    label.textColor = PaletteInk.secondary
    label.lineBreakMode = .byTruncatingTail
    addSubview(label)
    chevron.imageScaling = .scaleProportionallyDown
    chevron.contentTintColor = PaletteInk.tertiary
    chevron.image = BolttyIcon.chevronDown.image(size: M.iconSide(M.turnWorkGlyph))
    addSubview(chevron)
    headButton.isBordered = false
    headButton.title = ""
    headButton.target = self
    headButton.action = #selector(pressed)
    headButton.onHover = { [weak self] lit in
      self?.label.textColor = lit ? PaletteInk.primary : PaletteInk.secondary
      self?.chevron.contentTintColor = lit ? PaletteInk.primary : PaletteInk.tertiary
    }
    addSubview(headButton)
    panel.wantsLayer = true
    panel.layer?.backgroundColor = M.turnWorkPanelFill.cgColor
    panel.layer?.masksToBounds = true
    panel.isHidden = true
    addSubview(panel)
    card.isHidden = true
    card.onAsk = { [weak self] in self?.onAsk?($0) }
    panel.addSubview(card)
    heightConstraint = heightAnchor.constraint(equalToConstant: M.turnWorkHeight)
    heightConstraint.isActive = true
    setAccessibilityElement(true)
    setAccessibilityRole(.disclosureTriangle)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func pressed() {
    guard let work else { return }
    onToggle?(work.id)
  }

  override func accessibilityPerformPress() -> Bool {
    pressed()
    return true
  }

  func apply(_ value: PaletteTurnWork, openStep: String?) {
    let changed = value != work || openStep != self.openStep
    work = value
    self.openStep = value.isOpen ? openStep : nil
    guard changed else { return }
    label.stringValue = value.text
    spinner.isHidden = value.liveWords == nil
    let shown = value.isOpen ? value.steps : []
    let ids = Set(shown.map(\.id))
    for (id, row) in stepRows where !ids.contains(id) {
      row.removeFromSuperview()
      stepRows[id] = nil
    }
    for step in shown {
      let row = stepRows[step.id] ?? {
        let made = TurnStepRow()
        made.onPress = { [weak self] in
          guard let self, let work = self.work else { return }
          self.onOpenStep?(work.id, self.openStep == step.id ? nil : step.id)
        }
        made.onHover = { [weak self, weak made] lit in
          guard let self, let made else { return }
          for row in self.stepRows.values where row !== made { row.isLit = false }
          made.isLit = lit
        }
        panel.addSubview(made)
        stepRows[step.id] = made
        return made
      }()
      row.show(step)
    }
    if let id = self.openStep, let index = value.steps.firstIndex(where: { $0.id == id }) {
      card.show(value.steps[index], number: index + 1)
      card.isHidden = false
    } else {
      card.isHidden = true
    }
    panel.isHidden = !value.isOpen
    setAccessibilityLabel(value.text)
    setAccessibilityValue(value.isOpen ? String(localized: "expanded") : String(localized: "collapsed"))
    needsLayout = true
    fit(width: bounds.width > 0 ? bounds.width : shownWidth)
  }

  func fit(width: CGFloat) {
    guard width > 0 else { return }
    shownWidth = width
    let target = height(for: width)
    guard abs(heightConstraint.constant - target) > 0.01 else { return }
    heightConstraint.constant = target
    superview?.needsLayout = true
    needsLayout = true
  }

  override func layout() {
    super.layout()
    if abs(bounds.width - shownWidth) > 0.5 { fit(width: bounds.width) }
    place(width: bounds.width)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
    addTrackingArea(NSTrackingArea(
      rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
  }

  override func mouseExited(with event: NSEvent) {
    for row in stepRows.values { row.isLit = false }
  }

  private func place(width: CGFloat) {
    let head = M.turnWorkHeight
    let side = M.iconSide(M.turnWorkGlyph)
    var x: CGFloat = 0
    if !spinner.isHidden {
      spinner.frame = NSRect(x: x, y: ((head - side) / 2).rounded(), width: side, height: side)
      x += side + M.turnWorkGap
    }
    let lineHeight = ceil(label.intrinsicContentSize.height)
    let room = max(0, width - x - side - M.turnWorkChevronGap)
    let wordsWidth = min(PaletteChangeSummaryView.fullWidth(of: label), room)
    label.frame = NSRect(x: x, y: ((head - lineHeight) / 2).rounded(), width: wordsWidth, height: lineHeight)
    chevron.frameCenterRotation = 0
    let font = label.font ?? roundedAppFont(size: M.turnWorkFontSize)
    let capsMiddle = label.frame.minY + label.firstBaselineOffsetFromTop - font.capHeight / 2
    chevron.frame = NSRect(
      x: label.frame.maxX + M.turnWorkChevronGap, y: (capsMiddle - side / 2).rounded(), width: side, height: side)
    chevron.frameCenterRotation = work?.isOpen == true ? 180 : 0
    headButton.frame = NSRect(x: 0, y: 0, width: chevron.frame.maxX + M.turnWorkChevronGap, height: head)
    guard !panel.isHidden else { return }
    let listHeight = placeList(width: width)
    panel.frame = NSRect(x: 0, y: head + M.turnWorkPanelGap, width: width, height: listHeight)
    panel.layer?.applyPaletteCorner(radius: M.turnWorkCornerRadius)
  }

  private func height(for width: CGFloat) -> CGFloat {
    guard let work, work.isOpen, !work.steps.isEmpty else { return M.turnWorkHeight }
    return M.turnWorkHeight + M.turnWorkPanelGap + placeList(width: width, placing: false)
  }

  @discardableResult
  private func placeList(width: CGFloat, placing: Bool = true) -> CGFloat {
    let inset = M.turnWorkListInset
    let inner = max(0, width - 2 * inset)
    var y = inset
    var used = 0
    for (index, step) in (work?.steps ?? []).enumerated() {
      if index > 0 {
        if placing {
          if used == rules.count {
            let rule = CALayer()
            rule.backgroundColor = M.turnWorkRuleFill.cgColor
            panel.layer?.addSublayer(rule)
            rules.append(rule)
          }
          CATransaction.begin()
          CATransaction.setDisableActions(true)
          rules[used].frame = CGRect(x: M.turnWorkStepInset + inset, y: y, width: inner - 2 * M.turnWorkStepInset, height: 1)
          rules[used].isHidden = false
          CATransaction.commit()
        }
        used += 1
        y += 1
      }
      if let row = stepRows[step.id] {
        if placing {
          row.isOpen = step.id == openStep
          row.frame = NSRect(x: inset, y: y, width: inner, height: M.turnWorkStepHeight)
        }
        y += M.turnWorkStepHeight
      }
      if step.id == openStep {
        let height = card.height(for: inner)
        if placing { card.frame = NSRect(x: inset, y: y, width: inner, height: height) }
        y += height
      }
    }
    if placing { for rule in rules.dropFirst(used) { rule.isHidden = true } }
    return y + inset
  }
}

final class TurnStepRow: NSView {
  typealias M = AgentPaletteMetrics
  var onPress: (() -> Void)?
  var onHover: ((Bool) -> Void)?
  var isLit = false {
    didSet { fill.isHidden = !isLit }
  }
  var isOpen = false {
    didSet { if isOpen != oldValue { glyph.contentTintColor = isOpen ? PaletteInk.primary : restingGlyphInk } }
  }
  private var restingGlyphInk = PaletteInk.tertiary
  private let fill = NSView()
  private let glyph = NSImageView()
  private let words = NSTextField(labelWithString: "")
  private let meta = NSTextField(labelWithString: "")
  private let button = PaletteDisclosureButton()

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    fill.wantsLayer = true
    fill.layer?.backgroundColor = PaletteInk.surface.cgColor
    fill.isHidden = true
    glyph.imageScaling = .scaleProportionallyDown
    glyph.contentTintColor = PaletteInk.tertiary
    words.lineBreakMode = .byTruncatingTail
    meta.font = roundedAppFont(size: M.typeMeta).withMonospacedDigits
    meta.textColor = PaletteInk.secondary
    meta.alignment = .right
    button.isBordered = false
    button.title = ""
    button.target = self
    button.action = #selector(pressed)
    button.onHover = { [weak self] lit in self?.onHover?(lit) }
    for view in [fill, glyph, words, meta, button] as [NSView] { addSubview(view) }
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func pressed() { onPress?() }

  override func accessibilityPerformPress() -> Bool {
    onPress?()
    return true
  }

  func show(_ step: AgentActivity) {
    let icon = step.isThought ? BolttyIcon.brain : DeckIcons.icon(for: AgentActivityGroup.kind(of: step))
    glyph.image = (step.state == .failed ? BolttyIcon.warning : icon).image(size: M.iconSide(M.turnWorkGlyph))
    restingGlyphInk = step.state == .failed ? M.failureCardAccent : PaletteInk.tertiary
    glyph.contentTintColor = isOpen && step.state != .failed ? PaletteInk.primary : restingGlyphInk
    let said = ChatDeck.verbAndObject(step)
    let font = roundedAppFont(size: M.typeSecondary)
    let text = NSMutableAttributedString()
    if !said.verb.isEmpty {
      text.append(NSAttributedString(string: said.verb + "  ", attributes: [.font: font, .foregroundColor: PaletteInk.secondary]))
    }
    text.append(NSAttributedString(string: said.object, attributes: [.font: font, .foregroundColor: PaletteInk.primary]))
    words.attributedStringValue = text
    words.toolTip = text.string
    meta.stringValue = ChatDeck.meta(of: step)
    setAccessibilityLabel(text.string)
    needsLayout = true
  }

  override func layout() {
    super.layout()
    fill.frame = bounds
    fill.layer?.applyPaletteCorner(radius: M.turnWorkStepCornerRadius)
    button.frame = bounds
    let side = M.iconSide(M.turnWorkGlyph)
    glyph.frame = NSRect(x: M.turnWorkStepInset, y: (bounds.height - side) / 2, width: side, height: side)
    let metaWidth = meta.stringValue.isEmpty ? 0 : ceil(meta.attributedStringValue.size().width) + 2
    meta.frame = NSRect(
      x: bounds.width - M.turnWorkStepInset - metaWidth, y: (bounds.height - 18) / 2, width: metaWidth, height: 18)
    let x = M.turnWorkStepInset + side + M.turnWorkGap
    words.frame = NSRect(
      x: x, y: (bounds.height - 20) / 2, width: max(0, meta.frame.minX - x - 8), height: 20)
  }
}

final class TurnStepCard: NSView {
  typealias M = AgentPaletteMetrics
  var onAsk: ((String) -> Void)?

  private let prose = NSTextField(wrappingLabelWithString: "")
  private let well = DeckFlippedView()
  private var lines: [NSTextField] = []
  private let ask = GlassPillLabelButton(frame: .zero)
  private let copy = GlassPillLabelButton(frame: .zero)
  private var step: AgentActivity?
  private var number = 0

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.masksToBounds = false
    prose.font = roundedAppFont(size: M.typeSecondary)
    prose.textColor = PaletteInk.secondary
    prose.maximumNumberOfLines = M.turnWorkThoughtLines
    prose.cell?.truncatesLastVisibleLine = true
    prose.isSelectable = false
    well.wantsLayer = true
    well.layer?.backgroundColor = M.deckWellFill.cgColor
    for (button, word, icon, action, primary) in [
      (ask, String(localized: "Ask About This Step"), nil as BolttyIcon?, #selector(askPressed), true),
      (copy, String(localized: "Copy Output"), BolttyIcon.copy as BolttyIcon?, #selector(copyPressed), false),
    ] {
      button.title = word
      button.leadingIcon = icon
      button.isPrimary = primary
      button.target = self
      button.action = action
    }
    for view in [prose, well, ask, copy] as [NSView] { addSubview(view) }
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func askPressed() {
    guard let step else { return }
    onAsk?(ChatDeck.quote(of: step, number: number))
  }

  @objc private func copyPressed() {
    guard let text = step.flatMap(ChatDeck.copyText(of:)) else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    copy.title = String(localized: "Copied")
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
      self?.copy.title = String(localized: "Copy Output")
    }
  }

  func show(_ step: AgentActivity, number: Int) {
    self.step = step
    self.number = number
    if step.isThought {
      prose.stringValue = [step.summary, step.detail].compactMap { $0 }.joined(separator: "\n")
      prose.isHidden = false
      setLines([])
    } else {
      prose.isHidden = true
      var shown: [(String, NSColor)] = []
      if let input = step.input?.split(whereSeparator: \.isNewline).first {
        let isCommand = AgentActivityGroup.kind(of: step) == .command
        shown.append((isCommand ? "$ " + input : String(input), PaletteInk.primary))
      }
      if PaletteActivityRowView.showsDiff(step), let diff = step.diff {
        for line in diff.lines.split(separator: "\n").prefix(M.turnWorkOutputLines) {
          let ink = line.hasPrefix("+") ? M.previewDiffAddedInk
            : line.hasPrefix("-") ? M.previewDiffRemovedInk : PaletteInk.secondary
          shown.append((String(line), ink))
        }
      } else {
        let output = ChatDeck.outputLines(of: step, count: M.turnWorkOutputLines)
        for line in output {
          shown.append((line, Self.ink(of: line, failed: step.state == .failed)))
        }
      }
      setLines(shown)
    }
    copy.isHidden = ChatDeck.copyText(of: step) == nil
    setAccessibilityLabel(step.isThought ? String(localized: "Thought") : AgentActivityGroup.sentence(for: step))
    needsLayout = true
  }

  private static func ink(of line: String, failed: Bool) -> NSColor {
    let spans = CodeHighlighting.outputSpans(in: line as NSString)
    return spans.first.map { $0.1.color } ?? (failed ? M.failureCardAccent : PaletteInk.secondary)
  }

  private func setLines(_ shown: [(String, NSColor)]) {
    while lines.count < shown.count {
      let field = NSTextField(labelWithString: "")
      field.font = NSFont.monospacedSystemFont(ofSize: M.previewActivityDetailFontSize, weight: .regular)
      field.lineBreakMode = .byTruncatingTail
      well.addSubview(field)
      lines.append(field)
    }
    for (index, field) in lines.enumerated() {
      field.isHidden = index >= shown.count
      guard index < shown.count else { continue }
      field.stringValue = shown[index].0
      field.textColor = shown[index].1
      field.toolTip = shown[index].0
    }
    well.isHidden = shown.isEmpty
  }

  func height(for width: CGFloat) -> CGFloat { place(width: width, placing: false) }

  override func layout() {
    super.layout()
    NSAnimationContext.beginGrouping()
    NSAnimationContext.current.allowsImplicitAnimation = false
    NSAnimationContext.current.duration = 0
    _ = place(width: bounds.width, placing: true)
    NSAnimationContext.endGrouping()
  }

  private func place(width: CGFloat, placing: Bool) -> CGFloat {
    let x = M.turnWorkStepInset
    let bodyWidth = max(0, width - 2 * x)
    var y: CGFloat = 0
    if !prose.isHidden {
      let measured = prose.attributedStringValue.boundingRect(
        with: NSSize(width: bodyWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height
      let lineHeight = ceil(prose.font?.boundingRectForFont.height ?? 20)
      let height = min(ceil(measured), lineHeight * CGFloat(M.turnWorkThoughtLines))
      if placing {
        prose.preferredMaxLayoutWidth = bodyWidth
        prose.frame = NSRect(x: x, y: y, width: bodyWidth, height: height)
      }
      y += height
    }
    if !well.isHidden {
      if !prose.isHidden { y += M.transcriptCardHeadGap }
      let lineHeight = M.previewActivityDetailLineHeight
      var inner = M.deckWellPadding.top
      for field in lines where !field.isHidden {
        if placing {
          field.frame = NSRect(
            x: M.deckWellPadding.left, y: inner,
            width: bodyWidth - M.deckWellPadding.left - M.deckWellPadding.right, height: lineHeight)
        }
        inner += lineHeight
      }
      inner += M.deckWellPadding.bottom
      if placing {
        well.frame = NSRect(x: x, y: y, width: bodyWidth, height: inner)
        well.layer?.applyPaletteCorner(radius: M.deckWellCornerRadius)
      }
      y += inner
    }
    y += M.transcriptCardActionsGap
    let height = AgentPaletteMetrics.paletteWordButtonHeight
    if placing {
      let askWidth = ask.intrinsicContentSize.width
      ask.frame = NSRect(x: x, y: y, width: askWidth, height: height)
      copy.frame = NSRect(
        x: x + askWidth + M.transcriptCardButtonGap, y: y, width: copy.intrinsicContentSize.width, height: height)
    }
    return y + height + M.transcriptCardPadding - M.turnWorkListInset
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
