import AppKit

final class PaletteChangeSummaryView: NSView {
  var onToggle: ((String) -> Void)?
  var onUndo: ((ConversationMessage) -> Void)?
  var onUseFile: ((URL) -> Void)?
  var folder: String? {
    didSet { if folder != oldValue { syncRows() } }
  }

  private(set) var changes: TurnChanges
  private var expanded: Set<String>
  private let title = NSTextField(labelWithString: "")
  private let totals = NSTextField(labelWithString: "")
  private let undoButton = GlassPillLabelButton(frame: .zero)
  private var rows: [PaletteChangeRowView] = []
  private var wells: [String: (well: NSView, text: NSTextField)] = [:]
  private let moreRow = PaletteChangeRowView()
  private var summaryHeight: NSLayoutConstraint!

  var titleForTesting: String { title.stringValue }

  override var isFlipped: Bool { true }

  init(changes: TurnChanges, expanded: Set<String>) {
    self.changes = changes
    self.expanded = expanded
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.backgroundColor = AgentPaletteMetrics.previewChangesFill.cgColor
    layer?.masksToBounds = true

    title.font = roundedAppFont(size: AgentPaletteMetrics.typeMeta, weight: .medium)
    title.textColor = PaletteInk.primary
    title.isSelectable = false
    title.lineBreakMode = .byTruncatingTail
    totals.isSelectable = false
    addSubview(title)
    addSubview(totals)

    undoButton.title = String(localized: "Undo…")
    undoButton.titleFontSize = AgentPaletteMetrics.previewActivityDetailFontSize
    undoButton.height = AgentPaletteMetrics.previewActivityRowHeight
    undoButton.target = self
    undoButton.action = #selector(undo)
    undoButton.setAccessibilityIdentifier("boltty.ask.chat.changes.undo")
    addSubview(undoButton)

    moreRow.onPress = { [weak self] in
      guard let self else { return }
      self.onToggle?(self.changes.allKey)
    }
    addSubview(moreRow)

    summaryHeight = heightAnchor.constraint(
      equalToConstant: Self.height(for: changes, width: 464, expanded: expanded))
    summaryHeight.isActive = true
    setAccessibilityElement(false)
    setAccessibilityRole(.group)
    setAccessibilityIdentifier("boltty.ask.chat.changes")
    apply(changes, expanded: expanded)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(_ value: TurnChanges, expanded ids: Set<String>) {
    let rowsChange = value.files != changes.files || value.id != changes.id
      || value.shown(expanded: ids) != changes.shown(expanded: expanded) || rows.isEmpty
    changes = value
    expanded = ids
    title.stringValue = String(localized: "\(value.files.count) files changed")
    totals.attributedStringValue = Self.counts(added: value.added, removed: value.removed)
    undoButton.isHidden = value.undoFrom == nil
    setAccessibilityLabel(title.stringValue)
    if rowsChange { syncRows() } else { syncWells() }
    let more = value.files.count - Self.shownCount(value, expanded: ids)
    moreRow.isHidden = !value.hasMore
    moreRow.showWords(
      more > 0 ? String(localized: "Show \(more) More Files") : String(localized: "Show Fewer Files"))
    needsLayout = true
  }

  func setWidth(_ width: CGFloat) {
    let height = Self.height(for: changes, width: width, expanded: expanded)
    if abs(summaryHeight.constant - height) > 0.5 { summaryHeight.constant = height }
    needsLayout = true
  }

  private static func shownCount(_ changes: TurnChanges, expanded: Set<String>) -> Int {
    changes.shown(expanded: expanded).count
  }

  private func syncRows() {
    rows.forEach { $0.removeFromSuperview() }
    rows = changes.shown(expanded: expanded).map { file in
      let row = PaletteChangeRowView()
      row.show(file, place: TurnChanges.place(of: file.path, in: folder))
      let key = changes.key(of: file)
      row.onPress = { [weak self, weak row] in
        guard let self else { return }
        if file.diff == nil {
          FileQuickLookStore.shared.show(url: URL(fileURLWithPath: file.path), from: row)
        } else {
          self.onToggle?(key)
        }
      }
      row.onCommandPress = {
        if !EditorLink.open(file.path, at: file.diff) { NSSound.beep() }
      }
      row.menuProvider = { [weak self, weak row] in
        let url = URL(fileURLWithPath: file.path)
        let menu = FileActions.menu(for: url) { FileQuickLookStore.shared.show(url: url, from: row) }
        if let use = self?.onUseFile, FileManager.default.fileExists(atPath: file.path) {
          menu.addItem(.separator())
          menu.addItem(WorkingDirectoryMenuItem(title: String(localized: "Use in Follow-up")) { use(url) })
        }
        return menu
      }
      addSubview(row, positioned: .below, relativeTo: moreRow)
      return row
    }
    syncWells()
  }

  private func syncWells() {
    var live = Set<String>()
    for row in rows {
      guard let file = row.file else { continue }
      let key = changes.key(of: file)
      let open = file.diff != nil && expanded.contains(key)
      row.isOpen = open
      guard open, let diff = file.diff else { continue }
      live.insert(key)
      let made = wells[key] ?? {
        let well = NSView()
        well.wantsLayer = true
        well.layer?.backgroundColor = AgentPaletteMetrics.previewChangesDiffFill.cgColor
        let text = NSTextField(wrappingLabelWithString: "")
        text.isSelectable = true
        text.allowsEditingTextAttributes = true
        text.lineBreakMode = .byCharWrapping
        well.addSubview(text)
        addSubview(well)
        MotionPreferences.fadeIn(well, over: Motion.quick)
        return (well, text)
      }()
      made.text.attributedStringValue = PaletteActivityRowView.diffText(diff)
      wells[key] = made
    }
    for (key, made) in wells where !live.contains(key) {
      made.well.removeFromSuperview()
      wells[key] = nil
    }
  }

  @objc private func undo() {
    guard let request = changes.undoFrom else { return }
    onUndo?(request)
  }

  override func layout() {
    super.layout()
    layer?.applyPaletteCorner(radius: AgentPaletteMetrics.previewChangesCornerRadius)
    let width = bounds.width
    let inset = AgentPaletteMetrics.previewChangesInset
    let header = AgentPaletteMetrics.previewChangesHeaderHeight
    let undoWidth = undoButton.isHidden ? 0 : ceil(undoButton.intrinsicContentSize.width)
    let undoHeight = AgentPaletteMetrics.previewActivityRowHeight
    undoButton.frame = NSRect(
      x: width - inset + Self.undoOverhang - undoWidth, y: ((header - undoHeight) / 2).rounded(),
      width: undoWidth, height: undoHeight)
    let room = max(0, width - inset * 2 - (undoWidth > 0 ? undoWidth + inset : 0))
    let totalsWidth = min(Self.fullWidth(of: totals), room)
    let titleWidth = min(Self.fullWidth(of: title), max(0, room - totalsWidth - Self.titleGap))
    title.frame = Self.centred(title, x: inset, width: titleWidth, in: 0, height: header)
    totals.frame = Self.centred(totals, x: inset + titleWidth + Self.titleGap, width: totalsWidth, in: 0, height: header)
    var y = header
    for row in rows {
      row.frame = NSRect(x: 0, y: y, width: width, height: AgentPaletteMetrics.previewChangesRowHeight)
      y += AgentPaletteMetrics.previewChangesRowHeight
      guard let file = row.file, let made = wells[changes.key(of: file)], let diff = file.diff else { continue }
      let height = Self.diffHeight(diff, width: width)
      made.well.frame = NSRect(x: 0, y: y, width: width, height: height)
      let pad = AgentPaletteMetrics.previewChangesDiffInset
      made.text.preferredMaxLayoutWidth = Self.diffWidth(in: width)
      made.text.frame = NSRect(
        x: Self.textX, y: pad, width: Self.diffWidth(in: width), height: max(0, height - pad * 2))
      y += height
    }
    moreRow.frame = NSRect(x: 0, y: y, width: width, height: AgentPaletteMetrics.previewChangesRowHeight)
  }

  private static func centred(_ field: NSTextField, x: CGFloat, width: CGFloat, in top: CGFloat, height: CGFloat) -> NSRect {
    let lineHeight = ceil(field.intrinsicContentSize.height)
    return NSRect(x: x, y: (top + (height - lineHeight) / 2).rounded(), width: width, height: lineHeight)
  }

  // A label measures a fraction short of what it draws, and a field that short truncates or wraps.
  static func fullWidth(of field: NSTextField) -> CGFloat {
    ceil(max(field.intrinsicContentSize.width, field.attributedStringValue.size().width + 4)) + 1
  }

  static let titleGap: CGFloat = 6
  static let undoOverhang: CGFloat = 6

  static var textX: CGFloat {
    AgentPaletteMetrics.previewChangesInset + AgentPaletteMetrics.previewActivityGlyphSize
      + AgentPaletteMetrics.previewActivityRowSpacing * 2
  }

  static func diffWidth(in width: CGFloat) -> CGFloat {
    max(1, width - textX - AgentPaletteMetrics.previewChangesInset)
  }

  static func diffHeight(_ diff: FileDiff, width: CGFloat) -> CGFloat {
    let measured = ceil(PaletteActivityRowView.diffText(diff).boundingRect(
      with: NSSize(width: diffWidth(in: width), height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading]
    ).height)
    return measured + AgentPaletteMetrics.previewChangesDiffInset * 2
  }

  static func height(for changes: TurnChanges, width: CGFloat, expanded: Set<String>) -> CGFloat {
    var total = AgentPaletteMetrics.previewChangesHeaderHeight
    for file in changes.shown(expanded: expanded) {
      total += AgentPaletteMetrics.previewChangesRowHeight
      if let diff = file.diff, expanded.contains(changes.key(of: file)) { total += diffHeight(diff, width: width) }
    }
    if changes.hasMore { total += AgentPaletteMetrics.previewChangesRowHeight }
    return total + AgentPaletteMetrics.previewChangesBottomInset
  }

  static func counts(added: Int, removed: Int, size: CGFloat = AgentPaletteMetrics.typeMeta) -> NSAttributedString {
    let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
    let line = NSMutableParagraphStyle()
    line.lineBreakMode = .byClipping
    let words = NSMutableAttributedString()
    if added > 0 {
      words.append(NSAttributedString(
        string: "+\(added)", attributes: [.font: font, .foregroundColor: AgentPaletteMetrics.previewDiffAddedInk]))
    }
    if removed > 0 {
      if words.length > 0 { words.append(NSAttributedString(string: " ", attributes: [.font: font])) }
      words.append(NSAttributedString(
        string: "\u{2212}\(removed)",
        attributes: [.font: font, .foregroundColor: AgentPaletteMetrics.previewDiffRemovedInk]))
    }
    words.addAttribute(.paragraphStyle, value: line, range: NSRange(location: 0, length: words.length))
    return words
  }
}

final class PaletteChangeRowView: NSView {
  var onPress: (() -> Void)?
  var onCommandPress: (() -> Void)?
  var menuProvider: (() -> NSMenu?)?
  private(set) var file: TurnChanges.File?
  var isOpen = false {
    didSet { if isOpen != oldValue { applyChevron() } }
  }

