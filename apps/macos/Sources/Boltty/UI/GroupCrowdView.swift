import AppKit

final class GroupMemberView: NSView {
  private typealias M = AgentPaletteMetrics

  var onPress: (() -> Void)?
  let face: MascotNSView
  private let badge = RingBadge()
  private let title = NSTextField(labelWithString: "")
  private let line = NSTextField(labelWithString: "")
  var menuMaker: (() -> NSMenu?)?
  private(set) var member: GroupRoom.Member
  private(set) var isNew = false
  var isNamed = false { didSet { if isNamed != oldValue { applyInk() } } }
  private let ground = CALayer()
  private var helpText = ""
  private var isHovered = false
  private var hoverArea: NSTrackingArea?
  fileprivate(set) var side: CGFloat = M.crowdAsleepFace

  override var isFlipped: Bool { true }

  init(_ member: GroupRoom.Member) {
    self.member = member
    face = MascotNSView(conversationID: UUID(), look: MascotLook.face(for: member.agent))
    super.init(frame: .zero)
    wantsLayer = true
    ground.cornerCurve = .continuous
    ground.applyPaletteCorner(radius: M.crowdCorner)
    layer?.addSublayer(ground)
    face.isCompany = true
    face.setAccessibilityElement(false)
    addSubview(face)
    badge.frame.size = CGSize(width: M.crowdBadge, height: M.crowdBadge)
    addSubview(badge)
    for (label, font) in [(title, appFont(size: M.typeMeta, weight: .medium)), (line, appFont(size: M.typeMeta))] {
      label.font = font.withMonospacedDigits
      label.alignment = .center
      label.lineBreakMode = .byTruncatingTail
      label.isSelectable = false
      label.setAccessibilityElement(false)
      addSubview(label)
    }
    side = Self.side(of: member)
    face.stand(as: Self.emotion(member.mood))
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    show(member, isNew: false, isFirst: true)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  static func side(of member: GroupRoom.Member) -> CGFloat {
    member.mood == .asleep ? M.crowdAsleepFace : M.crowdFace
  }

  static func emotion(_ mood: GroupRoom.Mood) -> MascotEmotion {
    switch mood {
    case .calm: .curious
    case .asleep: .sleeping
    case .atWork: .thinking
    case .asks, .stopped: .concerned
    case .done: .happy
    case .failed: .sad
    }
  }

  static func sign(_ member: GroupRoom.Member) -> (RingTone, BolttyIcon)? {
    switch member.mood {
    case .asks: (.waiting, member.ask == .answer ? .solidQuestion : .solidLock)
    case .done: (.done, .solidCheck)
    case .failed: (.failed, .solidAlert)
    case .calm, .asleep, .atWork, .stopped: nil
    }
  }

  func show(_ next: GroupRoom.Member, isNew newGroup: Bool, isFirst: Bool = false) {
    let was = member
    member = next
    isNew = newGroup
    face.reduceMotion = MotionPreferences.reduceMotion
    face.emotion = Self.emotion(next.mood)
    if !isFirst, was.mood != next.mood, next.mood == .done { face.poke(.doubleHop) }
    if !isFirst, was.mood == .atWork, next.mood == .atWork, was.line != next.line { face.nod() }
    let sign = Self.sign(next)
    badge.show(sign?.0, sign.map { .icon($0.1) }, animated: !isFirst && window != nil)
    title.stringValue = next.agent.shortDisplayName
    line.stringValue = next.line
    applyInk()
    setAccessibilityLabel([next.agent.shortDisplayName, next.line].filter { !$0.isEmpty }.joined(separator: ", "))
    setAccessibilityValue(newGroup ? (next.isIn ? String(localized: "In the group") : String(localized: "Not in the group")) : nil)
    helpText = newGroup ? (next.isIn ? String(localized: "Take Out") : String(localized: "Add")) : String(localized: "Give a Task")
    needsLayout = true
  }

  private func applyInk() {
    let isQuiet = !member.isIn && !isHovered
    title.textColor = isQuiet ? PaletteInk.secondary : PaletteInk.primary
    line.textColor = member.mood == .asks ? SignalInk(.waiting).accent : PaletteInk.secondary
    ground.paint(isNamed ? PaletteInk.surfaceLit : isHovered ? PaletteInk.surface : .clear)
  }

  /// As wide as its words and no taller than them, so the room under a name with no line is not lit.
  private var groundFrame: CGRect {
    let words = max(title.intrinsicContentSize.width, line.stringValue.isEmpty ? 0 : line.intrinsicContentSize.width)
    let width = min(bounds.width - 4, max(M.crowdLeastGround, ceil(words) + 2 * M.crowdGroundInset))
    return CGRect(
      x: ((bounds.width - width) / 2).rounded(), y: 0, width: width,
      height: bounds.height - (line.stringValue.isEmpty ? M.crowdDetailLine : 0))
  }

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    ground.frame = groundFrame
    CATransaction.commit()
    let floor = M.crowdTop + M.crowdFace
    face.frame = CGRect(x: (bounds.width - side) / 2, y: floor - side, width: side, height: side)
    badge.frame = RingBadge.frame(
      on: CGRect(x: ((bounds.width - M.crowdFace) / 2).rounded(), y: M.crowdTop, width: M.crowdFace, height: M.crowdFace),
      side: M.crowdBadge)
    let inset = M.crowdWordsSideInset
    title.frame = CGRect(x: inset, y: floor + M.crowdFaceGap, width: bounds.width - 2 * inset, height: M.crowdTitleLine)
    line.frame = CGRect(x: inset, y: title.frame.maxY, width: bounds.width - 2 * inset, height: M.crowdDetailLine)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverArea { removeTrackingArea(hoverArea) }
    let area = NSTrackingArea(
      rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self)
    addTrackingArea(area)
    hoverArea = area
  }

