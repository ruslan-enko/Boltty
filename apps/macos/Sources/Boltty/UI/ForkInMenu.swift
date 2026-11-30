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

  private static func face(of agent: AgentId) -> NSImage? {
    guard let face = MascotSnapshotCache.image(MascotLook.face(for: agent), size: faceSide, scale: 2)
    else { return nil }
    return NSImage(cgImage: face, size: NSSize(width: faceSide, height: faceSide))
  }
}
