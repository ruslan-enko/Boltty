import AppKit

@MainActor
final class AgentHistorySectionHeaderView: NSView {
  typealias M = AgentPaletteMetrics
  private let label = NSTextField(labelWithString: "")
  private let chevron = NSImageView()
  private let folderIcon = NSImageView()
  private let ring = RingView(line: ChatRingFaceView.Build.row.line)
  private let words = NSTextField(labelWithString: "")
  private let count = NSTextField(labelWithString: "")
  private let newChat = PaletteIconButton()
  private let sort = PaletteIconButton()
  private let fill = NSView()
  private var tracking: NSTrackingArea?
  private var hovered = false
  var onToggle: ((String) -> Void)?
  var onToggleAll: ((Bool) -> Void)?
  var onNewChat: ((String) -> Void)?
  var onHover: ((String) -> Void)?
  var onSort: ((AgentHistory.FolderOrder, AgentHistory.ChatOrder) -> Void)?
  var sortOrder: (() -> (AgentHistory.FolderOrder, AgentHistory.ChatOrder))?
  var isCoveredAt: ((NSPoint) -> Bool)?
  var isChosen = false {
    didSet { if isChosen != oldValue { light() } }
  }
  var hoverIsQuiet = false {
    didSet { if hoverIsQuiet != oldValue { light() } }
  }
  var isFolder: Bool { section.isFolder }
  func hoverForTesting() {
    hovered = true
    light()
  }

  let dayID: String
  private var height: NSLayoutConstraint!
  private var section: AgentHistory.Section
  private var lead: ChatRing?

  var title: String { label.stringValue }

  override var isFlipped: Bool { true }

  init(section: AgentHistory.Section, followsRows: Bool = false) {
    dayID = section.id
    self.section = section
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    fill.wantsLayer = true
    fill.isHidden = true
    addSubview(fill)
    label.lineBreakMode = .byTruncatingTail
    addSubview(label)
    addSubview(ring)
    words.font = roundedAppFont(size: M.typeMeta, weight: .semibold).withMonospacedDigits
    words.setAccessibilityElement(false)
    addSubview(words)
    for icon in [chevron, folderIcon] {
      icon.imageScaling = .scaleNone
      icon.setAccessibilityElement(false)
      addSubview(icon)
    }
    folderIcon.image = BolttyIcon.folder.image(size: M.iconSide(M.resultsTitleFontSize))
    count.font = roundedAppFont(size: M.typeMeta).withMonospacedDigits
    count.textColor = PaletteInk.tertiary
    count.setAccessibilityElement(false)
    addSubview(count)
    for (button, icon, action) in [(newChat, BolttyIcon.plus, #selector(startChat)),
                                   (sort, BolttyIcon.sort, #selector(showSortMenu))] {
      button.image = icon.image(size: M.iconSide(M.historyHeaderFontSize))
      button.isBordered = false
      button.imagePosition = .imageOnly
      button.restingTint = PaletteInk.secondary
      button.hoverTint = PaletteInk.primary
      button.hoverBackground = PaletteInk.fill
      button.target = self
      button.action = action
      button.isHidden = true
      addSubview(button)
    }
    newChat.toolTip = String(localized: "history.folder.newChat", defaultValue: "New Chat Here",
                             comment: "The + on a folder's heading in the chat list: a new chat in that folder")
    sort.toolTip = String(localized: "history.sort", defaultValue: "Sort",
                          comment: "The sort button on a folder's heading in the chat list")
    setAccessibilityRole(.staticText)
    height = heightAnchor.constraint(equalToConstant: M.historyHeaderHeight(for: section, followsRows: followsRows))
    height.isActive = true
    show(section)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(_ section: AgentHistory.Section, followsRows: Bool = false) {
    let box = M.historyHeaderHeight(for: section, followsRows: followsRows)
    if height.constant != box { height.constant = box }
    guard section.title != self.section.title || section.count != self.section.count
      || section.collapsed != self.section.collapsed || section.folder != self.section.folder
      || section.lead != self.section.lead else { return }
    self.section = section
    show(section)
  }

  private func show(_ section: AgentHistory.Section) {
    label.stringValue = section.title
    label.font = section.isFolder
      ? roundedAppFont(size: M.resultsTitleFontSize)
      : roundedAppFont(size: M.historyHeaderFontSize, weight: .semibold)
    folderIcon.isHidden = !section.isFolder
    count.stringValue = "\(section.count)"
    let icon: BolttyIcon = section.collapsed ? .chevronRight : .chevronDown
    chevron.image = icon.image(size: M.iconSide(M.historyHeaderFoldGlyph))
    toolTip = section.isFolder ? section.folder.flatMap { $0.isEmpty || $0 == NSHomeDirectory() ? nil : ($0 as NSString).abbreviatingWithTildeInPath } : nil
    lead = section.lead.flatMap { ChatRing.of($0) }
    setAccessibilityLabel([section.title, lead?.words() ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
    ring.show(lead.map {
      RingView.Look(fill: $0.share.map { .share($0) } ?? .beads, ink: RingInk.of($0.tone).arc)
    })
    words.textColor = lead.map { RingInk.of($0.tone).words } ?? PaletteInk.secondary
    tick()
    setAccessibilityValue(section.isFolder
      ? (section.collapsed ? String(localized: "collapsed") : String(localized: "expanded")) : nil)
    light()
    window?.invalidateCursorRects(for: self)
    needsLayout = true
  }

  func tick() {
    let said = lead?.words() ?? ""
    guard words.stringValue != said else { return }
    if words.stringValue.count != said.count { needsLayout = true }
    words.stringValue = said
  }

  private func toggle() { onToggle?(section.id) }

  @objc private func startChat() {
    guard let folder = section.folder, !folder.isEmpty else { return }
    onNewChat?(folder)
  }

  private func folderMenu() -> NSMenu {
    let menu = NSMenu()
    func item(_ title: String, _ action: @escaping () -> Void) {
      let made = ClosureMenuItem(title: title, action: action)
      menu.addItem(made)
    }
    let folder = section.folder ?? ""
    if !folder.isEmpty {
      item(String(localized: "history.folder.newChat", defaultValue: "New Chat Here",
                  comment: "The + on a folder's heading in the chat list: a new chat in that folder")) { [weak self] in
        self?.startChat()
      }
      menu.addItem(.separator())
    }
    item(section.collapsed
      ? String(localized: "history.folder.expand", defaultValue: "Expand", comment: "A folder's menu in the chat list")
      : String(localized: "history.folder.collapse", defaultValue: "Collapse", comment: "A folder's menu in the chat list")
    ) { [weak self] in self?.toggle() }
    item(String(localized: "history.folder.collapseAll", defaultValue: "Collapse All Folders",
                comment: "A folder's menu in the chat list")) { [weak self] in self?.onToggleAll?(true) }
    item(String(localized: "history.folder.expandAll", defaultValue: "Expand All Folders",
                comment: "A folder's menu in the chat list")) { [weak self] in self?.onToggleAll?(false) }
    if !folder.isEmpty {
      menu.addItem(.separator())
      item(String(localized: "Show in Finder")) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)])
      }
      item(String(localized: "Copy Path")) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(folder, forType: .string)
      }
    }
    return menu
  }

