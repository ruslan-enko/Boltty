import Foundation

enum AgentHistory {
  static let tabOrder: [AgentId] = [.claude, .codex, .opencode, .grok, .antigravity]

  static func listed(enabled: Set<String>, installed: Set<String>?) -> [AgentId] {
    let shown = tabOrder.filter {
      enabled.contains($0.rawValue) && (installed?.contains($0.rawValue) ?? true)
    }
    return shown.isEmpty ? tabOrder : shown
  }

  static func stops(for agents: [AgentId]) -> [AgentId?] {
    agents.count == 1 ? [agents[0]] : [nil] + agents.map { Optional($0) }
  }

  static func adjacentTab(to current: AgentId?, by delta: Int, among agents: [AgentId] = tabOrder) -> AgentId? {
    let stops = stops(for: agents)
    let index = stops.firstIndex(of: current) ?? 0
    return stops[min(max(index + delta, 0), stops.count - 1)]
  }

  struct Tab: Equatable, Identifiable, Sendable {
    let agent: AgentId
    let count: Int
    var attention = 0
    var id: AgentId { agent }
    var title: String { agent.shortDisplayName }
    var isEmpty: Bool { count == 0 }
  }

  struct Section: Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let items: [BolttyAISessionItem]
    var folder: String?
    var count = 0
    var collapsed = false

    var isFolder: Bool { folder != nil }
  }

  static func tabs(_ items: [BolttyAISessionItem], agents: [AgentId] = tabOrder) -> [Tab] {
    var counts: [AgentId: Int] = [:]
    var attention: [AgentId: Int] = [:]
    for item in items {
      counts[item.agent, default: 0] += 1
      if item.hasUnread || item.state == .blocked { attention[item.agent, default: 0] += 1 }
    }
    return agents.map {
      Tab(agent: $0, count: counts[$0] ?? 0, attention: attention[$0] ?? 0)
    }
  }

  /// Pinned first, then a section per folder, the folder with the most chats first; a folder of
  /// more than `foldedCount` shows only its newest until it is opened (`open`).
  enum FolderOrder: String, CaseIterable, Sendable { case mostChats, name, recent }
  enum ChatOrder: String, CaseIterable, Sendable { case recent, name }

  static func sections(
    _ items: [BolttyAISessionItem], agent: AgentId? = nil, collapsed: Set<String> = [],
    folders folderOrder: FolderOrder = .mostChats, chats chatOrder: ChatOrder = .recent
  ) -> [Section] {
    let kept = agent.map { wanted in items.filter { $0.agent == wanted } } ?? items
    let pinned = kept.filter { $0.pinnedAt != nil }.sorted { $0.pinnedAt! < $1.pinnedAt! }

    var order: [String] = []
    var byFolder: [String: [BolttyAISessionItem]] = [:]
    for item in kept where item.pinnedAt == nil {
      let path = item.workingDirectory.map { ($0 as NSString).standardizingPath } ?? ""
      if byFolder[path] == nil { order.append(path) }
      byFolder[path, default: []].append(item)
    }
    func label(_ path: String) -> String { path.isEmpty ? String(localized: "No Folder") : ChatFolder.label(for: path) }
    let ranked: [String]
    switch folderOrder {
    case .recent:
      ranked = order
    case .name:
      ranked = order.sorted { label($0).localizedStandardCompare(label($1)) == .orderedAscending }
    case .mostChats:
      ranked = order.enumerated()
        .sorted { a, b in
          let left = byFolder[a.element]!.count, right = byFolder[b.element]!.count
          return left != right ? left > right : a.offset < b.offset
        }
        .map(\.element)
    }

    var sections: [Section] = pinned.isEmpty
      ? [] : [Section(id: pinnedID, title: String(localized: "Pinned"), items: pinned)]
    for path in ranked {
      var all = byFolder[path]!
      if chatOrder == .name { all.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }
      let id = folderID(path)
      let shut = collapsed.contains(id)
      sections.append(Section(
        id: id, title: label(path),
        items: shut ? [] : all, folder: path, count: all.count, collapsed: shut))
    }
    return sections
  }

  static func folderID(_ path: String) -> String { "folder:" + path }

  static let pinnedID = "pinned"
  static let pinLimit = 5
}
