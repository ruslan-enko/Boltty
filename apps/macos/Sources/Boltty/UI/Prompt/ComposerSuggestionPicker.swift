import AppKit

struct ComposerSuggestion: Equatable {
  let icon: BolttyIcon
  let title: String
  let detail: String
  var detailKind = DetailKind.place
  var section: String?
  var face: AgentId?
  var image: NSImage?
  var keys: String?
  var isEnabled = true
  var opensPage = false

  enum DetailKind {
    case place
    case note
    case leadingNote
  }
}

@MainActor
final class ComposerSuggestionPicker<Item> {
  typealias Search = (_ query: String, _ deliver: @escaping @MainActor ([Item]) -> Void) -> Void

  var onPick: ((Item, NSRange) -> Void)?
  var onOpenChange: (() -> Void)?
  var shellFrame: (() -> NSRect)?
  var listFrame: ((CGFloat) -> NSRect?)?
  var listWidth: (() -> CGFloat?)?
  var previewFile: ((Item) -> URL?)?

  private let findToken: (String, Int) -> ComposerToken?
  private let suggestion: (Item) -> ComposerSuggestion
  private let accessibilityLabel: String
  private weak var host: NSView?
  private weak var field: PromptTextView?
  private var list: ComposerSuggestionList? {
    didSet { if (oldValue == nil) != (list == nil) { onOpenChange?() } }
  }
  private var items: [Item] = []
  private var token: ComposerToken?
  private var context: String?
  private var search: Search?
  private var dismissedAt: Int?
  private var debounce: Timer?
  private var generation = 0
  private var preview: MentionPreview?
  private var previewWait: Timer?

  init(
    host: NSView, field: PromptTextView, label: String,
    token: @escaping (String, Int) -> ComposerToken?,
    suggestion: @escaping (Item) -> ComposerSuggestion
  ) {
    self.host = host
    self.field = field
    self.accessibilityLabel = label
    self.findToken = token
    self.suggestion = suggestion
  }

  var isOpen: Bool { list != nil }

