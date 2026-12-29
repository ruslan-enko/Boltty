import AppKit

final class GroupFacesView: NSView {
  private var pictures: [NSImageView] = []
  private var shown: [GroupRoom.Member] = []
  private var drawnSide: CGFloat = 0

  override var isFlipped: Bool { true }

  func show(_ members: [GroupRoom.Member]) {
    let next = Array(members.prefix(FaceClusterLayout.capacity))
    guard next != shown else { return }
    let isSame = next.map(\.agent) == shown.map(\.agent) && next.map(\.mood) == shown.map(\.mood)
    shown = next
    guard !isSame else { return }
    drawnSide = 0
    needsLayout = true
  }

  override func layout() {
    super.layout()
    let side = bounds.width
    guard side > 0, side != drawnSide, !shown.isEmpty else { return }
    drawnSide = side
    let unit = FaceClusterLayout.frames(count: shown.count, front: 100)
    let whole = unit.reduce(CGRect.null) { $0.union($1) }
    let scale = side / max(whole.width, whole.height)
    pictures.forEach { $0.removeFromSuperview() }
    let order = Array(shown.dropFirst()) + [shown[0]]
    pictures = zip(order, unit).map { member, place in
      let width = (place.width * scale).rounded()
      let view = NSImageView(image: ChatRingFaceView.image(
        of: member.agent, mood: GroupMemberView.emotion(member.mood), side: width) ?? NSImage())
      view.frame = CGRect(
        x: ((side - whole.width * scale) / 2 + (place.minX - whole.minX) * scale).rounded(),
        y: ((side - whole.height * scale) / 2 + (place.minY - whole.minY) * scale).rounded(), width: width, height: width)
      view.setAccessibilityElement(false)
      addSubview(view)
      return view
    }
  }
}

/// A group on its page: its name over what one of them does or last said, and everyone's face at its end.
/// One that works, asks or was not read yet stands on a card.
final class HistoryGroupRowView: NSView {
  private typealias H = HistoryListMetrics
  private typealias M = AgentPaletteMetrics

  var onOpen: (() -> Void)?
  var onHover: (() -> Void)?
  var onContextMenu: ((NSEvent) -> Void)?
  var isChosen = false { didSet { if isChosen != oldValue { paint() } } }

  private(set) var item: BolttyAISessionItem
  private let ground = NSView()
  private let title: NSTextField
  private let line: NSTextField
  private let clock: NSTextField
  private var time: LiveWords?
  private var faces: [AgentId: (view: NSView, mood: GroupRoom.Mood)] = [:]
  private var badges: [AgentId: RingBadge] = [:]
  private var trackingArea: NSTrackingArea?

  static func height(of item: BolttyAISessionItem) -> CGFloat {
    item.isOnCard ? H.groupCardHeight + H.cardSpacing : H.groupRowHeight
  }

  override var isFlipped: Bool { true }

