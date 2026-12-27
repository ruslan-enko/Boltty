import AppKit

final class NotchCardView: NSView {
  private static let wingRoom: CGFloat = 2
  private static let slack: CGFloat = 2
  private static let timeToRead: TimeInterval = 0.5
  private static let leastScale: CGFloat = 0.96
  private static let rise: CGFloat = 6
  private static let wellCorner: CGFloat = 12
  private static let pace = NotchSpring.Pace(0.4, 0.86)

  @MainActor private final class Item {
    let view: NSView
    let anchor: CGPoint
    var x = NotchSpring(0), y = NotchSpring(0), shade = NotchSpring(0)
    init(_ view: NSView, anchor: CGPoint) { (self.view, self.anchor) = (view, anchor) }

    var rests: Bool { x.rests && y.rests && shade.rests }

    func go(to place: CGPoint?) {
      shade.goal = place == nil ? 0 : 1
      guard let place else { return }
      if shade.value < 0.01 { (x, y) = (NotchSpring(place.x), NotchSpring(place.y)) }
      (x.goal, y.goal) = (place.x, place.y)
    }

    func advance(by elapsed: CGFloat) {
      x.advance(elapsed, NotchCardView.pace)
      y.advance(elapsed, NotchCardView.pace)
      shade.advance(elapsed, NotchCardView.pace)
    }

    func settle() {
      x.settle()
      y.settle()
      shade.settle()
    }

    func place(offset: CGPoint) {
      view.alphaValue = min(1, max(0, shade.value))
      view.setFrameOrigin(NSPoint(x: offset.x + x.value - anchor.x, y: offset.y + y.value - anchor.y))
    }
  }

  private let name = NotchCardView.label(NotchType.wing)
  private let time = NotchCardView.label(NotchType.wing)
  private let title = NotchCardView.label(NotchType.title)
  private let words = NotchCardView.label(NotchType.words)
  private let command = NotchCardView.label(NotchType.command)
  private let wait = NotchCardView.label(NotchType.wait())
  private let well = CALayer()
  private let beat = NotchBeatView()
  private let gauges = [NotchGaugeView(), NotchGaugeView()]
  private let chips = [NotchChipView(), NotchChipView()]
  private var items: [Item] = []
  private var buttons: [GlassPillLabelButton] = []

  private(set) var card: NotchCard?
  private(set) var layoutOfCard = NotchCardLayout()
  private var wing: CGFloat = 0
  private var inset: CGFloat = 0
  private var band: CGFloat = 0
  private var isPressed = false
  private var readableAt: TimeInterval = 0
  var onAct: ((NotchCard, NotchAction) -> Void)?

  override var isFlipped: Bool { true }

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    well.applyPaletteCorner(radius: Self.wellCorner)
    well.backgroundColor = NotchInk.well.cgColor
    layer?.addSublayer(well)
    for (index, gauge) in gauges.enumerated() {
      items.append(Item(gauge, anchor: CGPoint(x: NotchGaugeView.canvas / 2, y: NotchGaugeView.canvas / 2)))
      items.append(Item(chips[index], anchor: NotchChipView.middle))
      addSubview(gauge)
      addSubview(chips[index])
    }
    [name, time, title, words, command, wait, beat].forEach(addSubview)
    time.alignment = .right
    items.forEach { $0.view.alphaValue = 0 }
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private static func label(_ font: NSFont) -> NSTextField {
    let label = NSTextField(labelWithString: "")
    label.font = font
    label.textColor = NotchInk.primary
    label.lineBreakMode = .byTruncatingTail
    label.isSelectable = false
    label.setAccessibilityElement(false)
    label.wantsLayer = true
    return label
  }

