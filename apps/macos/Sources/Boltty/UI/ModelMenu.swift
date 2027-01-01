import AppKit

@MainActor
struct ModelMenu {
  static let submenuLimit = 14
  static let modelTitle = String(localized: "Model")
  static let searchTitle = String(localized: "actions.model", defaultValue: "Model…", comment: "Row of the composer's actions in the ⌘K list; opens a page or the file picker")
  static let continueInTitle = String(localized: "Continue In")

  struct Part {
    let title: String
    let value: String?
    let menu: NSMenu

    fileprivate init?(_ title: String, value: String? = nil, rows: [NSMenuItem]) {
      guard !rows.isEmpty else { return nil }
      self.title = title
      self.value = value
      menu = NSMenu(title: title)
      menu.autoenablesItems = false
      menu.items = rows
    }
  }

  let model: Part?
  let effort: Part?
  let mode: Part?
  let continueIn: Part?
  let searchesModels: Bool

  var parts: [Part] { [model, effort, mode, continueIn].compactMap { $0 } }

  init(
    _ content: BolttyAIModelMenu,
    chooseModel: @escaping (AgentModelOption) -> Void,
    chooseEffort: @escaping (String?) -> Void,
    setPermissionMode: @escaping (String) -> Void,
    continueIn agents: [AgentId] = [],
    choose continueWith: @escaping (AgentId) -> Void = { _ in }
  ) {
    model = Part(Self.modelTitle, value: content.modelName, rows: Self.models(content, choose: chooseModel))
    effort = Part(
      String(localized: "Effort"), value: content.effortName ?? String(localized: "Default"),
      rows: Self.efforts(content, choose: chooseEffort))
    mode = Part(
      String(localized: "Mode"), value: content.permissionMode?.title,
      rows: Self.modes(content, choose: setPermissionMode))
    continueIn = Part(Self.continueInTitle, rows: Self.agents(agents, choose: continueWith))
    searchesModels = content.models.count > Self.submenuLimit
  }

  func menu(search: @escaping () -> Void) -> NSMenu {
    let menu = NSMenu(title: Self.modelTitle)
    menu.autoenablesItems = false
    let choices = [model, effort, mode].compactMap { $0 }
    let width = choices.map { Self.width($0.title) + Self.valueGap + Self.width(Self.value(of: $0)) }.max() ?? 0
    for part in choices {
      let searches = searchesModels && part.menu === model?.menu
      let row = searches
        ? WorkingDirectoryMenuItem(title: Self.searchTitle, handler: search)
        : NSMenuItem(title: part.title, action: nil, keyEquivalent: "")
      if !searches { row.submenu = part.menu }
      let name = row.title, value = Self.value(of: part)
      row.attributedTitle = TrayRow.words(name, end: NSAttributedString(string: value), width: width)
      row.setAccessibilityLabel([name, value].filter { !$0.isEmpty }.joined(separator: ", "))
      menu.addItem(row)
    }
    guard let continueIn else { return menu }
    if !menu.items.isEmpty { menu.addItem(.separator()) }
    menu.addItem(Self.continueRow(continueIn))
    return menu
  }

  static func continueIn(_ agents: [AgentId], choose: @escaping (AgentId) -> Void) -> NSMenu {
    let menu = NSMenu(title: continueInTitle)
    menu.autoenablesItems = false
    let rows = Self.agents(agents, choose: choose)
    if !rows.isEmpty { menu.items = [.sectionHeader(title: continueInTitle)] + rows }
    return menu
  }

  private static let iconSide: CGFloat = 16
  private static let valueGap: CGFloat = 28
  private static let widestValue: CGFloat = 240

  private static func value(of part: Part) -> String {
    TrayRow.fitted(part.value ?? "", width: widestValue)
  }

  private static func width(_ words: String) -> CGFloat {
    ceil((words as NSString).size(withAttributes: [.font: NSFont.menuFont(ofSize: 0)]).width)
  }

