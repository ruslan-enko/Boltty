import AppKit

final class PaletteTurnWorkView: NSView {
  typealias M = AgentPaletteMetrics

  var onToggle: ((String) -> Void)?
  var onOpenStep: ((String, String?) -> Void)?
  var onAsk: ((String) -> Void)?

  private(set) var work: PaletteTurnWork?
  private(set) var openStep: String?
  private let head = DeckGlassBack()
  private let headButton = PaletteDisclosureButton()
  private var kindViews: [NSImageView] = []
  private let label = NSTextField(labelWithString: "")
  private let chevron = NSImageView()
  private var stepRows: [String: TurnStepRow] = [:]
  private let card = TurnStepCard()
  private var heightConstraint: NSLayoutConstraint!
  private var shownWidth: CGFloat = 0

  var turnID: String { work?.id ?? "" }
  var textForTesting: String { label.stringValue }
  func pressForTesting() { pressed() }

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.masksToBounds = false
    head.cornerRadius = M.turnWorkCornerRadius
    addSubview(head)
    label.font = roundedAppFont(size: M.turnWorkFontSize).withMonospacedDigits
    label.textColor = PaletteInk.secondary
    label.lineBreakMode = .byTruncatingTail
    addSubview(label)
    chevron.imageScaling = .scaleProportionallyDown
    chevron.contentTintColor = PaletteInk.tertiary
    addSubview(chevron)
    headButton.isBordered = false
    headButton.title = ""
    headButton.target = self
    headButton.action = #selector(pressed)
    headButton.onHover = { [weak self] lit in
      self?.label.textColor = lit ? PaletteInk.primary : PaletteInk.secondary
    }
    addSubview(headButton)
    card.isHidden = true
    card.onAsk = { [weak self] in self?.onAsk?($0) }
    addSubview(card)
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
    chevron.image = (value.isOpen ? BolttyIcon.chevronUp : BolttyIcon.chevronDown)
      .image(size: M.iconSide(M.turnWorkGlyph))
    let kinds = value.kinds
    while kindViews.count < kinds.count {
      let view = NSImageView()
      view.imageScaling = .scaleProportionallyDown
      view.contentTintColor = PaletteInk.tertiary
      addSubview(view, positioned: .below, relativeTo: headButton)
      kindViews.append(view)
    }
    for (index, view) in kindViews.enumerated() {
      view.isHidden = index >= kinds.count
      guard index < kinds.count else { continue }
      let icon = kinds[index].map(DeckIcons.icon(for:)) ?? .brain
      view.image = icon.image(size: M.iconSide(M.turnWorkGlyph))
    }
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
        addSubview(made)
        stepRows[step.id] = made
        if window != nil { MotionPreferences.fadeIn(made, over: Motion.quick) }
        return made
      }()
      row.show(step)
      row.isHidden = step.id == self.openStep
    }
    if let id = self.openStep, let index = value.steps.firstIndex(where: { $0.id == id }) {
      card.show(value.steps[index], number: index + 1)
      if card.isHidden {
        card.isHidden = false
        if window != nil { MotionPreferences.fadeIn(card, over: Motion.quick) }
      }
    } else {
      card.isHidden = true
    }
    setAccessibilityLabel(value.text)
    setAccessibilityValue(value.isOpen ? String(localized: "expanded") : String(localized: "collapsed"))
    needsLayout = true
    fit(width: bounds.width > 0 ? bounds.width : shownWidth)
  }

  func fit(width: CGFloat) {
    guard width > 0 else { return }
    shownWidth = width
    let height = place(width: width, placing: false)
    guard abs(heightConstraint.constant - height) > 0.5 else { return }
    heightConstraint.constant = height
    superview?.needsLayout = true
  }

  override func layout() {
    super.layout()
    if abs(bounds.width - shownWidth) > 0.5 { fit(width: bounds.width) }
    _ = place(width: bounds.width, placing: true)
  }

  private func place(width: CGFloat, placing: Bool) -> CGFloat {
    if placing {
      head.frame = NSRect(x: 0, y: 0, width: width, height: M.turnWorkHeight)
      headButton.frame = head.frame
      let side = M.iconSide(M.turnWorkGlyph)
      var x = M.turnWorkInset
      for view in kindViews where !view.isHidden {
        view.frame = NSRect(x: x, y: (M.turnWorkHeight - side) / 2, width: side, height: side)
        x += side + M.turnWorkKindGap
      }
      x += M.turnWorkGap - M.turnWorkKindGap
      chevron.frame = NSRect(
        x: width - M.turnWorkInset - side, y: (M.turnWorkHeight - side) / 2, width: side, height: side)
      label.frame = NSRect(x: x, y: (M.turnWorkHeight - 20) / 2, width: max(0, chevron.frame.minX - x - 8), height: 20)
    }
    var y = M.turnWorkHeight
    guard let work, work.isOpen else { return y }
    y += M.turnWorkListTop
    for step in work.steps {
      if step.id == openStep {
        y += M.turnWorkCardGap
        let height = card.height(for: width)
        if placing { card.frame = NSRect(x: 0, y: y, width: width, height: height) }
        y += height + M.turnWorkCardGap
      } else if let row = stepRows[step.id] {
        if placing { row.frame = NSRect(x: 0, y: y, width: width, height: M.turnWorkStepHeight) }
        y += M.turnWorkStepHeight
      }
    }
    return y
  }
}

