import AppKit

final class NotchIslandView: NSView {
  private static let knock: CGFloat = 170
  private static let swallow: CGFloat = 260
  private static let looksWithin: CGFloat = 420
  private static let edge: CGFloat = 0.14
  private static let edgeFade: CGFloat = 10
  private static let shadow: Float = 0.4
  private static let shadowRadius: CGFloat = 14
  private static let shadowDrop: CGFloat = 7
  private static let pointReach: CGFloat = 12

  private let island = CAShapeLayer()
  private let drop = CAShapeLayer()
  private let neck = CAShapeLayer()
  private let edge = CAShapeLayer()
  private let edgeUnderBar = CAGradientLayer()
  private let clip = CAShapeLayer()
  private let held = NotchHeldView()
  private var cards: [NotchCard.ID: NotchCardView] = [:]
  private var spareCards: [NotchCardView] = []
  private var rings: [UUID: NotchRingView] = [:]
  private var faces: [UUID: MascotNSView] = [:]
  private var spareFaces: [MascotNSView] = []
  private lazy var motion = NotchMotion { [weak self] pose in self?.draw(pose) }

  private(set) var geometry: NotchGeometry?
  private(set) var posture = NotchIsland.Posture.away
  private(set) var said: NotchChat?
  private(set) var card: NotchCard?
  private var status = NotchStatus()
  private var facts: [UUID: NotchFacts] = [:]
  private var roster = MascotRoster()
  private var beads: [UUID] = []
  private var pointed: UUID?
  private var clock: Timer?
  private var pointer: CGPoint?
  private var hoverArea: NSTrackingArea?

  var onOpen: ((UUID?) -> Void)?
  var onAct: ((UUID, NotchAction) -> Void)?
  var onPointer: (() -> Void)?
  var onMenu: ((NSEvent) -> Void)?

  var pose: NotchPose { motion.target }
  var shownFaces: [UUID] { status.leaders.map(\.id) }
  private var isCard: Bool { posture == .open || posture == .speaking }

  override var isFlipped: Bool { true }

