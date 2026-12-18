import AppKit

@MainActor
enum ModelMenu {
  static let flatLimit = 14

  static func make(
    _ content: BolttyAIModelMenu,
    chooseModel: @escaping (AgentModelOption) -> Void,
    chooseEffort: @escaping (String?) -> Void,
    setPermissionMode: @escaping (String) -> Void,
    continueIn agents: [AgentId] = [],
    choose continueWith: @escaping (AgentId) -> Void = { _ in },
    nestsModels: Bool = true
  ) -> NSMenu {
    let menu = NSMenu(title: "Model")
    menu.autoenablesItems = false

    if let gone = content.goneName {
      let item = NSMenuItem(title: gone, action: nil, keyEquivalent: "")
      item.subtitle = String(localized: "No longer offered")
      item.state = .on
      item.isEnabled = false
      menu.addItem(item)
    }
    addModels(content, to: menu, nests: nestsModels, choose: chooseModel)

    if !content.efforts.isEmpty {
      menu.addItem(.sectionHeader(title: String(localized: "Effort")))
      if content.canResetEffort || content.effort == nil {
        let row = item(title: String(localized: "Default"), isOn: content.effort == nil) { chooseEffort(nil) }
        row.image = BolttyIcon.circleDashed.image(size: iconSide)
        menu.addItem(row)
      }
      for (index, effort) in content.efforts.enumerated() {
        let row = item(title: effort.label, isOn: content.effort == effort.value) {
          chooseEffort(effort.value)
        }
        row.image = EffortMeter.image(level: index + 1, of: content.efforts.count, side: iconSide)
        menu.addItem(row)
      }
    }

    if content.permissionModes.count > 1 {
      menu.addItem(.sectionHeader(title: String(localized: "Mode")))
      for mode in content.permissionModes {
        let row = item(title: mode.title, isOn: mode == content.permissionMode) { setPermissionMode(mode.id) }
        row.subtitle = mode.summary
        let unguarded = mode.asksNothing
        row.image = icon(for: mode, in: content.permissionModes).image(size: iconSide)
        if unguarded {
          row.image = row.image.map { tinted($0, BolttyBrand.waitingOnGlass) }
          row.attributedTitle = NSAttributedString(string: mode.title, attributes: [
            .foregroundColor: BolttyBrand.waitingOnGlass, .font: NSFont.menuFont(ofSize: 0),
          ])
        }
        row.setAccessibilityIdentifier("boltty.ask.permissionMode.\(mode.id)")
        menu.addItem(row)
      }
    }

    addContinueIn(agents, to: menu, choose: continueWith)
    return menu
  }

  static func continueIn(_ agents: [AgentId], choose: @escaping (AgentId) -> Void) -> NSMenu {
    let menu = NSMenu(title: continueInTitle)
    menu.autoenablesItems = false
    addContinueIn(agents, to: menu, choose: choose)
    return menu
  }

  private static func addContinueIn(_ agents: [AgentId], to menu: NSMenu, choose: @escaping (AgentId) -> Void) {
    guard !agents.isEmpty else { return }
    menu.addItem(.sectionHeader(title: continueInTitle))
    for agent in agents {
      let row = WorkingDirectoryMenuItem(title: agent.shortDisplayName) { choose(agent) }
      row.image = ForkInMenu.face(of: agent)
      menu.addItem(row)
    }
  }

  static let continueInTitle = String(localized: "Continue In")

  private static let iconSide: CGFloat = 16

  private static func icon(for mode: PermissionMode, in modes: [PermissionMode]) -> BolttyIcon {
    if mode.id == PermissionMode.planID { return .brain }
    if mode.asksNothing { return .warning }
    if mode.isAuto { return .bolt }
    if mode.id == modes.first?.id { return .lock }
    return .pencil
  }

  private static func tinted(_ image: NSImage, _ colour: NSColor) -> NSImage {
    let tinted = NSImage(size: image.size, flipped: false) { rect in
      image.draw(in: rect)
      colour.set()
      rect.fill(using: .sourceAtop)
      return true
    }
    tinted.isTemplate = false
    return tinted
  }