  func show(_ next: NotchCard, look: MascotLook, wing: CGFloat, inset: CGFloat, band: CGFloat) {
    let isSame = card?.id == next.id
    guard next != card || wing != self.wing || band != self.band else { return }
    (self.wing, self.inset, self.band) = (wing, inset, band)
    let old = card
    card = next
    if !isSame { readableAt = ProcessInfo.processInfo.systemUptime + Self.timeToRead }
    layoutOfCard = NotchCardLayout(next)
    let ink = NotchInk.color(next.tint, look: look)
    name.stringValue = next.name
    name.textColor = ink
    time.stringValue = next.time
    let isWaiting = next.tint == .waiting
    time.textColor = isWaiting ? ink : NotchInk.primary
    let fitsName = NotchType.width(next.name, NotchType.wing) + inset + Self.wingRoom <= wing
    name.isHidden = !fitsName
    var said = "", detail = next.detail
    if case let .aside(_, _, words, _) = next.shape { (said, detail) = (words, words) }
    if !fitsName, said.isEmpty, case .turn = next.shape { detail = Attention.statusLine(next.name, name: next.detail) }
    if isSame, old?.title != next.title || words.stringValue != detail { fade([title, words]) }
    title.stringValue = next.title
    words.stringValue = detail
    fill(next, look: look, isSame: isSame)
    setAccessibilityLabel(next.spoken)
    needsLayout = true
  }

  private func fade(_ labels: [NSTextField]) {
    guard window != nil, !MotionPreferences.reduceMotion else { return }
    for label in labels {
      let fade = CATransition()
      fade.type = .fade
      fade.duration = Motion.standard
      label.layer?.add(fade, forKey: "words")
    }
  }

  private func fill(_ card: NotchCard, look: MascotLook, isSame: Bool) {
    var sides = [NotchCard.Side(), NotchCard.Side()]
    var lines = (title: 1, words: 1)
    words.textColor = NotchInk.secondary
    beat.isHidden = true
    [command, wait].forEach { $0.isHidden = true }
    well.isHidden = true
    switch card.shape {
    case let .turn(left, right, beat):
      sides = [left, right]
      show(beat)
    case let .group(_, beat):
      show(beat)
    case let .aside(command, wait, _, buttons):
      lines = (NotchCardLayout.mostTitleLines, NotchCardLayout.mostWordLines)
      if let command {
        self.command.stringValue = command
        set(self.command, lines: NotchCardLayout.mostCommandLines)
        self.command.isHidden = false
        well.isHidden = false
      }
      if let wait {
        self.wait.stringValue = wait
        self.wait.font = NotchType.wait(wait)
        self.wait.isHidden = false
      }
      make(buttons, look: look, tint: card.tint, isSame: isSame)
    }
    if case .aside = card.shape {} else { make([], look: look, tint: card.tint, isSame: isSame) }
    set(title, lines: lines.title)
    set(words, lines: lines.words)
    for (index, side) in sides.enumerated() {
      let place = NotchCardLayout.sides(gauge: side.gauge != nil, chip: side.chip != nil, isLeft: index == 0)
      if let gauge = side.gauge { gauges[index].show(gauge) }
      if let chip = side.chip { chips[index].show(chip) }
      items[index * 2].go(to: side.gauge.map { _ in place.gauge })
      items[index * 2 + 1].go(to: side.chip.map { _ in place.chip })
      if !isSame {
        items[index * 2].settle()
        items[index * 2 + 1].settle()
      }
    }
  }

  private func set(_ label: NSTextField, lines: Int) {
    label.maximumNumberOfLines = lines
    label.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
    label.cell?.truncatesLastVisibleLine = true
    label.cell?.usesSingleLineMode = lines == 1
  }

  private func show(_ next: NotchCard.Beat) {
    beat.isHidden = next.steps.isEmpty
    beat.show(next.steps, made: next.made)
  }

  private func make(_ next: [NotchCard.Button], look: MascotLook, tint: NotchRing.Tint, isSame: Bool) {
    if !isSame || buttons.count != next.count {
      buttons.forEach { $0.removeFromSuperview() }
      buttons = next.map { _ in GlassPillLabelButton(frame: .zero) }
      isPressed = false
    }
    for (index, item) in next.enumerated() {
      let button = buttons[index]
      button.title = item.title
      button.restingBackground = item.isMain ? NotchInk.color(tint, look: look) : NotchInk.button
      button.hoverBackground = item.isMain ? NotchInk.hover(tint, look: look) : NotchInk.buttonHover
      button.restingTint = item.isMain ? .black : NotchInk.primary
      button.hoverTint = item.isMain ? .black : .white
      button.cornerRadius = NotchCardLayout.buttonHeight / 2
      button.tracksInAnyWindow = true
      button.tag = index
      button.target = self
      button.action = #selector(press(_:))
      if button.superview == nil { addSubview(button) }
    }
  }

