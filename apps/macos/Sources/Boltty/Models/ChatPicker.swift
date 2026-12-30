import CoreGraphics
import Foundation

struct ChatPicker {
  private(set) var isOpen = false
  private(set) var page: HistoryPage = .chats
  private(set) var listed = AgentHistory.tabOrder
  private(set) var query: String?
  private(set) var rows: [BolttyAISessionItem] = []
  private(set) var sections: [AgentHistory.Section] = []
  private(set) var collapsedFolders: Set<String> = []
  private(set) var selectedStop: Stop?
  /// The choice the page opened with, which nobody has walked to or pointed at.
  private(set) var isFirstChoice = true
  private(set) var automations: [AutomationListRow] = []
  private(set) var suggestions: [String] = []
  private(set) var hasToDos = false
  private(set) var tickedToDos: Set<UUID> = []
  private var tickedChats: [UUID: NowFeed.Urgency] = [:]
  private(set) var folderOrder: AgentHistory.FolderOrder = .mostChats
  private(set) var chatOrder: AgentHistory.ChatOrder = .recent
  private(set) var returnTo: UUID?
  private(set) var all: [BolttyAISessionItem] = []

  var searchTranscript: ((UUID) -> ConversationTranscript?)?
  private var transcripts: [UUID: ConversationTranscript] = [:]
  private var held: [BolttyAISessionItem]?
  private var heldAutomations: [UUID]?
  private var keyboardAnchor: CGPoint?

  enum Stop: Equatable { case chat(UUID), folder(String), automation(UUID), suggestion(String) }

  var stops: [Stop] {
    if query == nil, page == .upNext {
      return automations.isEmpty ? suggestions.map { .suggestion($0) } : automations.map { .automation($0.id) }
    }
    guard query == nil, page == .chats else { return rows.map { .chat($0.id) } }
    return sections.flatMap { section in
      (section.isFolder ? [Stop.folder(section.id)] : []) + section.items.map { Stop.chat($0.id) }
    }
  }

  var selectedID: UUID? { if case .chat(let id) = selectedStop { id } else { nil } }
  var selectedFolder: String? { if case .folder(let id) = selectedStop { id } else { nil } }

  /// The chat the chosen row stands for: itself, or a to-do's latest run.
  var selectedChat: UUID? {
    if case .automation(let id) = selectedStop { return automations.first { $0.id == id }?.latestChat }
    return selectedID
  }

  var selectedIndex: Int? { selectedID.flatMap { id in rows.firstIndex { $0.id == id } } }
  var selected: BolttyAISessionItem? { selectedIndex.map { rows[$0] } }
  var isBrowsing: Bool { query == nil }

  func snippet(for item: BolttyAISessionItem) -> String? {
    guard let query, !item.title.localizedCaseInsensitiveContains(query.trimmingCharacters(in: .whitespacesAndNewlines))
    else { return nil }
    guard let transcript = transcripts[item.id] ?? searchTranscript?(item.id) else {
      return BolttyAISessionList.snippet(of: query, in: item.subtitle)
    }
    let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return transcript.messages.last { $0.containsText(words) }
      .flatMap { BolttyAISessionList.snippet(of: words, in: $0.plainText) }
  }
  var hoverIsQuiet: Bool { keyboardAnchor != nil }
  var isAtTop: Bool { selectedStop.map { stops.firstIndex(of: $0) ?? 0 } ?? -1 <= 0 }

  func isTicked(_ item: BolttyAISessionItem) -> Bool { item.isTicked || tickedChats[item.id] != nil }
  func isTicked(_ row: AutomationListRow) -> Bool { row.isTicked || tickedToDos.contains(row.id) }

  mutating func tick(_ stop: Stop, _ isTicked: Bool) {
    switch stop {
    case .chat(let id):
      tickedChats[id] = isTicked ? all.first { $0.id == id }.flatMap(NowFeed.urgency) ?? .done : nil
    case .automation(let id):
      if isTicked { tickedToDos.insert(id) } else { tickedToDos.remove(id) }
    case .folder, .suggestion: break
    }
  }

  var listedItems: [BolttyAISessionItem] {
    guard listed != AgentHistory.tabOrder else { return all }
    let hidden = Set(AgentHistory.tabOrder).subtracting(listed)
    return all.filter { !hidden.contains($0.agent) }
  }

  var pages: [HistoryPage] { HistoryPage.offered(groups: listed.count > 1 || listedItems.contains(where: \.isGroup)) }

  mutating func update(_ items: [BolttyAISessionItem], transcripts: [UUID: ConversationTranscript]) {
    if isOpen, let held, !held.isEmpty {
      all = BolttyAISessionList.holding(items, to: held)
    } else {
      all = items
    }
    if isOpen { held = all }
    // It has news again since its tick: a failure, or more work.
    for item in all where tickedChats[item.id] != nil && !item.isTicked && NowFeed.urgency(item) != nil {
      tickedChats[item.id] = nil
    }
    self.transcripts = transcripts
    if isOpen { refresh(keepingSelection: true) }
  }

  mutating func setAutomations(_ next: [AutomationListRow], suggestions offered: [String], hasToDos: Bool = false) {
    let order = isOpen ? heldAutomations ?? [] : []
    let place = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    automations = next.enumerated()
      .sorted { a, b in (place[a.element.id] ?? -1, a.offset) < (place[b.element.id] ?? -1, b.offset) }
      .map(\.element)
    suggestions = offered
    self.hasToDos = hasToDos
    heldAutomations = isOpen ? automations.map(\.id) : nil
    if isOpen, query == nil, page == .upNext, !(selectedStop.map(stops.contains) ?? false) {
      selectedStop = stops.first
    }
  }