  private static func addModels(
    _ content: BolttyAIModelMenu,
    to menu: NSMenu,
    nests allowed: Bool,
    choose: @escaping (AgentModelOption) -> Void
  ) {
    var providers: [String] = []
    for option in content.models where !providers.contains(option.selection.providerID) {
      providers.append(option.selection.providerID)
    }
    func row(_ option: AgentModelOption) -> NSMenuItem {
      let row = item(title: option.selection.displayName, isOn: option == content.current) { choose(option) }
      if option.isDefault { row.subtitle = String(localized: "Default") }
      return row
    }
    guard providers.count > 1 else {
      content.models.forEach { menu.addItem(row($0)) }
      return
    }
    let nests = allowed && content.models.count > flatLimit
    for provider in providers {
      let models = content.models.filter { $0.selection.providerID == provider }
      if nests {
        let parent = NSMenuItem(title: provider, action: nil, keyEquivalent: "")
        parent.state = models.contains { $0 == content.current } ? .on : .off
        let submenu = NSMenu(title: provider)
        submenu.autoenablesItems = false
        submenu.appearance = NSAppearance(named: .darkAqua)
        models.forEach { submenu.addItem(row($0)) }
        parent.submenu = submenu
        menu.addItem(parent)
      } else {
        menu.addItem(.sectionHeader(title: provider))
        models.forEach { menu.addItem(row($0)) }
      }
    }
  }

  private static func item(title: String, isOn: Bool, handler: @escaping () -> Void) -> NSMenuItem {
    let item = WorkingDirectoryMenuItem(title: title, handler: handler)
    item.state = isOn ? .on : .off
    return item
  }
}

@MainActor
enum EffortMeter {
  static func image(level: Int, of count: Int, side: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
      let segments = max(count, 1)
      let gap = 0.5
      let line: CGFloat = side * 0.1
      let radius = side / 2 - line / 2 - side * 0.06
      let centre = CGPoint(x: rect.midX, y: rect.midY)
      let sweep = 360.0 / Double(segments)
      for index in 0..<segments {
        let start = 90 - Double(index) * sweep - gap * 10
        let end = 90 - Double(index + 1) * sweep + gap * 10
        let arc = NSBezierPath()
        arc.appendArc(withCenter: centre, radius: radius, startAngle: start, endAngle: end, clockwise: true)
        arc.lineWidth = line
        arc.lineCapStyle = .round
        (index < level ? NSColor.labelColor : NSColor.tertiaryLabelColor).setStroke()
        arc.stroke()
      }
      return true
    }
    image.isTemplate = false
    return image
  }
}

final class ModelChipButton: PaletteIconButton {
  private let nameLabel = NSTextField(labelWithString: "")
  private let effortLabel = NSTextField(labelWithString: "")
  private static var chipFont: NSFont { roundedAppFont(size: AgentPaletteMetrics.folderChipFontSize(chat: true)) }

  var titleForTesting: String { nameLabel.stringValue + effortLabel.stringValue }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    isBordered = false
    bezelStyle = .regularSquare
    imagePosition = .noImage
    title = ""
    opensMenuOnPress = true
    setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    for label in [nameLabel, effortLabel] {
      label.font = Self.chipFont
      label.maximumNumberOfLines = 1
      label.isSelectable = false
      addSubview(label)
    }
    nameLabel.lineBreakMode = .byTruncatingTail
    effortLabel.lineBreakMode = .byClipping
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ chip: BolttyAIModelChip) {
    nameLabel.stringValue = chip.name
    effortLabel.stringValue = Self.effortWords(chip)
    needsLayout = true
  }

  static func width(of chip: BolttyAIModelChip) -> CGFloat {
    width(chip.name) + width(effortWords(chip)) + AgentPaletteMetrics.modelChipPadding * 2
  }

  private static func effortWords(_ chip: BolttyAIModelChip) -> String {
    [chip.effort, chip.mode].compactMap { $0 }.map { " · " + $0 }.joined()
  }

  private static func width(_ words: String) -> CGFloat {
    ceil(NSAttributedString(string: words, attributes: [.font: chipFont]).size().width)
  }

  override func applyTint() {
    super.applyTint()
    nameLabel.textColor = contentTintColor
    effortLabel.textColor = contentTintColor
  }

  override func layout() {
    super.layout()
    let padding = AgentPaletteMetrics.modelChipPadding
    let room = max(0, bounds.width - padding * 2)
    let effort = min(Self.width(effortLabel.stringValue), room)
    let name = min(Self.width(nameLabel.stringValue), room - effort)
    let height = ceil(nameLabel.fittingSize.height)
    let y = (bounds.height - height) / 2
    let inset = max(0, (ceil(nameLabel.fittingSize.width) - Self.width(nameLabel.stringValue)) / 2)
    nameLabel.frame = NSRect(x: padding - inset, y: y, width: name + inset * 2, height: height)
    effortLabel.frame = NSRect(x: padding + name - inset, y: y, width: effort + inset * 2, height: height)
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard !isHidden, frame.contains(point) else { return nil }
    return self
  }
}
