import AppKit

final class PaletteChangeSummaryView: NSView {
  typealias M = AgentPaletteMetrics

  var onToggle: ((String) -> Void)?
  var onOpen: (([String], Bool) -> Void)?
  var onUndo: ((ConversationMessage) -> Void)?
  var onUseFile: ((URL) -> Void)?
  var folder: String? {
    didSet { if folder != oldValue { syncRows() } }
  }

  private(set) var changes: TurnChanges
  private var expanded: Set<String>
  private let card = DeckFlippedView()
  private let tile = NSView()
  private let mark = NSImageView()
  private let title = NSTextField(labelWithString: "")
  private let totals = NSTextField(labelWithString: "")
  private let undoButton = GlassPillLabelButton(frame: .zero)
  private let showButton = GlassPillLabelButton(frame: .zero)
  private let list = DeckFlippedView()
  private var rows: [PaletteChangeRowView] = []
  private var openings: [String: PaletteDiffOpening] = [:]
  private let foot = PaletteWorkLine()
  private var summaryHeight: NSLayoutConstraint!
  private var shownWidth: CGFloat = 464
  private var springs = false
  private lazy var growth = GlassGrowth(
    host: self, value: Self.restingHeight(for: changes, expanded: expanded)
  ) { [weak self] _ in self?.showHeight() }
  var onShownHeight: (() -> Void)?

  var shownDelta: CGFloat {
    summaryHeight.constant - Self.height(for: changes, width: shownWidth, expanded: expanded)
  }

  var titleForTesting: String { title.stringValue }

  override var isFlipped: Bool { true }

  init(changes: TurnChanges, expanded: Set<String>) {
    self.changes = changes
    self.expanded = expanded
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    card.wantsLayer = true
    card.layer?.paint(M.transcriptCardFill)
    card.layer?.masksToBounds = true
    addSubview(card)
    list.wantsLayer = true
    list.layer?.paint(M.stepCardWellFill)
    list.layer?.masksToBounds = true
    tile.wantsLayer = true
    tile.layer?.paint(M.stepCardWellFill)
    mark.image = BolttyIcon.plusMinus.image(size: M.iconSide(M.previewChangesGlyph))
    mark.contentTintColor = PaletteInk.secondary
    mark.setAccessibilityElement(false)
    title.font = appFont(size: M.typeSecondary, weight: .medium)
    title.textColor = PaletteInk.primary
    title.lineBreakMode = .byTruncatingTail
    for label in [title, totals] { label.isSelectable = false }

    undoButton.title = String(localized: "Undo")
    undoButton.trailingIcon = .undo
    undoButton.isBare = true
    undoButton.target = self
    undoButton.action = #selector(undo)
    undoButton.setAccessibilityIdentifier("boltty.ask.chat.changes.undo")
    showButton.target = self
    showButton.action = #selector(showAll)
    for button in [undoButton, showButton] { button.titleFontSize = M.typeMeta }
    foot.onPress = { [weak self] in
      guard let self else { return }
      self.onToggle?(self.changes.allKey)
    }
    for view in [tile, mark, title, totals, undoButton, showButton, list, foot] as [NSView] { card.addSubview(view) }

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

  private static func state(of changes: TurnChanges, in ids: Set<String>) -> Set<String> {
    ids.filter { $0.hasPrefix(changes.allKey) }
  }

  func apply(_ value: TurnChanges, expanded ids: Set<String>) {
    springs = Self.state(of: value, in: ids) != Self.state(of: changes, in: expanded)
    let keepsRows = value.id == changes.id && value.files == changes.files && !rows.isEmpty
      && value.shown(expanded: ids).count <= rows.count
    changes = value
    expanded = ids
    title.stringValue = AgentActivity.Kind.edit.counted(value.files.count)
    totals.attributedStringValue = Self.counts(added: value.added, removed: value.removed)
    undoButton.isHidden = value.undoFrom == nil
    showButton.isHidden = value.diffKeys.isEmpty
    showButton.title = showsAll ? String(localized: "Hide Changes") : String(localized: "View Changes")
    setAccessibilityLabel(title.stringValue)
    if keepsRows { syncDiffs() } else { syncRows() }
    let more = value.files.count - value.shown(expanded: ids).count
    foot.isHidden = !value.hasMore
    foot.show(PaletteWorkLine.Content(
      words: more > 0 ? String(localized: "Show \(more) More Files") : String(localized: "Show Fewer Files"),
      isOpen: more == 0, opensBelow: true))
    needsLayout = true
    setWidth(shownWidth)
  }

  private var showsAll: Bool {
    let keys = changes.diffKeys
    return !keys.isEmpty && keys.allSatisfy(expanded.contains)
  }

  func setWidth(_ width: CGFloat) {
    guard width > 0 else { return }
    let resized = abs(width - shownWidth) > 0.5
    shownWidth = width
    let animates = springs && !resized && window?.isVisible == true && !MotionPreferences.reduceMotion
    springs = false
    for opening in openings.values {
      opening.move(to: opening.isOpen ? opening.height(in: width) : 0, animated: animates, resized: resized)
    }
    growth.move(to: Self.restingHeight(for: changes, expanded: expanded), animated: animates)
    showHeight()
    needsLayout = true
  }

  private func showHeight() {
    needsLayout = true
    let height = openings.values.reduce(PaletteDiffOpening.onPixels(growth.spring.value, in: self)) { $0 + $1.shown }
    guard abs(summaryHeight.constant - height) > 0.01 else { return }
    summaryHeight.constant = height
    onShownHeight?()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard window == nil else { return }
    growth.settle()
    openings.values.forEach { $0.settle() }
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
      list.addSubview(row)
      return row
    }
    syncDiffs()
  }