  mutating func open(query: String? = nil) {
    if !isOpen {
      held = all
      page = query == nil && returnTo == nil ? HistoryPage.opening(for: listedItems)
        : query == nil && all.first { $0.id == returnTo }?.isGroup == true ? .groups : .chats
    }
    isOpen = true
    self.query = query
    isFirstChoice = true
    refresh(keepingSelection: false)
  }

  mutating func close() {
    isOpen = false
    held = nil
    heldAutomations = nil
    tickedToDos = []
    tickedChats = [:]
    keyboardAnchor = nil
    showNothing()
  }

  mutating func showNothing() {
    rows = []
    sections = []
    selectedStop = nil
  }

  @discardableResult
  mutating func setListed(_ agents: [AgentId]) -> Bool {
    let agents = agents.isEmpty ? AgentHistory.tabOrder : agents
    guard agents != listed else { return false }
    listed = agents
    if isOpen { refresh(keepingSelection: true) }
    return true
  }

  mutating func search(_ query: String?, keepingSelection: Bool) {
    self.query = query
    if query != nil { page = .chats }
    if isOpen { refresh(keepingSelection: keepingSelection) }
  }

  @discardableResult
  mutating func choose(page newPage: HistoryPage) -> Bool {
    guard newPage != page else { return false }
    page = newPage
    isFirstChoice = true
    if isOpen { refresh(keepingSelection: false) }
    return true
  }

  mutating func stepPage(by delta: Int, pointer: CGPoint) -> Bool {
    let next = page.stepped(by: delta, among: pages)
    guard next != page else { return false }
    keyboardAnchor = pointer
    return choose(page: next)
  }

  mutating func move(by delta: Int, pointer: CGPoint) -> Stop? {
    let stops = stops
    guard !stops.isEmpty else { return nil }
    let at = selectedStop.flatMap { stops.firstIndex(of: $0) } ?? -1
    let next = stops[min(max(at + delta, 0), stops.count - 1)]
    guard next != selectedStop else { return nil }
    isFirstChoice = false
    selectedStop = next
    keyboardAnchor = pointer
    return next
  }

  mutating func moveToEnd(last: Bool, pointer: CGPoint) -> Stop? {
    let ends = query == nil && page == .upNext ? stops : rows.map { .chat($0.id) }
    guard let end = last ? ends.last : ends.first, end != selectedStop else { return nil }
    isFirstChoice = false
    selectedStop = end
    keyboardAnchor = pointer
    return end
  }

  mutating func sort(folders: AgentHistory.FolderOrder, chats: AgentHistory.ChatOrder) {
    guard folders != folderOrder || chats != chatOrder else { return }
    folderOrder = folders
    chatOrder = chats
    if isOpen { refresh(keepingSelection: true) }
  }

  mutating func hover(_ stop: Stop, pointer: CGPoint) -> Bool {
    guard stops.contains(stop) else { return false }
    if let anchor = keyboardAnchor, abs(anchor.x - pointer.x) < 0.1, abs(anchor.y - pointer.y) < 0.1 {
      return false
    }
    keyboardAnchor = nil
    let wasFirst = isFirstChoice
    isFirstChoice = false
    guard stop != selectedStop else { return wasFirst }
    selectedStop = stop
    return true
  }

  mutating func reselect(_ id: UUID) -> Bool {
    guard rows.contains(where: { $0.id == id }) else { return false }
    selectedStop = .chat(id)
    return true
  }

  mutating func toggleFolder(_ id: String) {
    if collapsedFolders.remove(id) == nil { collapsedFolders.insert(id) }
    refresh(keepingSelection: true)
  }

  mutating func setAllFolders(collapsed: Bool) {
    collapsedFolders = collapsed ? Set(sections.filter(\.isFolder).map(\.id)) : []
    refresh(keepingSelection: true)
  }

  mutating func enteredChat(_ id: UUID) {
    if isOpen { returnTo = id }
  }

  mutating func takeReturn() -> UUID? {
    defer { returnTo = nil }
    return returnTo
  }

  mutating func forgetReturn() { returnTo = nil }

  private static func groups(_ items: [BolttyAISessionItem]) -> [BolttyAISessionItem] {
    let groups = items.filter(\.isGroup)
    return groups.filter { $0.pinnedAt != nil }.sorted { $0.pinnedAt! < $1.pinnedAt! } + groups.filter { $0.pinnedAt == nil }
  }

  private mutating func refresh(keepingSelection: Bool) {
    let previous = keepingSelection ? selectedStop : nil
    let newSections: [AgentHistory.Section]
    let newRows: [BolttyAISessionItem]
    if let query {
      newSections = []
      let kept = transcripts
      let search = searchTranscript
      newRows = BolttyAISessionList.namedFirst(
        BolttyAISessionList.filter(listedItems, transcript: { kept[$0] ?? search?($0) }, query: query), query: query)
    } else {
      switch page {
      case .chats: newSections = AgentHistory.sections(
        listedItems.filter { !$0.isGroup }, collapsed: collapsedFolders, folders: folderOrder, chats: chatOrder)
      case .active, .upNext, .groups: newSections = []
      }
      newRows = switch page {
      case .active: NowFeed.rows(listedItems, ticked: tickedChats)
      case .groups: Self.groups(listedItems)
      case .chats, .upNext: newSections.flatMap(\.items)
      }
    }
    rows = newRows
    sections = newSections
    if let previous, stops.contains(previous) {
      selectedStop = previous
    } else if query == nil, page == .upNext {
      selectedStop = stops.first
    } else if query == nil, let current = rows.first(where: \.isCurrent) {
      selectedStop = .chat(current.id)
    } else {
      selectedStop = rows.first.map { .chat($0.id) }
    }
  }
}
