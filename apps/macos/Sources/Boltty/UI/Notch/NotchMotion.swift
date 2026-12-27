import AppKit

@MainActor
protocol NotchMotionParts: AnyObject {
  var partsRest: Bool { get }
  func advanceParts(by elapsed: CGFloat)
  func settleParts()
}

@MainActor
final class NotchMotion: NSObject {
  private typealias Pace = NotchSpring.Pace

  private struct Springs {
    let across, down, seat, ring, face, shade: Pace

    static let growing = Springs(
      across: Pace(0.36, 0.78), down: Pace(0.44, 0.74), seat: Pace(0.42, 0.8), ring: Pace(0.44, 0.74),
      face: Pace(0.44, 0.7), shade: Pace(0.18))
    static let folding = Springs(
      across: Pace(0.3, 0.9), down: Pace(0.32, 0.86), seat: Pace(0.42, 0.7), ring: Pace(0.36, 0.84),
      face: Pace(0.36, 0.8), shade: Pace(0.18))
    static let hiding = Springs(
      across: Pace(0.22), down: Pace(0.22), seat: Pace(0.24), ring: Pace(0.22), face: Pace(0.22), shade: Pace(0.18))
  }

  private static let line = Pace(0.4, 0.9), cut = Pace(0.4), wordsIn = Pace(0.3), wordsOut = Pace(0.15)
  private static let wordsWait: CGFloat = 0.14
  private static let step: CGFloat = 1.0 / 240
  private static let shape: [WritableKeyPath<NotchPose, CGFloat> & Sendable] = [\.minX, \.maxX, \.top, \.bottom]

  private(set) var pose = NotchPose()
  private(set) var target = NotchPose()
  private var speed = NotchPose()
  private var springs = Springs.folding
  private var leaving = Set<UUID>()
  private var leavingCards = Set<NotchCard.ID>()
  private var waits: [NotchCard.ID: CGFloat] = [:]
  weak var parts: NotchMotionParts?
  private var link: CADisplayLink?
  private var watchdog: Timer?
  private var last: CFTimeInterval?
  private let render: (NotchPose) -> Void

  init(render: @escaping (NotchPose) -> Void) { self.render = render }

  var isMoving: Bool { link != nil }

  func move(to asked: NotchPose, in view: NSView, hides: Bool, animated: Bool) {
    var next = asked
    leaving = Set(pose.seats.keys).subtracting(asked.seats.keys)
    for id in leaving {
      next.seats[id] = target.seats[id]
      next.seats[id]?.leave()
    }
    leavingCards = Set(pose.cards.keys).subtracting(asked.cards.keys)
    for id in leavingCards { next.cards[id] = 0 }
    guard next != target || !animated else { return }
    if hides {
      springs = .hiding
    } else if next.body != target.body {
      springs = next.body.height > target.body.height ? .growing : .folding
    }
    target = next
    for id in next.seats.keys where pose.seats[id] == nil {
      var seat = next.seats[id]!
      seat.leave()
      pose.seats[id] = seat
      speed.seats[id] = NotchPose.Seat()
    }
    for id in asked.cards.keys where pose.cards[id] == nil {
      pose.cards[id] = 0
      speed.cards[id] = 0
      waits[id] = Self.wordsWait
    }
    guard animated, !MotionPreferences.reduceMotion else { settle(); return }
    run(in: view)
  }

  func rename(_ old: UUID, to new: UUID) {
    func swap(_ seats: inout [UUID: NotchPose.Seat]) {
      let moved = seats[old]
      seats[old] = seats[new]
      seats[new] = moved
    }
    swap(&pose.seats)
    swap(&target.seats)
    swap(&speed.seats)
  }

  func kick(_ velocity: CGFloat, drop: Bool, in view: NSView) {
    guard !MotionPreferences.reduceMotion else { return }
    if drop {
      for (id, seat) in target.seats where seat.bead > 0 { speed.seats[id]?.y += velocity }
    } else {
      speed.bottom += velocity
    }
    run(in: view)
  }

  func wake(in view: NSView) {
    guard !MotionPreferences.reduceMotion else { parts?.settleParts(); return }
    run(in: view)
  }

  private func run(in view: NSView) {
    if link == nil {
      last = nil
      let link = view.displayLink(target: self, selector: #selector(tick))
      link.preferredFrameRateRange = MotionPreferences.highFrameRateRange
      link.add(to: .main, forMode: .common)
      self.link = link
    }
    watchdog?.invalidate()
    let timer = Timer(timeInterval: Motion.scaled(1.8), repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.settle() }
    }
    RunLoop.main.add(timer, forMode: .common)
    watchdog = timer
  }

