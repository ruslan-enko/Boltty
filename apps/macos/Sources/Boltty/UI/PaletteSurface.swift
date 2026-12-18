import Foundation

struct RegionChat: Equatable {
  var region: CGRect
  var sessionID: UUID
  var isGuiding = false

  var dimsScreen: Bool { !isGuiding }

  func screenZone(allScreens: CGRect) -> CGRect { isGuiding ? allScreens : region }
}

struct PaletteSurface: Equatable {
  enum Shape: Equatable {
    case firstScreen
    case list
    case chat
    case listening
    case region
    case regionChat
  }

  enum EscapeStep: Equatable {
    case endDictation
    case letGoOfRegion
    case letRecallGo
    case endFind
    case closeRegionChat
    case leaveChat
    case closeList
    case hide
  }

  var hasChat = false
  var listIsOpen = false
  var fieldIsPrompt = true
  var isListening = false
  var isProcessingVoice = false
  var glowFillsShell = false
  var asksByVoice = false
  var hasRegion = false
  var isRecalling = false
  var isFinding = false
  var showsNoAgents = false
  var takesRegions = false
  var hasRegionChat = false

  var shape: Shape {
    if showsCompactListening { return .listening }
    if hasChat { return hasRegionChat ? .regionChat : .chat }
    if listIsOpen { return .list }
    return asksAboutRegion ? .region : .firstScreen
  }

  var showsCompactListening: Bool {
    (isListening || (isProcessingVoice && glowFillsShell) || asksByVoice)
      && !listIsOpen && !hasChat
  }

  var dictatesInChat: Bool {
    (isListening || isProcessingVoice) && hasChat && !asksByVoice && !listIsOpen
  }

  var composerIsUp: Bool { !showsCompactListening && !isHistoryOpen }
  var asksAboutRegion: Bool { hasRegion && !hasChat }
  var isOpenChat: Bool { hasChat && !showsCompactListening }
  var isHistoryOpen: Bool { listIsOpen && !hasChat }
  var isFirstScreen: Bool { fieldIsPrompt && !hasChat && !listIsOpen }
  var showsInitialPrompt: Bool { !hasChat && !listIsOpen && !showsCompactListening }

  var acceptsScreenSelection: Bool {
    takesRegions && fieldIsPrompt && !showsNoAgents && !isListening && !showsCompactListening && !listIsOpen
  }

  var escape: EscapeStep {
    if dictatesInChat { return .endDictation }
    if hasRegion { return .letGoOfRegion }
    if isRecalling { return .letRecallGo }
    if isFinding { return .endFind }
    if hasChat, hasRegionChat { return .closeRegionChat }
    if hasChat { return .leaveChat }
    if listIsOpen { return .closeList }
    return .hide
  }
}
