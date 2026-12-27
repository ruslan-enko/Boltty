import AppKit

enum ChatListEvent {
  case changed
  case choiceChanged
  case announce(String)
  case open(UUID)
  case menu(UUID, NSEvent, NSView)
  case answer(AgentQuestion, CardAnswer)
  case retry(UUID)
  case toggleAutomation(UUID, isOn: Bool)
  case startSuggestion(AutomationSuggestion)
  case newChat(folder: String?)
  case openSettings
}

struct ChatListReads {
  var question: (UUID) -> AgentQuestion? = { _ in nil }
  var automations: () -> [AutomationListRow] = { [] }
  var usage: (AgentId) -> AgentUsage? = { _ in nil }
  var canRetry: (UUID) -> Bool = { _ in false }
}

final class ChatListView: NSView {
  enum Shown: Equatable {
    case pages(hasFoot: Bool, agent: AgentId?)
    case search(String, agent: AgentId?)
    case installHints(areInstalled: Bool)

    var search: (query: String, agent: AgentId?) {
      switch self {
      case let .search(query, agent): (query, agent)
      case let .pages(_, agent): ("", agent)
      case .installHints: ("", nil)
      }
    }
  }

  static let folderOrderKey = "boltty.history.folderOrder"
  static let chatOrderKey = "boltty.history.chatOrder"

  var onEvent: ((ChatListEvent) -> Void)?
  var reads = ChatListReads()
  var picker: ChatPicker = {
    var made = ChatPicker()
    let defaults = UserDefaults.standard
    made.sort(
      folders: defaults.string(forKey: ChatListView.folderOrderKey).flatMap(AgentHistory.FolderOrder.init) ?? .mostChats,
      chats: defaults.string(forKey: ChatListView.chatOrderKey).flatMap(AgentHistory.ChatOrder.init) ?? .recent)
    return made
  }()
  var canStartChat = false { didSet { syncNewChat() } }

  let scroll = NSScrollView()
  let pages = HistoryPageStripView()
  private let stack = ResultsListView()
  private lazy var scrollTop = scroll.topAnchor.constraint(equalTo: pages.bottomAnchor)
  private let topEdge = CAGradientLayer()
  private var overlap: CGFloat = 0
  private let newChatButton = GlassCircleButton(
    icon: .plus,
    accessibilityDescription: String(localized: "New Chat"),
    diameter: AgentPaletteMetrics.previewCloseDiameter,
    size: AgentPaletteMetrics.previewCloseGlyphPointSize
  )
  private let settingsButton = GlassCircleButton(
    icon: .settings,
    accessibilityDescription: String(localized: "Settings"),
    diameter: AgentPaletteMetrics.previewCloseDiameter,
    size: AgentPaletteMetrics.previewCloseGlyphPointSize
  )
  private let limits = HistoryLimitsCapsule()
  private let undoButton = GlassPillButton.titled(String(localized: "Undo Delete"))
  private var onUndoDelete: (() -> Void)?
  private let observers = NotificationTokenBag()

  private var shown = Shown.pages(hasFoot: false, agent: nil)
  private var shownRows: [BolttyAISessionItem] = []
  private var shownSections: [AgentHistory.Section] = []
  private var drawnPage: HistoryPage?
  private var lines: [ChatListLine] = []
  private var lineIndexByRow: [Int] = []
  private var rowViews: [UUID: BolttyAISessionRowView] = [:]
  private var headers: [String: AgentHistorySectionHeaderView] = [:]
  private var nowCards: [UUID: HistoryNowCardView] = [:]
  private var automationViews: [UUID: HistoryAutomationRowView] = [:]
  private var suggestionTiles: HistorySuggestionTiles?
  private var suggestionsPage: HistorySuggestionsPage?
  private var firstWaitingID: UUID?
  private var clock: Timer?

  private var pointerLocation: NSPoint { NSEvent.mouseLocation }
  private var showsFoot: Bool { !newChatButton.isHidden }
  private var showsPages: Bool { if case .search = shown { false } else { true } }
  private var shownPage: HistoryPage { showsPages ? picker.page : .chats }
  var showsInstallHints: Bool { if case .installHints = shown { true } else { false } }