  override init(frame: NSRect) {
    super.init(frame: frame)
    appearance = NSAppearance(named: .darkAqua)
    wantsLayer = true
    for black in [island, drop, neck] {
      black.fillColor = NSColor.black.cgColor
      black.zPosition = -10
      layer?.addSublayer(black)
    }
    island.shadowColor = NSColor.black.cgColor
    island.shadowRadius = Self.shadowRadius
    island.shadowOffset = CGSize(width: 0, height: Self.shadowDrop)
    island.shadowOpacity = 0
    edge.fillColor = nil
    edge.strokeColor = NSColor.white.withAlphaComponent(Self.edge).cgColor
    edge.lineWidth = 1
    edge.opacity = 0
    edge.zPosition = -9
    edgeUnderBar.colors = [NSColor.clear.cgColor, NSColor.black.cgColor]
    edge.mask = edgeUnderBar
    layer?.addSublayer(edge)
    held.wantsLayer = true
    held.layer?.mask = clip
    clip.fillColor = NSColor.black.cgColor
    held.isHidden = true
    addSubview(held)
    motion.parts = self
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityIdentifier("boltty.notch.open")
    setAccessibilityHelp(String(localized: "Open Boltty AI"))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layout() {
    super.layout()
    held.frame = bounds
    fadeEdge()
    draw(motion.pose)
  }

  func stand(in geometry: NotchGeometry) {
    guard geometry != self.geometry else { return }
    self.geometry = geometry
    motion.move(to: geometry.pose(.away, status: status), in: self, hides: false, animated: false)
    if posture != .away { aim(animated: false) }
    fadeEdge()
  }

  private func fadeEdge() {
    guard let geometry, bounds.height > 0 else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    edgeUnderBar.frame = bounds
    let bar = geometry.hasNotch ? geometry.bar : 0
    edgeUnderBar.locations = [bar - Self.edgeFade, bar].map { NSNumber(value: $0 / bounds.height) }
    CATransaction.commit()
  }

  func show(_ next: NotchStatus, facts: [UUID: NotchFacts], roster: MascotRoster) {
    let steps = next.chats.filter { chat in
      guard chat.state == .working, let new = facts[chat.id]?.turn.made, let old = self.facts[chat.id]?.turn.made
      else { return false }
      return new > old
    }
    self.facts = facts
    self.roster = roster
    if !next.isQuiet {
      handDownFaces(to: next)
      status = next
      if let id = said?.id, let now = next.chats.first(where: { $0.id == id }) { said = now }
      for chat in next.chats where needsFace(chat) { dress(chat) }
    }
    fillCard()
    label()
    aim(animated: true)
    for chat in steps { face(of: chat)?.nod() }
  }

  private func needsFace(_ chat: NotchChat) -> Bool {
    chat.id == said?.id || status.rows.contains { $0.id == chat.id }
  }

  private func label() {
    setAccessibilityLabel(
      card?.spoken ?? said?.line ?? status.front.map { "\($0.words) — \($0.title)" })
  }

  private func handDownFaces(to next: NotchStatus) {
    let old = Dictionary(status.leaders.map { ($0.agentKey, $0.id) }, uniquingKeysWith: { first, _ in first })
    for leader in next.leaders {
      guard let before = old[leader.agentKey], before != leader.id, let face = faces[before] else { continue }
      (faces[before], faces[leader.id]) = (faces[leader.id], face)
      (rings[before], rings[leader.id]) = (rings[leader.id], rings[before])
      motion.rename(before, to: leader.id)
    }
  }

  private func dress(_ chat: NotchChat) {
    let look = roster.look(for: chat.agent)
    let face = faces[chat.id] ?? makeFace(for: chat.id)
    face.apply(look: look)
    face.emotion = chat.emotion
    face.reduceMotion = MotionPreferences.reduceMotion
    let ring = rings[chat.id] ?? makeRing(for: chat.id, under: face)
    ring.onPress = { [weak self] in self?.onOpen?(chat.id) }
    if ring.show(NotchRing.of(chat, facts[chat.id] ?? NotchFacts())), posture != .away {
      motion.wake(in: self)
    }
    ring.setAccessibilityLabel([chat.agent?.shortDisplayName, chat.title, chat.words].compactMap { $0 }.joined(separator: ", "))
  }

  private func makeFace(for id: UUID) -> MascotNSView {
    let face = spareFaces.popLast() ?? MascotNSView(conversationID: id, look: .face(for: nil))
    face.alphaValue = 0
    face.isHidden = true
    face.isCompany = true
    addSubview(face)
    faces[id] = face
    return face
  }

  private func makeRing(for id: UUID, under face: MascotNSView) -> NotchRingView {
    let ring = NotchRingView()
    ring.alphaValue = 0
    addSubview(ring, positioned: .below, relativeTo: face)
    addSubview(ring.badge, positioned: .above, relativeTo: face)
    rings[id] = ring
    return ring
  }

  func take(_ posture: NotchIsland.Posture, said: NotchChat?, animated: Bool) {
    let changed = posture != self.posture
    self.posture = posture
    self.said = posture == .speaking ? said : nil
    if posture != .open { pointed = nil }
    if changed, animated, MotionPreferences.reduceMotion { dissolve() }
    refresh()
    runClock(isCard)
    aim(animated: animated)
  }

  private func refresh() {
    for chat in status.chats where needsFace(chat) { dress(chat) }
    if let said, !status.chats.contains(where: { $0.id == said.id }) { dress(said) }
    fillCard()
    label()
  }

  private func dissolve() {
    let fade = CATransition()
    fade.type = .fade
    fade.duration = 0.15
    layer?.add(fade, forKey: "dissolve")
  }

  private func aim(animated: Bool) {
    guard let geometry else { return }
    let next = geometry.pose(posture, status: status, card: card)
    beads = status.leaders.map(\.id) + beads.filter { id in !status.leaders.contains { $0.id == id } }
    for (id, seat) in next.seats {
      guard let face = faces[id] else { continue }
      size(face, to: max(faceSide(id, seat), motion.pose.seats[id].map { faceSide(id, $0) } ?? 0))
    }
    motion.move(to: next, in: self, hides: posture == .tucked || posture == .away, animated: animated)
    draw(motion.pose)
    window?.invalidateCursorRects(for: self)
  }

  private func faceSide(_ id: UUID, _ seat: NotchPose.Seat) -> CGFloat { rings[id]?.face(in: seat) ?? seat.face }

  /// A face on its way is drawn once at the larger size and scaled: a canvas resized every frame stutters.
  private func size(_ face: MascotNSView, to side: CGFloat) {
    let side = side.rounded(.up)
    guard face.frame.width != side else { return }
    face.setFrameSize(NSSize(width: side, height: side))
  }

  func settle() { motion.settle() }

  private func fillCard() {
    guard isCard, let geometry else { return card = nil }
    let before = card?.id
    let chat = said ?? status.front
    let group = posture == .open ? NotchCard.group(status, facts, pointed: pointed) : nil
    card = group ?? chat.map { NotchCard.of($0, facts[$0.id] ?? NotchFacts()) }
    guard let card else { return }
    let view = cards[card.id] ?? makeCard(for: card.id)
    if card.id != before { view.forget() }
    view.show(card, wing: geometry.wing, inset: geometry.wingInset, band: geometry.band)
    view.frame = geometry.cardFrame(view.layoutOfCard)
    if !view.rests { motion.wake(in: self) }
    let isGroup = group != nil
    for (id, ring) in rings { ring.setAccessibilityElement(isGroup && status.rows.contains { $0.id == id }) }
    setAccessibilityChildren(isGroup ? status.rows.compactMap { rings[$0.id] } : [view])
  }

  private func makeCard(for id: NotchCard.ID) -> NotchCardView {
    let view = spareCards.popLast() ?? NotchCardView()
    view.onAct = { [weak self] card, action in self?.act(card, action) }
    view.alphaValue = 0
    held.addSubview(view)
    cards[id] = view
    return view
  }

  private func act(_ card: NotchCard, _ action: NotchAction) {
    guard let chat = card.id.chat else { return }
    guard action != .open else {
      cards[card.id]?.takeBackPress()
      onOpen?(chat)
      return
    }
    onAct?(chat, action)
  }

  func takeBackPress() { cards.values.forEach { $0.takeBackPress() } }

  private func runClock(_ runs: Bool) {
    guard runs != (clock != nil) else { return }
    clock?.invalidate()
    clock = nil
    guard runs else { return }
    let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.refresh() }
    }
    RunLoop.main.add(timer, forMode: .common)
    clock = timer
  }

  private func draw(_ pose: NotchPose) {
    guard let geometry else { return }
    let outline = NotchOutline(pose: pose, geometry: geometry)
    let lift = Float(geometry.lift(pose))
    // The camera housing draws itself, and rounds its corners its own way.
    let path = geometry.isJustTheNotch(pose) ? nil : outline.island
    let held = beads.compactMap { pose.seats[$0] }.filter { $0.bead > 0.01 }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    island.path = path
    island.shadowPath = path
    island.shadowOpacity = Self.shadow * lift
    edge.path = path
    edge.opacity = lift
    clip.path = path
    drop.path = geometry.hasNotch ? NotchOutline.drop(held, ground: geometry.ground) : nil
    neck.path = geometry.hasNotch ? held.first.flatMap(outline.neck) : nil
    drawCards(pose)
    drawFaces(pose, geometry: geometry)
    CATransaction.commit()
    if !motion.isMoving { beads = status.leaders.map(\.id) }
  }

  private func drawCards(_ pose: NotchPose) {
    for (id, view) in cards {
      guard let shade = pose.cards[id] else {
        cards[id] = nil
        view.removeFromSuperview()
        spareCards.append(view)
        continue
      }
      view.wear(shade)
    }
    held.isHidden = cards.isEmpty
  }

  private func drawFaces(_ pose: NotchPose, geometry: NotchGeometry) {
    for (id, face) in faces {
      guard let seat = pose.seats[id] else { retire(id, face); continue }
      let side = faceSide(id, seat)
      if !motion.isMoving { size(face, to: side) }
      let shows = shade(seat.shows) * (1 - hiddenBehindNotch(seat, geometry))
      face.isHidden = shows < 0.01
      face.alphaValue = shows
      let full = face.frame.width
      face.setFrameOrigin(NSPoint(x: seat.x - full / 2, y: seat.y - full / 2))
      let scale = full > 0 ? side / full : 1
      face.layer?.transform = abs(scale - 1) < 0.002
        ? CATransform3DIdentity : Motion.centredScale(scale, size: face.frame.size)
      if let ring = rings[id] {
        ring.sit(seat)
        ring.isHidden = shows < 0.01
        ring.alphaValue = shows
        ring.badge.isHidden = ring.isHidden
        ring.badge.alphaValue = shows
      }
      let turn = status.leaders.firstIndex { $0.id == id }.map { NotchStatus.maximumFaces - $0 } ?? 0
      for (part, step) in [(rings[id], 1), (face, 2), (rings[id]?.badge, 3)] as [(NSView?, Int)] {
        part?.layer?.zPosition = CGFloat(turn * 3 + step)
      }
    }
  }

  private func hiddenBehindNotch(_ seat: NotchPose.Seat, _ geometry: NotchGeometry) -> CGFloat {
    guard geometry.hasNotch, seat.ring > 0 else { return 0 }
    let notch = geometry.localNotch
    return shade((seat.x + seat.ring / 2 - notch.minX) / seat.ring)
      * shade((notch.maxY - seat.y + seat.ring / 2) / seat.ring)
  }

  private func shade(_ value: CGFloat) -> CGFloat { min(1, max(0, value)) }

  private func retire(_ id: UUID, _ face: MascotNSView) {
    faces[id] = nil
    face.isHidden = true
    face.layer?.transform = CATransform3DIdentity
    face.removeFromSuperview()
    spareFaces.append(face)
    let ring = rings.removeValue(forKey: id)
    ring?.badge.removeFromSuperview()
    ring?.removeFromSuperview()
  }

  func stopAnimating() {
    runClock(false)
    faces.values.forEach { $0.leaveClock() }
  }
}

