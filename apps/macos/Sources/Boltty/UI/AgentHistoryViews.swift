import AppKit

@MainActor
final class AgentHistorySectionHeaderView: NSView {
  typealias M = AgentPaletteMetrics
  private let label = NSTextField(labelWithString: "")
  private let chevron = NSImageView()
  private let folderIcon = NSImageView()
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
      || section.collapsed != self.section.collapsed || section.folder != self.section.folder else { return }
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
    setAccessibilityLabel(section.title)
    setAccessibilityValue(section.isFolder
      ? (section.collapsed ? String(localized: "collapsed") : String(localized: "expanded")) : nil)
    light()
    window?.invalidateCursorRects(for: self)
    needsLayout = true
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
    let side = M.historyHeaderButtonSide
    var right = pill.maxX - (faceCenter - pill.minX) + side / 2
    for button in [sort, newChat] {
      button.frame = NSRect(x: right - side, y: (mid - side / 2).rounded(), width: side, height: side)
      button.cornerRadius = side / 2
      right -= side + 2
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
    fill.layer?.backgroundColor = (isChosen ? M.historyRowSelectedFill : M.historyRowHoverFill).cgColor
    needsLayout = true
    let folder = section.folder ?? ""
    newChat.isHidden = !lit || folder.isEmpty
    sort.isHidden = !lit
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
    let sides = [AgentPaletteMetrics.historyTabMascotSize]
      + AgentHistoryTabView.clusterFaceSides
      + [AgentPaletteMetrics.resultsMascotSize]
    return AgentHistory.tabOrder.flatMap { agent in sides.map { (agent, $0) } }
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
final class AgentHistoryTabView: NSView {
  let agent: AgentId?
  private let label = NSTextField(labelWithString: "")
  private let badge = AgentHistoryTabBadge()
  private var faces: [NSImageView] = []
  private(set) var faceAgents: [AgentId]
  private var liveFaces: [MascotNSView] = []
  private var showsLive = false
  private var handOverToken = 0
  private(set) var isActive = false
  private var isEmpty = false
  private var isHovered = false
  private var trackingAreaRef: NSTrackingArea?

  var onSelect: (() -> Void)?

  var title: String { label.stringValue }
  func hoverForTesting(_ hovered: Bool) {
    isHovered = hovered
    applyAppearance()
  }

  static var fallbackFaceAgents: [AgentId] { AgentHistory.tabOrder }

  static let clusterCapacity = 5

  init(agent: AgentId?, title: String, isEmpty: Bool) {
    self.agent = agent
    faceAgents = agent.map { [$0] } ?? Self.fallbackFaceAgents
    super.init(frame: .zero)
    wantsLayer = true
    layer?.cornerCurve = .continuous

    label.stringValue = title
    label.font = roundedAppFont(size: AgentPaletteMetrics.historyTabFontSize)
    label.alignment = .center
    label.lineBreakMode = .byTruncatingTail
    addSubview(label)
    badge.isHidden = true
    addSubview(badge)
    syncFaceViews()

    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    apply(title: title, isEmpty: isEmpty, isActive: false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var allowsVibrancy: Bool { false }


  func setBadge(attention: Int) {
    badge.isHidden = attention == 0
    if attention > 0, badge.count != attention { badge.count = attention; needsLayout = true }
  }

  func apply(title: String, isEmpty: Bool, isActive: Bool, reacts: Bool = false) {
    let isChosenNow = isActive && !self.isActive
    self.isActive = isActive
    self.isEmpty = isEmpty
    if label.stringValue != title {
      label.stringValue = title
      needsLayout = true
    }
    let frames = Self.faceFrames(count: faceAgents.count, isCluster: agent == nil)
    for (view, (owner, frame)) in zip(faces, zip(faceAgents, frames)) {
      view.image = Self.faceImage(for: owner, side: frame.width)
    }
    applyLiveFaces(agents: faceAgents, poke: isChosenNow && reacts)
    setAccessibilityLabel(title)
    setAccessibilityValue(isActive ? String(localized: "Selected") : String(localized: "Not selected"))
    setAccessibilityHelp(
      agent == nil ? String(localized: "Show the latest chats of every agent")
        : isEmpty ? String(localized: "No chats with \(title) yet") : String(localized: "Show only \(title) chats")
    )
    applyAppearance()
  }

  private func applyLiveFaces(agents: [AgentId], poke: Bool) {
    if isActive, liveFaces.isEmpty {
      liveFaces = agents.map { agent in
        let view = MascotNSView(conversationID: UUID(), look: MascotLook.face(for: agent))
        view.reduceMotion = MotionPreferences.reduceMotion
        view.setAccessibilityElement(false)
        view.restAsPicture(of: MascotSnapshotCache.identity)
        view.isHidden = true
        addSubview(view, positioned: .below, relativeTo: label)
        return view
      }
      if !bounds.isEmpty { layoutContent() }
      needsLayout = true
    }
    for (view, agent) in zip(liveFaces, agents) {
      let look = MascotLook.face(for: agent)
      if view.look != look { view.apply(look: look) }
    }
    handOver(toLive: isActive)
    if poke, window != nil { liveFaces.forEach { $0.poke() } }
  }

  private static let faceSettleDuration = 0.3

  private func handOver(toLive live: Bool) {
    guard live != showsLive else { return }
    showsLive = live
    handOverToken += 1
    let token = handOverToken
    guard window != nil, !MotionPreferences.reduceMotion, !liveFaces.isEmpty else {
      settleHandOver()
      return
    }
    let duration = Self.faceSettleDuration
    if live {
      liveFaces.forEach { $0.isHidden = false }
      liveFaces.forEach { $0.transition(toAwake: 1, over: duration) }
      DispatchQueue.main.asyncAfter(deadline: .now() + Motion.scaled(0.06)) { [weak self] in
        guard let self, self.handOverToken == token else { return }
        self.faces.forEach { $0.isHidden = true }
      }
    } else {
      var pending = liveFaces.count
      for view in liveFaces {
        view.isHidden = false
        view.transition(toAwake: 0, over: duration) { [weak self] in
          pending -= 1
          if pending == 0, let self, self.handOverToken == token { self.settleHandOver() }
        }
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + Motion.scaled(duration * 2 + 0.2)) { [weak self] in
        guard let self, self.handOverToken == token else { return }
        self.settleHandOver()
      }
    }
  }

  private func settleHandOver() {
    for view in liveFaces {
      view.transition(toAwake: showsLive ? 1 : 0, over: 0)
      view.isHidden = !showsLive
    }
    for view in faces { view.isHidden = showsLive }
  }

  func setFaceAgents(_ agents: [AgentId]) {
    guard agent == nil else { return }
    let wanted = Array((agents.isEmpty ? Self.fallbackFaceAgents : agents)
      .prefix(Self.clusterCapacity))
    guard wanted != faceAgents else { return }
    faceAgents = wanted
    syncFaceViews()
    liveFaces.forEach { $0.removeFromSuperview() }
    liveFaces = []
    showsLive = false
    handOverToken += 1
    faces.forEach { $0.isHidden = false }
    needsLayout = true
  }

  private func syncFaceViews() {
    while faces.count > faceAgents.count { faces.removeLast().removeFromSuperview() }
    while faces.count < faceAgents.count {
      let view = NSImageView()
      view.imageScaling = .scaleProportionallyUpOrDown
      view.setAccessibilityElement(false)
      addSubview(view, positioned: .below, relativeTo: label)
      faces.append(view)
    }
  }

  static func faceFrames(count: Int, front: CGFloat) -> [CGRect] {
    guard count > 0, front > 0 else { return [] }
    let count = min(count, clusterCapacity)
    let behind = shoulders(count: count)
    let minX = behind.map(\.x).min() ?? 0
    let minY = behind.map(\.y).min() ?? 0
    func grid(_ value: CGFloat) -> CGFloat { (value * 2).rounded() / 2 }
    let frames = behind.map { place in
      CGRect(
        x: grid((place.x - minX) * front), y: grid((place.y - minY) * front),
        width: grid(place.side * front), height: grid(place.side * front))
    }
    let hero = CGRect(
      x: grid(-minX * front), y: grid(-minY * front),
      width: front, height: front)
    return frames + [hero]
  }

  private static func shoulders(count: Int) -> [(x: CGFloat, y: CGFloat, side: CGFloat)] {
    switch count {
    case 2:
      return [(x: -0.40, y: -0.04, side: 0.72)]
    case 3:
      return [
        (x: -0.28, y: -0.14, side: 0.60),
        (x: 0.68, y: -0.14, side: 0.60),
      ]
    case 4:
      return [
        (x: -0.26, y: 0.08, side: 0.56),
        (x: 0.70, y: 0.08, side: 0.56),
        (x: 0.22, y: -0.16, side: 0.50),
      ]
    case 5...:
      return [
        (x: -0.20, y: -0.16, side: 0.50),
        (x: 0.70, y: -0.16, side: 0.50),
        (x: -0.24, y: 0.36, side: 0.54),
        (x: 0.70, y: 0.36, side: 0.54),
      ]
    default:
      return []
    }
  }

  private static func faceFrames(count: Int, isCluster: Bool) -> [CGRect] {
    isCluster
      ? clusterFrames(count: count)
      : [CGRect(
          x: 0, y: 0,
          width: AgentPaletteMetrics.historyTabMascotSize,
          height: AgentPaletteMetrics.historyTabMascotSize)]
  }

  private static func clusterFrames(count: Int) -> [CGRect] {
    faceFrames(count: count, front: AgentPaletteMetrics.historyTabMascotSize)
  }

  private static func clusterWidth(count: Int) -> CGFloat {
    let box = clusterFrames(count: count).reduce(CGRect.null) { $0.union($1) }
    return box.isNull ? AgentPaletteMetrics.historyTabMascotSize : box.width
  }

  static var clusterFaceSides: [CGFloat] {
    let sides = (1...clusterCapacity).flatMap { clusterFrames(count: $0).map(\.width) }
    return Array(Set(sides)).sorted()
  }

  var preferredWidth: CGFloat {
    let name = ceil(label.attributedStringValue.size().width)
    let faces = agent == nil
      ? Self.clusterWidth(count: faceAgents.count)
      : AgentPaletteMetrics.historyTabMascotSize
    return max(name, faces) + 2 * AgentPaletteMetrics.historyTabSegmentInset
  }

  private static func faceImage(for agent: AgentId, side: CGFloat) -> NSImage? {
    guard let image = MascotSnapshotCache.image(
      MascotLook.face(for: agent), size: side, scale: AgentHistoryFaces.scale
    ) else { return nil }
    return NSImage(cgImage: image, size: NSSize(width: side, height: side))
  }

  override var isFlipped: Bool { true }

  override func layout() {
    super.layout()
    layer?.cornerRadius = AgentPaletteMetrics.historyTabCornerRadius
    layoutContent()
  }

  private func layoutContent() {
    let mascot = AgentPaletteMetrics.historyTabMascotSize
    let spacing = AgentPaletteMetrics.historyTabMascotTextSpacing
    let labelHeight = AgentPaletteMetrics.historyTabLabelHeight
    let labelTop = bounds.height - AgentPaletteMetrics.historyTabPadding - labelHeight
    let slotTop = ((labelTop - spacing - mascot + AgentPaletteMetrics.historyTabPadding) / 2).rounded()
    let frames = Self.faceFrames(count: faces.count, isCluster: agent == nil)
    let box = frames.reduce(CGRect.null) { $0.union($1) }
    let blockWidth = box.isNull ? mascot : box.width
    let left = ((bounds.width - blockWidth) / 2).rounded()
    let originY = slotTop - (frames.last?.minY ?? 0)
    for (view, placed) in zip(faces, frames) {
      let frame = placed.offsetBy(dx: left, dy: originY)
      if view.frame != frame { view.frame = frame }
    }
    for (live, still) in zip(liveFaces, faces) where live.frame != still.frame {
      live.frame = still.frame
    }
    let labelFrame = NSRect(
      x: 0, y: labelTop, width: bounds.width, height: labelHeight
    )
    if label.frame != labelFrame { label.frame = labelFrame }
    let size = badge.fittingSize
    let faceBox = box.isNull
      ? NSRect(x: left, y: slotTop, width: mascot, height: mascot)
      : box.offsetBy(dx: left, dy: originY)
    let reach = AgentPaletteMetrics.historyTabBadgeReach
    let badgeFrame = NSRect(
      x: min(faceBox.maxX - size.width + reach, bounds.width - size.width),
      y: max(faceBox.minY - reach, 0),
      width: size.width, height: size.height)
    if badge.frame != badgeFrame { badge.frame = badgeFrame }
  }

  private func applyAppearance() {
    let fill: NSColor = !isActive && isHovered
      ? AgentPaletteMetrics.historyTabHoverFill
      : .clear
    if let layer, layer.backgroundColor != fill.cgColor {
      let previous = layer.presentation()?.backgroundColor ?? layer.backgroundColor
      layer.backgroundColor = fill.cgColor
      if !MotionPreferences.reduceMotion, window != nil {
        let fade = CABasicAnimation(keyPath: "backgroundColor")
        fade.fromValue = previous
        fade.toValue = fill.cgColor
        fade.duration = AgentPaletteMetrics.hoverFadeDuration
        fade.timingFunction = Motion.standardCurve
        layer.add(fade, forKey: "hover")
      }
    }
    label.textColor = isActive || isHovered
      ? AgentPaletteMetrics.historyTabActiveTextColor
      : AgentPaletteMetrics.historyTabTextColor
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
    let area = NSTrackingArea(
      rect: .zero,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self
    )
    addTrackingArea(area)
    trackingAreaRef = area
  }

  override func mouseEntered(with event: NSEvent) {
    isHovered = true
    applyAppearance()
  }

  override func mouseExited(with event: NSEvent) {
    isHovered = false
    applyAppearance()
  }

  func pressForTesting() { onSelect?() }

  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

  override func mouseDown(with event: NSEvent) {
    onSelect?()
  }
}

@MainActor
final class AgentHistoryTabBadge: NSView {
  private let label = NSTextField(labelWithString: "")

  var count = 0 {
    didSet { applyMark() }
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    setAccessibilityElement(false)
    label.font = roundedAppFont(size: AgentPaletteMetrics.historyTabBadgeFontSize, weight: .semibold)
    label.textColor = .white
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
    layer?.backgroundColor = AgentPaletteMetrics.resultsUnreadDotFill.cgColor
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

@MainActor
final class AgentHistoryTabStripView: NSView {
  private var tabViews: [AgentHistoryTabView] = []
  private let glass = PaletteGlassCircle.makeCapsule(
    height: AgentPaletteMetrics.historyTabHeight, interactive: false
  )
  private var heightConstraint: NSLayoutConstraint!
  private(set) var activeAgent: AgentId?

  private struct Arrangement: Equatable {
    var tabs: [NSRect]
    var glass: NSRect?
    var agent: AgentId?
  }

  private var from: Arrangement?
  private var to: Arrangement?
  private var progress: CGFloat = 1
  private var velocity: CGFloat = 0
  private var link: CADisplayLink?
  private var lastTick: CFTimeInterval = 0
  private var shown: Arrangement?

  var onSelect: ((AgentId?) -> Void)?
  private var choiceIsAClick = false

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    glass.translatesAutoresizingMaskIntoConstraints = true
    glass.isHidden = true
    addSubview(glass)

    heightConstraint = heightAnchor.constraint(
      equalToConstant: AgentPaletteMetrics.historyTabStripHeight
    )
    heightConstraint.priority = .defaultHigh
    heightConstraint.isActive = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard window == nil, link != nil else { return }
    stopClock()
    from = nil
    progress = 1
    if let to { render(to) }
  }

  override var isFlipped: Bool { true }

  func apply(tabs: [AgentHistory.Tab], activeAgent: AgentId?, everyone: [AgentId] = []) {
    self.activeAgent = activeAgent
    let entries: [(agent: AgentId?, title: String, isEmpty: Bool)] =
      (tabs.count == 1 ? [] : [(nil, String(localized: "All"), false)]) + tabs.map { ($0.agent, $0.title, $0.isEmpty) }
    let wanted = entries.map(\.agent)
    let kept = tabViews.filter { wanted.contains($0.agent) }
    if kept.count != tabViews.count {
      for view in tabViews where !wanted.contains(view.agent) { view.removeFromSuperview() }
      tabViews = kept
      stopClock()
      from = nil
      to = nil
      shown = nil
      progress = 1
    }
    for entry in entries {
      let view: AgentHistoryTabView
      if let existing = tabViews.first(where: { $0.agent == entry.agent }) {
        view = existing
      } else {
        view = AgentHistoryTabView(
          agent: entry.agent, title: entry.title, isEmpty: entry.isEmpty
        )
        view.onSelect = { [weak self] in self?.select(entry.agent) }
        tabViews.append(view)
        addSubview(view)
      }
      if entry.agent == nil { view.setFaceAgents(everyone) }
      view.apply(
        title: entry.title, isEmpty: entry.isEmpty,
        isActive: entry.agent == activeAgent, reacts: choiceIsAClick
      )
      let tab = tabs.first { $0.agent == entry.agent }
      view.setBadge(attention: tab?.attention ?? 0)
    }
    let ordered = wanted.compactMap { agent in tabViews.first { $0.agent == agent } }
    if ordered.map(\.agent) != tabViews.map(\.agent) {
      tabViews = ordered
      stopClock()
      from = nil
      to = nil
      shown = nil
      progress = 1
    }
    needsLayout = true
  }

  func setVisible(_ visible: Bool) {
    isHidden = !visible
    heightConstraint.constant = visible ? AgentPaletteMetrics.historyTabStripHeight : 0
  }

  private func select(_ agent: AgentId?) {
    guard agent != activeAgent else { return }
    choiceIsAClick = true
    defer { choiceIsAClick = false }
    onSelect?(agent)
  }

  private var trackFrame: NSRect {
    let inset = AgentPaletteMetrics.historyTabTopInset
    return NSRect(
      x: inset, y: inset,
      width: max(0, bounds.width - inset * 2),
      height: AgentPaletteMetrics.historyTabTrackHeight
    )
  }

  private func arrangement() -> Arrangement? {
    guard !tabViews.isEmpty, bounds.width > 0 else { return nil }
    let inner = trackFrame.insetBy(
      dx: AgentPaletteMetrics.historyTabTrackPadding,
      dy: AgentPaletteMetrics.historyTabTrackPadding
    )
    let widths = tabViews.count == 1
      ? [min(tabViews[0].preferredWidth, inner.width)]
      : Self.segmentWidths(needs: tabViews.map(\.preferredWidth), available: inner.width)
    var frames: [NSRect] = []
    var glassFrame: NSRect?
    var left = tabViews.count == 1 ? inner.midX - widths[0] / 2 : inner.minX
    for (view, width) in zip(tabViews, widths) {
      let frame = backingAligned(NSRect(
        x: left, y: inner.minY, width: width, height: inner.height
      ))
      left += width
      frames.append(frame)
      if view.agent == activeAgent { glassFrame = frame }
    }
    return Arrangement(tabs: frames, glass: glassFrame, agent: activeAgent)
  }

  static func segmentWidths(needs: [CGFloat], available: CGFloat) -> [CGFloat] {
    guard !needs.isEmpty else { return [] }
    let total = needs.reduce(0, +)
    if total >= available { return needs.map { $0 * available / max(total, 1) } }
    var pinned = Set<Int>()
    while true {
      let free = needs.indices.filter { !pinned.contains($0) }
      guard !free.isEmpty else { return needs }
      let share = (available - pinned.reduce(0) { $0 + needs[$1] }) / CGFloat(free.count)
      let outgrown = free.filter { needs[$0] > share }
      if outgrown.isEmpty {
        return needs.indices.map { pinned.contains($0) ? needs[$0] : share }
      }
      pinned.formUnion(outgrown)
    }
  }

  override func layout() {
    super.layout()
    guard let target = arrangement() else { return }
    let heading: AgentId?? = link != nil ? to.map(\.agent) : shown.map(\.agent)
    let changedAgent = heading != nil && heading! != target.agent
    let canTravel = window != nil && !MotionPreferences.reduceMotion
    if changedAgent, canTravel, let current = shown {
      from = current
      to = target
      progress = 0
      velocity = 0
      startClock()
    } else if link != nil {
      to = target
    } else {
      render(target)
    }
  }

  private func startClock() {
    guard link == nil else { return }
    lastTick = Motion.now
    let link = displayLink(target: self, selector: #selector(tick))
    link.preferredFrameRateRange = MotionPreferences.highFrameRateRange
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  private func stopClock() {
    link?.invalidate()
    link = nil
  }

  @objc private func tick() {
    let now = Motion.now
    let dt = CGFloat(min(now - lastTick, 1.0 / 15))
    lastTick = now
    advance(by: dt)
  }

  func advance(by dt: CGFloat) {
    guard let from, let to else { stopClock(); return }
    let omega = 2 * .pi / AgentPaletteMetrics.historyTabSlideResponse
    let delta = progress - 1
    let c = velocity + omega * delta
    let decay = exp(-omega * dt)
    progress = 1 + (delta + c * dt) * decay
    velocity = (velocity - omega * c * dt) * decay
    if abs(progress - 1) < 0.001, abs(velocity) < 0.01 {
      progress = 1
      stopClock()
      self.from = nil
      render(to)
      return
    }
    render(Self.mix(from, to, progress))
  }

  private static func mix(_ a: Arrangement, _ b: Arrangement, _ t: CGFloat) -> Arrangement {
    func lerp(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * t }
    func lerp(_ x: NSRect, _ y: NSRect) -> NSRect {
      NSRect(x: lerp(x.minX, y.minX), y: lerp(x.minY, y.minY),
             width: lerp(x.width, y.width), height: lerp(x.height, y.height))
    }
    let glass: NSRect? = switch (a.glass, b.glass) {
    case let (x?, y?): lerp(x, y)
    case let (x?, nil): x
    case let (nil, y?): y
    case (nil, nil): nil
    }
    return Arrangement(
      tabs: zip(a.tabs, b.tabs).map { lerp($0, $1) },
      glass: glass,
      agent: t < 0.5 ? a.agent : b.agent
    )
  }

  private func render(_ state: Arrangement) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    NSAnimationContext.beginGrouping()
    NSAnimationContext.current.duration = 0
    NSAnimationContext.current.allowsImplicitAnimation = false
    defer {
      NSAnimationContext.endGrouping()
      CATransaction.commit()
    }

    shown = state
    for (view, frame) in zip(tabViews, state.tabs) where view.frame != frame {
      view.frame = frame
    }
    guard let glassFrame = state.glass else {
      glass.isHidden = true
      return
    }
    glass.isHidden = false
    if glass.alphaValue != 1 { glass.alphaValue = 1 }
    let snapped = backingAligned(glassFrame)
    if glass.frame != snapped { glass.frame = snapped }
    let corner = AgentPaletteMetrics.historyTabCornerRadius
    if let glassView = glass as? NSGlassEffectView, glassView.cornerRadius != corner {
      glassView.cornerRadius = corner
    }
  }

  private func backingAligned(_ rect: NSRect) -> NSRect {
    guard window != nil else { return rect }
    return backingAlignedRect(rect, options: .alignAllEdgesNearest)
  }
}
