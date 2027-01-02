import AppKit

struct PaletteAction {
  let title: String
  var icon: BolttyIcon
  var face: AgentId?
  var image: NSImage?
  var section: String
  var detail = ""
  var keys: String?
  var isEnabled = true
  var page: (@MainActor () -> [PaletteAction])?
  var run: (@MainActor () -> Void)?

  init(
    _ title: String, icon: BolttyIcon, section: String, detail: String = "", keys: String? = nil,
    face: AgentId? = nil, isEnabled: Bool = true,
    run: (@MainActor () -> Void)? = nil, page: (@MainActor () -> [PaletteAction])? = nil
  ) {
    self.title = title
    self.icon = icon
    self.section = section
    self.detail = detail
    self.keys = keys
    self.face = face
    self.isEnabled = isEnabled
    self.page = page
    self.run = run
  }

  func matches(_ query: String) -> Bool {
    let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
    guard !needle.isEmpty else { return true }
    let haystack = (title + " " + section + " " + detail).lowercased()
    if haystack.contains(needle) { return true }
    var rest = Substring(title.lowercased())
    for character in needle where character != " " {
      guard let found = rest.firstIndex(of: character) else { return false }
      rest = rest[rest.index(after: found)...]
    }
    return true
  }
}

@MainActor
final class ActionPalette: NSObject, NSTextFieldDelegate {
  var onClose: (() -> Void)?
  var frame: ((CGFloat) -> NSRect?)?
  var width: (() -> CGFloat?)?

  private weak var host: NSView?
  private let list = ComposerSuggestionList(label: String(localized: "Actions"))
  private let search = ActionSearchField()
  private var pages: [(title: String, actions: [PaletteAction])] = []
  private var shown: [PaletteAction] = []

  var isOpen: Bool { list.superview != nil }

  init(host: NSView) {
    self.host = host
    super.init()
    search.delegate = self
    search.font = appFont(size: AgentPaletteMetrics.typeMeta)
    search.textColor = PaletteInk.primary
    search.isBordered = false
    search.drawsBackground = false
    search.focusRingType = .none
    search.cell?.isScrollable = true
    search.cell?.wraps = false
    search.setAccessibilityLabel(String(localized: "Search actions"))
    list.footer = ActionSearchHolder(search)
    list.onPick = { [weak self] in self?.pick($0) }
  }

  func open(_ actions: [PaletteAction], placeholder: String) {
    guard let host else { return }
    pages = [(placeholder, actions)]
    if list.superview !== host { host.addSubview(list, positioned: .above, relativeTo: nil) }
    showPage()
    if !MotionPreferences.reduceMotion {
      list.alphaValue = 0
      NSAnimationContext.runAnimationGroup { context in
        context.duration = Motion.scaled(Motion.quick)
        list.animator().alphaValue = 1
      }
    }
    host.window?.makeFirstResponder(search)
    wearCaret()
  }

  func close() {
    guard isOpen else { return }
    list.removeFromSuperview()
    pages = []
    shown = []
    onClose?()
  }

  private func showPage() {
    guard let page = pages.last else { return }
    search.stringValue = ""
    search.placeholderString = page.title
    wearCaret()
    filter()
  }

  private func wearCaret() {
    (search.currentEditor() as? NSTextView)?.insertionPointColor = AgentPaletteView.promptTypingTextColor
  }

  private func filter() {
    guard let page = pages.last else { return }
    shown = page.actions.filter { $0.matches(search.stringValue) }
    list.listWidth = width?() ?? AgentPaletteMetrics.mentionWidth
    list.show(shown.map(\.suggestion), keeping: nil)
    let height = list.fittingSize.height
    if let placed = frame?(height) {
      list.frame = placed.integral
    }
  }

  private func pick(_ index: Int) {
    guard shown.indices.contains(index) else { return }
    let action = shown[index]
    guard action.isEnabled else { return NSSound.beep() }
    if let page = action.page {
      pages.append((action.title, page()))
      showPage()
      return
    }
    close()
    action.run?()
  }

  func controlTextDidChange(_ obj: Notification) { filter() }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    switch selector {
    case #selector(NSResponder.moveDown(_:)):
      list.move(by: 1)
    case #selector(NSResponder.moveUp(_:)):
      list.move(by: -1)
    case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
      if list.isEmpty || !list.chosenIsEnabled { NSSound.beep() } else { pick(list.chosenIndex) }
    case #selector(NSResponder.cancelOperation(_:)):
      if pages.count > 1 {
        pages.removeLast()
        showPage()
      } else {
        close()
      }
    case #selector(NSResponder.deleteBackward(_:)) where search.stringValue.isEmpty && pages.count > 1:
      pages.removeLast()
      showPage()
    default:
      return false
    }
    return true
  }

  func controlTextDidEndEditing(_ obj: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self, self.isOpen, self.search.window?.firstResponder !== self.search.currentEditor() else { return }
      self.close()
    }
  }
}

private final class ActionSearchField: NSTextField {}

private final class ActionSearchHolder: NSView {
  private let field: NSTextField

  init(_ field: NSTextField) {
    self.field = field
    super.init(frame: .zero)
    addSubview(field)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layout() {
    super.layout()
    let height = ceil(field.intrinsicContentSize.height)
    field.frame = NSRect(x: 0, y: ((bounds.height - height) / 2).rounded(), width: bounds.width, height: height)
  }
}

private extension PaletteAction {
  var suggestion: ComposerSuggestion {
    ComposerSuggestion(
      icon: icon, title: title, detail: detail, detailKind: .note, section: section, face: face,
      image: image, keys: keys, isEnabled: isEnabled, opensPage: page != nil)
  }
}

@MainActor
enum MenuActions {
  static func actions(
    from menu: NSMenu, section: String, wearsImages: Bool = false, icon: @escaping (NSMenuItem) -> BolttyIcon
  ) -> [PaletteAction] {
    menu.update()
    var current = section
    var found: [PaletteAction] = []
    for (index, item) in menu.items.enumerated() {
      if item.isSeparatorItem || item.isHidden || item.view != nil { continue }
      if item.isSectionHeader {
        current = item.title
        continue
      }
      var action = PaletteAction(
        item.title, icon: item.state == .on ? .check : icon(item), section: current,
        detail: item.subtitle ?? "", keys: keys(of: item), isEnabled: item.isEnabled)
      if item.state != .on, let image = item.image, wearsImages || !image.isTemplate {
        action.image = image.isTemplate ? small(image) : image
      }
      if let submenu = item.submenu {
        let title = item.title
        action.page = { Self.actions(from: submenu, section: title, wearsImages: wearsImages, icon: icon) }
      } else {
        action.run = { [menu] in
          guard index < menu.items.count, menu.items[index] === item else { return }
          menu.performActionForItem(at: index)
        }
      }
      found.append(action)
    }
    return found
  }

  static func small(_ icon: NSImage) -> NSImage? {
    let copy = icon.copy() as? NSImage
    copy?.size = NSSize(width: AgentPaletteMetrics.mentionIconSide, height: AgentPaletteMetrics.mentionIconSide)
    return copy
  }

  static func keys(of item: NSMenuItem) -> String? {
    guard !item.keyEquivalent.isEmpty else { return nil }
    let mask = item.keyEquivalentModifierMask
    var keys = ""
    if mask.contains(.control) { keys += "⌃" }
    if mask.contains(.option) { keys += "⌥" }
    if mask.contains(.shift) { keys += "⇧" }
    if mask.contains(.command) { keys += "⌘" }
    return keys + (item.keyEquivalent == "\u{8}" ? "⌫" : item.keyEquivalent.uppercased())
  }
}
