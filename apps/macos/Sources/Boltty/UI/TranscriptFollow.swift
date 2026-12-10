import CoreGraphics
import Foundation

struct TranscriptFollow: Equatable {
  enum Move: Equatable {
    case still
    case easing
    case flying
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
    follow: Bool, changedConversation: Bool, sent: Bool, isBusy: Bool, wasBusy: Bool = false,
    hasContent: Bool
  ) -> Scroll {
    if move == .flying {
      owesJump = owesJump || follow
      return .afterLanding
    }
    guard hasContent else { return changedConversation ? .rest : .none }
    owesJump = follow
    guard follow else { return .keep }
    if !changedConversation, !sent, !isBusy, wasBusy {
      owesJump = false
      return .ease
    }
    return .jump
  }

  mutating func sending() {
    owesJump = false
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

  enum Heard: Equatable {
    case own
    case person(stoppedEasing: Bool)
  }

  mutating func scrolled(to origin: CGFloat, distanceFromEnd: CGFloat, hasTranscript: Bool) -> Heard {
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
    let fell = origin > lastOrigin + 0.5
    lastOrigin = origin
    if rose, distanceFromEnd > 1 {
      letGo()
    } else if distanceFromEnd <= 1 || (fell && distanceFromEnd <= AgentPaletteMetrics.transcriptFollowSlack) {
      followsEnd = true
    }
    offersLatest = hasTranscript && distanceFromEnd > AgentPaletteMetrics.transcriptLatestPillSlack
    return .person(stoppedEasing: stopped)
  }

  // A slow trackpad moves under a point an event, and each streamed word jumped back to the end before the next.
  mutating func personScrolledUp() {
    letGo()
  }

  private mutating func letGo() {
    followsEnd = false
    owesJump = false
  }

  struct Spring: Equatable {
    var offset: CGFloat
    var velocity: CGFloat = 0

    var isSettled: Bool { abs(offset) < 0.5 && abs(velocity) < 8 }

    mutating func advance(by elapsed: TimeInterval, response: TimeInterval) {
      let omega = 2 * CGFloat.pi / CGFloat(response)
      var left = CGFloat(min(max(elapsed, 0), 0.25))
      while left > 0 {
        let dt = min(left, 1.0 / 240)
        velocity += (-omega * omega * offset - 2 * omega * velocity) * dt
        offset += velocity * dt
        left -= dt
      }
    }
  }
}