  private func syncDiffs() {
    var live = Set<String>()
    let shown = Set(changes.shown(expanded: expanded).map(\.path))
    for row in rows {
      guard let file = row.file else { continue }
      let key = changes.key(of: file)
      row.isOpen = file.diff != nil && expanded.contains(key) && shown.contains(file.path)
      guard row.isOpen, let diff = file.diff else { continue }
      live.insert(key)
      let opening = openings[key] ?? {
        let made = PaletteDiffOpening(host: self) { [weak self] in self?.showHeight() }
        made.diff.onMore = { [weak self] in self?.onToggle?(PaletteActivityRowView.moreKey(of: key)) }
        list.addSubview(made.clip)
        openings[key] = made
        return made
      }()
      opening.show(diff, language: file.language, showsAll: expanded.contains(PaletteActivityRowView.moreKey(of: key)))
    }
    let known = Set(changes.diffKeys)
    for (key, opening) in openings where !live.contains(key) {
      if known.contains(key) { opening.isOpen = false } else { drop(key) }
    }
  }

  private func drop(_ key: String) {
    openings[key]?.settle()
    openings[key]?.clip.removeFromSuperview()
    openings[key] = nil
  }

  @objc private func undo() {
    guard let request = changes.undoFrom else { return }
    onUndo?(request)
  }

  @objc private func showAll() {
    let open = !showsAll
    onOpen?(changes.diffKeys + (open && changes.hasMore ? [changes.allKey] : []), open)
  }

  override func layout() {
    super.layout()
    let width = bounds.width
    let shown = summaryHeight.constant
    card.frame = NSRect(x: 0, y: 0, width: width, height: shown)
    card.layer?.applyPaletteCorner(radius: M.previewChangesCornerRadius)
    let header = M.previewChangesHeaderHeight
    let inset = M.previewChangesTileInset
    tile.frame = NSRect(x: inset, y: inset, width: M.previewChangesTile, height: M.previewChangesTile)
    tile.layer?.applyPaletteCorner(radius: M.transcriptBlockCorner)
    let glyph = M.iconSide(M.previewChangesGlyph)
    mark.frame = NSRect(
      x: tile.frame.midX - glyph / 2, y: tile.frame.midY - glyph / 2, width: glyph, height: glyph)
    var right = width - inset
    for button in [showButton, undoButton] where !button.isHidden {
      let size = button.intrinsicContentSize
      right -= ceil(size.width)
      button.frame = NSRect(
        x: right, y: ((header - size.height) / 2).rounded(), width: ceil(size.width), height: size.height)
      right -= M.transcriptCardButtonGap / 2
    }
    let x = tile.frame.maxX + M.previewChangesTileGap - M.labelBleed
    let titleHeight = ceil(title.intrinsicContentSize.height)
    let totalsHeight = totals.attributedStringValue.length == 0 ? 0 : ceil(totals.intrinsicContentSize.height)
    let stack = titleHeight + (totalsHeight > 0 ? M.previewChangesTitleGap + totalsHeight : 0)
    let top = ((header - stack) / 2).rounded()
    let room = max(0, right - x - M.previewChangesTileGap)
    title.frame = NSRect(x: x, y: top, width: min(Self.fullWidth(of: title), room), height: titleHeight)
    totals.frame = NSRect(
      x: x, y: top + titleHeight + M.previewChangesTitleGap,
      width: min(Self.fullWidth(of: totals), room), height: totalsHeight)

    let footHeight = changes.hasMore ? M.previewChangesFootHeight : 0
    list.frame = NSRect(x: 0, y: header, width: width, height: max(0, shown - header - footHeight))
    foot.frame = NSRect(x: inset, y: shown - footHeight, width: max(0, width - inset * 2), height: footHeight)
    let edge = M.previewChangesListInset
    var y = edge
    for row in rows {
      row.frame = NSRect(x: edge, y: y, width: max(0, width - edge * 2), height: M.previewChangesRowHeight)
      row.isHidden = y + edge > list.frame.height - 0.5
      y += M.previewChangesRowHeight
      guard let file = row.file, let opening = openings[changes.key(of: file)] else { continue }
      if opening.isGone {
        drop(changes.key(of: file))
        continue
      }
      opening.place(at: y, width: width)
      y += opening.shown
    }
    GlassGrowth.reveal(rows, upTo: list.frame.height, full: y + edge, over: M.previewChangesRowHeight)
  }

