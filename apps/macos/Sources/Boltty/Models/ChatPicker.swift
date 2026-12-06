import CoreGraphics
import Foundation

struct ChatPicker {
  private(set) var isOpen = false
  private(set) var tab: AgentId?
  private(set) var listed = AgentHistory.tabOrder
  private(set) var query: String?
  private(set) var rows: [BolttyAISessionItem] = []
  private(set) var sections: [AgentHistory.Section] = []
  private(set) var selectedID: UUID?
  private(set) var returnTo: UUID?
  private(set) var all: [BolttyAISessionItem] = []

  var searchTranscript: ((UUID) -> ConversationTranscript?)?
  private var transcripts: [UUID: ConversationTranscript] = [:]
  private var held: [BolttyAISessionItem]?
  private var keyboardAnchor: CGPoint?

  var selectedIndex: Int? { selectedID.flatMap { id in rows.firstIndex { $0.id == id } } }
  var selected: BolttyAISessionItem? { selectedIndex.map { rows[$0] } }
  var isBrowsing: Bool { query == nil }
  var showsFaces: Bool { isBrowsing && tab == nil }
  var hoverIsQuiet: Bool { keyboardAnchor != nil }
  var isAtTop: Bool { (selectedIndex ?? -1) <= 0 }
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
    if !isOpen { held = all }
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
  }

  @discardableResult
  mutating func setListed(_ agents: [AgentId]) -> Bool {
    let agents = agents.isEmpty ? AgentHistory.tabOrder : agents
    guard agents != listed else { return false }
    listed = agents
    let stops = AgentHistory.stops(for: agents)
    if !stops.contains(tab) { tab = stops.first ?? nil }
    if isOpen { refresh(keepingSelection: true) }
    return true
  }

  mutating func search(_ query: String?, keepingSelection: Bool) {
    self.query = query
    if isOpen { refresh(keepingSelection: keepingSelection) }
  }

  @discardableResult
  mutating func choose(tab agent: AgentId?) -> Bool {
    guard agent != tab else { return false }
    tab = agent
    if isOpen { refresh(keepingSelection: false) }
    return true
  }

  mutating func stepTab(by delta: Int, pointer: CGPoint) -> Bool {
    let agent = AgentHistory.adjacentTab(to: tab, by: delta, among: listed)
    guard agent != tab else { return false }
    keyboardAnchor = pointer
    return choose(tab: agent)
  }

  mutating func highlight(at index: Int, pointer: CGPoint) -> BolttyAISessionItem? {
    guard rows.indices.contains(index), index != selectedIndex else { return nil }
    selectedID = rows[index].id
    keyboardAnchor = pointer
    return rows[index]
  }

  mutating func move(by delta: Int, pointer: CGPoint) -> BolttyAISessionItem? {
    guard !rows.isEmpty else { return nil }
    return highlight(at: min(max((selectedIndex ?? -1) + delta, 0), rows.count - 1), pointer: pointer)
  }

  mutating func hover(_ id: UUID, pointer: CGPoint) -> Bool {
    guard rows.contains(where: { $0.id == id }) else { return false }
    if let anchor = keyboardAnchor, abs(anchor.x - pointer.x) < 0.1, abs(anchor.y - pointer.y) < 0.1 {
      return false
    }
    keyboardAnchor = nil
    guard id != selectedID else { return false }
    selectedID = id
    return true
  }

  mutating func reselect(_ id: UUID) -> Bool {
    guard rows.contains(where: { $0.id == id }) else { return false }
    selectedID = id
    return true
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
    let newSections: [AgentHistory.Section]
    let newRows: [BolttyAISessionItem]
    if let query {
      newSections = []
      let kept = transcripts
      let search = searchTranscript
      newRows = BolttyAISessionList.filter(listedItems, transcript: { kept[$0] ?? search?($0) }, query: query)
    } else {
      newSections = AgentHistory.sections(listedItems, agent: tab)
      newRows = newSections.flatMap(\.items)
    }
    rows = newRows
    sections = newSections
    if let previous, rows.contains(where: { $0.id == previous }) {
      selectedID = previous
    } else if query == nil, let current = rows.first(where: \.isCurrent) {
      selectedID = current.id
    } else {
      selectedID = rows.first?.id
    }
  }
}
