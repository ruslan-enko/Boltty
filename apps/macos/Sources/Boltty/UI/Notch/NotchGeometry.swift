import AppKit

struct NotchGeometry: Equatable {
  static let menuBarFloor: CGFloat = 24
  static let cardCorner: CGFloat = 42
  private static let bubbleLimit: CGFloat = 28
  private static let bubbleInset: CGFloat = 4
  private static let bubbleGap: CGFloat = 4
  private static let rim: CGFloat = 1.5
  private static let step: CGFloat = 26.0 / 28
  private static let restLine: CGFloat = 2.7 / 28
  private static let restFace: CGFloat = 16.5 / 28
  private static let leastWing: CGFloat = 64
  private static let hangingBand: CGFloat = 30
  private static let cardTop: CGFloat = 4
  private static let cardSide: CGFloat = 8
  private static let shoulder: CGFloat = 28
  private static let liftRoom: CGFloat = 40
  private static let sliver: CGFloat = 3
  private static let room: CGFloat = 44

  let screen: CGRect
  let notch: CGRect
  let bar: CGFloat

  var hasNotch: Bool { notch.width > 0 }

  init(screen: CGRect, notch: CGRect, bar: CGFloat) {
    self.screen = screen
    self.notch = notch
    self.bar = max(bar, notch.height)
  }

  init?(screen: CGRect, topInset: CGFloat, left: CGRect?, right: CGRect?, bar: CGFloat = 0) {
    guard topInset > 0, let left, let right, right.minX > left.maxX,
          left.maxX > screen.minX, right.minX < screen.maxX else { return nil }
    let height = min(topInset, left.height)
    guard height > 0 else { return nil }
    self.init(
      screen: screen,
      notch: CGRect(x: left.maxX, y: screen.maxY - height, width: right.minX - left.maxX, height: height),
      bar: bar)
  }

  @MainActor init?(notchOf screen: NSScreen) {
    self.init(screen: screen.frame, topInset: screen.safeAreaInsets.top,
              left: screen.auxiliaryTopLeftArea, right: screen.auxiliaryTopRightArea,
              bar: screen.frame.maxY - screen.visibleFrame.maxY)
  }

  @MainActor init(topEdgeOf screen: NSScreen) {
    let height = max(Self.menuBarFloor, screen.frame.maxY - screen.visibleFrame.maxY)
    self.init(
      screen: screen.frame,
      notch: CGRect(x: screen.frame.midX, y: screen.frame.maxY - height, width: 0, height: height), bar: height)
  }

  @MainActor static func notch(on screen: NSScreen) -> CGRect? {
    NotchGeometry(notchOf: screen)?.notch
  }

  var bubble: CGFloat { min(Self.bubbleLimit, bar - Self.bubbleInset) }
  private var step: CGFloat { (bubble * Self.step).rounded() }

  func ground(_ ring: CGFloat) -> CGFloat { ring / 2 + Self.rim }

  var cardWidth: CGFloat {
    max(NotchCardLayout.width, hasNotch ? notch.width + Self.leastWing * 2 : 0)
  }

  var wing: CGFloat { hasNotch ? (cardWidth - notch.width) / 2 : cardWidth / 2 }
  var wingInset: CGFloat { hasNotch ? 15 : 28 }
  var band: CGFloat { hasNotch ? notch.height : Self.hangingBand }

  var window: CGRect {
    let width = cardWidth + Self.room * 2
    let height = cardTop + NotchCardLayout.tallest + Self.room
    return CGRect(x: (notch.midX - width / 2).rounded(), y: screen.maxY - height, width: width, height: height)
  }

  func local(_ point: CGPoint) -> CGPoint {
    CGPoint(x: point.x - window.minX, y: window.maxY - point.y)
  }

  var localNotch: CGRect {
    CGRect(x: notch.minX - window.minX, y: 0, width: notch.width, height: notch.height)
  }

  private var cardMinX: CGFloat { localNotch.midX - cardWidth / 2 }
  private var cardTop: CGFloat { hasNotch ? 0 : bar + Self.cardTop }
  private func height(of layout: NotchCardLayout) -> CGFloat { layout.height + band - NotchCardLayout.band }