extension NotchIslandView: NotchMotionParts {
  var partsRest: Bool { rings.values.allSatisfy(\.rests) && cards.values.allSatisfy(\.rests) }

  func advanceParts(by elapsed: CGFloat) {
    rings.values.forEach { $0.advance(by: elapsed) }
    for (id, view) in cards where (motion.pose.cards[id] ?? 0) > 0.01 { view.advance(by: elapsed) }
  }

  func settleParts() {
    rings.values.forEach { $0.settle() }
    cards.values.forEach { $0.settle() }
  }
}

extension NotchIslandView {
  func celebrate(_ chat: NotchChat) {
    face(of: chat)?.poke([.flip, .cartwheel, .spinHop].randomElement())
  }

  func knock(_ chat: NotchChat) {
    motion.kick(isCard ? Self.knock * 1.4 : Self.knock, drop: !isCard && geometry?.hasNotch == true, in: self)
    face(of: chat)?.poke(.boing)
  }

  func swallow() { motion.kick(Self.swallow, drop: false, in: self) }

  private func face(of chat: NotchChat) -> MascotNSView? {
    if chat.id == said?.id { return faces[chat.id] }
    return status.leaders.first { $0.agentKey == chat.agentKey }.flatMap { faces[$0.id] }
  }

  func pointerMoved(to point: CGPoint?) {
    pointer = point.flatMap { place in
      let middle = CGPoint(x: bounds.midX, y: bounds.maxY)
      return hypot(place.x - middle.x, place.y - middle.y) < Self.looksWithin ? place : nil
    }
    for face in faces.values { face.lookAtWindowPoint = pointer }
    if posture == .open, status.rows.count > 1, let point { turnTo(convert(point, from: nil)) }
  }

