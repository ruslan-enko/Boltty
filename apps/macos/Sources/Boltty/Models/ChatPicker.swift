import CoreGraphics
import Foundation

struct ChatPicker {
  private(set) var isOpen = false
  private(set) var page: HistoryPage = .chats
  /// The agent filter on the Chats page; nil is every agent.
  private(set) var tab: AgentId?
  private(set) var listed = AgentHistory.tabOrder
  private(set) var query: String?
  private(set) var rows: [BolttyAISessionItem] = []
  private(set) var sections: [AgentHistory.Section] = []
  private(set) var collapsedFolders: Set<String> = []
  private(set) var selectedID: UUID?
  private(set) var selectedFolder: String?
  private(set) var folderOrder: AgentHistory.FolderOrder = .mostChats
  private(set) var chatOrder: AgentHistory.ChatOrder = .recent
  private(set) var returnTo: UUID?
  private(set) var all: [BolttyAISessionItem] = []

  var searchTranscript: ((UUID) -> ConversationTranscript?)?
  private var transcripts: [UUID: ConversationTranscript] = [:]
  private var held: [BolttyAISessionItem]?
  private var keyboardAnchor: CGPoint?

  enum Stop: Equatable { case chat(UUID), folder(String) }

  var stops: [Stop] {
    guard query == nil, page == .chats else { return rows.map { .chat($0.id) } }
    return sections.flatMap { section in
      (section.isFolder ? [Stop.folder(section.id)] : []) + section.items.map { Stop.chat($0.id) }
    }
  }

  var selectedStop: Stop? { selectedFolder.map(Stop.folder) ?? selectedID.map(Stop.chat) }

  var selectedIndex: Int? { selectedID.flatMap { id in rows.firstIndex { $0.id == id } } }
  var selected: BolttyAISessionItem? { selectedIndex.map { rows[$0] } }
  var isBrowsing: Bool { query == nil }
  var showsFaces: Bool { isBrowsing && (tab == nil || page != .chats) }
  var nowBadge: Int { NowFeed.badge(listedItems) }
  var hoverIsQuiet: Bool { keyboardAnchor != nil }
  var isAtTop: Bool { selectedStop.map { stops.firstIndex(of: $0) ?? 0 } ?? -1 <= 0 }
  var tabs: [AgentHistory.Tab] { AgentHistory.tabs(listedItems, agents: listed) }

  var listedItems: [BolttyAISessionItem] {
    guard listed != AgentHistory.tabOrder else { return all }
    let hidden = Set(AgentHistory.tabOrder).subtracting(listed)
    return all.filter { !hidden.contains($0.agent) }
  }

  mutating func update(_ items: [BolttyAISessionItem], transcripts: [UUID: ConversationTranscript]) {
    if isOpen, let held, !held.isEmpty {
      all = BolttyAISessionList.holding(items, to: held)
    } else {
      all = items
    }
    if isOpen { held = all }
    self.transcripts = transcripts
    if isOpen { refresh(keepingSelection: true) }
  }

  mutating func open(query: String? = nil) {
    if !isOpen {
      held = all
      page = query == nil && returnTo == nil ? HistoryPage.opening(for: listedItems) : .chats
    }
    isOpen = true
    self.query = query
    refresh(keepingSelection: false)
  }

  mutating func close() {
    isOpen = false
    held = nil
    keyboardAnchor = nil
    showNothing()
  }

  mutating func showNothing() {
    rows = []
    sections = []
    selectedID = nil
    selectedFolder = nil
  }

  @discardableResult
  mutating func setListed(_ agents: [AgentId]) -> Bool {
    let agents = agents.isEmpty ? AgentHistory.tabOrder : agents
    guard agents != listed else { return false }
    listed = agents
    if let chosen = tab, agents.count < 2 || !agents.contains(chosen) { tab = nil }
    if isOpen { refresh(keepingSelection: true) }
    return true
  }

  mutating func search(_ query: String?, keepingSelection: Bool) {
    self.query = query
    if query != nil { page = .chats }
    if isOpen { refresh(keepingSelection: keepingSelection) }
  }

  @discardableResult
  mutating func choose(tab agent: AgentId?) -> Bool {
    guard agent != tab else { return false }
    tab = agent
    if isOpen { refresh(keepingSelection: false) }
    return true
  }

