import AppKit

/// Sizes of the Now · Chats · Automations list (HISTORY-SPEC.md, sections 10–13).
enum HistoryListMetrics {
  static let stripTopInset: CGFloat = 14
  static let stripHeight: CGFloat = 40
  static let lensHeight: CGFloat = 32
  static let stripPadding: CGFloat = 4
  static let segmentGap: CGFloat = 2
  static let segmentPadding: CGFloat = 14
  static let stripBottomGap: CGFloat = 10
  static let badgeGap: CGFloat = 6
  static var stripAreaHeight: CGFloat { stripTopInset + stripHeight + stripBottomGap }

  static let rowFace: CGFloat = 26
  static let automationRowHeight: CGFloat = 56
  static let suggestionRowHeight: CGFloat = 48
  static let suggestionDisc: CGFloat = 26
  static let rowGap: CGFloat = 13
  static let rowPadding: CGFloat = 16
  static let rowCorner: CGFloat = 22

  static let cardCorner: CGFloat = 22
  static let cardPaddingX: CGFloat = 16
  static let cardPaddingTop: CGFloat = 14
  static let cardPaddingBottom: CGFloat = 12
  static let cardGap: CGFloat = 10
  static let cardSpacing: CGFloat = 8
  static let cardFace: CGFloat = 24
  static let cardHeader: CGFloat = 24
  static let wellPaddingX: CGFloat = 12
  static let wellPaddingY: CGFloat = 8
  static let wellCorner: CGFloat = 12
  static let wellLineHeight: CGFloat = 19
  static let wellMaxLines = 3
  static let questionLineHeight: CGFloat = 21
  static let questionMaxLines = 2
  static let buttonHeight: CGFloat = 30
  static let buttonGap: CGFloat = 8
  static let inlineOptionLimit = 3
  static let messageLineHeight: CGFloat = 80

  static var wellFill: NSColor { NSColor.black.withAlphaComponent(0.34) }
  static var cardFill: NSColor { PaletteInk.surface }
  static var warningInk: NSColor { .systemOrange }
}

@MainActor
private func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, colour: NSColor = PaletteInk.primary) -> NSTextField {
  let field = NSTextField(labelWithString: text)
  field.font = roundedAppFont(size: size, weight: weight)
  field.textColor = colour
  field.lineBreakMode = .byTruncatingTail
  field.maximumNumberOfLines = 1
  return field
}

@MainActor
private func faceImage(for agent: AgentId, side: CGFloat) -> NSImage? {
  guard let image = MascotSnapshotCache.image(MascotLook.face(for: agent), size: side, scale: AgentHistoryFaces.scale)
  else { return nil }
  return NSImage(cgImage: image, size: NSSize(width: side, height: side))
}

@MainActor
private final class FlippedWell: NSView {
  override var isFlipped: Bool { true }
}

// MARK: - Now card

/// A chat that waits for the person, answerable from the list where that is safe: a permission
/// whose command fits in three lines, or a question whose few options say everything. Anything
/// else opens the chat (HISTORY-SPEC.md, sections 7, 11 and 12).
@MainActor
final class HistoryNowCardView: NSView {
  var onAnswer: ((CardAnswer) -> Void)?
  var onOpen: (() -> Void)?

  let item: BolttyAISessionItem
  let question: AgentQuestion?
  private let face = NSImageView()
  private let title: NSTextField
  private let state: NSTextField
  private let stateDot = NSView()
  private let well = FlippedWell()
  private let wellIcon = NSImageView()
  private let body = NSTextField(wrappingLabelWithString: "")
  private var buttons: [GlassPillLabelButton] = []
  private var actions: [() -> Void] = []

  override var isFlipped: Bool { true }