  var stackForTesting: ResultsListView { stack }
  var rowViewsForTesting: [BolttyAISessionRowView] { picker.rows.compactMap { rowViews[$0.id] } }
  var headingsForTesting: [String] {
    stack.arrangedSubviews.compactMap { ($0 as? AgentHistorySectionHeaderView)?.title }
  }
  var folderHeadersForTesting: [AgentHistorySectionHeaderView] {
    stack.subviews.compactMap { $0 as? AgentHistorySectionHeaderView }.filter(\.isFolder)
  }
  var emptyTitleForTesting: String? {
    (stack.arrangedSubviews.first as? BolttyAIEmptyResultsView)?.title
  }

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.backgroundColor = NSColor.clear.cgColor
    setAccessibilityIdentifier("boltty.ask.sessions")
    buildList()
    buildFoot()
    syncNewChat()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func accessibilityChildren() -> [Any]? {
    guard let children = super.accessibilityChildren() else { return nil }
    let isFirst = { (child: Any) in self.pages === child as AnyObject }
    return children.filter(isFirst) + children.filter { !isFirst($0) }
  }

  private func buildList() {
    stack.edgeInsets = NSEdgeInsets(
      top: AgentPaletteMetrics.resultsVerticalInset, left: 0,
      bottom: AgentPaletteMetrics.resultsVerticalInset, right: 0)
    stack.translatesAutoresizingMaskIntoConstraints = false

    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = false
    scroll.autohidesScrollers = true
    scroll.borderType = .noBorder
    scroll.scrollerStyle = .overlay
    scroll.verticalScroller = PaletteInvisibleScroller()
    scroll.scrollerStyle = .overlay
    scroll.documentView = stack
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.wantsLayer = true
    scroll.layer?.mask = topEdge
    scroll.contentView.postsBoundsChangedNotifications = true
    scroll.postsFrameChangedNotifications = true
    observers.keep(NotificationCenter.default.addObserver(
      forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in self?.syncHover() }
    })
    observers.keep(NotificationCenter.default.addObserver(
      forName: NSView.frameDidChangeNotification, object: scroll, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        self?.updateTopEdge()
        self?.fitTiles()
      }
    })
    addSubview(scroll)
    addSubview(pages)
    pages.onSelect = { [weak self] page in
      guard let self, picker.choose(page: page) else { return }
      showChosenPage()
    }
    NSLayoutConstraint.activate([
      pages.leadingAnchor.constraint(equalTo: leadingAnchor),
      pages.trailingAnchor.constraint(equalTo: trailingAnchor),
      pages.topAnchor.constraint(equalTo: topAnchor),
      scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
      scrollTop,
      scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
      stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
      stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
      stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
    ])
  }

  private func buildFoot() {
    let inset = AgentPaletteMetrics.historyFootDiscInset
    for (disc, action, id) in [
      (newChatButton, #selector(newChatPressed), "boltty.ask.history.newChat"),
      (settingsButton, #selector(settingsPressed), "boltty.ask.history.settings"),
    ] {
      disc.button.target = self
      disc.button.action = action
      disc.setAccessibilityIdentifier(id)
      disc.isHidden = true
      addSubview(disc)
    }
    settingsButton.button.toolTip = String(localized: "Settings")
    limits.setAccessibilityIdentifier("boltty.ask.history.limits")
    limits.isHidden = true
    addSubview(limits)
    undoButton.button.height = AgentPaletteMetrics.previewCloseDiameter
    undoButton.button.target = self
    undoButton.button.action = #selector(undoDelete)
    undoButton.setAccessibilityIdentifier("boltty.ask.history.undoDelete")
    undoButton.isHidden = true
    addSubview(undoButton)
    NSLayoutConstraint.activate([
      limits.centerXAnchor.constraint(equalTo: centerXAnchor),
      limits.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
      undoButton.centerXAnchor.constraint(equalTo: centerXAnchor),
      undoButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
      newChatButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
      newChatButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
      settingsButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
      settingsButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
    ])
  }

  @objc private func newChatPressed() { onEvent?(.newChat(folder: nil)) }
  @objc private func settingsPressed() { onEvent?(.openSettings) }

  func show(_ now: Shown) {
    shown = now
    let automations = reads.automations()
    let names = Set(automations.map(\.name))
    picker.setAutomations(
      automations, suggestions: AutomationSuggestion.all.filter { !names.contains($0.name) }.map(\.id))
    if case let .installHints(areInstalled) = now {
      setPagesVisible(true)
      setFootVisible(false)
      discardRows()
      picker.showNothing()
      shownRows = []
      let card = BolttyAINoAgentsView(areInstalled: areInstalled)
      card.onOpenSettings = { [weak self] in self?.onEvent?(.openSettings) }
      stack.addArrangedSubview(card)
      return
    }
    let contentChanged = picker.rows != shownRows || picker.sections != shownSections
      || picker.rows.isEmpty || drawnPage != shownPage
    drawnPage = shownPage
    shownRows = picker.rows
    shownSections = picker.sections
    setPagesVisible(showsPages)
    if case let .pages(hasFoot, _) = now { setFootVisible(hasFoot) } else { setFootVisible(false) }
    if contentChanged {
      syncRows()
    } else {
      drawChoice(animated: false)
      revealChoice()
    }
  }

  func close() {
    stopClock()
    picker.close()
    shownRows = []
    shownSections = []
    discardRows()
  }

  private func setPagesVisible(_ visible: Bool) {
    pages.setVisible(visible)
    setOverlap(visible ? AgentPaletteMetrics.historyTabOverlap : 0)
    scrollTop.constant = visible ? -overlap : -HistoryListMetrics.stripAreaHeight
    if visible {
      pages.apply(page: picker.page, reading: pagesReading, animated: true)
    }
  }

  private var pagesReading: HistoryPagesReading {
    HistoryPagesReading.of(picker.listedItems, automations: picker.automations)
  }

  func reselect(_ id: UUID) {
    guard picker.reselect(id) else { return }
    lightChoice(animated: false)
    revealChoice()
  }

  /// ← and →: among the suggestions while one is chosen, else to the next page.
  func stepPage(by delta: Int) {
    if let tile = picker.moveAside(by: delta, pointer: pointerLocation) { return showHighlight(tile) }
    guard picker.stepPage(by: delta, pointer: pointerLocation) else { return }
    setHoverQuiet(true)
    showChosenPage()
    onEvent?(.announce(picker.page.title))
  }

  private func showChosenPage() {
    syncLimits()
    scroll.contentView.setBoundsOrigin(.zero)
    scroll.reflectScrolledClipView(scroll.contentView)
    onEvent?(.changed)
  }

  private func open(_ id: UUID) {
    guard picker.rows.contains(where: { $0.id == id }) else { return }
    onEvent?(.open(id))
  }

  private func lightChoice(animated: Bool) {
    drawChoice(animated: animated)
    onEvent?(.choiceChanged)
  }

  private func drawChoice(animated: Bool) {
    for row in rowViews.values {
      row.setHighlighted(row.item.id == picker.selectedID, animated: animated)
    }
    for (id, header) in headers { header.isChosen = picker.selectedFolder == id }
    for (id, card) in nowCards { card.isChosen = picker.selectedID == id && !picker.isFirstChoice }
    for (id, view) in automationViews { view.setChosen(picker.selectedStop == .automation(id), animated: animated) }
    for (id, tile) in shownTiles { tile.setChosen(picker.selectedStop == .suggestion(id), animated: animated) }
  }

  /// As often as the quickest of what is shown changes: a second for a clock, longer for a countdown.
  private var beat: TimeInterval? {
    guard window != nil else { return nil }
    var beats = (shownRows + shownSections.compactMap(\.lead)).compactMap { ChatRing.of($0)?.beat }
    if shownPage == .automations { beats += picker.automations.compactMap { $0.ring?.beat ?? $0.figure.beat } }
    if showsPages { beats += [pagesReading.beat].compactMap { $0 } }
    return beats.min()
  }

  private func syncClock() {
    guard let beat else { return stopClock() }
    guard clock?.timeInterval != beat else { return }
    stopClock()
    let timer = Timer(timeInterval: beat, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
    timer.tolerance = beat / 10
    RunLoop.main.add(timer, forMode: .common)
    clock = timer
  }

  private func stopClock() {
    clock?.invalidate()
    clock = nil
  }

  private func tick() {
    guard window?.isVisible == true, !isHiddenOrHasHiddenAncestor else { return }
    for row in rowViews.values where row.window != nil { row.tick() }
    for header in headers.values where header.window != nil { header.tick() }
    for card in nowCards.values where card.window != nil { card.tick() }
    for view in automationViews.values where view.window != nil { view.tick() }
    if showsPages { pages.tick() }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    syncClock()
  }

  private func syncNewChat() {
    let button = newChatButton.button
    button.isEnabled = canStartChat
    button.toolTip = String(localized: "New Chat")
    button.helpShortcut = canStartChat ? PanelChord.newChat.display : nil
  }

  func syncLimits() {
    limits.apply(HistoryLimit.shown(among: picker.listed, usage: reads.usage))
    limits.isHidden = !showsFoot || !limits.hasReading || !undoButton.isHidden
  }

  private func discardRows() {
    stack.removeAllArrangedSubviews()
    lines = []
    lineIndexByRow = []
    rowViews = [:]
    headers = [:]
    nowCards = [:]
    automationViews = [:]
    suggestionTiles = nil
    suggestionsPage = nil
  }

  private var lineWidth: CGFloat {
    let width = stack.bounds.width - stack.edgeInsets.left - stack.edgeInsets.right
    return width > 0 ? width : AgentPaletteMetrics.historySurfaceMinimumSize.width
  }

  private func setLines(_ made: [ChatListLine], rowLines: [Int] = []) {
    suggestionsPage = nil
    lines = made
    lineIndexByRow = rowLines
    stack.setLines(made.map(\.listLine)) { [weak self] index in
      self?.lineView(at: index) ?? NSView()
    }
  }

  private func syncRows() {
    defer { syncClock() }
    if shownPage == .automations { return syncAutomationLines() }

    let (query, agent) = shown.search
    guard !shownRows.isEmpty || shownSections.contains(where: \.collapsed) else {
      if shownPage == .now {
        setLines([.message(String(
          localized: "history.now.empty", defaultValue: "Nothing needs you right now.",
          comment: "The Now page with nothing waiting, working or unread"))])
        return
      }
      discardRows()
      stack.addArrangedSubview(
        BolttyAIEmptyResultsView(query: query, agent: agent))
      return
    }

    let live = Set(picker.all.map(\.id)).union(shownRows.map(\.id))
    for (id, row) in rowViews where !live.contains(id) {
      row.removeFromSuperview()
      rowViews.removeValue(forKey: id)
    }
    for (id, card) in nowCards where !live.contains(id) {
      card.removeFromSuperview()
      nowCards.removeValue(forKey: id)
    }
    let liveDays = Set(shownSections.map(\.id))
    for (day, header) in headers where !liveDays.contains(day) {
      header.removeFromSuperview()
      headers.removeValue(forKey: day)
    }
    firstWaitingID = shownPage == .now ? shownRows.first(where: NowFeed.waits)?.id : nil

    var made: [ChatListLine] = []
    var rowLines: [Int] = []
    made.reserveCapacity(shownRows.count + shownSections.count)
    rowLines.reserveCapacity(shownRows.count)
    let width = lineWidth
    func appendRow(_ item: BolttyAISessionItem) {
      rowLines.append(made.count)
      if shownPage == .now, NowFeed.waits(item) {
        let question = reads.question(item.id)
        made.append(.nowCard(item, question: question,
                             height: HistoryNowCardView.height(for: question, chat: item.title, width: width)))
      } else {
        made.append(.row(item, shownPage == .now ? .now : .list))
      }
    }
    if shownSections.isEmpty {
      shownRows.forEach(appendRow)
    } else {
      for section in shownSections {
        let followsRows: Bool = switch made.last {
        case .none, .heading: false
        default: true
        }
        made.append(.heading(section, followsRows: followsRows))
        section.items.forEach(appendRow)
      }
    }
    setLines(made, rowLines: rowLines)

    revealChoice()
    syncHover()
  }

  private var shownTiles: [(String, HistorySuggestionTile)] {
    (suggestionsPage?.tiles ?? suggestionTiles).map { Array(zip($0.ids, $0.tiles)) } ?? []
  }

  private func syncAutomationLines() {
    defer {
      drawChoice(animated: false)
      revealChoice()
    }
    let rows = picker.automations
    let offered = AutomationSuggestion.all.filter { picker.suggestions.contains($0.id) }
    guard !rows.isEmpty else {
      guard suggestionsPage?.tiles.ids != offered.map(\.id) else { return }
      discardRows()
      let page = HistorySuggestionsPage(offered)
      suggestionsPage = page
      bind(page.tiles)
      stack.addArrangedSubview(page)
      return
    }
    let live = Set(rows.map(\.id))
    for (id, view) in automationViews where !live.contains(id) {
      view.removeFromSuperview()
      automationViews.removeValue(forKey: id)
    }
    if suggestionTiles?.ids != offered.map(\.id) {
      suggestionTiles?.removeFromSuperview()
      suggestionTiles = offered.isEmpty ? nil : HistorySuggestionTiles(offered, build: .small)
      if let suggestionTiles { bind(suggestionTiles) }
    }
    var made = rows.map { ChatListLine.automation($0) }
    if let suggestionTiles {
      made.append(.suggestions(
        suggestionTiles.ids, height: HistoryListMetrics.suggestionRowGap + suggestionTiles.height(in: lineWidth)))
    }
    setLines(made)
  }

  /// A name wraps in a narrower list, so the tiles' line is measured again as the list is resized.
  private func fitTiles() {
    guard let suggestionTiles, case let .suggestions(_, height)? = lines.last,
      height != HistoryListMetrics.suggestionRowGap + suggestionTiles.height(in: lineWidth) else { return }
    syncAutomationLines()
  }

  private func bind(_ tiles: HistorySuggestionTiles) {
    for (id, tile) in zip(tiles.ids, tiles.tiles) {
      tile.onPress = { [weak self] in self?.press(.suggestion(id)) }
      bind(tile, to: .suggestion(id))
    }
  }

  func toggleFolder(_ id: String) {
    picker.toggleFolder(id)
    onEvent?(.changed)
  }

  func setAllFolders(collapsed: Bool) {
    picker.setAllFolders(collapsed: collapsed)
    onEvent?(.changed)
  }

  private func sortList(folders: AgentHistory.FolderOrder, chats: AgentHistory.ChatOrder) {
    UserDefaults.standard.set(folders.rawValue, forKey: Self.folderOrderKey)
    UserDefaults.standard.set(chats.rawValue, forKey: Self.chatOrderKey)
    picker.sort(folders: folders, chats: chats)
    onEvent?(.changed)
  }

  private func lineView(at index: Int) -> NSView {
    switch lines[index] {
    case .heading(let section, let followsRows):
      if let header = headers[section.id] {
        header.apply(section, followsRows: followsRows)
        return header
      }
      let header = AgentHistorySectionHeaderView(section: section, followsRows: followsRows)
      header.onToggle = { [weak self] id in self?.toggleFolder(id) }
      header.onToggleAll = { [weak self] in self?.setAllFolders(collapsed: $0) }
      header.onNewChat = { [weak self] folder in self?.onEvent?(.newChat(folder: folder)) }
      header.onHover = { [weak self] id in
        guard let self else { return }
        self.hoverMoved(to: .folder(id))
      }
      header.sortOrder = { [weak self] in
        guard let self else { return (.mostChats, .recent) }
        return (self.picker.folderOrder, self.picker.chatOrder)
      }
      header.onSort = { [weak self] folders, chats in self?.sortList(folders: folders, chats: chats) }
      header.isCoveredAt = { [weak self] point in
        guard let self else { return false }
        return self.isUnderPages(point) || self.isOnFoot(point)
      }
      header.isChosen = picker.selectedFolder == section.id
      header.hoverIsQuiet = picker.hoverIsQuiet
      headers[section.id] = header
      return header
    case .row(let item, let style):
      let row: BolttyAISessionRowView
      if let existing = rowViews[item.id], existing.style == style {
        if existing.item != item { existing.apply(item: item) }
        row = existing
      } else {
        rowViews[item.id]?.removeFromSuperview()
        row = BolttyAISessionRowView(item: item, style: style)
        rowViews[item.id] = row
      }
      bind(row)
      row.setBeside(beside(item, style: style))
      row.setHighlighted(item.id == picker.selectedID, animated: false)
      return row
    case .nowCard(let item, let question, _):
      if let card = nowCards[item.id], card.item == item, card.question == question { return card }
      nowCards[item.id]?.removeFromSuperview()
      let card = HistoryNowCardView(item: item, question: question, takesCommandReturn: item.id == firstWaitingID)
      card.isChosen = item.id == picker.selectedID && !picker.isFirstChoice
      card.onOpen = { [weak self] in self?.open(item.id) }
      card.onHover = { [weak self] in self?.hoverMoved(to: .chat(item.id)) }
      card.onAnswer = { [weak self] answer in
        guard let self, let question else { return }
        self.onEvent?(.answer(question, answer))
      }
      nowCards[item.id] = card
      return card
    case .automation(let row):
      let view: HistoryAutomationRowView
      if let existing = automationViews[row.id] {
        existing.apply(row: row)
        view = existing
      } else {
        view = HistoryAutomationRowView(row: row)
        automationViews[row.id] = view
      }
      view.onToggle = { [weak self] isOn in self?.onEvent?(.toggleAutomation(row.id, isOn: isOn)) }
      view.onPress = { [weak self] in self?.press(.automation(row.id)) }
      bind(view, to: .automation(row.id))
      view.onContextMenu = { [weak self, weak view] event in
        guard let self, let view, let chat = row.latestChat else { return }
        self.onEvent?(.menu(chat, event, view))
      }
      return view
    case .suggestions:
      return suggestionTiles ?? NSView()
    case .message(let text):
      return HistoryPageMessageView(text)
    }
  }

  private func beside(_ item: BolttyAISessionItem, style: BolttyAISessionRowView.Style) -> BolttyAISessionRowView.Beside {
    var beside = BolttyAISessionRowView.Beside()
    if style == .now {
      beside.step = NowFeed.says(item, asks: nil)
      beside.retries = item.state == .failed && reads.canRetry(item.id)
      beside.figure = ChatRing.figure(of: item)
      return beside
    }
    if let query = picker.query?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty {
      beside.query = query
      beside.snippet = picker.snippet(for: item)
      beside.folder = item.workingDirectory.map { ChatFolder.label(for: $0) }
      if beside.snippet != nil { return beside }
    }
    if let urgency = NowFeed.urgency(item), urgency != .done {
      let asks = reads.question(item.id)?.prompt
      beside.step = NowFeed.says(item, asks: asks)
      beside.saysWhy = NowFeed.saysWhy(item, asks: asks)
    }
    return beside
  }

  private func syncHover() {
    guard let window else { return }
    scroll.layoutSubtreeIfNeeded()
    let point = window.convertPoint(fromScreen: pointerLocation)
    let uncovered: NSPoint? = isUnderPages(point) || isOnFoot(point) ? nil : point
    for row in rowViews.values {
      row.syncHover(pointerInWindow: uncovered)
    }
    for header in headers.values {
      header.syncHover(pointerInWindow: uncovered)
    }
  }

  private func isUnderPages(_ pointInWindow: NSPoint) -> Bool {
    guard overlap > 0, !pages.isHidden else { return false }
    return pages.bounds.contains(pages.convert(pointInWindow, from: nil))
  }

  func isOnFoot(_ pointInWindow: NSPoint) -> Bool {
    guard showsFoot else { return false }
    return [newChatButton, settingsButton, limits, undoButton].contains {
      $0.bounds.contains($0.convert(pointInWindow, from: nil))
    }
  }

  private func setFootVisible(_ visible: Bool) {
    guard visible != showsFoot else { return }
    newChatButton.isHidden = !visible
    settingsButton.isHidden = !visible
    undoButton.isHidden = !visible || onUndoDelete == nil
    syncLimits()
    var insets = stack.edgeInsets
    insets.bottom = AgentPaletteMetrics.resultsVerticalInset
      + (visible ? AgentPaletteMetrics.historyFootHeight : 0)
    stack.edgeInsets = insets
    updateTopEdge()
  }

  func showUndoDelete(_ undo: @escaping () -> Void) {
    onUndoDelete = undo
    undoButton.button.keyEquivalent = "z"
    undoButton.button.keyEquivalentModifierMask = [.command]
    undoButton.button.toolTip = undoButton.title
    undoButton.button.helpShortcut = "⌘Z"
    let limitsWereShown = !limits.isHidden
    undoButton.isHidden = !showsFoot
    syncLimits()
    if !undoButton.isHidden {
      MotionPreferences.fadeIn(undoButton, over: Motion.standard)
      if limitsWereShown, limits.isHidden { MotionPreferences.fadeAway(limits, over: Motion.standard) }
    }
    NSAccessibility.post(
      element: undoButton, notification: .announcementRequested,
      userInfo: [.announcement: String(localized: "Chat moved to the Trash")])
  }

  func hideUndoDelete(fading: Bool = false) {
    onUndoDelete = nil
    undoButton.button.keyEquivalent = ""
    let pillWasShown = !undoButton.isHidden
    undoButton.isHidden = true
    syncLimits()
    guard fading, pillWasShown else { return }
    MotionPreferences.fadeAway(undoButton, over: Motion.standard)
    if !limits.isHidden { MotionPreferences.fadeIn(limits, over: Motion.standard) }
  }

  @objc private func undoDelete() { onUndoDelete?() }

  private func setOverlap(_ new: CGFloat) {
    guard new != overlap else { return }
    overlap = new
    var insets = stack.edgeInsets
    insets.top = AgentPaletteMetrics.resultsVerticalInset + overlap
    stack.edgeInsets = insets
    updateTopEdge()
  }

  private func updateTopEdge() {
    let height = scroll.bounds.height
    guard height > 0 else { return }
    let overlap = min(overlap, height)
    let flipped = scroll.layer?.isGeometryFlipped ?? scroll.isFlipped
    let gone = overlap * 0.25
    var stops: [(y: CGFloat, alpha: CGFloat)] = overlap > 0
      ? ScrollEdgeFade.ramp(from: gone, to: overlap, alpha: 0, 1)
      : [(0, 1)]
    if overlap > 0 { stops.insert((0, 0), at: 0) }
    if showsFoot {
      let whole = max(
        stops.last?.y ?? 0,
        height - AgentPaletteMetrics.historyFootDiscInset - AgentPaletteMetrics.previewCloseDiameter * 1.5
          - AgentPaletteMetrics.previewScrollEdgeSoftness
      )
      let gone = min(height, max(whole, height - AgentPaletteMetrics.historyFootDiscInset
        - AgentPaletteMetrics.previewCloseDiameter / 2))
      stops += ScrollEdgeFade.ramp(from: whole, to: gone, alpha: 1, 0)
      if gone < height { stops.append((height, 0)) }
    } else {
      stops.append((height, 1))
    }

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    topEdge.startPoint = CGPoint(x: 0.5, y: flipped ? 0 : 1)
    topEdge.endPoint = CGPoint(x: 0.5, y: flipped ? 1 : 0)
    topEdge.frame = scroll.bounds
    topEdge.colors = stops.map { NSColor.black.withAlphaComponent($0.alpha).cgColor }
    topEdge.locations = stops.map { NSNumber(value: Double(min(1, max(0, $0.y / height)))) }
    CATransaction.commit()
  }

  private func bind(_ row: BolttyAISessionRowView) {
    let id = row.item.id
    row.onActivate = { [weak self] in
      self?.open(id)
    }
    row.onHover = { [weak self] in
      self?.hoverMoved(to: .chat(id))
    }
    row.onRetry = { [weak self] in self?.onEvent?(.retry(id)) }
    row.onContextMenu = { [weak self, weak row] event in
      guard let self, let row else { return }
      self.onEvent?(.menu(id, event, row))
    }
    row.hoverIsQuiet = picker.hoverIsQuiet
    row.isCoveredAt = { [weak self] point in
      guard let self else { return false }
      return self.isUnderPages(point) || self.isOnFoot(point)
    }
  }

  private func bind(_ row: HistoryPressRow, to stop: ChatPicker.Stop) {
    row.onHover = { [weak self] in self?.hoverMoved(to: stop) }
    row.hoverIsQuiet = picker.hoverIsQuiet
    row.isCoveredAt = { [weak self] point in
      guard let self else { return false }
      return self.isUnderPages(point) || self.isOnFoot(point)
    }
  }

  /// What Return does with the chosen row, and a press with any.
  @discardableResult
  func press(_ stop: ChatPicker.Stop) -> Bool {
    switch stop {
    case .chat: return false
    case .folder(let id): toggleFolder(id)
    case .automation(let id):
      guard let chat = picker.automations.first(where: { $0.id == id })?.latestChat else {
        NSSound.beep()
        return true
      }
      onEvent?(.open(chat))
    case .suggestion(let id):
      if let suggestion = AutomationSuggestion.all.first(where: { $0.id == id }) { onEvent?(.startSuggestion(suggestion)) }
    }
    return true
  }

  var chosenView: NSView? {
    switch picker.selectedStop {
    case nil: nil
    case .chat(let id): nowCards[id] ?? rowViews[id]
    case .folder(let id): headers[id]
    case .automation(let id): automationViews[id]
    case .suggestion(let id): shownTiles.first { $0.0 == id }?.1
    }
  }

  var keyStops: [KeyStop] {
    let row = chosenView.map(PaletteKeyWalk.stops(in:)) ?? []
    return row + [settingsButton, limits, undoButton, newChatButton].flatMap(PaletteKeyWalk.stops(in:))
  }

  func chosenMenu() -> (title: String, menu: NSMenu)? {
    guard case .folder(let id) = picker.selectedStop, let header = headers[id] else { return nil }
    return (header.title, header.folderMenu())
  }

  func flipChosenAutomation() -> Bool {
    guard case .automation(let id) = picker.selectedStop, let view = automationViews[id] else { return false }
    view.flip()
    return true
  }

  private func hoverMoved(to stop: ChatPicker.Stop) {
    let changed = picker.hover(stop, pointer: pointerLocation)
    setHoverQuiet(picker.hoverIsQuiet)
    if changed { lightChoice(animated: true) }
  }

  func move(by delta: Int) {
    showHighlight(picker.move(by: delta, pointer: pointerLocation))
  }

  func movePage(by delta: Int) { move(by: delta * rowsPerPage) }

  func moveToEnd(last: Bool) {
    showHighlight(picker.moveToEnd(last: last, pointer: pointerLocation))
  }

  private var rowsPerPage: Int {
    let foot = showsFoot ? AgentPaletteMetrics.historyFootHeight : 0
    let clear = scroll.contentView.bounds.height - overlap - foot
      - 2 * AgentPaletteMetrics.resultsVerticalInset
    let row = shownPage == .chats ? AgentPaletteMetrics.resultsRowHeight : HistoryListMetrics.ringRowHeight
    return max(1, Int(clear / row))
  }

  private func showHighlight(_ stop: ChatPicker.Stop?) {
    switch stop {
    case nil: return
    case let .chat(id):
      showHighlight(stop, title: picker.rows.first { $0.id == id }?.title ?? "")
    case let .folder(id):
      showHighlight(stop, title: picker.sections.first { $0.id == id }?.title ?? "")
    case let .automation(id):
      showHighlight(stop, title: picker.automations.first { $0.id == id }?.name ?? "")
    case let .suggestion(id):
      showHighlight(stop, title: AutomationSuggestion.all.first { $0.id == id }?.name ?? "")
    }
  }

  private func showHighlight(_ stop: ChatPicker.Stop?, title: String) {
    setHoverQuiet(true)
    lightChoice(animated: false)
    revealChoice()
    onEvent?(.announce(title))
  }

  private func setHoverQuiet(_ quiet: Bool) {
    for row in rowViews.values { row.hoverIsQuiet = quiet }
    for header in headers.values { header.hoverIsQuiet = quiet }
    for view in automationViews.values { view.hoverIsQuiet = quiet }
    for (_, tile) in shownTiles { tile.hoverIsQuiet = quiet }
  }

  private func line(of stop: ChatPicker.Stop) -> Int? {
    if case .chat = stop {
      return picker.selectedIndex.flatMap { lineIndexByRow.indices.contains($0) ? lineIndexByRow[$0] : nil }
    }
    return lines.firstIndex {
      switch ($0, stop) {
      case let (.heading(section, _), .folder(id)): section.id == id
      case let (.automation(row), .automation(id)): row.id == id
      case let (.suggestions(ids, _), .suggestion(id)): ids.contains(id)
      default: false
      }
    }
  }

  func revealChoice() {
    guard let line = picker.selectedStop.flatMap(line(of:)) else { return }
    let clipView = scroll.contentView
    scroll.layoutSubtreeIfNeeded()

    let rowFrame = stack.frameOfLine(at: line)
    var head = rowFrame
    if line > 0, case .heading = lines[line - 1] {
      head = stack.frameOfLine(at: line - 1)
    }
    let visible = clipView.bounds
    guard visible.height > 0 else { return }

    let inset = AgentPaletteMetrics.resultsVerticalInset
    let foot = showsFoot ? AgentPaletteMetrics.historyFootHeight : 0
    let top = max(0, head.minY - inset - overlap)
    let bottom = rowFrame.maxY + inset + foot - visible.height
    var origin = visible.origin
    if visible.minY > top {
      origin.y = top
    } else if visible.minY < bottom {
      origin.y = min(top, bottom)
    } else {
      return
    }

    clipView.setBoundsOrigin(origin)
    scroll.reflectScrolledClipView(clipView)
  }
}

private enum ChatListLine {
  case heading(AgentHistory.Section, followsRows: Bool)
  case row(BolttyAISessionItem, BolttyAISessionRowView.Style)
  case nowCard(BolttyAISessionItem, question: AgentQuestion?, height: CGFloat)
  case automation(AutomationListRow)
  case suggestions([String], height: CGFloat)
  case message(String)

  var listLine: ResultsListView.Line {
    switch self {
    case .heading(let section, let followsRows):
      ResultsListView.Line(
        id: section.id,
        height: AgentPaletteMetrics.historyHeaderHeight(for: section, followsRows: followsRows)
      )
    case .row(let item, let style):
      ResultsListView.Line(
        id: style == .list ? AnyHashable(item.id) : "now.\(item.id.uuidString)", height: BolttyAISessionRowView.height(style))
    case .nowCard(let item, _, let height):
      ResultsListView.Line(id: "card.\(item.id.uuidString)", height: height)
    case .automation(let row):
      ResultsListView.Line(id: "automation.\(row.id.uuidString)", height: HistoryListMetrics.ringRowHeight)
    case .suggestions(_, let height):
      ResultsListView.Line(id: "suggestions", height: height)
    case .message(let text):
      ResultsListView.Line(id: "message.\(text)", height: HistoryListMetrics.messageLineHeight)
    }
  }
}