  func cardFrame(_ layout: NotchCardLayout) -> CGRect {
    CGRect(x: cardMinX, y: cardTop, width: cardWidth, height: height(of: layout))
  }

  func pose(_ posture: NotchIsland.Posture, status: NotchStatus, card: NotchCard? = nil) -> NotchPose {
    if posture == .open || posture == .speaking, let card { return pose(of: card, status: status) }
    return hasNotch ? beside(posture, status: status) : hanging(posture, status: status)
  }

  private func resting(x: CGFloat, y: CGFloat) -> NotchPose.Seat {
    NotchPose.Seat(
      x: x, y: y, face: bubble * Self.restFace, ring: bubble - Self.rim * 2, line: bubble * Self.restLine,
      span: 360, shows: 1, bead: 1)
  }

  private func beside(_ posture: NotchIsland.Posture, status: NotchStatus) -> NotchPose {
    var pose = NotchPose()
    (pose.minX, pose.maxX) = (localNotch.minX, localNotch.maxX)
    (pose.top, pose.bottom) = (0, notch.height)
    for (index, chat) in status.leaders.enumerated() {
      let out = localNotch.minX - Self.bubbleGap - bubble / 2 - step * CGFloat(index)
      pose.seats[chat.id] = resting(x: posture == .resting ? out : localNotch.minX + bubble, y: bar / 2)
    }
    seatTheRest(&pose, status: status)
    return pose
  }

  private func hanging(_ posture: NotchIsland.Posture, status: NotchStatus) -> NotchPose {
    let middle = localNotch.midX, count = CGFloat(max(1, status.leaders.count))
    let rests = posture == .resting
    let width = bubble + (rests ? step * (count - 1) : 0)
    var pose = NotchPose()
    (pose.minX, pose.maxX) = (middle - width / 2, middle + width / 2)
    pose.top = rests ? (bar - bubble) / 2 : posture == .tucked ? Self.sliver - bubble : -bubble - Self.sliver
    pose.bottom = pose.top + bubble
    for (index, chat) in status.leaders.enumerated() {
      let out = pose.maxX - bubble / 2 - step * CGFloat(index)
      pose.seats[chat.id] = resting(x: rests ? out : middle, y: (pose.top + pose.bottom) / 2)
      pose.seats[chat.id]?.shows = rests ? 1 : 0
    }
    seatTheRest(&pose, status: status)
    return pose
  }

  private func pose(of card: NotchCard, status: NotchStatus) -> NotchPose {
    let layout = NotchCardLayout(card), frame = cardFrame(layout)
    let origin = CGPoint(
      x: frame.minX + (frame.width - NotchCardLayout.width) / 2, y: frame.minY + band - NotchCardLayout.band)
    var pose = NotchPose()
    (pose.minX, pose.maxX, pose.top, pose.bottom) = (frame.minX, frame.maxX, frame.minY, frame.maxY)
    pose.cards[card.id] = 1
    let chats: [UUID], rings: [NotchCardLayout.Ring]
    if case let .group(count, _) = card.shape {
      (chats, rings) = (status.rows.map(\.id), NotchGroupLayout.rings(count))
    } else {
      (chats, rings) = (card.id.chat.map { [$0] } ?? [], [layout.ring])
    }
    let leaders = Set(status.leaders.map(\.id))
    let working = Set(status.rows.filter { $0.badge == .working }.map(\.id))
    for (id, ring) in zip(chats, rings) {
      // At work there is nothing to notice: no sign, so no gap for one.
      let isPlain = working.contains(id)
      pose.seats[id] = NotchPose.Seat(
        x: origin.x + ring.x, y: origin.y + ring.y, face: ring.face, ring: ring.size, line: ring.line,
        span: isPlain ? 360 : NotchArc.openSpan, badge: isPlain ? 0 : ring.badge, shows: 1, bead: leaders.contains(id) ? 1 : 0)
    }
    for chat in status.leaders where pose.seats[chat.id] == nil {
      pose.seats[chat.id] = chats.first.flatMap { pose.seats[$0] }
      pose.seats[chat.id]?.leave()
      pose.seats[chat.id]?.bead = 1
    }
    seatTheRest(&pose, status: status)
    return pose
  }

