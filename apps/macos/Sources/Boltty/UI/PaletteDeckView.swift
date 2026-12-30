import AppKit

final class PaletteDeckView: NSView {
  var onResize: (() -> Void)?
  var onAsk: ((String) -> Void)? {
    didSet { list.onAsk = onAsk }
  }

  private(set) var hostsQuestion = false
  /// The chat's own face stands on the line; else a plain arc turns there.
  var wearsFace = false
  var faceSlot: FaceSlot { list.faceSlot }
  private(set) var isDoneOpen = false
  private var steps: [AgentActivity] = []
  private var words = ""
  private var isSaid = false
  private var toggled: Set<String> = []
  private var startedAt: Date?
  private let list = PaletteActivityGroupView(activities: [], expanded: [])
  private var shownHeight: CGFloat = 0

  var textForTesting: String { head.words + " " + head.fact.string }

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    addSubview(list)
    NSLayoutConstraint.activate([
      list.leadingAnchor.constraint(equalTo: leadingAnchor),
      list.trailingAnchor.constraint(equalTo: trailingAnchor),
      list.topAnchor.constraint(equalTo: topAnchor),
      list.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    list.onToggle = { [weak self] id in
      guard let self else { return }
      if id == PaletteActivityGroupView.liveID {
        self.toggleDone()
      } else {
        if self.toggled.remove(id) == nil { self.toggled.insert(id) }
        self.applyContent()
      }
    }
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel(String(localized: "Work in progress"))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(work: [AgentActivity], hostsQuestion: Bool, said: String? = nil) {
    if startedAt == nil { startedAt = Date() }
    self.hostsQuestion = hostsQuestion
    steps = work
    words = said ?? ChatTimeline.liveWords(work)
    isSaid = said != nil
    if steps.isEmpty { isDoneOpen = false }
    applyContent()
  }

  func reset() {
    isDoneOpen = false
    toggled = []
    startedAt = nil
  }

  @discardableResult
  func toggleDone() -> Bool {
    guard !steps.isEmpty else { return false }
    isDoneOpen.toggle()
    applyContent()
    return true
  }

  func tick() { applyContent() }

  private var head: PaletteWorkLine.Content {
    if hostsQuestion, let first = steps.first(where: { !$0.isThought }) {
      return PaletteWorkLine.Content(
        icon: DeckIcons.icon(for: AgentActivityGroup.kind(of: first)), words: AgentActivityGroup.summary(of: steps),
        isOpen: isDoneOpen)
    }
    let seconds = max(1, Int(Date().timeIntervalSince(startedAt ?? Date()).rounded()))
    return PaletteWorkLine.Content(
      spins: !wearsFace, wearsFace: wearsFace,
      words: isDoneOpen && !isSaid ? String(localized: "Working") : words,
      fact: PaletteActivityRowView.quietFact(PaletteTurnWork.duration(seconds)),
      opens: !steps.isEmpty, isOpen: isDoneOpen)
  }

  private func applyContent() {
    list.apply(steps, expanded: toggled, live: head)
    fit(width: bounds.width)
  }

  func fit(width: CGFloat) {
    guard width > 0 else { return }
    let height = PaletteActivityGroupView.height(for: steps, width: width, expanded: toggled, live: head)
    list.setWidth(width, height: height)
    guard abs(shownHeight - height) > 0.5 else { return }
    shownHeight = height
    onResize?()
  }

  override func layout() {
    super.layout()
    fit(width: bounds.width)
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
    case .agent: .agent
    case .other: .checkCircle
    }
  }

  static func solid(for kind: AgentActivity.Kind) -> BolttyIcon {
    switch kind {
    case .edit: .solidPencil
    case .browse: .solidLink
    case .read: .solidDoc
    case .search: .solidMagnifier
    case .command: .solidTerminal
    case .agent: .solidAgent
    case .other: .solidCheck
    }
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
      arc.paint(PaletteInk.primary, .strokeColor)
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
    title.font = appFont(size: M.typeMeta, weight: .medium)
    title.textColor = PaletteInk.secondary
    title.lineBreakMode = .byTruncatingTail
    hint.font = appFont(size: M.headerAgentLineFontSize)
    hint.textColor = PaletteInk.tertiary
    hint.alignment = .right
    more.font = appFont(size: M.typeMeta)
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
    title.stringValue = String(localized: "Next in \(agent.displayName)'s plan")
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
        made.moves = { [weak self] in [-1, 1].filter { self?.plan?.neighbour(of: step, by: $0) != nil } }
        made.onMove = { [weak self] in self?.move(step, by: $0) }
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

  private func move(_ step: String, by delta: Int) {
    guard var plan, let next = plan.neighbour(of: step, by: delta),
          let message = delta < 0 ? plan.move(step, before: next) : plan.move(step, after: next) else { return }
    self.plan = plan
    onSteer?(message)
    applyContent()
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
  var moves: (() -> [Int])?
  var onMove: ((Int) -> Void)?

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
    fill.layer?.paint(M.deckPlanChosenFill)
    fill.isHidden = true
    mark.image = BolttyIcon.circle.image(size: M.iconSide(M.deckGlyph))
    mark.imageScaling = .scaleProportionallyDown
    label.font = appFont(size: M.typeSecondary)
    label.lineBreakMode = .byTruncatingTail
    label.maximumNumberOfLines = 1
    remove.image = BolttyIcon.xmark.image(size: M.iconSide(M.deckPlanRemoveGlyph))
    remove.title = ""
    remove.isBordered = false
    remove.imagePosition = .imageOnly
    remove.restingTint = PaletteInk.tertiary
    remove.hoverTint = PaletteInk.primary
    remove.cornerRadius = M.deckPlanRemoveSide / 2
    remove.toolTip = Self.dropTitle
    remove.target = self
    remove.action = #selector(removePressed)
    caption.font = appFont(size: M.headerAgentLineFontSize)
    caption.textColor = PaletteInk.tertiary
    bar.wantsLayer = true
    bar.layer?.paint(BolttyBrand.accent)
    noteLabel.lineBreakMode = .byTruncatingTail
    noteState.font = appFont(size: M.headerAgentLineFontSize)
    noteState.textColor = PaletteInk.secondary
    noteState.alignment = .right
    for view in [fill, mark, label, remove, caption, bar, noteLabel, noteState] as [NSView] { addSubview(view) }
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func removePressed() { onRemove?() }

  static let moveUpTitle = String(localized: "Move Up")
  static let moveDownTitle = String(localized: "Move Down")
  static let dropTitle = String(localized: "Drop")

  override func menu(for event: NSEvent) -> NSMenu? { stepMenu() }

  private func stepMenu() -> NSMenu? {
    guard !isDropped else { return nil }
    let menu = NSMenu()
    for delta in moves?() ?? [] {
      menu.addItem(WorkingDirectoryMenuItem(title: delta < 0 ? Self.moveUpTitle : Self.moveDownTitle) { [weak self] in
        self?.onMove?(delta)
      })
    }
    menu.addItem(WorkingDirectoryMenuItem(title: Self.dropTitle) { [weak self] in self?.onRemove?() })
    return menu
  }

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
    var attributes: [NSAttributedString.Key: Any] = [.font: appFont(size: M.typeSecondary), .foregroundColor: ink]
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
        attributes: [.font: appFont(size: M.typeMeta), .foregroundColor: PaletteInk.secondary])
      words.append(NSAttributedString(
        string: note.text, attributes: [.font: appFont(size: M.typeMeta), .foregroundColor: PaletteInk.primary]))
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

extension DeckPlanRow: KeyStopping {
  var keyStops: [KeyStop] {
    guard !isDropped else { return [] }
    return [KeyStop(self, leads: true, area: { [weak self] in
      NSRect(x: 0, y: 0, width: self?.remove.frame.minX ?? 0, height: M.deckPlanRowHeight)
    }, menu: { [weak self] in self?.stepMenu() })]
  }
}

final class DeckFlippedView: NSView {
  override var isFlipped: Bool { true }
}