  override func mouseEntered(with event: NSEvent) {
    isHovered = !isOutOfSight
    applyInk()
    if isHovered { PaletteHelpPresenter.shared.schedule(for: self, text: helpText) }
  }

  override func mouseExited(with event: NSEvent) {
    isHovered = false
    applyInk()
    PaletteHelpPresenter.shared.dismiss(for: self)
  }

  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard !isHidden, frame.contains(point) else { return nil }
    return self
  }

  override func mouseDown(with event: NSEvent) {}

  override func mouseUp(with event: NSEvent) {
    guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
    press()
  }

  func press() { onPress?() }

  override func menu(for event: NSEvent) -> NSMenu? { menuMaker?() }

  override func accessibilityPerformPress() -> Bool {
    press()
    return true
  }
}

extension GroupMemberView: KeyStopping {
  var looksInside: Bool { false }
  var keyStops: [KeyStop] {
    [KeyStop(self, label: accessibilityLabel(), area: { [weak self] in
      self?.groundFrame.insetBy(dx: 2, dy: 2) ?? .zero
    }, menu: { [weak self] in self?.menuMaker?() }, press: { [weak self] in self?.press() })]
  }
}

/// Everyone in a group over its chat: who is here, what each does now, and a press to speak to one.
final class GroupCrowdView: NSView {
  private typealias M = AgentPaletteMetrics
  private static let response = 0.34

  var onPress: ((AgentId) -> Void)?
  var menuFor: ((AgentId) -> NSMenu?)?
  private var members: [AgentId: GroupMemberView] = [:]
  private var order: [AgentId] = []
  private(set) var room: GroupRoom?
  private var column: CGFloat = M.crowdRestColumn
  private var move: (sides: [AgentId: CGFloat], column: CGFloat, start: CFTimeInterval, timer: Timer)?
  var named: Set<AgentId> = [] {
    didSet { for (agent, member) in members { member.isNamed = named.contains(agent) } }
  }

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel(String(localized: "The group"))
    setAccessibilityIdentifier("boltty.ask.chat.group")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(_ next: GroupRoom?) {
    guard next != room else { return }
    let sides = members.mapValues(\.side)
    let isFirst = room == nil
    room = next
    isHidden = next == nil
    guard let next else {
      stopMove()
      members.values.forEach { $0.removeFromSuperview() }
      (members, order) = ([:], [])
      return
    }
    if order.isEmpty || !next.isNew || Set(order) != Set(next.members.map(\.agent)) { order = next.members.map(\.agent) }
    for agent in members.keys where !order.contains(agent) { members.removeValue(forKey: agent)?.removeFromSuperview() }
    for member in next.members {
      if let view = members[member.agent] {
        view.show(member, isNew: next.isNew)
        continue
      }
      let view = GroupMemberView(member)
      view.show(member, isNew: next.isNew, isFirst: true)
      view.onPress = { [weak self] in self?.onPress?(member.agent) }
      view.menuMaker = { [weak self] in self?.menuFor?(member.agent) }
      view.isNamed = named.contains(member.agent)
      members[member.agent] = view
      addSubview(view)
      if !isFirst, window?.isVisible == true { MotionPreferences.fadeIn(view, over: Motion.standard) }
    }
    let grows = members.contains { agent, view in sides[agent].map { $0 != GroupMemberView.side(of: view.member) } ?? false }
    if grows || !isFirst && column != nextColumn && move == nil { glide(from: sides) } else if move == nil { settle() }
    needsLayout = true
  }

  var keyStops: [KeyStop] { order.compactMap { members[$0] }.flatMap(\.keyStops) }

  override func layout() {
    super.layout()
    guard !order.isEmpty else { return }
    let column = min(column, bounds.width / CGFloat(order.count))
    let start = (bounds.width - column * CGFloat(order.count)) / 2
    for (index, agent) in order.enumerated() {
      let x = M.onPixelGrid(start + CGFloat(index) * column)
      members[agent]?.frame = CGRect(x: x, y: 0, width: M.onPixelGrid(column), height: M.crowdRow)
    }
  }

  /// Side by side at rest, and room for what each does once one of them has something to say.
  private var nextColumn: CGFloat {
    room?.members.contains { !$0.line.isEmpty } == true ? M.crowdMostColumn : M.crowdRestColumn
  }

  private func settle() {
    column = nextColumn
    needsLayout = true
    for view in members.values {
      view.side = GroupMemberView.side(of: view.member)
      view.needsLayout = true
    }
  }

  private func glide(from sides: [AgentId: CGFloat]) {
    guard window?.isVisible == true, !MotionPreferences.reduceMotion else { return settle() }
    stopMove()
    let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.step() }
    }
    RunLoop.main.add(timer, forMode: .common)
    move = (sides, column, Motion.now, timer)
  }

  private func step() {
    guard let move, window != nil else { return stopMove() }
    let turns = 2 * .pi / Self.response * (Motion.now - move.start)
    let share = CGFloat(1 - (1 + turns) * exp(-turns))
    guard share < 0.999 else {
      stopMove()
      return settle()
    }
    column = move.column + (nextColumn - move.column) * share
    needsLayout = true
    for (agent, view) in members {
      let to = GroupMemberView.side(of: view.member)
      let from = move.sides[agent] ?? to
      view.side = from + (to - from) * share
      view.needsLayout = true
    }
  }

  private func stopMove() {
    move?.timer.invalidate()
    move = nil
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil { stopMove() }
  }
}
