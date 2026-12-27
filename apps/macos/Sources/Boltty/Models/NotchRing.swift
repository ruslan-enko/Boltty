import Foundation

struct NotchRing: Equatable {
  enum Tint: Equatable { case agent, waiting, done, failed, stopped }
  enum Label: Equatable { case none, words(String), icon(BolttyIcon) }

  struct Part: Equatable {
    var share: Double
    var fill: Double
    var kind: NotchStep.Kind?
    var isRoom = false
  }

  static let mostParts = 14
  static let fullTurn = 8

  var parts: [Part]
  var tint = Tint.agent
  var isClosed = false
  var label = Label.none

  static func of(_ chat: NotchChat, _ facts: NotchFacts, saysTime: Bool = false, now: Date = Date()) -> NotchRing {
    var ring = NotchRing(parts: parts(of: facts.turn, now: now))
    switch chat.badge {
    case .working:
      ring.label = label(of: facts.turn, saysTime: saysTime, now: now)
    case .approval, .answer:
      (ring.tint, ring.isClosed) = (.waiting, true)
    case .limit:
      ring.tint = .waiting
      ring.parts = [Part(share: 1, fill: facts.failure?.leftToWait(now: now) ?? 1)]
    case .failed: (ring.tint, ring.isClosed) = (.failed, true)
    case .stopped: (ring.tint, ring.isClosed) = (.stopped, true)
    case .done: (ring.tint, ring.isClosed) = (.done, true)
    }
    if let icon = chat.badge.icon { ring.label = .icon(icon) }
    return ring
  }

  private static func label(of turn: NotchTurn, saysTime: Bool, now: Date) -> Label {
    if saysTime { return turn.seconds(now: now).map { .words(NotchClock.short($0)) } ?? .none }
    if let plan = turn.plan { return .words(String(localized: "\(plan.done) of \(plan.count)")) }
    return turn.made > 0 ? .words(String(localized: "\(turn.made) steps")) : .none
  }

  static func parts(of turn: NotchTurn, now: Date) -> [Part] {
    if let plan = turn.plan, plan.count > 0 {
      guard plan.count <= mostParts else {
        return [Part(share: 1, fill: Double(plan.done) / Double(plan.count))]
      }
      return (0..<plan.count).map { index in
        let part = Double(plan.stepsSince + 1) / Double(plan.stepsSince + 4)
        return Part(share: 1 / Double(plan.count), fill: index < plan.done ? 1 : index == plan.done ? part : 0)
      }
    }
    let steps = turn.steps.count > mostParts ? joined(turn.steps, now: now) : turn.steps
    let shown = Array(steps.suffix(mostParts))
    guard !shown.isEmpty else { return [Part(share: 1, fill: 0, isRoom: true)] }
    let weights = shown.map { $0.weight(now: now) }
    let room = shown.count == steps.count ? max(0, 1 - Double(shown.count) / Double(fullTurn)) : 0
    let whole = weights.reduce(0, +)
    var parts = zip(shown, weights).map { step, weight in
      Part(share: weight / whole * (1 - room), fill: step.fill(now: now), kind: step.kind)
    }
    if room > 0 { parts.append(Part(share: room, fill: 0, isRoom: true)) }
    return parts
  }

  private static func joined(_ steps: [NotchStep], now: Date) -> [NotchStep] {
    steps.reduce(into: []) { runs, step in
      guard let last = runs.last, last.kind == step.kind, step.since == nil, last.since == nil else {
        return runs.append(step)
      }
      runs[runs.count - 1].seconds += step.seconds
    }
  }
}

private extension NotchStep {
  func fill(now: Date) -> Double {
    guard let since else { return 1 }
    return 1 - 0.7 * exp(-max(0, now.timeIntervalSince(since)) / 20)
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

  static func short(_ seconds: Int) -> String {
    seconds < 3600 ? words(seconds) : String(localized: "\(seconds / 3600)h \(seconds % 3600 / 60)m")
  }
}