  @objc private func showSortMenu() {
    let menu = NSMenu()
    let (folders, chats) = sortOrder?() ?? (.mostChats, .recent)
    menu.addItem(.sectionHeader(title: String(
      localized: "history.sort.folders", defaultValue: "Sort Folders By", comment: "A heading in the chat list's sort menu")))
    for order in AgentHistory.FolderOrder.allCases {
      let item = ClosureMenuItem(title: Self.title(of: order)) { [weak self] in self?.onSort?(order, chats) }
      item.state = order == folders ? .on : .off
      menu.addItem(item)
    }
    menu.addItem(.separator())
    menu.addItem(.sectionHeader(title: String(
      localized: "history.sort.chats", defaultValue: "Sort Chats By", comment: "A heading in the chat list's sort menu")))
    for order in AgentHistory.ChatOrder.allCases {
      let item = ClosureMenuItem(title: Self.title(of: order)) { [weak self] in self?.onSort?(folders, order) }
      item.state = order == chats ? .on : .off
      menu.addItem(item)
    }
    menu.popUp(positioning: nil, at: NSPoint(x: sort.frame.minX, y: sort.frame.maxY + 4), in: self)
  }

  private static func title(of order: AgentHistory.FolderOrder) -> String {
    switch order {
    case .mostChats: String(localized: "history.sort.mostChats", defaultValue: "Most Chats", comment: "Sort menu: folders with the most chats first")
    case .name: String(localized: "history.sort.name", defaultValue: "Name", comment: "Sort menu: by name")
    case .recent: String(localized: "history.sort.recent", defaultValue: "Latest Activity", comment: "Sort menu: the newest first")
    }
  }

  private static func title(of order: AgentHistory.ChatOrder) -> String {
    switch order {
    case .recent: String(localized: "history.sort.recent", defaultValue: "Latest Activity", comment: "Sort menu: the newest first")
    case .name: String(localized: "history.sort.name", defaultValue: "Name", comment: "Sort menu: by name")
    }
  }