  private func turnTo(_ place: CGPoint) {
    guard let id = ring(at: place), id != pointed else { return }
    pointed = id
    faces[id]?.nod()
    fillCard()
    label()
  }

  private func ring(at place: CGPoint) -> UUID? {
    status.rows.map(\.id).compactMap { id -> (id: UUID, away: CGFloat)? in
      guard let seat = motion.target.seats[id] else { return nil }
      let away = hypot(place.x - seat.x, place.y - seat.y) - seat.ring / 2
      return away < Self.pointReach ? (id, away) : nil
    }.min { $0.away < $1.away }?.id
  }
}

extension NotchIslandView {
  override func hitTest(_ point: NSPoint) -> NSView? {
    let place = superview.map { convert(point, from: $0) } ?? point
    guard bounds.contains(place) else { return nil }
    return button(at: place).flatMap { $0.card.takesPress ? $0.button : nil } ?? self
  }

  private func button(at place: CGPoint) -> (card: NotchCardView, button: NSButton)? {
    guard isCard, let card, let view = cards[card.id] else { return nil }
    return view.button(at: view.convert(place, from: self)).map { (view, $0) }
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverArea { removeTrackingArea(hoverArea) }
    let area = NSTrackingArea(
      rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
    addTrackingArea(area)
    hoverArea = area
  }

  override func mouseMoved(with event: NSEvent) { onPointer?() }
  override func mouseEntered(with event: NSEvent) { onPointer?() }
  override func mouseExited(with event: NSEvent) { onPointer?() }

  override func resetCursorRects() {
    guard posture != .away, posture != .tucked else { return }
    addCursorRect(motion.target.body, cursor: .pointingHand)
    for id in status.leaders.map(\.id) {
      guard let seat = motion.target.seats[id], let reach = geometry?.ground(seat.ring) else { continue }
      addCursorRect(
        CGRect(x: seat.x - reach, y: seat.y - reach, width: reach * 2, height: reach * 2), cursor: .pointingHand)
    }
  }

  private func chat(at point: NSPoint) -> NotchChat? {
    if let said { return said }
    let id = ring(at: point) ?? pointed
    return status.chats.first { $0.id == id } ?? status.front
  }

  override func mouseDown(with event: NSEvent) {
    if let chat = chat(at: convert(event.locationInWindow, from: nil)) { (faces[chat.id] ?? face(of: chat))?.poke() }
  }

  override func mouseUp(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    if bounds.contains(point), button(at: point) == nil { onOpen?(chat(at: point)?.id) }
  }

  override func rightMouseDown(with event: NSEvent) { onMenu?(event) }

  override func accessibilityPerformPress() -> Bool {
    onOpen?((said ?? status.front)?.id)
    return true
  }
}

private final class NotchHeldView: NSView {
  override var isFlipped: Bool { true }
}