  func update(allowed: Bool, context: String, search: @escaping Search) {
    guard allowed, let field, field.selectedRange().length == 0,
          let found = findToken(field.string, field.selectedRange().location)
    else {
      if allowed { dismissedAt = nil }
      close()
      return
    }
    if let dismissedAt {
      if dismissedAt == found.range.location { return }
      self.dismissedAt = nil
    }
    let changed = found != token || context != self.context
    token = found
    self.context = context
    self.search = search
    guard changed else { return }
    debounce?.invalidate()
    let delay = list == nil ? 0 : 0.08
    debounce = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.runSearch() }
    }
  }

  private func runSearch() {
    guard let token, let search else { return }
    generation += 1
    let current = generation
    search(token.query) { [weak self] found in
      guard let self, self.generation == current, self.token != nil else { return }
      self.show(found)
    }
  }

  func handle(_ selector: Selector) -> Bool {
    guard let list else { return false }
    switch selector {
    case #selector(NSResponder.moveDown(_:)):
      list.move(by: 1)
    case #selector(NSResponder.moveUp(_:)):
      list.move(by: -1)
    case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
      guard list.chosenIsEnabled else { NSSound.beep(); return true }
      pick(list.chosenIndex)
    case #selector(NSResponder.cancelOperation(_:)):
      dismissedAt = token?.range.location
      close()
    default:
      return false
    }
    return true
  }

  func close() {
    debounce?.invalidate()
    debounce = nil
    generation += 1
    token = nil
    context = nil
    list?.removeFromSuperview()
    list = nil
    items = []
    hidePreview()
  }

  func reset() {
    dismissedAt = nil
    close()
  }

  private func pick(_ index: Int) {
    guard let token, items.indices.contains(index) else { return }
    let item = items[index]
    close()
    onPick?(item, token.range)
  }

  private func show(_ found: [Item]) {
    guard let host, let field, let token else { return }
    if found.isEmpty {
      list?.removeFromSuperview()
      list = nil
      items = []
      hidePreview()
      return
    }
    let view = list ?? ComposerSuggestionList(label: accessibilityLabel)
    view.onPick = { [weak self] in self?.pick($0) }
    view.onChosen = { [weak self] in self?.chosenChanged() }
    let keep = list.map { _ in view.chosenTitle } ?? nil
    view.listWidth = listWidth?() ?? AgentPaletteMetrics.mentionWidth
    items = found
    view.show(found.map(suggestion), keeping: token.query.isEmpty ? nil : keep)
    if view.superview !== host {
      host.addSubview(view, positioned: .above, relativeTo: nil)
    }
    list = view
    if let placed = listFrame?(view.fittingSize.height) {
      view.frame = placed.integral
    } else {
      view.frame = frame(for: view.fittingSize, in: host, field: field, at: token.range.location)
    }
    view.layoutSubtreeIfNeeded()
    chosenChanged()
  }

  private func chosenChanged() {
    guard let list, items.indices.contains(list.chosenIndex),
          let file = previewFile?(items[list.chosenIndex])
    else { return hidePreview() }
    if let preview {
      preview.show(file)
      place(preview, animated: true)
      return
    }
    previewWait?.invalidate()
    previewWait = Timer.scheduledTimer(withTimeInterval: AgentPaletteMetrics.mentionPreviewDelay, repeats: false) {
      [weak self] _ in
      MainActor.assumeIsolated { self?.showPreview() }
    }
  }

  private func showPreview() {
    guard let host, let list, items.indices.contains(list.chosenIndex),
          let file = previewFile?(items[list.chosenIndex])
    else { return }
    let view = MentionPreview(frame: .zero)
    view.show(file)
    view.frame.size = view.preferredSize
    host.addSubview(view, positioned: .above, relativeTo: list)
    preview = view
    place(view, animated: false)
    MotionPreferences.popIn(view)
  }

  private func hidePreview() {
    previewWait?.invalidate()
    previewWait = nil
    guard let preview else { return }
    self.preview = nil
    guard preview.window?.isVisible == true, !MotionPreferences.reduceMotion else {
      preview.removeFromSuperview()
      return
    }
    NSAnimationContext.runAnimationGroup(
      { context in
        context.duration = Motion.quick
        preview.animator().alphaValue = 0
      },
      completionHandler: { [weak preview] in
        MainActor.assumeIsolated { preview?.removeFromSuperview() }
      })
  }

  private func place(_ preview: MentionPreview, animated: Bool) {
    guard let host, let list, let row = list.rowFrame(list.chosenIndex) else { return }
    let size = preview.preferredSize
    let rowInHost = host.convert(row, from: list)
    let listInHost = list.frame
    let gap = AgentPaletteMetrics.mentionPreviewGap
    let room = PaletteHelpPresenter.room(in: host)
    let inset = AgentPaletteMetrics.mentionInset
    let x = min(listInHost.maxX - inset - size.width, room.maxX - size.width - gap)
    var y = rowInHost.midY - size.height / 2
    let floor = listInHost.minY + inset
    let ceiling = listInHost.maxY - inset
    if size.height <= ceiling - floor {
      y = min(max(y, floor), ceiling - size.height)
    } else {
      y = min(max(y, room.minY + gap), room.maxY - gap - size.height)
    }
    let frame = NSRect(x: x, y: y, width: size.width, height: size.height).integral
    guard animated, preview.frame != frame, !MotionPreferences.reduceMotion else {
      preview.frame = frame
      return
    }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Motion.quick
      context.timingFunction = Motion.standardCurve
      preview.animator().frame = frame
    }
  }

  private func frame(for size: NSSize, in host: NSView, field: PromptTextView, at location: Int) -> NSRect {
    let room = PaletteHelpPresenter.room(in: host)
    var anchor = field.caretBarRect ?? field.bounds
    if let layout = field.layoutManager, let container = field.textContainer,
       location < (field.string as NSString).length {
      let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: location, length: 1),
                                     actualCharacterRange: nil)
      anchor.origin.x = layout.boundingRect(forGlyphRange: glyphs, in: container).minX
        + field.textContainerOrigin.x
    }
    let line = host.convert(anchor, from: field)
    let shell = shellFrame?() ?? line
    let gap = AgentPaletteMetrics.mentionGap
    let flipped = host.isFlipped
    let roomAbove = flipped ? line.minY - room.minY : room.maxY - line.maxY
    let staysInShell = flipped
      ? line.minY - gap - size.height >= shell.minY
      : line.maxY + gap + size.height <= shell.maxY
    let y: CGFloat
    if roomAbove >= size.height + gap * 2, staysInShell {
      y = flipped ? line.minY - gap - size.height : line.maxY + gap
    } else {
      y = flipped ? shell.maxY + gap : shell.minY - gap - size.height
    }
    let x = min(max(line.minX - AgentPaletteMetrics.mentionInset - AgentPaletteMetrics.mentionRowPadding,
                    room.minX + gap),
                max(room.minX + gap, room.maxX - size.width - gap))
    return NSRect(x: x, y: y, width: size.width, height: size.height).integral
  }
}

