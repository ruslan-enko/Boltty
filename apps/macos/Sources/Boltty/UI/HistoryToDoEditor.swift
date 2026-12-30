import AppKit

@MainActor
final class HistoryToDoEditor: NSView {
  private typealias H = HistoryListMetrics

  enum Choice: CaseIterable { case now, later, scheduled, time, folder, agent }

  static let placeholder = String(localized: "todo.new", defaultValue: "New To-Do", comment: "The + under the to-do list, and what its empty line says")
  static let saveTitle = String(localized: "todo.save", defaultValue: "Save", comment: "The hint after the words of a to-do being changed, where Return keeps them")
  static let nowTitle = String(localized: "todo.now", defaultValue: "Now", comment: "When a new to-do is done: an agent starts at once")
  private static let editing = String(localized: "todo.editing", defaultValue: "Edit To-Do", comment: "VoiceOver: the line where a to-do's words are changed")
  static let laterTitle = String(localized: "todo.later", defaultValue: "Later", comment: "When a new to-do is done: it waits until the person presses Start")
  static let timeTitle = String(localized: "todo.time", defaultValue: "Schedule…", comment: "When a new to-do is done: opens a menu with one day and time, or a repeating schedule")
  private static let mostLines: CGFloat = 5

  var onSave: ((ToDoDraft) -> Void)?
  var onCancel: (() -> Void)?
  var onMenu: ((Choice, NSView) -> Void)?
  var onHeightChange: (() -> Void)?

  private(set) var draft: ToDoDraft
  private let planned: AgentId?
  private let pill = NSView()
  private let face = PaletteIconButton(frame: .zero)
  private let hint = historyLabel(HistoryToDoEditor.placeholder, size: AgentPaletteMetrics.typeSecondary, colour: PaletteInk.tertiary)
  private let scroll: NSScrollView
  let text: PromptTextView
  private let chips: [Choice: GlassPillLabelButton]
  private var lit: Choice? { didSet { if lit != oldValue { syncLit() } } }

  override var isFlipped: Bool { true }