  init(item: BolttyAISessionItem) {
    self.item = item
    title = historyLabel(item.title, size: M.typeSecondary, weight: .medium)
    line = historyLabel("", size: M.typeSecondary, colour: PaletteInk.secondary)
    clock = historyLabel("", size: M.typeSecondary, colour: PaletteInk.tertiary)
    clock.font = clock.font?.withMonospacedDigits
    super.init(frame: .zero)
    ground.wantsLayer = true
    ground.layer?.applyPaletteCorner(radius: H.cardCorner)
    [ground, title, line, clock].forEach(addSubview)
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityIdentifier("boltty.ask.session.\(item.id.uuidString)")
    apply(item, animated: false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(_ next: BolttyAISessionItem, animated: Bool = true) {
    item = next
    title.stringValue = next.title
    line.stringValue = NowFeed.says(next, asks: nil)
    line.textColor = next.state == .blocked ? SignalInk(.waiting).accent : PaletteInk.secondary
    time = next.state == .running ? next.progress.startedAt.map { .clock(since: $0) } : nil
    let here = Set(next.members.map(\.agent))
    for agent in faces.keys where !here.contains(agent) { drop(agent) }
    for member in next.members { seat(member, animated: animated) }
    let names = ListFormatter.localizedString(byJoining: next.members.map(\.agent.shortDisplayName))
    setAccessibilityLabel(
      [next.title, line.stringValue, names].filter { !$0.isEmpty }.joined(separator: ", ")
        + (next.hasUnread ? String(localized: ", unread") : ""))
    paint()
    tick()
    needsLayout = true
  }

  func tick() {
    let words = time?.said() ?? ""
    guard clock.stringValue != words else { return }
    clock.stringValue = words
    needsLayout = true
  }

  private func drop(_ agent: AgentId) {
    (faces[agent]?.view as? MascotNSView)?.leaveClock()
    faces.removeValue(forKey: agent)?.view.removeFromSuperview()
    badges.removeValue(forKey: agent)?.removeFromSuperview()
  }

  private func seat(_ member: GroupRoom.Member, animated: Bool) {
    if faces[member.agent]?.mood != member.mood {
      let emotion = GroupMemberView.emotion(member.mood)
      let view: NSView
      if member.mood == .atWork, !MotionPreferences.reduceMotion {
        let live = MascotNSView(conversationID: item.id, look: MascotLook.face(for: member.agent))
        live.stand(as: emotion)
        live.isCompany = true
        view = live
      } else {
        view = NSImageView(image: ChatRingFaceView.image(of: member.agent, mood: emotion, side: H.groupFace) ?? NSImage())
      }
      view.setAccessibilityElement(false)
      if let was = faces[member.agent]?.view {
        (was as? MascotNSView)?.leaveClock()
        view.frame = was.frame
        replaceSubview(was, with: view)
        if animated, window?.isVisible == true { MotionPreferences.fadeIn(view, over: Motion.standard) }
      } else {
        addSubview(view)
      }
      faces[member.agent] = (view, member.mood)
    }
    let sign = GroupMemberView.sign(member)
    guard sign != nil || badges[member.agent] != nil else { return }
    let badge = badges[member.agent] ?? RingBadge()
    if badge.superview == nil {
      badges[member.agent] = badge
      badge.frame.size = CGSize(width: H.groupBadge, height: H.groupBadge)
    }
    addSubview(badge)
    badge.show(sign?.0, sign.map { .icon($0.1) }, animated: animated && window != nil)
  }

  private func paint() {
    let card = item.isOnCard
    ground.layer?.paint(isChosen ? PaletteInk.surfaceLit : card ? PaletteInk.surface : .clear)
    title.textColor = card || isChosen ? PaletteInk.primary : M.historyRowRestingInk
  }

  override func layout() {
    super.layout()
    let box = CGRect(
      x: M.resultsRowHorizontalInset, y: 0, width: bounds.width - 2 * M.resultsRowHorizontalInset,
      height: item.isOnCard ? H.groupCardHeight : H.groupRowHeight)
    ground.frame = box
    let side = H.groupFace
    var x = box.maxX - H.groupFaceInset - side - H.groupFaceStep * CGFloat(item.members.count - 1)
    let words = box.minX + H.groupInset, room = x - H.figureGap - words
    for member in item.members {
      let face = CGRect(x: x, y: box.midY - side / 2, width: side, height: side)
      faces[member.agent]?.view.frame = face
      badges[member.agent]?.frame = RingBadge.frame(on: face, side: H.groupBadge)
      x += H.groupFaceStep
    }
    let top = box.midY - H.groupLine
    title.frame = CGRect(x: words, y: top, width: room, height: H.groupLine)
    let timed = clock.stringValue.isEmpty ? 0 : PaletteChangeSummaryView.fullWidth(of: clock)
    let said = min(PaletteChangeSummaryView.fullWidth(of: line), room - (timed > 0 ? timed + H.groupClockGap : 0))
    line.frame = CGRect(x: words, y: top + H.groupLine, width: said, height: H.groupLine)
    clock.frame = CGRect(x: line.frame.maxX + H.groupClockGap, y: line.frame.minY, width: timed, height: H.groupLine)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea { removeTrackingArea(trackingArea) }
    let area = NSTrackingArea(
      rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
    addTrackingArea(area)
    trackingArea = area
  }

  override func mouseMoved(with event: NSEvent) { onHover?() }
  override func mouseEntered(with event: NSEvent) { onHover?() }
  override func resetCursorRects() { addCursorRect(ground.frame, cursor: .pointingHand) }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let superview, !isHidden, ground.frame.contains(convert(point, from: superview)) else { return nil }
    return self
  }

  override func mouseDown(with event: NSEvent) {}

  override func mouseUp(with event: NSEvent) {
    if ground.frame.contains(convert(event.locationInWindow, from: nil)) { onOpen?() }
  }

  override func rightMouseDown(with event: NSEvent) { onContextMenu?(event) }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil { faces.values.forEach { ($0.view as? MascotNSView)?.leaveClock() } }
  }

  override func accessibilityPerformPress() -> Bool {
    onOpen?()
    return true
  }
}
