import CoreGraphics

struct RegionQuestion: Equatable {
  enum Phase: Equatable {
    case idle
    case drawing
    case editing
  }

  enum Drawn: Equatable {
    case tooSmall
    case card(CGRect)
    case ready
    case redrawn
  }

  enum Event: Equatable {
    case began
    case ready
    case redrawn
    case edited
    case card(CGRect)
    case cancelled
    case letGo
  }

  private(set) var phase = Phase.idle
  private(set) var region: CGRect?
  private(set) var endedAtLeft = false
  private(set) var endedAtFoot = false
  private var isAnnounced = false

  var frame: CGRect? { phase == .editing ? region : nil }
  var isActive: Bool { phase != .idle }
  var canCancel: Bool { isActive }

  func asks(inChat: Bool) -> Bool { phase == .editing && !inChat }
  func asksByVoice(inChat: Bool) -> Bool { asks(inChat: inChat) }

  mutating func beginDrawing() {
    phase = .drawing
  }

  mutating func draw(_ region: CGRect) {
    guard phase == .drawing else { return }
    self.region = region
  }

  mutating func move(_ region: CGRect) {
    guard phase == .editing else { return }
    self.region = region
  }

  mutating func endDrag(towardLeft: Bool, towardFoot: Bool) {
    endedAtLeft = towardLeft
    endedAtFoot = towardFoot
  }

  mutating func finishDrawing(minimumSide: CGFloat, inChat: Bool) -> Drawn {
    guard phase == .drawing, let region, region.width >= minimumSide, region.height >= minimumSide
    else { return .tooSmall }
    if inChat { return .card(region) }
    let first = !isAnnounced
    isAnnounced = true
    phase = .editing
    return first ? .ready : .redrawn
  }

  mutating func end() {
    self = RegionQuestion()
  }
}