  private let chevron = NSImageView()
  private let path = NSTextField(labelWithString: "")
  private let counts = NSTextField(labelWithString: "")
  private var place: (folder: String, name: String) = ("", "")
  private var hoverArea: NSTrackingArea?
  private var isHovered = false
  private var isPressed = false

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    chevron.imageScaling = .scaleProportionallyDown
    path.isSelectable = false
    path.lineBreakMode = .byTruncatingHead
    counts.isSelectable = false
    addSubview(chevron)
    addSubview(path)
    addSubview(counts)
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ value: TurnChanges.File, place: (folder: String, name: String)) {
    file = value
    self.place = place
    counts.attributedStringValue = PaletteChangeSummaryView.counts(
      added: value.added, removed: value.removed, size: AgentPaletteMetrics.previewActivityDetailFontSize)
    path.toolTip = value.path
    chevron.isHidden = value.diff == nil
    applyChevron()
    applyInk()
    setAccessibilityLabel(place.folder + place.name)
  }

  func showWords(_ words: String) {
    file = nil
    place = ("", words)
    counts.stringValue = ""
    chevron.isHidden = true
    applyInk()
    setAccessibilityLabel(words)
  }

  private func applyChevron() {
    let state = isOpen ? String(localized: "expanded") : String(localized: "collapsed")
    chevron.image = BolttyIcon.disclosure(isOpen: isOpen).image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewActivityChevronPointSize), description: state)
    setAccessibilityValue(file?.diff == nil ? nil : state)
  }

  private func applyInk() {
    let font = roundedAppFont(size: AgentPaletteMetrics.previewActivityNameFontSize)
    let lit = isHovered && !isPressed
    let words = NSMutableAttributedString()
    if file == nil {
      words.append(NSAttributedString(string: place.name, attributes: [
        .font: font, .foregroundColor: lit ? PaletteInk.primary : PaletteInk.secondary,
      ]))
    } else {
      words.append(NSAttributedString(string: place.folder, attributes: [
        .font: font, .foregroundColor: PaletteInk.secondary,
      ]))
      words.append(NSAttributedString(string: place.name, attributes: [
        .font: font, .foregroundColor: isPressed ? PaletteInk.secondary : PaletteInk.primary,
      ]))
    }
    path.attributedStringValue = words
    chevron.contentTintColor = lit ? PaletteInk.secondary : PaletteInk.tertiary
    layer?.backgroundColor = (isHovered ? AgentPaletteMetrics.previewChangesRowHoverFill : .clear).cgColor
  }

  override func layout() {
    super.layout()
    let inset = AgentPaletteMetrics.previewChangesInset
    let glyph = AgentPaletteMetrics.previewActivityGlyphSize
    let height = bounds.height
    chevron.frame = NSRect(x: inset, y: ((height - glyph) / 2).rounded(), width: glyph, height: glyph)
    let countsWidth = counts.attributedStringValue.length == 0 ? 0 : PaletteChangeSummaryView.fullWidth(of: counts)
    let lineHeight = ceil(path.intrinsicContentSize.height)
    let countsHeight = ceil(counts.intrinsicContentSize.height)
    counts.frame = NSRect(
      x: bounds.width - inset - countsWidth, y: ((height - countsHeight) / 2).rounded(),
      width: countsWidth, height: countsHeight)
    let x = PaletteChangeSummaryView.textX
    let right = countsWidth > 0 ? counts.frame.minX - inset : bounds.width - inset
    path.frame = NSRect(x: x, y: ((height - lineHeight) / 2).rounded(), width: max(0, right - x), height: lineHeight)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverArea { removeTrackingArea(hoverArea) }
    let area = NSTrackingArea(
      rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self)
    addTrackingArea(area)
    hoverArea = area
  }

  override func mouseEntered(with event: NSEvent) {
    isHovered = !isOutOfSight
    applyInk()
  }

  override func mouseExited(with event: NSEvent) {
    isHovered = false
    applyInk()
  }

  override func mouseDown(with event: NSEvent) {
    isPressed = true
    applyInk()
  }

  override func mouseDragged(with event: NSEvent) {
    let inside = bounds.contains(convert(event.locationInWindow, from: nil))
    guard inside != isPressed else { return }
    isPressed = inside
    applyInk()
  }

  override func mouseUp(with event: NSEvent) {
    let pressed = isPressed && bounds.contains(convert(event.locationInWindow, from: nil))
    isPressed = false
    applyInk()
    guard pressed else { return }
    if event.modifierFlags.contains(.command), let onCommandPress {
      onCommandPress()
    } else {
      onPress?()
    }
  }

  override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }

  override func accessibilityPerformPress() -> Bool {
    onPress?()
    return true
  }
}