  init(item: BolttyAISessionItem, question: AgentQuestion?, takesCommandReturn: Bool) {
    self.item = item
    self.question = question
    title = label(item.title, size: AgentPaletteMetrics.typeSecondary, weight: .semibold)
    state = label(Self.stateWords(for: question), size: AgentPaletteMetrics.typeMeta,
                  colour: question?.kind == .permission ? HistoryListMetrics.warningInk : PaletteInk.secondary)
    super.init(frame: .zero)
    wantsLayer = true
    face.image = faceImage(for: item.agent, side: HistoryListMetrics.cardFace)
    addSubview(face)
    addSubview(title)
    stateDot.wantsLayer = true
    stateDot.layer?.backgroundColor = state.textColor?.cgColor
    addSubview(stateDot)
    state.setContentCompressionResistancePriority(.required, for: .horizontal)
    addSubview(state)
    if let question {
      let isCommand = question.kind == .permission
      body.stringValue = Self.bodyText(for: question)
      body.font = isCommand
        ? NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.typeMeta, weight: .regular)
        : roundedAppFont(size: AgentPaletteMetrics.typeSecondary)
      body.textColor = PaletteInk.primary
      body.maximumNumberOfLines = isCommand ? HistoryListMetrics.wellMaxLines : HistoryListMetrics.questionMaxLines
      body.lineBreakMode = .byWordWrapping
      if isCommand {
        well.wantsLayer = true
        well.layer?.backgroundColor = HistoryListMetrics.wellFill.cgColor
        addSubview(well)
        wellIcon.image = BolttyIcon.terminal.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.typeMeta))
        wellIcon.contentTintColor = PaletteInk.tertiary
        well.addSubview(wellIcon)
        well.addSubview(body)
      } else {
        addSubview(body)
      }
    }
    makeButtons(takesCommandReturn: takesCommandReturn)
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel("\(item.title), \(state.stringValue)")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  // MARK: What it says

  static func stateWords(for question: AgentQuestion?) -> String {
    switch question?.kind {
    case .permission?:
      String(localized: "history.now.permission", defaultValue: "Needs your approval",
             comment: "State on a Now card whose agent asks to run something")
    case .plan?:
      String(localized: "history.now.plan", defaultValue: "Plan ready",
             comment: "State on a Now card whose agent waits for its plan to be approved")
    case .question?, nil:
      String(localized: "history.now.question", defaultValue: "Has a question",
             comment: "State on a Now card whose agent asks the person a question")
    }
  }

  static func bodyText(for question: AgentQuestion) -> String {
    question.kind == .permission ? (question.detail ?? question.prompt) : question.prompt
  }

  /// Options as buttons only when they say everything: no explanation, one choice, no own words.
  static func answersInline(_ question: AgentQuestion) -> Bool {
    question.kind == .question && question.detail == nil && !question.allowsMultiple && !question.allowsCustom
      && (1...HistoryListMetrics.inlineOptionLimit).contains(question.options.count)
  }

  /// Nobody allows what they cannot read whole: past three lines the command stays in the chat.
  static func commandFits(_ question: AgentQuestion, width: CGFloat) -> Bool {
    lines(of: bodyText(for: question), font: NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.typeMeta, weight: .regular),
          width: wellTextWidth(width)) <= HistoryListMetrics.wellMaxLines
  }

  private static func wellTextWidth(_ width: CGFloat) -> CGFloat {
    width - 2 * AgentPaletteMetrics.resultsRowHorizontalInset - 2 * HistoryListMetrics.cardPaddingX
      - 2 * HistoryListMetrics.wellPaddingX - AgentPaletteMetrics.iconSide(AgentPaletteMetrics.typeMeta) - 10
  }

  private static func questionTextWidth(_ width: CGFloat) -> CGFloat {
    width - 2 * AgentPaletteMetrics.resultsRowHorizontalInset - 2 * HistoryListMetrics.cardPaddingX
  }

  private static func lines(of text: String, font: NSFont, width: CGFloat) -> Int {
    guard width > 0 else { return 1 }
    let height = (text as NSString).boundingRect(
      with: NSSize(width: width, height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin], attributes: [.font: font]).height
    return max(1, Int((height / NSLayoutManager().defaultLineHeight(for: font)).rounded()))
  }

  /// The card's height at this width, so the list can place it before it is made.
  static func height(for question: AgentQuestion?, width: CGFloat) -> CGFloat {
    var height = HistoryListMetrics.cardPaddingTop + HistoryListMetrics.cardHeader
    if let question {
      height += HistoryListMetrics.cardGap
      if question.kind == .permission {
        let shown = min(HistoryListMetrics.wellMaxLines, lines(
          of: bodyText(for: question),
          font: NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.typeMeta, weight: .regular),
          width: wellTextWidth(width)))
        height += CGFloat(shown) * HistoryListMetrics.wellLineHeight + 2 * HistoryListMetrics.wellPaddingY
      } else {
        let shown = min(HistoryListMetrics.questionMaxLines, lines(
          of: question.prompt, font: roundedAppFont(size: AgentPaletteMetrics.typeSecondary),
          width: questionTextWidth(width)))
        height += CGFloat(shown) * HistoryListMetrics.questionLineHeight
      }
    }
    height += HistoryListMetrics.cardGap + HistoryListMetrics.buttonHeight + HistoryListMetrics.cardPaddingBottom
    return height + HistoryListMetrics.cardSpacing
  }

  // MARK: Buttons

  private func makeButtons(takesCommandReturn: Bool) {
    let openTitle = String(localized: "history.now.open", defaultValue: "Open Chat", comment: "Opens the chat a Now card is about")
    let answerInChat = String(localized: "history.now.answerInChat", defaultValue: "Answer in Chat…",
                              comment: "Opens the chat to answer a question that can't be answered from the list")
    guard let question else {
      addButton(openTitle, primary: true) { [weak self] in self?.onOpen?() }
      return
    }
    switch question.kind {
    case .permission:
      addButton(openTitle, quiet: true) { [weak self] in self?.onOpen?() }
      addButton(String(localized: "history.now.deny", defaultValue: "Deny", comment: "Refuses an agent's request from the Now page")) { [weak self] in
        self?.onAnswer?(.permission(.reject))
      }
      let allow = addButton(String(localized: "history.now.allow", defaultValue: "Allow", comment: "Allows an agent's request once, from the Now page"), primary: true) { [weak self] in
        self?.onAnswer?(.permission(.once))
      }
      if takesCommandReturn {
        allow.keyEquivalent = "\r"
        allow.keyEquivalentModifierMask = [.command]
        allow.toolTip = allow.title
        allow.helpShortcut = "⌘↵"
      }
      allow.identifier = NSUserInterfaceItemIdentifier("allow")
    case .question where Self.answersInline(question):
      for option in question.options {
        addButton(option.label) { [weak self] in
          guard let self, let answer = question.answer(choosing: [option.value]) else { return }
          self.onAnswer?(answer)
        }
      }
      addButton(answerInChat, quiet: true) { [weak self] in self?.onOpen?() }
    case .question:
      addButton(answerInChat, primary: true) { [weak self] in self?.onOpen?() }
    case .plan:
      addButton(String(localized: "history.now.reviewPlan", defaultValue: "Review Plan", comment: "Opens the chat to review an agent's plan"),
                primary: true) { [weak self] in self?.onOpen?() }
    }
  }

  @discardableResult
  private func addButton(_ title: String, primary: Bool = false, quiet: Bool = false, action: @escaping () -> Void) -> GlassPillLabelButton {
    let button = GlassPillLabelButton(frame: .zero)
    button.title = title
    button.isPrimary = primary
    button.height = HistoryListMetrics.buttonHeight
    if quiet {
      button.restingBackground = .clear
      button.restingTint = PaletteInk.secondary
    }
    button.tag = actions.count
    button.target = self
    button.action = #selector(pressButton(_:))
    actions.append(action)
    buttons.append(button)
    addSubview(button)
    return button
  }

  @objc private func pressButton(_ sender: NSButton) {
    guard actions.indices.contains(sender.tag) else { return }
    actions[sender.tag]()
  }

  // MARK: Layout

  override func layout() {
    super.layout()
    let inset = AgentPaletteMetrics.resultsRowHorizontalInset
    let card = NSRect(x: inset, y: 0, width: max(0, bounds.width - inset * 2),
                      height: max(0, bounds.height - HistoryListMetrics.cardSpacing))
    if cardLayer.superlayer == nil { layer?.insertSublayer(cardLayer, at: 0) }
    cardLayer.frame = card
    cardLayer.backgroundColor = HistoryListMetrics.cardFill.cgColor
    cardLayer.applyPaletteCorner(radius: HistoryListMetrics.cardCorner)

    let left = card.minX + HistoryListMetrics.cardPaddingX
    let right = card.maxX - HistoryListMetrics.cardPaddingX
    var y = card.minY + HistoryListMetrics.cardPaddingTop
    let faceSide = HistoryListMetrics.cardFace
    face.frame = NSRect(x: left, y: y, width: faceSide, height: faceSide)
    let stateWidth = ceil(state.intrinsicContentSize.width) + 6
    let stateHeight = ceil(state.intrinsicContentSize.height)
    state.frame = NSRect(x: right - stateWidth, y: y + (faceSide - stateHeight) / 2, width: stateWidth, height: stateHeight)
    let dot: CGFloat = 6
    stateDot.frame = NSRect(x: state.frame.minX - 6 - dot, y: y + (faceSide - dot) / 2, width: dot, height: dot)
    stateDot.layer?.cornerRadius = dot / 2
    let titleHeight = ceil(title.intrinsicContentSize.height)
    title.frame = NSRect(x: face.frame.maxX + 10, y: y + (faceSide - titleHeight) / 2,
                         width: max(0, stateDot.frame.minX - 10 - face.frame.maxX - 10), height: titleHeight)
    y += HistoryListMetrics.cardHeader

    if let question {
      y += HistoryListMetrics.cardGap
      if question.kind == .permission {
        let lines = CGFloat(min(HistoryListMetrics.wellMaxLines, Self.lines(
          of: body.stringValue, font: body.font ?? roundedAppFont(size: AgentPaletteMetrics.typeMeta),
          width: Self.wellTextWidth(bounds.width))))
        let height = lines * HistoryListMetrics.wellLineHeight + 2 * HistoryListMetrics.wellPaddingY
        well.frame = NSRect(x: left, y: y, width: right - left, height: height)
        well.layer?.applyPaletteCorner(radius: HistoryListMetrics.wellCorner)
        let iconSide = wellIcon.image?.size.width ?? 0
        wellIcon.frame = NSRect(x: HistoryListMetrics.wellPaddingX,
                                y: HistoryListMetrics.wellPaddingY + ((HistoryListMetrics.wellLineHeight - iconSide) / 2).rounded(),
                                width: iconSide, height: iconSide)
        body.frame = NSRect(x: wellIcon.frame.maxX + 10, y: HistoryListMetrics.wellPaddingY,
                            width: well.bounds.width - wellIcon.frame.maxX - 10 - HistoryListMetrics.wellPaddingX,
                            height: lines * HistoryListMetrics.wellLineHeight)
        y += height
      } else {
        let lines = CGFloat(min(HistoryListMetrics.questionMaxLines, Self.lines(
          of: body.stringValue, font: body.font ?? roundedAppFont(size: AgentPaletteMetrics.typeSecondary),
          width: right - left)))
        body.frame = NSRect(x: left, y: y, width: right - left, height: lines * HistoryListMetrics.questionLineHeight)
        y += lines * HistoryListMetrics.questionLineHeight
      }
    }

    y += HistoryListMetrics.cardGap
    if question.map(Self.answersInline) == true {
      var x = left
      for button in buttons {
        let width = button.intrinsicContentSize.width
        button.frame = NSRect(x: x, y: y, width: width, height: HistoryListMetrics.buttonHeight)
        x += width + HistoryListMetrics.buttonGap
      }
    } else {
      var x = right
      for button in buttons.reversed() {
        let width = button.intrinsicContentSize.width
        let quietOpen = button === buttons.first && buttons.count > 1
        let frameX = quietOpen ? left : x - width
        button.frame = NSRect(x: frameX, y: y, width: width, height: HistoryListMetrics.buttonHeight)
        if !quietOpen { x -= width + HistoryListMetrics.buttonGap }
      }
    }
    if let question, question.kind == .permission, !Self.commandFits(question, width: bounds.width) {
      // Too long to read here: Allow gives way to opening the chat.
      for button in buttons where button.identifier?.rawValue == "allow" {
        button.title = String(localized: "history.now.review", defaultValue: "Review in Chat",
                              comment: "Replaces Allow when the command is too long to read on a Now card")
        button.keyEquivalent = ""
        actions[button.tag] = { [weak self] in self?.onOpen?() }
      }
    }
  }

  private let cardLayer = CALayer()

  override func mouseDown(with event: NSEvent) {
    if event.clickCount == 2 { onOpen?() }
  }
}