  private func seatTheRest(_ pose: inout NotchPose, status: NotchStatus) {
    let byAgent = Dictionary(status.leaders.map { ($0.agentKey, $0.id) }, uniquingKeysWith: { first, _ in first })
    for chat in status.chats where pose.seats[chat.id] == nil {
      var seat = byAgent[chat.agentKey].flatMap { pose.seats[$0] } ?? pose.seats[status.front?.id ?? chat.id]
      seat?.leave()
      pose.seats[chat.id] = seat
    }
  }

  func lift(_ pose: NotchPose) -> CGFloat {
    let rest = hasNotch ? notch.height : bubble
    return min(1, max(0, (pose.bottom - pose.top - rest) / Self.liftRoom))
  }

  func isJustTheNotch(_ pose: NotchPose) -> Bool {
    hasNotch && pose.bottom < notch.height + 0.5 && pose.minX > localNotch.minX - 0.5
  }

  private func beads(_ pose: NotchPose) -> CGRect {
    pose.seats.values.filter { $0.bead > 0.5 }.reduce(CGRect.null) { all, seat in
      let reach = ground(seat.ring)
      return all.union(CGRect(x: seat.x - reach, y: seat.y - reach, width: reach * 2, height: reach * 2))
    }
  }

  func zone(of point: CGPoint, posture: NotchIsland.Posture, pose: NotchPose) -> NotchIsland.Pointer {
    guard point.x >= screen.minX, point.x <= screen.maxX, point.y <= screen.maxY + 1 else { return .elsewhere }
    let place = local(point)
    let inBar = place.y <= bar
    let home = hasNotch ? localNotch : localNotch.insetBy(dx: -bubble / 2, dy: 0)
    if inBar, home.minX <= place.x, place.x <= home.maxX { return .island }
    switch posture {
    case .open, .speaking:
      if pose.body.insetBy(dx: -Self.cardTop, dy: -Self.cardTop).contains(place) { return .island }
      if posture == .open, inBar, place.x < home.maxX, place.x > home.minX - Self.shoulder { return .island }
    case .resting:
      let beads = beads(pose)
      if inBar, beads.minX - Self.bubbleGap <= place.x, place.x <= home.maxX { return .island }
    case .away, .tucked:
      break
    }
    return inBar ? .menuBar : .elsewhere
  }

  func cardWouldCover(_ point: CGPoint, card: NotchCard) -> Bool {
    let foot = cardFrame(NotchCardLayout(card)).maxY + Self.cardSide
    return CGRect(x: cardMinX, y: bar, width: cardWidth, height: foot - bar)
      .insetBy(dx: -Self.cardSide, dy: 0).contains(local(point))
  }

  func takesPress(at point: CGPoint, posture: NotchIsland.Posture, pose: NotchPose) -> Bool {
    guard posture == .resting || posture == .speaking || posture == .open else { return false }
    let place = local(point)
    return pose.body.contains(place) || (hasNotch && beads(pose).contains(place))
  }
}

struct NotchPose: Equatable {
  struct Seat: Equatable {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var face: CGFloat = 0
    var ring: CGFloat = 0
    var line: CGFloat = 0
    var span: CGFloat = 0
    var badge: CGFloat = 0
    var shows: CGFloat = 0
    var bead: CGFloat = 0

    mutating func leave() { (shows, bead, badge) = (0, 0, 0) }
  }

  var minX: CGFloat = 0
  var maxX: CGFloat = 0
  var top: CGFloat = 0
  var bottom: CGFloat = 0
  var seats: [UUID: Seat] = [:]
  var cards: [NotchCard.ID: CGFloat] = [:]

  var body: CGRect { CGRect(x: minX, y: top, width: max(0, maxX - minX), height: max(0, bottom - top)) }
}
