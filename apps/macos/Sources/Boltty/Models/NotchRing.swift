import Foundation

struct NotchRing: Equatable {
  var tone: RingTone
  /// None where nothing is measured: then there is no ring, only the face and its badge.
  var share: Double?
  var icon: BolttyIcon

  static func of(_ chat: NotchChat, _ facts: NotchFacts, now: Date = Date()) -> NotchRing {
    let planned = facts.turn.plan?.share
    var ring = NotchRing(tone: .working, icon: chat.badge.icon)
    switch chat.badge {
    case .working: ring.share = planned
    case .approval, .answer: ring.tone = .waiting
    case .limit: (ring.tone, ring.share) = (.waiting, facts.failure?.leftToWait(now: now))
    case .failed: (ring.tone, ring.share) = (.failed, planned)
    case .stopped: (ring.tone, ring.share) = (.idle, planned)
    case .done: ring.tone = .done
    }
    return ring
  }
}

extension NotchFacts.Failure {
  func leftToWait(now: Date) -> Double? {
    guard let resets, let window, window > 0 else { return nil }
    return min(1, max(0, resets.timeIntervalSince(now) / window))
  }
}

enum NotchClock {
  static func words(_ seconds: Int) -> String {
    let rest = String(format: "%02d", seconds % 60)
    guard seconds >= 3600 else { return "\(seconds / 60):\(rest)" }
    return "\(seconds / 3600):\(String(format: "%02d", seconds % 3600 / 60)):\(rest)"
  }
}