// MARK: - Automations

/// One automation: who runs it, its name, its schedule and next run, and a switch that pauses it.
@MainActor
final class HistoryAutomationRowView: NSView {
  var onToggle: ((Bool) -> Void)?
  var onOpen: (() -> Void)?
  var onContextMenu: ((NSEvent) -> Void)?

  private(set) var row: AutomationListRow
  private let face = NSImageView()
  private let name = label("", size: AgentPaletteMetrics.typeSecondary, weight: .semibold)
  private let caption = label("", size: AgentPaletteMetrics.typeMeta, colour: PaletteInk.secondary)
  private let warning = NSImageView()
  private let toggle = HistorySwitch()
  private let fill = CALayer()
  private var trackingArea: NSTrackingArea?
  private var isHovered = false { didSet { renderFill() } }
  private var isPressed = false { didSet { renderFill() } }

  override var isFlipped: Bool { true }

  init(row: AutomationListRow) {
    self.row = row
    super.init(frame: .zero)
    wantsLayer = true
    layer?.addSublayer(fill)
    face.imageScaling = .scaleProportionallyUpOrDown
    addSubview(face)
    addSubview(name)
    warning.image = BolttyIcon.warning.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.typeMeta))
    warning.contentTintColor = HistoryListMetrics.warningInk
    addSubview(warning)
    addSubview(caption)
    toggle.onFlip = { [weak self] isOn in self?.onToggle?(isOn) }
    addSubview(toggle)
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityIdentifier("boltty.ask.automation.\(row.id.uuidString)")
    apply(row: row)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(row newRow: AutomationListRow) {
    row = newRow
    face.image = newRow.agent.flatMap { faceImage(for: $0, side: HistoryListMetrics.rowFace) }
    name.stringValue = newRow.name
    name.textColor = newRow.isOn ? PaletteInk.primary : AgentPaletteMetrics.historyRowRestingInk
    caption.stringValue = newRow.caption
    caption.textColor = newRow.isWarning ? HistoryListMetrics.warningInk : PaletteInk.secondary
    warning.isHidden = !newRow.isWarning
    toggle.setOn(newRow.isOn, animated: window != nil)
    toggle.setAccessibilityLabel(newRow.isOn
      ? String(localized: "history.automation.pause", defaultValue: "Pause \(newRow.name)", comment: "VoiceOver: the switch that pauses an automation")
      : String(localized: "history.automation.resume", defaultValue: "Resume \(newRow.name)", comment: "VoiceOver: the switch that resumes an automation"))
    setAccessibilityLabel("\(newRow.name), \(newRow.caption)")
    needsLayout = true
  }

  override func layout() {
    super.layout()
    let inset = AgentPaletteMetrics.resultsRowHorizontalInset
    let pill = NSRect(x: inset, y: 0, width: max(0, bounds.width - inset * 2), height: bounds.height)
    fill.frame = pill
    fill.applyPaletteCorner(radius: HistoryListMetrics.rowCorner)
    renderFill()
    let side = HistoryListMetrics.rowFace
    face.frame = NSRect(x: pill.minX + HistoryListMetrics.rowPadding, y: ((pill.height - side) / 2).rounded(), width: side, height: side)
    let switchSize = HistorySwitch.size
    toggle.frame = NSRect(x: pill.maxX - HistoryListMetrics.rowPadding - switchSize.width,
                          y: ((pill.height - switchSize.height) / 2).rounded(),
                          width: switchSize.width, height: switchSize.height)
    let textLeft = face.frame.maxX + HistoryListMetrics.rowGap
    let textWidth = max(0, toggle.frame.minX - HistoryListMetrics.rowGap - textLeft)
    let nameHeight = ceil(name.intrinsicContentSize.height)
    let captionHeight = ceil(caption.intrinsicContentSize.height)
    let top = ((pill.height - nameHeight - 2 - captionHeight) / 2).rounded()
    name.frame = NSRect(x: textLeft, y: top, width: textWidth, height: nameHeight)
    var captionLeft = textLeft
    if !warning.isHidden {
      let iconSide = warning.image?.size.width ?? 0
      warning.frame = NSRect(x: textLeft, y: top + nameHeight + 2 + (captionHeight - iconSide) / 2, width: iconSide, height: iconSide)
      captionLeft += iconSide + 6
    }
    caption.frame = NSRect(x: captionLeft, y: top + nameHeight + 2, width: max(0, textLeft + textWidth - captionLeft), height: captionHeight)
  }

  private func renderFill() {
    HistoryRowPress.paint(fill, hovered: isHovered, pressed: isPressed)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea { removeTrackingArea(trackingArea) }
    let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
    addTrackingArea(area)
    trackingArea = area
  }

  override func mouseEntered(with event: NSEvent) { isHovered = !isOutOfSight }
  override func mouseExited(with event: NSEvent) { isHovered = false }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

  override func mouseDown(with event: NSEvent) { isPressed = true }

  override func mouseUp(with event: NSEvent) {
    let inside = bounds.contains(convert(event.locationInWindow, from: nil))
    isPressed = false
    if inside { onOpen?() }
  }
  override func rightMouseDown(with event: NSEvent) { onContextMenu?(event) }

  override func accessibilityPerformPress() -> Bool {
    onOpen?()
    return true
  }
}

