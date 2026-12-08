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

  enum Hint: Equatable {
    case asking
    case ask
    case cancel
    case typeYourQuestion
    case speakOrTypeYourQuestion
    case speakYourQuestion
  }

  private(set) var phase = Phase.idle
  private(set) var region: CGRect?
  private(set) var endedAtLeft = false
  private(set) var endedAtFoot = false
  private(set) var isTyped = false
  private var isAnnounced = false
  private var typingBegins = false
  var takesTyping = false
  var isAsking = false
  var hearsNothing = false
  var isHandingOver = false
  var holdsWords = false

  var frame: CGRect? { phase == .editing ? region : nil }
  var isActive: Bool { phase != .idle }
  var canCancel: Bool { isActive && !isHandingOver }
  var isWaitingToSend: Bool { isAsking || holdsWords }

  func asks(inChat: Bool) -> Bool { phase == .editing && !inChat }
  func asksByVoice(inChat: Bool) -> Bool { asks(inChat: inChat) && !isTyped }

  mutating func beginDrawing() {
    phase = .drawing
  }

  mutating func hold(_ region: CGRect) {
    self.region = region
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

  mutating func typeInstead(inChat: Bool) -> Bool {
    guard takesTyping, asksByVoice(inChat: inChat), !isHandingOver else { return false }
    isTyped = true
    return true
  }

  mutating func takesEdit(saying replacement: String?, draftIsEmpty: Bool) -> Bool {
    guard !isWaitingToSend, !isHandingOver else { return false }
    guard !isTyped else { return true }
    let says = replacement?.contains { !$0.isWhitespace } == true
    guard takesTyping, says || !draftIsEmpty else { return false }
    isTyped = true
    typingBegins = true
    return true
  }

  mutating func takeTypingStart() -> Bool {
    defer { typingBegins = false }
    return typingBegins
  }

  func hints(draftIsEmpty: Bool, isListening: Bool) -> [Hint] {
    if isWaitingToSend { return [.asking] }
    guard draftIsEmpty else { return isListening || isTyped ? [.ask, .cancel] : [.cancel] }
    guard isListening else { return [.cancel] }
    let types = takesTyping && !isTyped
    if hearsNothing { return types ? [.typeYourQuestion, .cancel] : [.cancel] }
    return [types ? .speakOrTypeYourQuestion : .speakYourQuestion, .cancel]
  }

  mutating func end() {
    self = RegionQuestion(takesTyping: takesTyping)
  }

  init(takesTyping: Bool = false) {
    self.takesTyping = takesTyping
  }
}