  @discardableResult
  mutating func choose(page newPage: HistoryPage) -> Bool {
    guard newPage != page else { return false }
    page = newPage
    if isOpen { refresh(keepingSelection: false) }
    return true
  }

  mutating func stepPage(by delta: Int, pointer: CGPoint) -> Bool {
    let next = page.stepped(by: delta)
    guard next != page else { return false }
    keyboardAnchor = pointer
    return choose(page: next)
  }

  mutating func stepTab(by delta: Int, pointer: CGPoint) -> Bool {
    let agent = AgentHistory.adjacentTab(to: tab, by: delta, among: listed)
    guard agent != tab else { return false }
    keyboardAnchor = pointer
    return choose(tab: agent)
  }

  mutating func highlight(at index: Int, pointer: CGPoint) -> BolttyAISessionItem? {
    guard rows.indices.contains(index), index != selectedIndex || selectedFolder != nil else { return nil }
    selectedID = rows[index].id
    selectedFolder = nil
    keyboardAnchor = pointer
    return rows[index]
  }

  mutating func move(by delta: Int, pointer: CGPoint) -> Stop? {
    let stops = stops
    guard !stops.isEmpty else { return nil }
    let at = selectedStop.flatMap { stops.firstIndex(of: $0) } ?? -1
    let next = stops[min(max(at + delta, 0), stops.count - 1)]
    guard next != selectedStop else { return nil }
    select(next)
    keyboardAnchor = pointer
    return next
  }

  private mutating func select(_ stop: Stop) {
    switch stop {
    case let .chat(id): selectedID = id; selectedFolder = nil
    case let .folder(id): selectedFolder = id; selectedID = nil
    }
  }

  mutating func hoverFolder(_ id: String, pointer: CGPoint) -> Bool {
    guard sections.contains(where: { $0.id == id && $0.isFolder }) else { return false }
    if let anchor = keyboardAnchor, abs(anchor.x - pointer.x) < 0.1, abs(anchor.y - pointer.y) < 0.1 {
      return false
    }
    keyboardAnchor = nil
    guard selectedFolder != id else { return false }
    select(.folder(id))
    return true
  }

  mutating func sort(folders: AgentHistory.FolderOrder, chats: AgentHistory.ChatOrder) {
    guard folders != folderOrder || chats != chatOrder else { return }
    folderOrder = folders
    chatOrder = chats
    if isOpen { refresh(keepingSelection: true) }
  }

  mutating func hover(_ id: UUID, pointer: CGPoint) -> Bool {
    guard rows.contains(where: { $0.id == id }) else { return false }
    if let anchor = keyboardAnchor, abs(anchor.x - pointer.x) < 0.1, abs(anchor.y - pointer.y) < 0.1 {
      return false
    }
    keyboardAnchor = nil
    guard id != selectedID else { return false }
    select(.chat(id))
    return true
  }

  mutating func reselect(_ id: UUID) -> Bool {
    guard rows.contains(where: { $0.id == id }) else { return false }
    select(.chat(id))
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

  private mutating func refresh(keepingSelection: Bool) {
    let previous = keepingSelection ? selectedID : nil
    let previousFolder = keepingSelection ? selectedFolder : nil
    let newSections: [AgentHistory.Section]
    let newRows: [BolttyAISessionItem]
    if let query {
      newSections = []
      let kept = transcripts
      let search = searchTranscript
      newRows = BolttyAISessionList.filter(listedItems, transcript: { kept[$0] ?? search?($0) }, query: query)
    } else {
      switch page {
      case .now: newSections = NowFeed.sections(listedItems)
      case .chats: newSections = AgentHistory.sections(
        listedItems, agent: tab, collapsed: collapsedFolders, folders: folderOrder, chats: chatOrder)
      case .automations: newSections = []
      }
      newRows = newSections.flatMap(\.items)
    }
    rows = newRows
    sections = newSections
    selectedFolder = nil
    if let previousFolder, query == nil, sections.contains(where: { $0.id == previousFolder }) {
      selectedID = nil
      selectedFolder = previousFolder
    } else if let previous, rows.contains(where: { $0.id == previous }) {
      selectedID = previous
    } else if query == nil, let current = rows.first(where: \.isCurrent) {
      selectedID = current.id
    } else {
      selectedID = rows.first?.id
    }
  }
}