/// A ready-made automation: a press opens the first screen with its words and schedule, and only
/// the send makes it repeat (`AgentPaletteController.startAutomation`).
@MainActor
final class HistorySuggestionRowView: NSView {
  var onStart: (() -> Void)?
  private let disc = NSView()
  private let icon = NSImageView()
  private let words: NSTextField
  private let plus = NSImageView()
  private let fill = CALayer()
  private var trackingArea: NSTrackingArea?
  private var isHovered = false { didSet { HistoryRowPress.paint(fill, hovered: isHovered, pressed: isPressed) } }
  private var isPressed = false { didSet { HistoryRowPress.paint(fill, hovered: isHovered, pressed: isPressed) } }

  override var isFlipped: Bool { true }

  init(suggestion: AutomationSuggestion) {
    let line = NSMutableAttributedString(string: suggestion.name, attributes: [
      .font: roundedAppFont(size: AgentPaletteMetrics.typeSecondary),
      .foregroundColor: AgentPaletteMetrics.historyRowRestingInk,
    ])
    line.append(NSAttributedString(string: " · \(AutomationWords.chip(suggestion.schedule))", attributes: [
      .font: roundedAppFont(size: AgentPaletteMetrics.typeSecondary),
      .foregroundColor: PaletteInk.tertiary,
    ]))
    words = NSTextField(labelWithAttributedString: line)
    super.init(frame: .zero)
    words.lineBreakMode = .byTruncatingTail
    wantsLayer = true
    layer?.addSublayer(fill)
    disc.wantsLayer = true
    disc.layer?.backgroundColor = PaletteInk.surface.cgColor
    addSubview(disc)
    icon.image = suggestion.icon.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.typeMeta))
    icon.contentTintColor = PaletteInk.secondary
    disc.addSubview(icon)
    addSubview(words)
    plus.image = BolttyIcon.plus.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.typeSecondary))
    plus.contentTintColor = PaletteInk.secondary
    addSubview(plus)
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel(String(localized: "history.suggestion.try", defaultValue: "Try \(suggestion.name)",
                                 comment: "VoiceOver: starts a ready-made automation from the chat list"))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layout() {
    super.layout()
    let edge = AgentPaletteMetrics.resultsRowHorizontalInset
    fill.frame = NSRect(x: edge, y: 0, width: max(0, bounds.width - edge * 2), height: bounds.height)
    fill.applyPaletteCorner(radius: HistoryListMetrics.rowCorner)
    let inset = edge + HistoryListMetrics.rowPadding
    let side = HistoryListMetrics.suggestionDisc
    disc.frame = NSRect(x: inset, y: ((bounds.height - side) / 2).rounded(), width: side, height: side)
    disc.layer?.cornerRadius = side / 2
    let iconSide = icon.image?.size.width ?? 0
    icon.frame = NSRect(x: (side - iconSide) / 2, y: (side - iconSide) / 2, width: iconSide, height: iconSide)
    let plusSide = plus.image?.size.width ?? 0
    plus.frame = NSRect(x: bounds.width - inset - plusSide, y: (bounds.height - plusSide) / 2, width: plusSide, height: plusSide)
    let height = ceil(words.intrinsicContentSize.height)
    words.frame = NSRect(x: disc.frame.maxX + HistoryListMetrics.rowGap, y: ((bounds.height - height) / 2).rounded(),
                         width: max(0, plus.frame.minX - HistoryListMetrics.rowGap - disc.frame.maxX - HistoryListMetrics.rowGap),
                         height: height)
  }

  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea { removeTrackingArea(trackingArea) }
    let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
    addTrackingArea(area)
    trackingArea = area
  }

  override func mouseEntered(with event: NSEvent) { isHovered = !isOutOfSight }
  override func mouseExited(with event: NSEvent) { isHovered = false }
  override func mouseDown(with event: NSEvent) { isPressed = true }

  override func mouseUp(with event: NSEvent) {
    let inside = bounds.contains(convert(event.locationInWindow, from: nil))
    isPressed = false
    if inside { onStart?() }
  }

  override func accessibilityPerformPress() -> Bool {
    onStart?()
    return true
  }
}