  private static func continueRow(_ part: Part) -> NSMenuItem {
    guard part.menu.items.count == 1, let only = part.menu.items.first else {
      let row = NSMenuItem(title: part.title, action: nil, keyEquivalent: "")
      row.submenu = part.menu
      return row
    }
    part.menu.removeItem(only)
    only.title = String(localized: "Continue in \(only.title)")
    only.image = nil
    return only
  }

  private static func models(
    _ content: BolttyAIModelMenu, choose: @escaping (AgentModelOption) -> Void
  ) -> [NSMenuItem] {
    var rows: [NSMenuItem] = []
    if let gone = content.goneName {
      let row = NSMenuItem(title: gone, action: nil, keyEquivalent: "")
      row.subtitle = String(localized: "No longer offered")
      row.state = .on
      row.isEnabled = false
      rows.append(row)
    }
    var providers: [String] = []
    for option in content.models where !providers.contains(option.selection.providerID) {
      providers.append(option.selection.providerID)
    }
    for provider in providers {
      if providers.count > 1 { rows.append(.sectionHeader(title: provider)) }
      for option in content.models where option.selection.providerID == provider {
        let row = item(option.selection.displayName, isOn: option == content.current) { choose(option) }
        if option.isDefault { row.subtitle = String(localized: "Default") }
        rows.append(row)
      }
    }
    return rows
  }

  private static func efforts(
    _ content: BolttyAIModelMenu, choose: @escaping (String?) -> Void
  ) -> [NSMenuItem] {
    guard !content.efforts.isEmpty else { return [] }
    var rows = content.efforts.enumerated().map { index, effort in
      item(
        effort.label, image: EffortMeter.image(level: index + 1, of: content.efforts.count, side: iconSide),
        isOn: content.effort == effort.value
      ) { choose(effort.value) }
    }
    if content.canResetEffort || content.effort == nil {
      rows.insert(
        item(
          String(localized: "Default"), image: BolttyIcon.circleDashed.image(size: iconSide),
          isOn: content.effort == nil
        ) { choose(nil) }, at: 0)
    }
    return rows
  }

  private static func modes(
    _ content: BolttyAIModelMenu, choose: @escaping (String) -> Void
  ) -> [NSMenuItem] {
    let modes = content.permissionModes
    guard modes.count > 1 else { return [] }
    return modes.map { mode in
      let sign = icon(for: mode, in: modes).image(size: iconSide)
      let row = item(mode.title, image: sign, isOn: mode == content.permissionMode) { choose(mode.id) }
      row.subtitle = mode.summary
      if mode.asksNothing {
        row.image = sign.map { tinted($0, BolttyBrand.waiting) }
        row.attributedTitle = NSAttributedString(string: mode.title, attributes: [
          .foregroundColor: BolttyBrand.waiting, .font: NSFont.menuFont(ofSize: 0),
        ])
      }
      row.setAccessibilityIdentifier("boltty.ask.permissionMode.\(mode.id)")
      return row
    }
  }

  private static func agents(_ agents: [AgentId], choose: @escaping (AgentId) -> Void) -> [NSMenuItem] {
    agents.map { agent in item(agent.shortDisplayName, image: ForkInMenu.face(of: agent), isOn: false) { choose(agent) } }
  }

  private static func item(
    _ title: String, image: NSImage? = nil, isOn: Bool, handler: @escaping () -> Void
  ) -> NSMenuItem {
    let item = WorkingDirectoryMenuItem(title: title, handler: handler)
    item.image = image
    item.state = isOn ? .on : .off
    return item
  }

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
  private static var chipFont: NSFont { appFont(size: AgentPaletteMetrics.folderChipFontSize(chat: true)) }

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
    [chip.effort, chip.mode].compactMap { $0 }.map { "  " + $0 }.joined()
  }

  private static func width(_ words: String) -> CGFloat {
    ceil(NSAttributedString(string: words, attributes: [.font: chipFont]).size().width)
  }

  override func applyTint() {
    super.applyTint()
    nameLabel.textColor = contentTintColor
    effortLabel.textColor = contentTintColor?.withAlphaComponent((contentTintColor?.alphaComponent ?? 1) * 0.68)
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