  // A label measures a fraction short of what it draws, and a field that short truncates or wraps.
  static func fullWidth(of field: NSTextField) -> CGFloat {
    ceil(max(field.intrinsicContentSize.width, field.attributedStringValue.size().width + 4)) + 1
  }

  private static func restingHeight(for changes: TurnChanges, expanded: Set<String>) -> CGFloat {
    M.previewChangesHeaderHeight + M.previewChangesListInset * 2
      + CGFloat(changes.shown(expanded: expanded).count) * M.previewChangesRowHeight
      + (changes.hasMore ? M.previewChangesFootHeight : 0)
  }

  static func height(for changes: TurnChanges, width: CGFloat, expanded: Set<String>) -> CGFloat {
    changes.shown(expanded: expanded).reduce(restingHeight(for: changes, expanded: expanded)) { total, file in
      let key = changes.key(of: file)
      guard let diff = file.diff, expanded.contains(key) else { return total }
      return total + PaletteDiffOpening.height(
        of: diff, language: file.language,
        showsAll: expanded.contains(PaletteActivityRowView.moreKey(of: key)), width: width)
    }
  }

  static func counts(added: Int, removed: Int, size: CGFloat = AgentPaletteMetrics.typeMeta) -> NSAttributedString {
    let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
    let line = NSMutableParagraphStyle()
    line.lineBreakMode = .byClipping
    let words = NSMutableAttributedString()
    guard added > 0 || removed > 0 else { return words }
    for (said, ink) in [("+\(added)", M.previewDiffAddedInk), ("\u{2212}\(removed)", M.previewDiffRemovedInk)] {
      if words.length > 0 { words.append(NSAttributedString(string: " ", attributes: [.font: font])) }
      words.append(NSAttributedString(string: said, attributes: [.font: font, .foregroundColor: ink]))
    }
    words.addAttribute(.paragraphStyle, value: line, range: NSRange(location: 0, length: words.length))
    return words
  }
}

@MainActor
final class PaletteDiffOpening {
  typealias M = AgentPaletteMetrics

  let clip = DeckFlippedView()
  let diff = PaletteDiffView()
  var isOpen = true
  private var content: (diff: FileDiff, language: String, showsAll: Bool)?
  private let growth: GlassGrowth

  var shown: CGFloat { Self.onPixels(growth.spring.value, in: clip) }
  var isGone: Bool { !isOpen && growth.spring.target == 0 && growth.spring.value == 0 }

  init(host: NSView, moved: @escaping () -> Void) {
    growth = GlassGrowth(host: host, value: 0) { _ in moved() }
    clip.wantsLayer = true
    clip.layer?.masksToBounds = true
    clip.addSubview(diff)
  }

  static func onPixels(_ value: CGFloat, in view: NSView) -> CGFloat {
    let scale = view.window?.backingScaleFactor ?? 2
    return (value * scale).rounded() / scale
  }

  static func height(of diff: FileDiff, language: String, showsAll: Bool, width: CGFloat) -> CGFloat {
    PaletteDiffView.height(for: diff, language: language, showsAll: showsAll, width: width) + M.previewChangesListInset
  }

  func show(_ value: FileDiff, language: String, showsAll: Bool) {
    isOpen = true
    content = (value, language, showsAll)
    diff.show(value, language: language, showsAll: showsAll)
  }

  func height(in width: CGFloat) -> CGFloat {
    guard let content else { return 0 }
    return Self.height(of: content.diff, language: content.language, showsAll: content.showsAll, width: width)
  }

  func move(to height: CGFloat, animated: Bool, resized: Bool) {
    if resized {
      growth.snap(to: height)
    } else if height != growth.spring.target {
      if height > 0, growth.spring.value == 0, MotionPreferences.reduceMotion {
        MotionPreferences.fadeIn(clip, over: Motion.quick)
      }
      growth.move(to: height, animated: animated)
    }
  }

