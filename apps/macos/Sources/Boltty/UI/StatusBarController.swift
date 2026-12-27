import AppKit

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
  private var item: NSStatusItem?
  private var menu: NSMenu?
  private var isOpen = false
  private var isStale = false
  private(set) var snapshot = StatusBarSnapshot.idle

  /// What goes on, first in the menu; nothing of it until the app has its chats.
  var live: TrayMenuItems? {
    didSet { redraw() }
  }

  var onSettings: (() -> Void)?
  var onCheckForUpdates: (() -> Void)?
  var onQuit: (() -> Void)?

  var updateOffer: AppUpdater.Offer? {
    didSet {
      guard updateOffer != oldValue else { return }
      redraw()
    }
  }

  var menuTitlesForTesting: [String] {
    menu?.items.map(\.title) ?? []
  }

  var menuItemsForTesting: [NSMenuItem] {
    menu?.items ?? []
  }

  func install() {
    guard item == nil else { return }
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    statusItem.button?.setAccessibilityIdentifier("boltty.statusItem")
    statusItem.button?.target = self
    statusItem.button?.action = #selector(pressed)
    statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
    item = statusItem
    redraw()
  }

  func attach(_ chat: ChatWorkspaceCoordinator) {
    chat.onStatusSnapshotChange = { [weak self] snapshot in
      self?.apply(snapshot: snapshot)
    }
    isStoreReadOnly = chat.store.isReadOnly
    snapshot = chat.statusSnapshot
    redraw()
  }

  private(set) var isStoreReadOnly = false

  func apply(snapshot: StatusBarSnapshot) {
    guard snapshot != self.snapshot else { return }
    self.snapshot = snapshot
    redraw()
  }

  private func redraw() {
    guard let item else { return }
    updateIcon()
    guard !isOpen else { return isStale = true }
    isStale = false
    menu = buildMenu()
  }

  func showMenu() {
    guard let item, let menu else { return }
    item.menu = menu
    item.button?.performClick(nil)
    item.menu = nil
  }

  func menuWillOpen(_ menu: NSMenu) {
    isOpen = true
    live?.open()
  }

  /// The pressed row's action comes after this, so the menu is built anew only then.
  func menuDidClose(_ menu: NSMenu) {
    isOpen = false
    live?.close()
    guard isStale else { return }
    DispatchQueue.main.async { [weak self] in self?.redraw() }
  }

  func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
    for case let chat as TrayChatItem in menu.items { chat.isLit = chat === item }
  }

  @objc private func pressed() {
    showMenu()
  }

  func remove() {
    if let item {
      NSStatusBar.system.removeStatusItem(item)
    }
    item = nil
  }

  private func updateIcon() {
    guard let item else { return }
    if let button = item.button {
      button.image = StatusBarIconRenderer.image(state: snapshot.iconState)
      button.alphaValue = 1
      button.toolTip = snapshot.accessibilityLabel
      button.setAccessibilityLabel(snapshot.accessibilityLabel)
    }
  }

  private func buildMenu() -> NSMenu {
    let menu = NSMenu(title: "Boltty")
    menu.autoenablesItems = false
    menu.delegate = self
    live?.fill(menu)
    if isStoreReadOnly {
      let readOnly = addItem(
        to: menu,
        title: String(localized: "Another Boltty is open. Chats here are read-only."),
        action: nil,
        icon: .lock
      )
      readOnly.isEnabled = false
      readOnly.toolTip = String(localized: "Chats can be read. New ones won't be saved until that Boltty quits.")
    }

    addItem(to: menu, title: String(localized: "Settings…"), action: #selector(openSettings), icon: .settings)
    switch updateOffer {
    case let .download(version):
      addItem(
        to: menu,
        title: String(localized: "Download Boltty \(version)…"),
        action: #selector(checkForUpdates),
        icon: .arrowDownCircle
      )
    case let .install(version):
      addItem(
        to: menu,
        title: String(localized: "Install Boltty \(version)…"),
        action: #selector(checkForUpdates),
        icon: .arrowDownCircle
      )
    case let .installing(version):
      addItem(
        to: menu,
        title: String(localized: "Installing Boltty \(version)…"),
        action: nil,
        icon: .arrowDownCircle
      )
    case let .check(enabled):
      let check = addItem(
        to: menu,
        title: String(localized: "Check for Updates…"),
        action: #selector(checkForUpdates),
        icon: .sync
      )
      check.isEnabled = enabled
    case nil:
      break
    }
    menu.addItem(.separator())
    addItem(to: menu, title: String(localized: "Quit Boltty"), action: #selector(quitApp), icon: .power)
    return menu
  }

  @discardableResult
  private func addItem(
    to menu: NSMenu,
    title: String,
    action: Selector?,
    keyEquivalent: String = "",
    icon: BolttyIcon? = nil,
    image: NSImage? = nil
  ) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
    item.target = self
    item.isEnabled = action != nil
    if #available(macOS 27, *) { item.preferredImageVisibility = .visible }
    if let image {
      item.image = image
    } else if let icon {
      item.image = TrayRow.icon(icon)
    }
    menu.addItem(item)
    return item
  }

  @objc private func openSettings() { onSettings?() }
  @objc private func checkForUpdates() { onCheckForUpdates?() }
  @objc private func quitApp() { onQuit?() }
}
