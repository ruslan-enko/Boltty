import Foundation

struct RegionChat: Equatable {
  var region: CGRect
  var sessionID: UUID
  var isGuiding = false

  var dimsScreen: Bool { !isGuiding }

  func screenZone(allScreens: CGRect) -> CGRect { isGuiding ? allScreens : region }
}

enum ComposerUse: Equatable {
  case words
  case recalling
  case finding
  case pickingChat
  case searchingChats

  var isPrompt: Bool { self == .words || self == .recalling || self == .finding }
  var isList: Bool { self == .pickingChat || self == .searchingChats }
}

enum PaletteKey: Equatable {
  case up
  case down
  case left
  case right
  case home
  case end
  case pageUp
  case pageDown
  case tab
  case backtab
  case deleteBackward
  case returnKey(shift: Bool, option: Bool)
  case escape
  case question(earlier: Bool?)
  case other
}

struct PaletteKeyContext: Equatable {
  var surface = PaletteSurface()
  var plainModifiers = true
  var suggestionListIsOpen = false
  var keyTargetIsText = true
  var selectsRegion = false
  var holdsRegionFrame = false
  var mayRecall = false
  var fieldIsWhollyEmpty = true
  var fieldIsEmptyPrompt = true
  var caretOnFirstLine = true
  var caretOnLastLine = true
  var selectionEndsOnLastLine = true
  var cardTakesOptions = false
  var cardFocusedOption = 0
  var listIsAtTop = true
  var showsInstallHints = false
  var searchIsEmpty = true
  var showsRegionChat = false
}

enum PaletteKeyStep: Equatable {
  case pass
  case swallow
  case suggestionList
  case stepFind(Int)
  case jumpToQuestion(earlier: Bool?)
  case focusText
  case approvalFocus(Int)
  case optionFocus(Int)
  case historyTab(Int)
  case highlightFirstRow
  case highlightLastRow
  case moveRow(Int)
  case movePage(Int)
  case stepRecall(Int)
  case beginRecall
  case openList
  case closeList
  case collapseList
  case cycleComposerKey
  case cycleAgent
  case regionChatAgent
  case cyclePermissionMode
  case removeLastAttachment
  case insertNewline
  case confirmVoice
  case submit
  case escape(PaletteSurface.EscapeStep)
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
  var use = ComposerUse.words
  var isListening = false
  var isProcessingVoice = false
  var glowFillsShell = false
  var asksByVoice = false
  var hasRegion = false
  var showsNoAgents = false
  var takesRegions = false
  var hasRegionChat = false

  var fieldIsPrompt: Bool { use.isPrompt }
  var isRecalling: Bool { use == .recalling }
  var isFinding: Bool { use == .finding }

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
    if dictatesInChat || (showsCompactListening && !asksByVoice && !hasRegion) { return .endDictation }
    if hasRegion { return .letGoOfRegion }
    if isRecalling { return .letRecallGo }
    if isFinding { return .endFind }
    if hasChat, hasRegionChat { return .closeRegionChat }
    if hasChat { return .leaveChat }
    if listIsOpen { return .closeList }
    return .hide
  }

  static func steps(for key: PaletteKey, in context: PaletteKeyContext) -> [PaletteKeyStep] {
    var steps: [PaletteKeyStep] = []
    if context.suggestionListIsOpen, context.plainModifiers { steps.append(.suggestionList) }
    return steps + context.surface.steps(for: key, in: context)
  }

  private func steps(for key: PaletteKey, in context: PaletteKeyContext) -> [PaletteKeyStep] {
    if isFinding, let step = findStep(for: key) { return [step] }
    if case .question(let earlier) = key {
      return [hasChat && context.mayRecall ? .jumpToQuestion(earlier: earlier) : .pass]
    }
    var steps: [PaletteKeyStep] = []
    if key != .tab, key != .backtab, !context.keyTargetIsText { steps.append(.focusText) }
    if context.selectsRegion, key == .tab || key == .up || key == .down { return steps + [.swallow] }
    return steps + keySteps(for: key, in: context)
  }

  private func findStep(for key: PaletteKey) -> PaletteKeyStep? {
    switch key {
    case .returnKey(let shift, _): .stepFind(shift ? -1 : 1)
    case .down: .stepFind(1)
    case .up: .stepFind(-1)
    case .tab, .backtab: .swallow
    default: nil
    }
  }

  private func keySteps(for key: PaletteKey, in context: PaletteKeyContext) -> [PaletteKeyStep] {
    let walksList = !hasChat && listIsOpen && !context.showsInstallHints
    if key == .tab || key == .backtab, !hasChat, listIsOpen { return [.swallow] }
    switch key {
    case .left, .right:
      let delta = key == .left ? -1 : 1
      var steps: [PaletteKeyStep] = []
      if hasChat, context.fieldIsWhollyEmpty { steps.append(.approvalFocus(delta)) }
      let walksTabs = walksList && use == .pickingChat && context.fieldIsEmptyPrompt
      return steps + [walksTabs ? .historyTab(delta) : .pass]
    case .home where walksList: return [.highlightFirstRow]
    case .end where walksList: return [.highlightLastRow]
    case .pageUp where walksList: return [.movePage(-1)]
    case .pageDown where walksList: return [.movePage(1)]
    case .down: return downSteps(in: context)
    case .up: return upSteps(in: context)
    case .tab:
      guard isFirstScreen else { return [.pass] }
      return [composerIsUp && !isListening ? .cycleComposerKey : .swallow]
    case .backtab: return backtabSteps(in: context)
    case .deleteBackward:
      if asksByVoice { return [.swallow] }
      if use.isList, context.searchIsEmpty { return [.closeList] }
      return [isFirstScreen ? .pass : .removeLastAttachment]
    case .returnKey(let shift, let option):
      if shift || option { return [.insertNewline] }
      return [isListening ? .confirmVoice : .submit]
    case .escape: return [.escape(escape)]
    default: return [.pass]
    }
  }

  private func downSteps(in context: PaletteKeyContext) -> [PaletteKeyStep] {
    if isRecalling { return [context.selectionEndsOnLastLine ? .stepRecall(-1) : .pass] }
    if hasChat { return context.cardTakesOptions ? [.optionFocus(1), .pass] : [.pass] }
    if !listIsOpen { return [context.caretOnLastLine ? .openList : .pass] }
    return [.moveRow(1)]
  }

  private func upSteps(in context: PaletteKeyContext) -> [PaletteKeyStep] {
    if isRecalling { return [context.caretOnFirstLine ? .stepRecall(1) : .pass] }
    if hasChat {
      if context.cardTakesOptions, context.cardFocusedOption > 0 { return [.optionFocus(-1), .swallow] }
      return [.beginRecall]
    }
    if listIsOpen {
      guard context.listIsAtTop else { return [.moveRow(-1)] }
      return [use.isList ? .closeList : .collapseList]
    }
    return [.beginRecall]
  }

  private func backtabSteps(in context: PaletteKeyContext) -> [PaletteKeyStep] {
    guard isFirstScreen else {
      guard hasChat, composerIsUp, !isListening else { return [.pass] }
      return [context.showsRegionChat ? .regionChatAgent : .cyclePermissionMode]
    }
    return [context.holdsRegionFrame || (composerIsUp && !isListening) ? .cycleAgent : .swallow]
  }
}
