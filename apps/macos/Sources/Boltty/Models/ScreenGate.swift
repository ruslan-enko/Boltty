import CoreGraphics

enum ScreenEventKind: Equatable, Sendable {
  case move
  case pointer
  case key
  case other
}

enum ScreenPointerPhase: Equatable, Sendable {
  case down
  case drag
  case up
  case instant
}

enum ScreenGateDecision: Equatable, Sendable {
  case pass(ignoresMouse: Bool)
  case swallow
}

struct ScreenGatePolicy: Equatable, Sendable {
  var zone: CGRect
  var chrome: [CGRect]
  var bolttyIsKey: Bool
  var standsAside: Bool = false

  func decide(_ kind: ScreenEventKind, at point: CGPoint?) -> ScreenGateDecision {
    if standsAside { return .pass(ignoresMouse: true) }
    let hole = zone.insetBy(dx: -1, dy: -1)
    if let point, chrome.contains(where: { $0.contains(point) }) {
      return .pass(ignoresMouse: false)
    }
    if let point, hole.contains(point) {
      return .pass(ignoresMouse: true)
    }
    switch kind {
    case .move, .other:
      return .pass(ignoresMouse: false)
    case .pointer:
      return .swallow
    case .key:
      return bolttyIsKey ? .pass(ignoresMouse: false) : .swallow
    }
  }
}

struct ScreenGateDrag: Equatable, Sendable {
  private(set) var held: ScreenGateDecision?

  mutating func resolve(
    _ kind: ScreenEventKind, phase: ScreenPointerPhase, _ decision: ScreenGateDecision
  ) -> ScreenGateDecision {
    guard kind == .pointer, phase != .instant else { return decision }
    switch phase {
    case .down:
      held = decision
      return decision
    case .drag:
      if case .pass(ignoresMouse: false) = held { return .pass(ignoresMouse: false) }
      return decision
    case .up:
      let result = held ?? decision
      held = nil
      return result
    case .instant:
      return decision
    }
  }
}

struct ScreenZone: Equatable, Sendable {
  var rect: CGRect

  func allows(_ point: CGPoint, slack: CGFloat = 8) -> Bool {
    rect.insetBy(dx: -slack, dy: -slack).contains(point)
  }
}