enum HistoryRowPress {
  static func paint(_ fill: CALayer, hovered: Bool, pressed: Bool) {
    CATransaction.begin()
    CATransaction.setAnimationDuration(pressed ? 0 : AgentPaletteMetrics.hoverFadeDuration)
    fill.backgroundColor = (pressed ? AgentPaletteMetrics.historyRowSelectedFill
      : hovered ? AgentPaletteMetrics.historyRowHoverFill : .clear).cgColor
    CATransaction.commit()
  }
}

// MARK: - Messages

/// One quiet sentence for a page with nothing on it.
@MainActor
final class HistoryPageMessageView: NSView {
  private let words: NSTextField

  init(_ text: String) {
    words = label(text, size: AgentPaletteMetrics.typeSecondary, colour: PaletteInk.secondary)
    super.init(frame: .zero)
    words.alignment = .center
    addSubview(words)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layout() {
    super.layout()
    let height = ceil(words.intrinsicContentSize.height)
    words.frame = NSRect(x: 0, y: ((bounds.height - height) / 2).rounded(), width: bounds.width, height: height)
  }
}

/// A switch of Boltty's own: the system's takes the person's accent, and an automation that is on
/// wears Boltty's (BRAND.md).
@MainActor
final class HistorySwitch: NSView {
  static let size = NSSize(width: 38, height: 22)
  var onFlip: ((Bool) -> Void)?
  private(set) var isOn = false
  private let track = CALayer()
  private let knob = CALayer()
  private var isHovered = false { didSet { renderTrack(animated: true) } }
  private var trackingArea: NSTrackingArea?

  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.addSublayer(track)
    knob.backgroundColor = NSColor.white.cgColor
    knob.shadowColor = NSColor.black.cgColor
    knob.shadowOpacity = 0.25
    knob.shadowRadius = 1.5
    knob.shadowOffset = CGSize(width: 0, height: -0.5)
    layer?.addSublayer(knob)
    setAccessibilityElement(true)
    setAccessibilityRole(.checkBox)
    setAccessibilitySubrole(.switch)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func setOn(_ on: Bool, animated: Bool) {
    guard on != isOn || track.backgroundColor == nil else { return }
    isOn = on
    setAccessibilityValue(on ? 1 : 0)
    renderTrack(animated: animated)
    placeKnob(animated: animated)
  }

