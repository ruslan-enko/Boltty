import Foundation

struct ComposerFoot: Equatable {
  struct Facts {
    var surface = PaletteSurface()
    var chat: BolttyAISessionPreview?
    var answering: CardAnswering?
    var hasDraft = false
    var hasTyped = false
    var stopIsPending = false
    var takesFiles = false
    var hasFolder = false
    var hasBranch = false
    var ringHasReading = false
    var pendingRepeat: AutomationSchedule?
    var notesPlanStep = false
    var teachesLists = false
    var listIsOverWords = false
    var asksInRegion = false
    var findWords: String?
    var foundChats: Int?
    var newChatAgent: AgentId?
    var named: [AgentId] = []
  }

  struct Send: Equatable {
    var stops = false
    var isEnabled = true
    var isProminent = true
    var help: String
    var shortcut: String? = "↵"
    var rows: [PaletteHelpRow] = []
  }

  var send: Send?
  var canStop = false
  var showsAttach = false
  var holdsFolder = false
  var showsFolder = false
  var holdsBranch = false
  var showsBranch = false
  var holdsRing = false
  var showsRing = false
  var modelChip: BolttyAIModelChip?
  var repeats: AutomationSchedule?
  var placeholder: String?
  var hints: [PromptKeyHint] = []

  init(_ facts: Facts) {
    let surface = facts.surface
    let chat = surface.hasChat ? facts.chat : nil
    let isBare = surface.asksAboutRegion || surface.hasRegionChat
    canStop = chat.map { $0.isBusy && $0.canStop } ?? false
    showsAttach = facts.takesFiles && surface.hasChat && !surface.hasRegionChat
    holdsFolder = facts.hasFolder && !isBare
    holdsBranch = holdsFolder && facts.hasBranch
    showsFolder = holdsFolder && surface.composerIsUp
    showsBranch = holdsBranch && surface.composerIsUp
    holdsRing = facts.ringHasReading && !surface.asksAboutRegion
    showsRing = facts.ringHasReading && !isBare && surface.composerIsUp
    if surface.composerIsUp {
      modelChip = surface.hasRegionChat ? nil : chat?.modelChip
      if !surface.asksAboutRegion {
        repeats = facts.pendingRepeat ?? (surface.hasRegionChat ? nil : chat?.repetition?.schedule)
      }
    }
    if let chat, surface.composerIsUp, !surface.isListening || surface.dictatesInChat {
      send = Self.send(facts, in: chat, canStop: canStop)
    }
    placeholder = !surface.fieldIsPrompt ? nil : chat.map { Self.placeholder(facts, in: $0) }
    hints = Self.hints(facts, in: chat)
  }

  private static func send(_ facts: Facts, in chat: BolttyAISessionPreview, canStop: Bool) -> Send {
    let listens = facts.surface.isProcessingVoice
    if facts.surface.dictatesInChat {
      return Send(isEnabled: !listens && facts.hasDraft, help: waits(facts, in: chat) ? queueHelp : sendHelp)
    }
    let answering = facts.answering
    if canStop, answering == nil, !facts.hasDraft {
      let help = chat.stopIsAbrupt
        ? String(localized: "Stop\nThis turn is lost, the chat stays") : String(localized: "Stop")
      return Send(
        stops: true, isEnabled: !facts.stopIsPending,
        help: facts.stopIsPending ? String(localized: "Stopping…") : help,
        shortcut: facts.stopIsPending ? nil : PanelChord.stop.display)
    }
    let queues = answering == nil && waits(facts, in: chat)
    var send = Send(
      isEnabled: !listens && (facts.hasDraft || answering != nil),
      isProminent: facts.hasDraft,
      help: queues ? queueHelp : sendHelp)
    if let answering {
      send.help = !answering.wordsRefuse ? String(localized: "Answer")
        : answering.question.kind == .plan
          ? String(localized: "Request Changes") : String(localized: "Deny and Send")
    }
    if queues, chat.canSteer {
      send.rows.append(PaletteHelpRow(title: String(localized: "Send Now"), shortcut: PanelChord.steer.display))
    }
    if queues, canStop {
      send.rows.append(PaletteHelpRow(title: String(localized: "Stop"), shortcut: PanelChord.stop.display))
    }
    return send
  }

  private static func placeholder(_ facts: Facts, in chat: BolttyAISessionPreview) -> String {
    if facts.surface.isFinding { return String(localized: "Find in Chat") }
    if facts.surface.dictatesInChat { return String(localized: "Listening…") }
    if facts.notesPlanStep { return String(localized: "Add a note to this step…") }
    if let question = chat.question {
      let agent = (chat.group?.asking ?? chat.agent).shortDisplayName
      if question.planWordsOption != nil { return String(localized: "Or tell \(agent) what to change") }
      if question.takesWordsAsRefusal { return String(localized: "Or tell \(agent) what to do instead") }
      if question.takesWordsAsAnswer { return String(localized: "Or type your own answer") }
    }
    if chat.group != nil {
      return String(
        localized: "composer.group", defaultValue: "Message everyone, or @ one of them…",
        comment: "A group chat's empty composer: words go to all agents, or to the one chosen after typing @")
    }
    if chat.question == nil, chat.isBusy { return String(localized: "Steer the next step…") }
    return facts.teachesLists
      ? String(
        localized: "composer.replyTaught", defaultValue: "Reply… @ for files, / for skills",
        comment: "The open chat's empty composer, the first few times")
      : String(localized: "Reply…", comment: "The open chat's empty composer")
  }

  private static func hints(_ facts: Facts, in chat: BolttyAISessionPreview?) -> [PromptKeyHint] {
    if let words = facts.findWords { return [PromptKeyHint(words: words, key: "")] }
    if let found = facts.foundChats, facts.hasTyped {
      return [PromptKeyHint(words: String(
        localized: "history.search.found", defaultValue: "\(found) chats",
        comment: "After the words typed into the chat list's search: how many chats hold them"), key: "")]
    }
    guard facts.surface.fieldIsPrompt, !facts.surface.isListening, !facts.asksInRegion,
          facts.hasTyped, !facts.listIsOverWords
    else { return [] }
    if let chat {
      if let answering = facts.answering {
        return answering.wordsRefuse ? [PromptKeyHint(words: answering.question.refusalWords, key: "↵")] : []
      }
      if waits(facts, in: chat) { return [PromptKeyHint(words: queueHelp, key: "↵")] }
      if !facts.named.isEmpty {
        let names = ListFormatter.localizedString(byJoining: facts.named.map(\.shortDisplayName))
        return [PromptKeyHint(words: String(localized: "Ask \(names)"), key: "↵")]
      }
      return chat.group == nil ? [] : [PromptKeyHint(words: String(localized: "Ask the Group"), key: "↵")]
    }
    guard let agent = facts.newChatAgent else { return [] }
    return [PromptKeyHint(words: String(localized: "Ask \(agent.shortDisplayName)"), key: "↵")]
  }

  /// What is sent now waits its turn: the chat's, or that of everyone it names.
  private static func waits(_ facts: Facts, in chat: BolttyAISessionPreview) -> Bool {
    guard let group = chat.group else { return facts.named.isEmpty && chat.isBusy }
    guard !facts.named.isEmpty else { return chat.isBusy && !group.leadIsFree }
    return facts.named.allSatisfy { agent in
      group.members.contains { $0.agent == agent && [.atWork, .asks].contains($0.mood) }
    }
  }

  private static let sendHelp = String(localized: "Send")
  private static let queueHelp = String(localized: "Queue")
}