  func settle() { growth.settle() }

  func place(at y: CGFloat, width: CGFloat) {
    clip.frame = NSRect(x: 0, y: y, width: width, height: max(0, shown - M.previewChangesListInset))
    diff.frame = NSRect(x: 0, y: 0, width: width, height: max(0, height(in: width) - M.previewChangesListInset))
  }
}

final class PaletteChangeRowView: NSView {
  typealias M = AgentPaletteMetrics

  var onPress: (() -> Void)?
  var onCommandPress: (() -> Void)?
  var menuProvider: (() -> NSMenu?)?
  private(set) var file: TurnChanges.File?
  var isOpen = false {
    didSet {
      guard isOpen != oldValue else { return }
      chevron.isOpen = isOpen
      applyInk()
    }
  }

  private let face = NSImageView()
  private let path = NSTextField(labelWithString: "")
  private let counts = NSTextField(labelWithString: "")
  private let chevron = PaletteChevronView()
  private var place: (folder: String, name: String) = ("", "")
  private var hoverArea: NSTrackingArea?
  private var isHovered = false
  private var isPressed = false

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    path.isSelectable = false
    path.lineBreakMode = .byTruncatingHead
    counts.isSelectable = false
    face.setAccessibilityElement(false)
    for view in [face, path, counts, chevron] as [NSView] { addSubview(view) }
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ value: TurnChanges.File, place: (folder: String, name: String)) {
    file = value
    self.place = place
    face.image = value.agent.flatMap(AgentId.init(rawValue:)).flatMap { ForkInMenu.face(of: $0, side: M.changesFaceSide) }
    counts.attributedStringValue = PaletteChangeSummaryView.counts(added: value.added, removed: value.removed)
    applyInk()
    setAccessibilityLabel(place.folder + place.name + ", " + counts.stringValue)
    needsLayout = true
  }

  private func applyInk() {
    let font = appFont(size: M.typeSecondary)
    let words = NSMutableAttributedString(string: place.folder, attributes: [
      .font: font, .foregroundColor: PaletteInk.secondary,
    ])
    words.append(NSAttributedString(string: place.name, attributes: [
      .font: font, .foregroundColor: isPressed ? PaletteInk.secondary : PaletteInk.primary,
    ]))
    path.attributedStringValue = words
    chevron.ink = isHovered && !isPressed ? PaletteInk.primary : PaletteInk.tertiary
    chevron.isHidden = file?.diff == nil
    layer?.paint(isHovered ? M.previewChangesRowHoverFill : .clear)
    layer?.applyPaletteCorner(radius: M.previewChangesRowCornerRadius)
    setAccessibilityValue(
      file?.diff == nil ? nil : isOpen ? String(localized: "expanded") : String(localized: "collapsed"))
  }

  override func layout() {
    super.layout()
    let inset = M.previewChangesTileInset - M.previewChangesListInset
    let height = bounds.height
    let lineHeight = ceil(path.intrinsicContentSize.height)
    let y = ((height - lineHeight) / 2).rounded()
    let baseline = y + path.firstBaselineOffsetFromTop
    let countsWidth = counts.attributedStringValue.length == 0 ? 0 : PaletteChangeSummaryView.fullWidth(of: counts)
    counts.frame = NSRect(
      x: bounds.width - inset - countsWidth + M.labelBleed, y: baseline - counts.firstBaselineOffsetFromTop,
      width: countsWidth, height: ceil(counts.intrinsicContentSize.height))
    let side = M.workLineChevronSide
    let right = countsWidth > 0 ? counts.frame.minX - inset : bounds.width - inset
    let whole = PaletteChangeSummaryView.fullWidth(of: path)
    let lead = face.image == nil ? inset : inset + M.changesFaceSide + M.workLineIconGap
    face.frame = NSRect(
      x: inset, y: ((height - M.changesFaceSide) / 2).rounded(), width: M.changesFaceSide, height: M.changesFaceSide)
    let width = min(whole, max(0, right - lead - side - M.workLineChevronGap))
    path.frame = NSRect(x: lead - M.labelBleed, y: y, width: width, height: lineHeight)
    path.toolTip = width < whole ? file?.path : nil
    let caps = baseline - appFont(size: M.typeSecondary).capHeight / 2
    chevron.frame = NSRect(
      x: path.frame.maxX + M.workLineChevronGap, y: (caps - side / 2).rounded(), width: side, height: side)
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

  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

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

extension PaletteChangeRowView: KeyStopping {
  var keyStops: [KeyStop] { [KeyStop(self, menu: menuProvider)] }
}
