import CoreGraphics
import Foundation

struct TranscriptFollow: Equatable {
  enum Move: Equatable {
    case still
    case easing
    case flying
    case gliding
  }

  enum Scroll: Equatable {
    case none
    case jump
    case ease
    case keep
    case rest
    case afterLanding
  }

  private(set) var move: Move = .still
  private(set) var followsEnd = true
  private(set) var offersLatest = false
  private var owesJump = false
  private var lastOrigin: CGFloat = 0
  private var easedOrigin: CGFloat?

  func follows(changedConversation: Bool, sent: Bool) -> Bool {
    changedConversation || followsEnd || sent
  }

  mutating func contentChanged(
    follow: Bool, changedConversation: Bool, sent: Bool, isBusy: Bool, hasContent: Bool
  ) -> Scroll {
    if move == .flying {
      owesJump = owesJump || follow
      return .afterLanding
    }
    guard hasContent else { return changedConversation ? .rest : .none }
    owesJump = follow
    guard follow else { return .keep }
    if !changedConversation, !sent, isBusy {
      owesJump = false
      return .ease
    }
    return .jump
  }

  mutating func sending() {
    owesJump = false
  }

  mutating func tailGrew() -> Bool {
    followsEnd && move != .flying && move != .gliding
  }

  mutating func reflowed() -> Bool {
    followsEnd && move != .flying
  }

  mutating func laidOut() -> Bool {
    guard owesJump, move != .flying else { return false }
    owesJump = false
    return true
  }

  mutating func flightBegan() {
    move = .flying
  }

  mutating func flightLanded() -> Bool {
    move = .still
    defer { owesJump = false }
    return owesJump
  }

  mutating func jumped() {
    if move == .easing { easedOrigin = nil }
    if move != .flying { move = .still }
    followsEnd = true
    offersLatest = false
  }

  mutating func easingBegan(moving: Bool) {
    followsEnd = true
    offersLatest = false
    if moving, move == .still { move = .easing }
  }

  mutating func eased(to origin: CGFloat) {
    easedOrigin = origin
  }

  mutating func easingEnded() {
    easedOrigin = nil
    if move == .easing { move = .still }
  }

  mutating func glideBegan() {
    easedOrigin = nil
    move = .gliding
    followsEnd = true
    offersLatest = false
  }

  mutating func glideEnded() {
    move = .still
  }

  enum Heard: Equatable {
    case ignored
    case own
    case person(stoppedEasing: Bool)
  }

  mutating func scrolled(to origin: CGFloat, distanceFromEnd: CGFloat, hasTranscript: Bool) -> Heard {
    guard move != .gliding else { return .ignored }
    var stopped = false
    if let eased = easedOrigin {
      guard abs(origin - eased) > 0.5 else {
        lastOrigin = eased
        return .own
      }
      easedOrigin = nil
      if move == .easing { move = .still }
      stopped = true
    }
    let rose = origin < lastOrigin - 0.5
    lastOrigin = origin
    // Any move up lets go of the end: within the slack, the next streamed word
    // pulled a slow scroll back down every time.
    if rose, distanceFromEnd > 1 {
      followsEnd = false
      owesJump = false
    } else if distanceFromEnd <= AgentPaletteMetrics.transcriptFollowSlack {
      followsEnd = true
    }
    offersLatest = hasTranscript && distanceFromEnd > AgentPaletteMetrics.transcriptLatestPillSlack
    return .person(stoppedEasing: stopped)
  }

  struct Spring: Equatable {
    var offset: CGFloat
    var velocity: CGFloat = 0

    var isSettled: Bool { abs(offset) < 0.5 && abs(velocity) < 8 }

    mutating func advance(by elapsed: TimeInterval, response: TimeInterval) {
      let step = min(max(elapsed, 0), 1.0 / 30)
      let omega = 2 * CGFloat.pi / CGFloat(response)
      for _ in 0..<4 {
        let dt = CGFloat(step) / 4
        velocity += (-omega * omega * offset - 2 * omega * velocity) * dt
        offset += velocity * dt
      }
    }
  }
}
