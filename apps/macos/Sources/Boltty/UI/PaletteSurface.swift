import Foundation

struct PaletteSurface: Equatable {
  enum Shape: Equatable {
    case firstScreen
    case list
    case chat
    case listening
    case region
  }

  enum EscapeStep: Equatable {
    case endDictation
    case letGoOfRegion
    case letRecallGo
    case endFind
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
  var isHandingOver = false
  var holdsQuestionWords = false
  var asksByVoice = false
  var hasRegion = false
  var isRecalling = false
  var isFinding = false
  var showsNoAgents = false
  var takesRegions = false

  var shape: Shape {
    if showsCompactListening { return .listening }
    if hasChat { return .chat }
    if listIsOpen { return .list }
    return asksAboutRegion ? .region : .firstScreen
  }

  var showsCompactListening: Bool {
    (isListening || (isProcessingVoice && glowFillsShell) || isHandingOver || holdsQuestionWords || asksByVoice)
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
    if hasChat { return .leaveChat }
    if listIsOpen { return .closeList }
    return .hide
  }
}