  @objc private func press(_ sender: NSButton) {
    guard !isPressed, let card, case let .aside(_, _, _, buttons) = card.shape, buttons.indices.contains(sender.tag)
    else { return }
    isPressed = true
    self.buttons.forEach { $0.isEnabled = false }
    onAct?(card, buttons[sender.tag].action)
  }

  func takeBackPress() {
    isPressed = false
    buttons.forEach { $0.isEnabled = true }
  }

  func button(at point: CGPoint) -> NSButton? { buttons.first { $0.frame.contains(point) } }

  /// An answer that has just come up under the pointer waits to be read: a second click meant the one before it.
  var takesPress: Bool { alphaValue > 0.6 && ProcessInfo.processInfo.systemUptime >= readableAt }

  var rests: Bool { items.allSatisfy(\.rests) && gauges.allSatisfy(\.rests) && beat.rests }

  func advance(by elapsed: CGFloat) {
    gauges.forEach { $0.advance(by: elapsed) }
    beat.advance(by: elapsed)
    guard !items.allSatisfy(\.rests) else { return }
    items.forEach { $0.advance(by: elapsed) }
    placeItems()
  }

  func settle() {
    gauges.forEach { $0.settle() }
    beat.settle()
    items.forEach { $0.settle() }
    placeItems()
  }

  func wear(_ shade: CGFloat) {
    let shade = min(1, max(0, shade))
    alphaValue = max(0, shade * 1.15 - 0.15)
    let scale = Self.leastScale + (1 - Self.leastScale) * shade
    let still = shade > 0.998
    layer?.transform = still ? CATransform3DIdentity : CATransform3DConcat(
      Motion.centredScale(scale, size: bounds.size), CATransform3DMakeTranslation(0, -Self.rise * (1 - shade), 0))
  }

  private var origin: CGPoint {
    CGPoint(x: (bounds.width - NotchCardLayout.width) / 2, y: band - NotchCardLayout.band)
  }

  private func placeItems() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    items.forEach { $0.place(offset: origin) }
    CATransaction.commit()
  }

  override func layout() {
    super.layout()
    guard let card else { return }
    let origin = origin, layout = layoutOfCard
    let line = NotchType.line(NotchType.wing)
    name.frame = CGRect(x: inset - 2, y: (band - line) / 2, width: wing - inset + 2, height: line)
    time.frame = CGRect(x: bounds.width - wing, y: (band - line) / 2, width: wing - inset + 2, height: line)
    placeItems()
    // A label draws its words two points in from its frame.
    func put(_ view: NSView, _ place: CGRect) { view.frame = place.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -2, dy: 0) }
    func putLines(_ label: NSTextField, _ place: CGRect) {
      put(label, CGRect(x: place.minX, y: place.minY, width: place.width, height: place.height + Self.slack))
    }
    switch card.shape {
    case .aside:
      putLines(title, layout.title)
      putLines(words, layout.words)
      putLines(command, layout.command)
      put(wait, layout.wait)
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      well.frame = layout.well.offsetBy(dx: origin.x, dy: origin.y)
      CATransaction.commit()
      for (button, place) in zip(buttons, layout.buttons) { button.frame = place.offsetBy(dx: origin.x, dy: origin.y) }
    case let .turn(_, _, beat), let .group(_, beat):
      let inset = NotchCardLayout.footInset, first = NotchType.line(NotchType.title), second = NotchType.line(NotchType.words)
      let top = layout.height - inset.height - first - second
      let wide = NotchBeatView.width(beat.steps.count)
      let end = NotchCardLayout.width - inset.width
      let width = end - inset.width - (wide > 0 ? wide + 12 : 0)
      put(title, CGRect(x: inset.width, y: top, width: width, height: first))
      put(words, CGRect(x: inset.width, y: top + first, width: width, height: second))
      self.beat.frame = CGRect(
        x: origin.x + end - wide, y: origin.y + top + (first + second - NotchBeatView.height) / 2,
        width: wide, height: NotchBeatView.height)
    }
  }
}
