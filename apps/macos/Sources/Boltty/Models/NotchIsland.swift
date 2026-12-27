import Foundation

struct NotchIsland: Equatable {
  enum Posture: Equatable { case away, tucked, resting, speaking, open }
  enum Pointer: Equatable { case elsewhere, menuBar, island }

  var isOn = true
  var isNeeded = false
  var isHeld = false
  var hasNotch = true
  var isFullScreen = false
  var menuIsOpen = false
  var pointer = Pointer.elsewhere
  var isSpeaking = false

  var posture: Posture {
    guard isOn, isNeeded, !isHeld, hasNotch || !isFullScreen else { return .away }
    if menuIsOpen { return .tucked }
    switch pointer {
    case .island: return isSpeaking ? .speaking : .open
    case .menuBar: return .tucked
    case .elsewhere: return isSpeaking && !isFullScreen ? .speaking : .resting
    }
  }

  static func delay(from old: Pointer, to new: Pointer) -> TimeInterval {
    switch (old, new) {
    case (.elsewhere, .menuBar): 0
    case (.island, .menuBar): 0.1
    case (_, .island): 0.12
    case (.island, .elsewhere): 0.3
    case (.menuBar, .elsewhere): 0.45
    case (.elsewhere, .elsewhere), (.menuBar, .menuBar): 0
    }
  }
}