  private var trackColour: NSColor {
    if isOn { return isHovered ? BolttyBrand.accentOnGlassHover : BolttyBrand.accentOnGlass }
    return isHovered ? PaletteInk.fill : PaletteInk.secondaryFill
  }

  private func renderTrack(animated: Bool) {
    CATransaction.begin()
    CATransaction.setDisableActions(!animated || MotionPreferences.reduceMotion)
    CATransaction.setAnimationDuration(Motion.quick)
    track.backgroundColor = trackColour.cgColor
    CATransaction.commit()
  }

  private func placeKnob(animated: Bool) {
    let inset: CGFloat = 2
    let side = bounds.height - inset * 2
    guard side > 0 else { return }
    let x = isOn ? bounds.width - inset - side : inset
    CATransaction.begin()
    CATransaction.setDisableActions(!animated || MotionPreferences.reduceMotion)
    CATransaction.setAnimationDuration(Motion.quick)
    CATransaction.setAnimationTimingFunction(Motion.standardCurve)
    knob.frame = NSRect(x: x, y: inset, width: side, height: side)
    CATransaction.commit()
  }

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    track.frame = bounds
    track.applyPaletteCorner(radius: bounds.height / 2)
    knob.cornerRadius = (bounds.height - 4) / 2
    CATransaction.commit()
    placeKnob(animated: false)
    renderTrack(animated: false)
  }

  private func flip() {
    setOn(!isOn, animated: true)
    onFlip?(isOn)
  }

  override func mouseDown(with event: NSEvent) {}

  override func mouseUp(with event: NSEvent) {
    if bounds.contains(convert(event.locationInWindow, from: nil)) { flip() }
  }

  override func keyDown(with event: NSEvent) {
    if event.charactersIgnoringModifiers == " " { flip() } else { super.keyDown(with: event) }
  }

  override func accessibilityPerformPress() -> Bool {
    flip()
    return true
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea { removeTrackingArea(trackingArea) }
    let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .cursorUpdate, .inVisibleRect],
                              owner: self, userInfo: nil)
    addTrackingArea(area)
    trackingArea = area
  }

  override func mouseEntered(with event: NSEvent) { isHovered = true }
  override func mouseExited(with event: NSEvent) {
    isHovered = false
    NSCursor.arrow.set()
  }

  override func cursorUpdate(with event: NSEvent) {
    guard !AppDelegate.isHostingUnitTests else { return }
    NSCursor.pointingHand.set()
  }
}
