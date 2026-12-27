import AppKit

final class NotchCardView: NSView {
  private static let wingRoom: CGFloat = 2
  private static let slack: CGFloat = 2
  private static let timeToRead: TimeInterval = 0.5
  private static let leastScale: CGFloat = 0.96
  private static let rise: CGFloat = 6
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
  private let wait = NotchCardView.label(NotchType.wait)
  private let value = NotchCardView.label(NotchType.value)
  private let caption = NotchCardView.label(NotchType.words)
  private let gauges = [NotchGaugeView(), NotchGaugeView()]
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
    for gauge in gauges {
      items.append(Item(gauge, anchor: NotchGaugeView.middle))
      addSubview(gauge)
    }
    [name, time, title, words, command, wait, value, caption].forEach(addSubview)
    [time, value, caption].forEach { $0.alignment = .right }
    caption.textColor = NotchInk.secondary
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

  func show(_ next: NotchCard, wing: CGFloat, inset: CGFloat, band: CGFloat) {
    let isSame = card?.id == next.id
    guard next != card || wing != self.wing || band != self.band else { return }
    (self.wing, self.inset, self.band) = (wing, inset, band)
    let old = card
    card = next
    layoutOfCard = NotchCardLayout(next)
    name.stringValue = next.name
    time.stringValue = next.time
    let fitsName = NotchType.width(next.name, NotchType.wing) + inset + Self.wingRoom <= wing
    name.isHidden = !fitsName
    let detail = if case let .aside(_, _, words, _) = next.shape { words } else { next.detail }
    if isSame, old?.title != next.title || words.stringValue != detail { fade([title, words]) }
    title.stringValue = next.title
    words.stringValue = detail
    fill(next, isSame: isSame)
    setAccessibilityLabel(next.spoken)
    needsLayout = true
  }

  func forget() { card = nil }

  private func fade(_ labels: [NSTextField]) {
    guard window != nil, !MotionPreferences.reduceMotion else { return }
    for label in labels {
      let fade = CATransition()
      fade.type = .fade
      fade.duration = Motion.standard
      label.layer?.add(fade, forKey: "words")
    }
  }

  private func fill(_ card: NotchCard, isSame: Bool) {
    var shown: [NotchCard.Gauge] = []
    var figure: RowFigure?
    var lines = (title: 1, words: 1)
    words.textColor = NotchInk.secondary
    var ink: SignalInk?
    defer { title.textColor = ink?.accent ?? NotchInk.primary }
    [command, wait].forEach { $0.isHidden = true }
    switch card.shape {
    case let .turn(gauges, said): (shown, figure) = (gauges, said)
    case let .group(_, said): figure = said
    case let .aside(command, wait, _, buttons):
      lines = (NotchCardLayout.mostTitleLines, NotchCardLayout.mostWordLines)
      if let command {
        self.command.stringValue = command
        set(self.command, lines: NotchCardLayout.mostCommandLines)
        self.command.isHidden = false
      }
      if let wait {
        self.wait.stringValue = wait
        self.wait.isHidden = false
      }
      ink = SignalInk(card.tone)
      make(buttons, isSame: isSame)
    }
    if case .aside = card.shape {} else { make([], isSame: isSame) }
    show(figure, isSame: isSame)
    set(title, lines: lines.title)
    set(words, lines: lines.words)
    for (index, gauge) in gauges.enumerated() {
      let next = shown.indices.contains(index) ? shown[index] : nil
      if let next { gauge.show(next) }
      items[index].go(to: next.map { _ in NotchCardLayout.gauges[index] })
      if !isSame { items[index].settle() }
    }
  }

  private func show(_ figure: RowFigure?, isSame: Bool) {
    let said = [figure?.value.said() ?? "", figure?.caption.said() ?? ""]
    let words = [value, caption]
    if isSame, zip(words, said).contains(where: { $0.stringValue.count != $1.count }) { fade(words) }
    for (label, text) in zip(words, said) where label.stringValue != text { label.stringValue = text }
    value.textColor = figure?.isAdded == true ? RingInk.done.dark.fill.color : NotchInk.primary
  }

  private func set(_ label: NSTextField, lines: Int) {
    label.maximumNumberOfLines = lines
    label.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
    label.cell?.truncatesLastVisibleLine = true
    label.cell?.usesSingleLineMode = lines == 1
  }

  private func make(_ next: [NotchCard.Button], isSame: Bool) {
    if !isSame || buttons.map(\.title) != next.map(\.title) {
      buttons.forEach { $0.removeFromSuperview() }
      buttons = next.map { _ in GlassPillLabelButton(frame: .zero) }
      isPressed = false
      readableAt = ProcessInfo.processInfo.systemUptime + Self.timeToRead
    }
    for (index, item) in next.enumerated() {
      let button = buttons[index]
      button.title = item.title
      button.signal = card.map { SignalInk($0.tone) }
      button.isPrimary = item.isMain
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

  var rests: Bool { items.allSatisfy(\.rests) && gauges.allSatisfy(\.rests) }

  func advance(by elapsed: CGFloat) {
    gauges.forEach { $0.advance(by: elapsed) }
    guard !items.allSatisfy(\.rests) else { return }
    items.forEach { $0.advance(by: elapsed) }
    placeItems()
  }

  func settle() {
    gauges.forEach { $0.settle() }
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
      CATransaction.commit()
      for (button, place) in zip(buttons, layout.buttons) { button.frame = place.offsetBy(dx: origin.x, dy: origin.y) }
    case .turn, .group:
      let inset = NotchCardLayout.footInset, first = NotchType.line(NotchType.title), second = NotchType.line(NotchType.words)
      let top = layout.height - inset.height - first - second
      let wide = max(
        NotchType.width(value.stringValue, NotchType.value), NotchType.width(caption.stringValue, NotchType.words))
      let end = NotchCardLayout.width - inset.width
      let width = end - inset.width - (wide > 0 ? wide + NotchCardLayout.figureGap : 0)
      put(title, CGRect(x: inset.width, y: top, width: width, height: first))
      put(words, CGRect(x: inset.width, y: top + first, width: width, height: second))
      put(value, CGRect(x: end - wide, y: top, width: wide, height: first))
      put(caption, CGRect(x: end - wide, y: top + first, width: wide, height: second))
    }
  }
}