  func settle() {
    link?.invalidate()
    link = nil
    watchdog?.invalidate()
    watchdog = nil
    for id in leaving { target.seats[id] = nil }
    for id in leavingCards { target.cards[id] = nil }
    leaving.removeAll()
    leavingCards.removeAll()
    waits.removeAll()
    pose = target
    speed = NotchPose()
    speed.seats = target.seats.mapValues { _ in NotchPose.Seat() }
    speed.cards = target.cards.mapValues { _ in 0 }
    parts?.settleParts()
    render(pose)
  }

  @objc private func tick() {
    let now = Motion.now
    let elapsed = PaletteSurfaceMotion.step(from: last, to: now)
    last = now
    advance(by: elapsed)
    if isAtRest { settle() } else { render(pose) }
  }

  func advance(by elapsed: CGFloat) {
    let steps = max(1, Int((elapsed / Self.step).rounded(.up)))
    let dt = elapsed / CGFloat(steps)
    for _ in 0..<steps {
      for key in Self.shape { move(key, key == \.minX || key == \.maxX ? springs.across : springs.down, dt) }
      for id in target.seats.keys { move(id, dt) }
      for id in target.cards.keys { move(id, dt) }
      parts?.advanceParts(by: dt)
    }
  }

  private func move(_ id: NotchCard.ID, _ dt: CGFloat) {
    if let wait = waits[id], wait > 0 { return waits[id] = wait - dt }
    let value = pose.cards[id] ?? 0, goal = target.cards[id] ?? 0
    (pose.cards[id], speed.cards[id]) = NotchSpring.advance(
      value, speed.cards[id] ?? 0, to: goal, goal < value ? Self.wordsOut : Self.wordsIn, dt)
  }

  private func move(_ key: WritableKeyPath<NotchPose, CGFloat>, _ spring: Pace, _ dt: CGFloat) {
    (pose[keyPath: key], speed[keyPath: key]) = NotchSpring.advance(
      pose[keyPath: key], speed[keyPath: key], to: target[keyPath: key], spring, dt)
  }

  private func move(_ id: UUID, _ dt: CGFloat) {
    guard var seat = pose.seats[id], var pace = speed.seats[id], let goal = target.seats[id] else { return }
    func go(_ key: WritableKeyPath<NotchPose.Seat, CGFloat>, _ spring: Pace) {
      (seat[keyPath: key], pace[keyPath: key]) = NotchSpring.advance(
        seat[keyPath: key], pace[keyPath: key], to: goal[keyPath: key], spring, dt)
    }
    go(\.x, springs.seat)
    go(\.y, springs.seat)
    go(\.face, springs.face)
    go(\.ring, springs.ring)
    go(\.line, Self.line)
    for key in Self.cuts { go(key, Self.cut) }
    for key in Self.shades { go(key, springs.shade) }
    pose.seats[id] = seat
    speed.seats[id] = pace
  }

  private static let cuts: [WritableKeyPath<NotchPose.Seat, CGFloat> & Sendable] = [\.span, \.gap, \.ticks]
  private static let shades: [WritableKeyPath<NotchPose.Seat, CGFloat> & Sendable] = [\.shows, \.bead, \.label]
  private static let sizes: [WritableKeyPath<NotchPose.Seat, CGFloat> & Sendable] = [\.x, \.y, \.face, \.ring, \.span]

  private var isAtRest: Bool {
    func still(_ value: CGFloat, _ goal: CGFloat, _ speed: CGFloat, _ near: CGFloat) -> Bool {
      abs(goal - value) < near && abs(speed) < near * 20
    }
    guard parts?.partsRest != false, waits.values.allSatisfy({ $0 <= 0 }),
          Self.shape.allSatisfy({ still(pose[keyPath: $0], target[keyPath: $0], speed[keyPath: $0], 0.1) }),
          target.cards.allSatisfy({ still(pose.cards[$0] ?? 0, $1, speed.cards[$0] ?? 0, 0.01) })
    else { return false }
    return target.seats.allSatisfy { id, goal in
      guard let seat = pose.seats[id], let pace = speed.seats[id] else { return true }
      return Self.sizes.allSatisfy { still(seat[keyPath: $0], goal[keyPath: $0], pace[keyPath: $0], 0.1) }
        && (Self.shades + [\.ticks]).allSatisfy { still(seat[keyPath: $0], goal[keyPath: $0], pace[keyPath: $0], 0.01) }
        && still(seat.line, goal.line, pace.line, 0.02)
    }
  }
}