  override func layout() {
    super.layout()
    if section.isFolder { return layoutFolder() }
    let leading = M.historyHeaderLeading
    let lineHeight = ceil(label.intrinsicContentSize.height)
    let lineTop = (bounds.height - M.historyHeaderBottomInset - (label.font?.ascender ?? lineHeight)).rounded()
    label.frame = NSRect(x: leading, y: lineTop, width: max(0, bounds.width - 2 * leading), height: lineHeight)
  }

  private func layoutFolder() {
    let pill = NSRect(x: M.resultsRowHorizontalInset, y: bounds.height - M.resultsRowHeight,
                      width: max(0, bounds.width - 2 * M.resultsRowHorizontalInset), height: M.resultsRowHeight)
    fill.frame = pill
    fill.layer?.applyPaletteCorner(radius: M.resultsRowCornerRadius)
    let mid = pill.midY
    let faceCenter = pill.minX + M.resultsRowFaceInset + M.resultsMascotSize / 2
    if let side = folderIcon.image?.size.width {
      folderIcon.frame = NSRect(x: (faceCenter - side / 2).rounded(), y: (mid - side / 2).rounded(), width: side, height: side)
    }
    let ringSide = ChatRingFaceView.Build.row.ring
    ring.frame = NSRect(x: faceCenter - ringSide / 2, y: mid - ringSide / 2, width: ringSide, height: ringSide)
    let side = M.historyHeaderButtonSide
    var right = pill.maxX - (faceCenter - pill.minX) + side / 2
    for button in [sort, newChat] {
      button.frame = NSRect(x: right - side, y: (mid - side / 2).rounded(), width: side, height: side)
      button.cornerRadius = side / 2
      right -= side + 2
    }
    if !words.isHidden {
      let width = PaletteChangeSummaryView.fullWidth(of: words)
      let height = ceil(words.intrinsicContentSize.height)
      words.frame = words.frame(forAlignmentRect: NSRect(
        x: pill.maxX - M.historyRowWordsTrailing - width, y: (mid - height / 2).rounded(), width: width, height: height))
      right = words.frame.minX
    }
    let x = pill.minX + M.resultsRowFacedTextLeading
    let lineHeight = ceil(label.intrinsicContentSize.height)
    let lineTop = (mid - lineHeight / 2).rounded()
    let gap = M.historyHeaderIconGap
    let countWidth = count.isHidden ? 0 : PaletteChangeSummaryView.fullWidth(of: count)
    let chevronSide = chevron.image?.size.width ?? 0
    let tail = (countWidth > 0 ? gap + countWidth : 0) + (chevron.isHidden ? 0 : gap + chevronSide)
    let labelWidth = max(0, min(PaletteChangeSummaryView.fullWidth(of: label), right - gap - x - tail))
    label.frame = label.frame(forAlignmentRect: NSRect(x: x, y: lineTop, width: labelWidth, height: lineHeight))
    var after = label.frame.maxX + gap
    let baseline = label.frame.minY + label.firstBaselineOffsetFromTop
    if countWidth > 0 {
      let countHeight = ceil(count.intrinsicContentSize.height)
      let countTop = (baseline - count.firstBaselineOffsetFromTop).rounded()
      count.frame = NSRect(x: after, y: countTop, width: countWidth, height: countHeight)
      after = count.frame.maxX + gap
    }
    let font = label.font ?? roundedAppFont(size: M.resultsTitleFontSize)
    let capsMiddle = baseline - font.capHeight / 2
    chevron.frame = NSRect(x: after, y: (capsMiddle - chevronSide / 2).rounded(), width: chevronSide, height: chevronSide)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking { removeTrackingArea(tracking) }
    let area = NSTrackingArea(
      rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
    addTrackingArea(area)
    tracking = area
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard window == nil, hovered else { return }
    hovered = false
    light()
  }

  override func viewDidHide() {
    super.viewDidHide()
    guard hovered else { return }
    hovered = false
    light()
  }

  func syncHover(pointerInWindow point: NSPoint?) {
    let inside = point.map { point in
      !isHiddenOrHasHiddenAncestor && fill.frame.intersection(visibleRect).contains(convert(point, from: nil))
    } ?? false
    guard inside != hovered else { return }
    hovered = inside
    light()
  }

  override func mouseEntered(with event: NSEvent) { pointerMoved(event) }
  override func mouseMoved(with event: NSEvent) { pointerMoved(event) }

  private func pointerMoved(_ event: NSEvent) {
    let inside = section.isFolder && isCoveredAt?(event.locationInWindow) != true
      && fill.frame.contains(convert(event.locationInWindow, from: nil))
    if inside != hovered {
      hovered = inside
      light()
    }
    if inside { onHover?(section.id) }
  }

  override func mouseExited(with event: NSEvent) {
    hovered = false
    light()
  }

  private func light() {
    let pointed = hovered && !hoverIsQuiet
    let lit = (pointed || isChosen) && section.isFolder
    label.textColor = section.isFolder ? (lit ? PaletteInk.primary : M.historyRowRestingInk) : M.historyHeaderTextColor
    folderIcon.contentTintColor = section.isFolder ? PaletteInk.secondary : M.historyHeaderTextColor
    chevron.contentTintColor = PaletteInk.tertiary
    chevron.isHidden = !lit
    count.isHidden = !section.isFolder || !(lit || section.collapsed)
    fill.isHidden = !lit
    fill.layer?.paint(isChosen ? M.historyRowSelectedFill : M.historyRowHoverFill)
    needsLayout = true
    let folder = section.folder ?? ""
    newChat.isHidden = !lit || folder.isEmpty
    sort.isHidden = !lit
    words.isHidden = lit || lead == nil
  }

  override func mouseDown(with event: NSEvent) {}

  override func mouseUp(with event: NSEvent) {
    guard section.isFolder, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
    if event.modifierFlags.contains(.option) {
      onToggleAll?(!section.collapsed)
    } else {
      toggle()
    }
  }

  override func rightMouseDown(with event: NSEvent) {
    guard section.isFolder else { return super.rightMouseDown(with: event) }
    NSMenu.popUpContextMenu(folderMenu(), with: event, for: self)
  }

  override func resetCursorRects() {
    if section.isFolder { addCursorRect(bounds, cursor: .pointingHand) }
  }
}

private final class ClosureMenuItem: NSMenuItem {
  private let run: () -> Void