  init(_ draft: ToDoDraft, planned: AgentId?) {
    (self.draft, self.planned) = (draft, planned)
    (scroll, text) = PromptTextView.makeInScrollView()
    chips = Dictionary(uniqueKeysWithValues: Self.chipOrder.map { ($0, GlassPillLabelButton(frame: .zero)) })
    super.init(frame: .zero)
    wantsLayer = true
    pill.wantsLayer = true
    pill.layer?.paint(PaletteInk.card)
    addSubview(pill)
    face.isBordered = false
    face.imagePosition = .imageOnly
    face.imageScaling = .scaleNone
    face.hoverBackground = .clear
    face.target = self
    face.action = #selector(pressFace)
    addSubview(face)
    hint.setAccessibilityElement(false)
    addSubview(hint)
    scroll.translatesAutoresizingMaskIntoConstraints = true
    text.setChatComposerStyle(true)
    text.delegate = self
    text.onPaste = { [weak self] _ in
      if let words = NSPasteboard.general.string(forType: .string) { self?.text.insertPlainText(words) }
    }
    text.onMouseDown = { [weak self] in self?.lit = nil }
    text.setAccessibilityIdentifier("boltty.ask.todo.text")
    text.setAccessibilityLabel(draft.id == nil ? Self.placeholder : Self.editing)
    addSubview(scroll)
    for choice in Self.chipOrder {
      guard let chip = chips[choice] else { continue }
      chip.cornerRadius = nil
      chip.target = self
      chip.action = #selector(pressChip(_:))
      chip.setAccessibilityIdentifier("boltty.ask.todo.\(choice)")
      addSubview(chip)
    }
    text.setDraft(PromptDraft(draft.words))
    sync()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private static let chipOrder: [Choice] = [.now, .later, .scheduled, .time, .folder]

  @discardableResult
  func focus() -> Bool {
    guard window != nil else { return false }
    text.suppressesCaret = lit != nil
    return window?.makeFirstResponder(text) == true
  }

  var isFocused: Bool { window?.firstResponder === text }

  func choose(_ when: ToDoDraft.When) { change { $0.when = when } }
  func choose(folder: String) { change { $0.folder = folder } }
  func choose(agent: AgentId?) { change { $0.agent = agent } }

  private func change(_ body: (inout ToDoDraft) -> Void) {
    let old = draft
    body(&draft)
    guard draft != old else { return }
    sync()
  }

  private func sync() {
    let shown = draft.agent ?? planned
    face.image = ChatRingFaceView.image(of: shown, side: H.editorFace)
    face.toolTip = draft.agent?.shortDisplayName ?? ToDoMenu.automaticTitle
    face.setAccessibilityLabel(face.toolTip)
    for (choice, chip) in chips {
      let (title, icon, isChosen) = look(of: choice)
      chip.isHidden = choice == .scheduled && draft.when.schedule == nil
      let canPress = choice == .folder || !draft.isEmpty
      if chip.isEnabled != canPress { chip.isEnabled = canPress }
      guard chip.title != title || chip.isPrimary != isChosen || chip.leadingIcon != icon else { continue }
      MotionPreferences.crossfade(chip, over: Motion.standard)
      chip.title = title
      chip.leadingIcon = icon
      chip.isPrimary = isChosen
      chip.setAccessibilityValue(isChosen ? 1 : 0)
    }
    hint.isHidden = !draft.words.isEmpty
    text.trailingHint = [PromptKeyHint(words: draft.id == nil ? look(of: chosen).title : Self.saveTitle, key: "↩")]
    needsLayout = true
    reportHeight()
  }

  private var chosen: Choice {
    switch draft.when {
    case .now: .now
    case .later: .later
    case .at: .scheduled
    }
  }

  private func look(of choice: Choice) -> (title: String, icon: BolttyIcon?, isChosen: Bool) {
    switch choice {
    case .now: (Self.nowTitle, nil, draft.when == .now)
    case .later: (Self.laterTitle, nil, draft.when == .later)
    case .scheduled:
      if let schedule = draft.when.schedule {
        (AutomationWords.chip(schedule), schedule.repeats ? .sync : .clock, true)
      } else {
        ("", nil, false)
      }
    case .time: (Self.timeTitle, nil, false)
    case .folder: (ChatFolder.label(for: draft.folder), .folder, false)
    case .agent: ("", nil, false)
    }
  }

  @objc private func pressFace() { press(.agent) }

  @objc private func pressChip(_ sender: NSButton) {
    if let choice = chips.first(where: { $0.value === sender })?.key { press(choice) }
  }

  private func press(_ choice: Choice) {
    guard choice == .agent || chips[choice]?.isEnabled == true else { return NSSound.beep() }
    switch choice {
    case .now, .later:
      choose(choice == .now ? .now : .later)
      return save()
    case .scheduled: return save()
    case .time, .folder: if let chip = chips[choice] { onMenu?(choice, chip) }
    case .agent: onMenu?(.agent, face)
    }
    focus()
  }

  func save() {
    guard !draft.isEmpty else { return NSSound.beep() }
    onSave?(draft)
  }

  private func syncLit() {
    for (choice, chip) in chips { chip.isKeyboardTarget = lit == choice }
    face.isKeyboardTarget = lit == .agent
    text.suppressesCaret = lit != nil
    guard let lit else { return }
    let said = lit == .agent ? face.toolTip : chips[lit]?.title
    NSAccessibility.post(
      element: self, notification: .announcementRequested, userInfo: [.announcement: said ?? ""])
  }

  private func step(by delta: Int) {
    let round: [Choice?] = [nil] + Self.chipOrder.filter { chips[$0]?.isHidden == false } + [.agent]
    let at = round.firstIndex(of: lit) ?? 0
    lit = round[(at + delta + round.count) % round.count]
  }

  private var textInset: CGFloat { text.textContainerInset.height }

  private func textWidth(in width: CGFloat) -> CGFloat {
    max(1, width - 2 * AgentPaletteMetrics.resultsRowHorizontalInset - H.ringTextLeading - H.cardPaddingX)
  }

  private var linesHeight: CGFloat {
    guard let manager = text.layoutManager, let container = text.textContainer else { return 0 }
    manager.ensureLayout(for: container)
    let line = PromptTextView.textOnlyLineHeight(for: PromptTextView.chatComposerFont)
    return min(max(line, ceil(manager.usedRect(for: container).height)), line * Self.mostLines)
  }

  private func chipRows(in width: CGFloat) -> [[(GlassPillLabelButton, NSSize)]] {
    var rows: [[(GlassPillLabelButton, NSSize)]] = [[]]
    var used: CGFloat = 0
    for chip in Self.chipOrder.compactMap({ chips[$0] }) where !chip.isHidden {
      var size = chip.intrinsicContentSize
      size.width = min(size.width, width)
      if used > 0, used + size.width > width {
        rows.append([])
        used = 0
      }
      rows[rows.count - 1].append((chip, size))
      used += size.width + H.editorChipGap
    }
    return rows
  }

  func height(in width: CGFloat) -> CGFloat {
    let room = textWidth(in: width)
    if abs(scroll.frame.width - room) > 0.5 {
      scroll.frame.size.width = room
      text.setFrameSize(NSSize(width: room, height: text.frame.height))
    }
    let rows = CGFloat(chipRows(in: room).count), chip = AgentPaletteMetrics.paletteWordButtonHeight
    return 2 * H.editorPaddingY + linesHeight + H.editorChipsGap + rows * chip + (rows - 1) * H.editorChipGap
      + H.cardSpacing
  }

  private var reportedHeight: CGFloat = 0

  private func reportHeight() {
    guard bounds.width > 0 else { return }
    let next = height(in: bounds.width)
    guard next != reportedHeight else { return }
    reportedHeight = next
    if next != bounds.height { onHeightChange?() }
  }

  override func layout() {
    super.layout()
    let inset = AgentPaletteMetrics.resultsRowHorizontalInset
    pill.frame = NSRect(
      x: inset, y: 0, width: max(0, bounds.width - 2 * inset), height: max(0, bounds.height - H.cardSpacing))
    pill.layer?.applyPaletteCorner(radius: H.cardCorner)
    let side = H.editorFace, column = ChatRingFaceView.Build.now.ring
    let chip = AgentPaletteMetrics.paletteWordButtonHeight
    let line = PromptTextView.textOnlyLineHeight(for: PromptTextView.chatComposerFont)
    let oneLine = 2 * H.editorPaddingY + line + H.editorChipsGap + chip
    face.frame = NSRect(
      x: inset + H.ringColumnInset + (column - side) / 2, y: ((oneLine - side) / 2).rounded(), width: side, height: side)
    let leading = inset + H.ringTextLeading, room = textWidth(in: bounds.width), tall = linesHeight
    let words = NSRect(x: leading, y: H.editorPaddingY - textInset, width: room, height: tall + 2 * textInset)
    if scroll.frame != words { scroll.frame = words }
    let hintHeight = ceil(hint.intrinsicContentSize.height)
    hint.frame = hint.frame(forAlignmentRect: NSRect(
      x: leading, y: H.editorPaddingY + ((line - hintHeight) / 2).rounded(), width: room, height: hintHeight))
    var y = H.editorPaddingY + tall + H.editorChipsGap
    for row in chipRows(in: room) {
      var x = leading
      for (button, size) in row {
        button.frame = NSRect(x: x, y: y, width: size.width, height: chip)
        x += size.width + H.editorChipGap
      }
      y += chip + H.editorChipGap
    }
  }

  override func mouseDown(with event: NSEvent) { focus() }
}

extension HistoryToDoEditor: NSTextViewDelegate {
  func textDidChange(_ notification: Notification) {
    draft.words = text.string
    sync()
  }

  func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
    guard let lit else { return true }
    if replacementString == " " {
      press(lit)
      return false
    }
    self.lit = nil
    return true
  }

  func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    switch selector {
    case #selector(NSResponder.insertNewline(_:)):
      if NSApp.currentEvent?.modifierFlags.contains(.shift) == true, lit == nil {
        text.insertPlainText("\n")
      } else if let lit {
        press(lit)
      } else {
        save()
      }
    case #selector(NSResponder.cancelOperation(_:)):
      if lit != nil { lit = nil } else { onCancel?() }
    case #selector(NSResponder.insertTab(_:)): step(by: 1)
    case #selector(NSResponder.insertBacktab(_:)): step(by: -1)
    case #selector(NSResponder.moveRight(_:)) where lit != nil: step(by: 1)
    case #selector(NSResponder.moveLeft(_:)) where lit != nil: step(by: -1)
    default: return false
    }
    return true
  }
}