final class TurnStepRow: NSView {
  typealias M = AgentPaletteMetrics
  var onPress: (() -> Void)?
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
    fill.layer?.backgroundColor = M.previewActivityBlockHoverFill.cgColor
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
    button.onHover = { [weak self] lit in self?.fill.isHidden = !lit }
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
    glyph.contentTintColor = step.state == .failed ? M.failureCardAccent : PaletteInk.tertiary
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

  private let back = DeckGlassBack()
  private let glyph = NSImageView()
  private let title = NSTextField(labelWithString: "")
  private let facts = NSTextField(labelWithString: "")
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
    back.cornerRadius = M.turnWorkCornerRadius
    addSubview(back)
    glyph.imageScaling = .scaleProportionallyDown
    glyph.contentTintColor = PaletteInk.secondary
    title.font = roundedAppFont(size: M.turnWorkFontSize, weight: .semibold)
    title.textColor = PaletteInk.primary
    title.lineBreakMode = .byTruncatingTail
    facts.font = roundedAppFont(size: M.typeMeta).withMonospacedDigits
    facts.textColor = PaletteInk.secondary
    facts.alignment = .right
    prose.font = roundedAppFont(size: M.typeSecondary)
    prose.textColor = PaletteInk.secondary
    prose.maximumNumberOfLines = M.turnWorkThoughtLines
    prose.cell?.truncatesLastVisibleLine = true
    prose.isSelectable = false
    well.wantsLayer = true
    well.layer?.backgroundColor = M.deckWellFill.cgColor
    for (button, word, icon, action, accent) in [
      (ask, String(localized: "Ask About This Step"), nil as BolttyIcon?, #selector(askPressed), true),
      (copy, String(localized: "Copy Output"), BolttyIcon.copy as BolttyIcon?, #selector(copyPressed), false),
    ] {
      button.title = word
      button.leadingIcon = icon
      button.height = M.deckActionHeight
      button.titleFontSize = M.deckActionFontSize
      button.horizontalPadding = M.deckActionInset
      button.cornerRadius = M.deckActionHeight / 2
      if accent {
        button.isAccent = true
        button.isPrimary = true
      } else {
        button.restingBackground = NSColor.white.withAlphaComponent(PaletteInk.contrasted(0.12))
        button.hoverBackground = NSColor.white.withAlphaComponent(PaletteInk.contrasted(0.18))
      }
      button.target = self
      button.action = action
    }
    for view in [glyph, title, facts, prose, well, ask, copy] as [NSView] { addSubview(view) }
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
    let icon = step.isThought ? BolttyIcon.brain : DeckIcons.icon(for: AgentActivityGroup.kind(of: step))
    glyph.image = (step.state == .failed ? BolttyIcon.warning : icon).image(size: M.iconSide(M.deckGlyph))
    glyph.contentTintColor = step.state == .failed ? M.failureCardAccent : PaletteInk.secondary
    title.stringValue = step.isThought ? String(localized: "Thought") : AgentActivityGroup.sentence(for: step)
    title.toolTip = title.stringValue
    facts.stringValue = ChatDeck.facts(of: step, number: number)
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
    setAccessibilityLabel(title.stringValue)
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
    back.frame = bounds
    _ = place(width: bounds.width, placing: true)
  }

  private func place(width: CGFloat, placing: Bool) -> CGFloat {
    let pad = M.turnWorkCardPadding
    let bodyX = pad + M.deckBodyIndent
    let bodyWidth = max(0, width - bodyX - pad)
    var y = pad
    if placing {
      let side = M.iconSide(M.deckGlyph)
      glyph.frame = NSRect(x: pad, y: y + (M.deckHeadHeight - side) / 2, width: side, height: side)
      let factsWidth = ceil(facts.attributedStringValue.size().width) + 2
      facts.frame = NSRect(x: width - pad - factsWidth, y: y + 1, width: factsWidth, height: 18)
      title.frame = NSRect(x: bodyX, y: y, width: max(0, facts.frame.minX - bodyX - 8), height: M.deckHeadHeight)
    }
    y += M.deckHeadHeight
    if !prose.isHidden {
      y += M.deckProseTop
      let measured = prose.attributedStringValue.boundingRect(
        with: NSSize(width: bodyWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height
      let lineHeight = ceil(prose.font?.boundingRectForFont.height ?? 20)
      let height = min(ceil(measured), lineHeight * CGFloat(M.turnWorkThoughtLines))
      if placing {
        prose.preferredMaxLayoutWidth = bodyWidth
        prose.frame = NSRect(x: bodyX, y: y, width: bodyWidth, height: height)
      }
      y += height
    }
    if !well.isHidden {
      y += M.deckWellTop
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
        well.frame = NSRect(x: bodyX, y: y, width: bodyWidth, height: inner)
        well.layer?.applyPaletteCorner(radius: M.deckWellCornerRadius)
      }
      y += inner
    }
    y += M.deckActionsTop
    if placing {
      let askWidth = ask.intrinsicContentSize.width
      ask.frame = NSRect(x: bodyX, y: y, width: askWidth, height: M.deckActionHeight)
      copy.frame = NSRect(
        x: bodyX + askWidth + M.deckActionGap, y: y, width: copy.intrinsicContentSize.width, height: M.deckActionHeight)
    }
    y += M.deckActionHeight
    return y + pad
  }
}
