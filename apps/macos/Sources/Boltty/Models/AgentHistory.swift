import Foundation

enum AgentHistory {
  static let tabOrder: [AgentId] = [.claude, .codex, .opencode, .grok, .antigravity]

  static func listed(enabled: Set<String>, installed: Set<String>?) -> [AgentId] {
    let shown = tabOrder.filter {
      enabled.contains($0.rawValue) && (installed?.contains($0.rawValue) ?? true)
    }
    return shown.isEmpty ? tabOrder : shown
  }

  struct Section: Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let items: [BolttyAISessionItem]
    var folder: String?
    var count = 0
    var collapsed = false
    var lead: BolttyAISessionItem?

    var isFolder: Bool { folder != nil }
  }

  enum FolderOrder: String, CaseIterable, Sendable { case mostChats, name, recent }
  enum ChatOrder: String, CaseIterable, Sendable { case recent, name }

  static func sections(
    _ items: [BolttyAISessionItem], collapsed: Set<String> = [],
    folders folderOrder: FolderOrder = .mostChats, chats chatOrder: ChatOrder = .recent
  ) -> [Section] {
    let pinned = items.filter { $0.pinnedAt != nil }.sorted { $0.pinnedAt! < $1.pinnedAt! }

    var order: [String] = []
    var byFolder: [String: [BolttyAISessionItem]] = [:]
    for item in items where item.pinnedAt == nil {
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
        items: shut ? [] : all, folder: path, count: all.count, collapsed: shut,
        lead: shut ? NowFeed.rows(all).first : nil))
    }
    return sections
  }

  static func folderID(_ path: String) -> String { "folder:" + path }

  static let pinnedID = "pinned"
  static let pinLimit = 5
}