final class ComposerSuggestionList: NSView {
  var onPick: ((Int) -> Void)?
  var onChosen: (() -> Void)?
  private var rows: [ComposerSuggestionRowView] = []
  private var headers: [NSTextField] = []
  private var layoutItems: [(view: NSView, y: CGFloat, height: CGFloat)] = []
  private var titles: [String] = []
  private var enabled: [Bool] = []
  private let content = FlippedRowsView()
  private let rowsClip = FlippedRowsView()
  private var offset: CGFloat = 0
  private var contentHeight: CGFloat = 0
  private(set) var chosenIndex = 0
  var listWidth = AgentPaletteMetrics.mentionWidth
  var footer: NSView? {
    didSet {
      oldValue?.removeFromSuperview()
      if let footer { content.addSubview(footer) }
      content.needsLayout = true
    }
  }
  private var footerHeight: CGFloat { footer == nil ? 0 : AgentPaletteMetrics.actionSearchHeight }

  var isEmpty: Bool { rows.isEmpty }

  var chosenTitle: String? { titles.indices.contains(chosenIndex) ? titles[chosenIndex] : nil }
  var chosenIsEnabled: Bool { enabled.indices.contains(chosenIndex) && enabled[chosenIndex] }

  init(label: String) {
    super.init(frame: .zero)
    let glass = PaletteGlassHost(
      content: content, cornerRadius: AgentPaletteMetrics.mentionCornerRadius,
      style: .bolttyAIPrompt)
    addSubview(glass)
    NSLayoutConstraint.activate([
      glass.leadingAnchor.constraint(equalTo: leadingAnchor),
      glass.trailingAnchor.constraint(equalTo: trailingAnchor),
      glass.topAnchor.constraint(equalTo: topAnchor),
      glass.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    content.clipsToBounds = true
    rowsClip.clipsToBounds = true
    rowsClip.wantsLayer = true
    content.addSubview(rowsClip)
    content.onLayout = { [weak self] in self?.placeRows() }
    setAccessibilityRole(.list)
    setAccessibilityLabel(label)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var isFlipped: Bool { true }

  override var fittingSize: NSSize {
    let inset = AgentPaletteMetrics.mentionInset
    let tallest = AgentPaletteMetrics.mentionRowHeight * AgentPaletteMetrics.mentionVisibleRows
    return NSSize(width: listWidth, height: min(contentHeight, tallest) + inset * 2 + footerHeight)
  }

  func show(_ suggestions: [ComposerSuggestion], keeping title: String?) {
    titles = suggestions.map(\.title)
    enabled = suggestions.map(\.isEnabled)
    rows.forEach { $0.removeFromSuperview() }
    headers.forEach { $0.removeFromSuperview() }
    headers = []
    layoutItems = []
    let sectioned = Set(suggestions.compactMap(\.section)).count > 1
      || suggestions.contains { $0.section != nil && $0.keys != nil }
    var y: CGFloat = 0
    var lastSection: String?
    rows = suggestions.enumerated().map { index, suggestion in
      if sectioned, let section = suggestion.section, section != lastSection {
        let header = NSTextField(labelWithString: section)
        header.font = roundedAppFont(size: AgentPaletteMetrics.typeFootnote, weight: .medium)
        header.textColor = PaletteInk.secondary
        header.isSelectable = false
        header.setAccessibilityRole(.staticText)
        rowsClip.addSubview(header)
        headers.append(header)
        if index > 0 { y += AgentPaletteMetrics.mentionSectionGap }
        layoutItems.append((header, y, AgentPaletteMetrics.mentionHeaderHeight))
        y += AgentPaletteMetrics.mentionHeaderHeight
      }
      lastSection = suggestion.section
      let row = ComposerSuggestionRowView(suggestion)
      row.onHover = { [weak self] in self?.pointerCame(to: index) }
      row.onClick = { [weak self] in
        guard let self, self.enabled[index] else { return NSSound.beep() }
        self.onPick?(index)
      }
      rowsClip.addSubview(row)
      layoutItems.append((row, y, AgentPaletteMetrics.mentionRowHeight))
      y += AgentPaletteMetrics.mentionRowHeight
      return row
    }
    contentHeight = y
    offset = 0
    stillPointer = pointer()
    choose(title.flatMap(titles.firstIndex(of:)) ?? firstEnabled(from: 0, step: 1), reveal: true)
    content.needsLayout = true
  }

  private func firstEnabled(from start: Int, step: Int) -> Int {
    guard !rows.isEmpty else { return 0 }
    var index = start
    for _ in rows.indices {
      if enabled[(index + rows.count) % rows.count] { return (index + rows.count) % rows.count }
      index += step
    }
    return start
  }

  var pointer: () -> NSPoint = { NSEvent.mouseLocation }
  private var stillPointer: NSPoint?

  private func pointerCame(to index: Int) {
    let now = pointer()
    if let still = stillPointer, hypot(now.x - still.x, now.y - still.y) < AgentPaletteMetrics.pointerStillness { return }
    stillPointer = nil
    choose(index, reveal: false)
  }

  func move(by step: Int) {
    guard !rows.isEmpty else { return }
    stillPointer = pointer()
    choose(firstEnabled(from: (chosenIndex + step + rows.count) % rows.count, step: step), reveal: true)
  }

  private func choose(_ index: Int, reveal: Bool) {
    chosenIndex = index
    for (offset, row) in rows.enumerated() { row.isChosen = offset == index }
    defer { onChosen?() }
    guard reveal, rows.indices.contains(index),
          let item = layoutItems.first(where: { $0.view === rows[index] }) else { return }
    let visible = content.bounds.height - footerHeight
    guard visible > 0 else { return }
    let fade = AgentPaletteMetrics.mentionEdgeFade
    var top = item.y
    if let header = layoutItems.firstIndex(where: { $0.view === rows[index] }), header > 0,
       layoutItems[header - 1].view is NSTextField {
      top = layoutItems[header - 1].y
    }
    let room = visible - AgentPaletteMetrics.mentionInset * 2
    if top < offset + AgentPaletteMetrics.mentionInset {
      offset = max(0, top - fade)
    } else if item.y + item.height > offset + room - fade {
      offset = min(max(0, contentHeight - room), item.y + item.height - room + fade)
    }
    placeRows()
  }

  override func scrollWheel(with event: NSEvent) {
    let visible = content.bounds.height - footerHeight - AgentPaletteMetrics.mentionInset * 2
    guard contentHeight > visible else { return }
    offset = min(contentHeight - visible, max(0, offset - event.scrollingDeltaY))
    placeRows()
    onChosen?()
  }

  func rowFrame(_ index: Int) -> NSRect? {
    guard rows.indices.contains(index) else { return nil }
    let row = rows[index]
    let frame = convert(row.bounds, from: row)
    return frame.intersects(bounds) ? frame : nil
  }

  private let edges = CAGradientLayer()

  private func fadeEdges() {
    let height = rowsClip.bounds.height, inset = AgentPaletteMetrics.mentionInset, fade = AgentPaletteMetrics.mentionEdgeFade
    let isCut = (top: offset > 0.5, foot: contentHeight - offset > height - inset * 2 + 0.5)
    guard height > fade * 2, isCut.top || isCut.foot else {
      rowsClip.layer?.mask = nil
      return
    }
    var stops: [(y: CGFloat, alpha: CGFloat)] = isCut.top ? ScrollEdgeFade.ramp(from: 0, to: fade, alpha: 0, 1) : [(0, 1)]
    stops += isCut.foot ? ScrollEdgeFade.ramp(from: height - fade, to: height, alpha: 1, 0) : [(height, 1)]
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let flipped = rowsClip.layer?.contentsAreFlipped() ?? true
    edges.startPoint = CGPoint(x: 0.5, y: flipped ? 0 : 1)
    edges.endPoint = CGPoint(x: 0.5, y: flipped ? 1 : 0)
    edges.frame = rowsClip.bounds
    edges.colors = stops.map { NSColor.black.withAlphaComponent($0.alpha).cgColor }
    edges.locations = stops.map { NSNumber(value: Double(min(1, max(0, $0.y / height)))) }
    rowsClip.layer?.mask = edges
    CATransaction.commit()
  }

  private func placeRows() {
    let inset = AgentPaletteMetrics.mentionInset
    let rowsBottom = content.bounds.height - footerHeight
    rowsClip.frame = NSRect(x: 0, y: 0, width: content.bounds.width, height: rowsBottom)
    if let footer {
      footer.frame = NSRect(
        x: inset + AgentPaletteMetrics.mentionRowPadding, y: rowsBottom,
        width: content.bounds.width - (inset + AgentPaletteMetrics.mentionRowPadding) * 2, height: footerHeight)
    }
    fadeEdges()
    for item in layoutItems {
      if item.view is NSTextField {
        item.view.frame = NSRect(
          x: inset + AgentPaletteMetrics.mentionRowPadding, y: inset + item.y - offset + AgentPaletteMetrics.mentionHeaderInk,
          width: rowsClip.bounds.width - inset * 2 - AgentPaletteMetrics.mentionRowPadding * 2,
          height: item.height - AgentPaletteMetrics.mentionHeaderInk)
      } else {
        item.view.frame = NSRect(x: inset, y: inset + item.y - offset,
                                 width: rowsClip.bounds.width - inset * 2, height: item.height)
      }
    }
  }
}

private final class FlippedRowsView: NSView {
  var onLayout: (() -> Void)?
  override var isFlipped: Bool { true }
  override func layout() {
    super.layout()
    onLayout?()
  }
}

final class ComposerSuggestionRowView: NSView {
  var onHover: (() -> Void)?
  var onClick: (() -> Void)?
  var isChosen = false {
    didSet {
      guard isChosen != oldValue else { return }
      layer?.paint(isChosen && isEnabled ? PaletteInk.selectedFill : nil)
      setAccessibilitySelected(isChosen)
    }
  }

  private let icon = NSImageView()
  private let name = NSTextField(labelWithString: "")
  private let place = NSTextField(labelWithString: "")
  private let keys = NSStackView()
  private let chevron = NSImageView()
  private var hoverArea: NSTrackingArea?

  private let detailKind: ComposerSuggestion.DetailKind
  private let detail: String
  private let isEnabled: Bool

  init(_ suggestion: ComposerSuggestion) {
    detailKind = suggestion.detailKind
    detail = suggestion.detail
    isEnabled = suggestion.isEnabled
    super.init(frame: .zero)
    wantsLayer = true
    let font = roundedAppFont(size: AgentPaletteMetrics.typeMeta)
    if let agent = suggestion.face, let face = ForkInMenu.face(of: agent) {
      icon.image = face
    } else if let image = suggestion.image {
      icon.image = image
      icon.contentTintColor = suggestion.isEnabled ? PaletteInk.primary : PaletteInk.tertiary
    } else {
      icon.image = suggestion.icon.image(size: AgentPaletteMetrics.mentionIconSide)
      icon.contentTintColor = suggestion.isEnabled ? PaletteInk.primary : PaletteInk.tertiary
    }
    name.stringValue = suggestion.title
    name.font = font
    name.textColor = suggestion.isEnabled ? PaletteInk.primary : PaletteInk.tertiary
    name.lineBreakMode = .byTruncatingMiddle
    name.isSelectable = false
    place.stringValue = suggestion.detail
    place.font = font
    place.textColor = suggestion.isEnabled ? PaletteInk.secondary : PaletteInk.tertiary
    place.lineBreakMode = suggestion.detailKind == .place ? .byTruncatingHead : .byTruncatingTail
    place.isSelectable = false
    place.alignment = suggestion.detailKind == .leadingNote ? .left : .right
    for view in [icon, name, place] as [NSView] { addSubview(view) }
    if let chord = suggestion.keys, !chord.isEmpty {
      keys.orientation = .horizontal
      keys.spacing = AgentPaletteMetrics.mentionKeycapSpacing
      keys.setViews(PaletteHelpPresenter.keys(of: chord).map { PaletteKeycapView(key: $0) }, in: .leading)
      addSubview(keys)
    }
    if suggestion.opensPage {
      chevron.image = BolttyIcon.chevronRight.image(size: AgentPaletteMetrics.mentionChevronSide)
      chevron.contentTintColor = PaletteInk.secondary
      addSubview(chevron)
    }
    setAccessibilityElement(true)
    setAccessibilityRole(.row)
    setAccessibilityEnabled(suggestion.isEnabled)
    setAccessibilityLabel([suggestion.title, suggestion.detail].filter { !$0.isEmpty }.joined(separator: ", "))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var isFlipped: Bool { true }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    needsLayout = true
  }

  override func layout() {
    super.layout()
    layer?.applyPaletteCorner(radius: AgentPaletteMetrics.mentionRowCornerRadius)
    let padding = AgentPaletteMetrics.mentionRowPadding
    let side = AgentPaletteMetrics.mentionIconSide
    icon.frame = NSRect(x: padding, y: (bounds.height - side) / 2, width: side, height: side)
    let textHeight = ceil(name.intrinsicContentSize.height)
    let textY = ((bounds.height - textHeight) / 2).rounded()
    let nameX = icon.frame.maxX + AgentPaletteMetrics.mentionIconGap
    var trailing = bounds.width - padding
    if chevron.superview != nil {
      let c = AgentPaletteMetrics.mentionChevronSide
      chevron.frame = NSRect(x: trailing - c, y: ((bounds.height - c) / 2).rounded(), width: c, height: c)
      trailing = chevron.frame.minX - AgentPaletteMetrics.mentionPlaceGap
    }
    if keys.superview != nil {
      let size = keys.fittingSize
      keys.frame = NSRect(x: trailing - size.width, y: ((bounds.height - size.height) / 2).rounded(),
                          width: size.width, height: size.height)
      trailing = keys.frame.minX - AgentPaletteMetrics.mentionPlaceGap
    }
    let available = trailing - nameX
    let gap = AgentPaletteMetrics.mentionPlaceGap
    let room = max(0, available - Self.width(of: name) - gap)
    if detailKind == .leadingNote {
      let nameWidth = min(Self.width(of: name), available)
      name.frame = NSRect(x: nameX, y: textY, width: nameWidth, height: textHeight)
      place.frame = NSRect(x: name.frame.maxX + gap, y: textY, width: room, height: textHeight)
      return
    }
    if detailKind == .place {
      place.stringValue = SuggestionPlace.folders(of: detail, fitting: room) { [place] words in
        Self.width(of: words, font: place.font)
      }
    }
    let placeWidth = place.stringValue.isEmpty ? 0 : min(Self.width(of: place), room)
    let nameWidth = placeWidth > 0 ? available - placeWidth - gap : available
    name.frame = NSRect(x: nameX, y: textY, width: nameWidth, height: textHeight)
    place.frame = NSRect(x: trailing - placeWidth, y: textY, width: placeWidth, height: textHeight)
  }

  /// The words at their font, and the cell's own padding either side:
  /// `intrinsicContentSize` came short and cut every name in its middle.
  private static func width(of label: NSTextField) -> CGFloat {
    width(of: label.stringValue, font: label.font)
  }

  private static func width(of words: String, font: NSFont?) -> CGFloat {
    ceil((words as NSString).size(withAttributes: [.font: font as Any]).width) + 6
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverArea { removeTrackingArea(hoverArea) }
    let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                              owner: self)
    addTrackingArea(area)
    hoverArea = area
  }

  override func mouseMoved(with event: NSEvent) { onHover?() }
  override func mouseEntered(with event: NSEvent) { onHover?() }
  override func mouseDown(with event: NSEvent) {}
  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

  override func mouseUp(with event: NSEvent) {
    guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
    onClick?()
  }
}

enum SuggestionPlace {
  static func folders(of path: String, fitting room: CGFloat, width: (String) -> CGFloat) -> String {
    guard !path.isEmpty, width(path) > room else { return path }
    var parts = path.split(separator: "/").map(String.init)
    while parts.count > 1 {
      parts.removeFirst()
      let shorter = "…/" + parts.joined(separator: "/")
      if width(shorter) <= room { return shorter }
    }
    if let last = parts.last, width(last) <= room { return last }
    return ""
  }
}