  init(title: String, action: @escaping () -> Void) {
    run = action
    super.init(title: title, action: #selector(fire), keyEquivalent: "")
    target = self
  }

  @available(*, unavailable)
  required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func fire() { run() }
}

@MainActor
enum AgentHistoryFaces {
  static var stills: [(agent: AgentId, side: CGFloat)] {
    [ChatRingFaceView.Build.row, .now, .card].flatMap { build in
      AgentHistory.tabOrder.map { ($0, build.restingFace) }
    }
  }

  static var scale: CGFloat { NSScreen.main?.backingScaleFactor ?? 2 }

  static func warm(from index: Int = 0) {
    let stills = stills
    guard stills.indices.contains(index) else { return }
    let still = stills[index]
    _ = MascotSnapshotCache.image(MascotLook.face(for: still.agent), size: still.side, scale: scale)
    DispatchQueue.main.async {
      MainActor.assumeIsolated { warm(from: index + 1) }
    }
  }
}

@MainActor
final class HistoryPageBadge: NSView {
  private let label = NSTextField(labelWithString: "")

  var count = 0 {
    didSet { applyMark() }
  }
  var urgency: NowFeed.Urgency? {
    didSet { applyMark() }
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    setAccessibilityElement(false)
    label.font = roundedAppFont(size: AgentPaletteMetrics.historyTabBadgeFontSize, weight: .semibold)
    label.textColor = BolttyBrand.onAccent
    label.alignment = .center
    addSubview(label)
    applyMark()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var allowsVibrancy: Bool { false }
  override var isFlipped: Bool { true }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override var fittingSize: NSSize {
    let height = AgentPaletteMetrics.historyTabBadgeHeight
    let text = ceil(label.attributedStringValue.size().width)
    let width = max(height, text + 2 * AgentPaletteMetrics.historyTabBadgePadding)
    return NSSize(width: (width * 2).rounded() / 2, height: height)
  }

  private func applyMark() {
    label.stringValue = count > 99 ? "99+" : count.formatted()
    let fill = switch urgency {
    case .failed: ColorScale.red.color(400)
    case .done: ColorScale.green.color(300)
    case .waits, .works, nil: ColorScale.orange.color(400)
    }
    layer?.paint(fill)
    needsLayout = true
  }

  override func layout() {
    super.layout()
    layer?.cornerRadius = bounds.height / 2
    let height = ceil(label.attributedStringValue.size().height)
    let frame = NSRect(
      x: 0, y: ((bounds.height - height) / 2).rounded(), width: bounds.width, height: height)
    if label.frame != frame { label.frame = frame }
  }
}
