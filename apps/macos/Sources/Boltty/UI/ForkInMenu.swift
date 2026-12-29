import AppKit

@MainActor
enum ForkInMenu {
  static let chatTitle = String(localized: "Fork Chat In")
  static let hereTitle = String(localized: "Fork from Here In")
  static let faceSide: CGFloat = 16

  static func item(fromHere: Bool, agents: [AgentId], choose: @escaping (AgentId) -> Void) -> NSMenuItem? {
    guard let first = agents.first else { return nil }
    guard agents.count > 1 else {
      let name = first.shortDisplayName
      let title = fromHere
        ? String(localized: "Fork from Here in \(name)")
        : String(localized: "Fork Chat in \(name)")
      return WorkingDirectoryMenuItem(title: title) { choose(first) }
    }
    let item = NSMenuItem(title: fromHere ? hereTitle : chatTitle, action: nil, keyEquivalent: "")
    let menu = NSMenu(title: item.title)
    menu.autoenablesItems = false
    for agent in agents {
      let row = WorkingDirectoryMenuItem(title: agent.shortDisplayName) { choose(agent) }
      row.image = face(of: agent)
      menu.addItem(row)
    }
    item.submenu = menu
    return item
  }

  static let checkTitle = String(localized: "Check With")

  static func check(by agents: [AgentId], choose: @escaping (AgentId) -> Void) -> NSMenuItem? {
    guard let first = agents.first else { return nil }
    guard agents.count > 1 else {
      let item = WorkingDirectoryMenuItem(title: String(localized: "Check with \(first.shortDisplayName)")) { choose(first) }
      item.image = face(of: first)
      return item
    }
    let item = NSMenuItem(title: checkTitle, action: nil, keyEquivalent: "")
    item.submenu = checkers(agents, choose: choose)
    return item
  }

  static func checkers(_ agents: [AgentId], choose: @escaping (AgentId) -> Void) -> NSMenu {
    let menu = NSMenu(title: checkTitle)
    menu.autoenablesItems = false
    for agent in agents {
      let row = WorkingDirectoryMenuItem(title: agent.shortDisplayName) { choose(agent) }
      row.image = face(of: agent)
      menu.addItem(row)
    }
    return menu
  }

  static let membersTitle = String(localized: "Add Agent")

  static func members(_ members: GroupMembers, set: @escaping (AgentId, Bool) -> Void) -> NSMenuItem? {
    guard !members.with.isEmpty || !members.addable.isEmpty else { return nil }
    let item = NSMenuItem(title: membersTitle, action: nil, keyEquivalent: "")
    let menu = NSMenu(title: membersTitle)
    menu.autoenablesItems = false
    for (agent, isIn) in members.with.map({ ($0, true) }) + members.addable.map({ ($0, false) }) {
      let row = WorkingDirectoryMenuItem(title: agent.shortDisplayName) { set(agent, !isIn) }
      row.image = face(of: agent)
      row.state = isIn ? .on : .off
      row.isEnabled = !isIn || !members.isAtWork
      menu.addItem(row)
    }
    item.submenu = menu
    return item
  }

  static func face(of agent: AgentId, side: CGFloat = faceSide) -> NSImage? {
    guard let face = MascotSnapshotCache.image(MascotLook.face(for: agent), size: side, scale: 2)
    else { return nil }
    return NSImage(cgImage: face, size: NSSize(width: side, height: side))
  }
}
