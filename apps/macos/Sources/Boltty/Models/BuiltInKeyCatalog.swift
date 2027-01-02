import Foundation

struct BuiltInKey: Identifiable, Equatable {
  let id: String
  let title: String
  let keys: String
  var detail: String?
  var choices: [String]

  init(id: String, title: String, keys: String, detail: String?, choices: [String]? = nil) {
    self.id = id
    self.title = title
    self.keys = keys
    self.detail = detail
    self.choices = choices ?? [keys]
  }
}

struct BuiltInKeySection: Identifiable, Equatable {
  let title: String
  var place: ShortcutPlace = .panel
  let keys: [BuiltInKey]

  var id: String { title }
}

enum ShortcutPlace: String, CaseIterable, Identifiable {
  case panel, chat, askBoltty, app

  var id: String { rawValue }

  var title: String {
    switch self {
    case .panel: String(localized: "Boltty AI")
    case .chat: String(localized: "Chat")
    case .askBoltty: String(localized: "Ask Boltty")
    case .app: String(localized: "App & Edit")
    }
  }
}

enum KeyCapPart: Equatable {
  case cap(String)
  case text(String)
  case gap

  static let modifiers: Set<Character> = ["⌃", "⌥", "⇧", "⌘"]

  static func parts(of keys: String) -> [KeyCapPart] {
    var parts: [KeyCapPart] = []
    for token in keys.split(separator: " ") {
      if !parts.isEmpty { parts.append(.gap) }
      if token == "–" || token == "-" {
        parts.append(.text(String(token)))
        continue
      }
      var rest = Substring(token)
      while let first = rest.first, modifiers.contains(first), rest.count > 1 {
        parts.append(.cap(String(first)))
        rest = rest.dropFirst()
      }
      if rest.first == "-", rest.count > 1 { rest = rest.dropFirst() }
      if !rest.isEmpty { parts.append(.cap(String(rest))) }
    }
    return parts
  }
}

enum BuiltInKeyCatalog {
  static func sections(launchChord: String?, agents: Int = AgentHistory.tabOrder.count) -> [BuiltInKeySection] {
    let choices = agents > 1
    return everySection(launchChord: launchChord, choices: choices).map { section in
      BuiltInKeySection(
        title: section.title,
        place: section.place,
        keys: section.keys.filter { choices || $0.id != "agent" })
    }
  }

  private static func everySection(launchChord: String?, choices: Bool) -> [BuiltInKeySection] {
    [
      BuiltInKeySection(title: String(localized: "Boltty AI"), keys: [
        BuiltInKey(
          id: "open", title: String(localized: "Open or hide Boltty AI"),
          keys: launchChord ?? String(localized: "Off"),
          detail: launchChord == nil
            ? String(localized: "Switched off on the General page")
            : String(localized: "Works from any app — change it on the General page")
        ),
        BuiltInKey(id: "start", title: String(localized: "Start a chat"), keys: "↩", detail: nil),
        BuiltInKey(id: "newline", title: String(localized: "New line"), keys: String(localized: "⇧↩ or ⌥↩"), detail: nil, choices: ["⇧↩", "⌥↩"]),
        BuiltInKey(id: "agent", title: String(localized: "Choose the agent"), keys: "⇥", detail: nil),
        BuiltInKey(
          id: "controls", title: String(localized: "Move between the controls"), keys: choices ? "⇧⇥" : "⇥",
          detail: String(localized: "Space presses the one chosen; a letter goes back to the words")
        ),
        BuiltInKey(id: "actions", title: String(localized: "Everything you can do here"), keys: ChatChord.actions.display, detail: nil),
        BuiltInKey(id: "list", title: String(localized: "Open the chat list"), keys: "↓", detail: nil),
        BuiltInKey(
          id: "earlier", title: String(localized: "Earlier requests"), keys: "↑ ↓",
          detail: String(localized: "↑ with the field empty")
        ),
        BuiltInKey(id: "dictate", title: String(localized: "Dictate"), keys: ComposerChord.dictate.display, detail: nil),
        BuiltInKey(id: "folder", title: String(localized: "Choose the folder"), keys: ComposerChord.folder.display, detail: nil),
        BuiltInKey(
          id: "finishDictation", title: String(localized: "Finish dictating"), keys: "↩",
          detail: String(localized: "While the microphone is listening")
        ),
        BuiltInKey(
          id: "mention", title: String(localized: "Add a file"), keys: "@",
          detail: String(localized: "At the start of a word: type its name, ↑ ↓ to choose, ↩ or ⇥ to add it, Esc to let go")
        ),
        BuiltInKey(
          id: "mentionChat", title: String(localized: "Bring another chat"), keys: "@",
          detail: String(localized: "Type two letters of its name; the agent reads that chat as context")
        ),
        BuiltInKey(
          id: "command", title: String(localized: "Use a skill or command"), keys: "/",
          detail: String(localized: "As the first character, where the agent lists them: type its name, ↩ or ⇥ to use it")
        ),
        BuiltInKey(id: "pastePlain", title: String(localized: "Paste as plain text"), keys: "⇧⌘V", detail: nil),
        BuiltInKey(id: "hide", title: String(localized: "Hide"), keys: "Esc", detail: nil),
      ]),
      BuiltInKeySection(title: String(localized: "Chat list"), place: .chat, keys: [
        BuiltInKey(id: "listMove", title: String(localized: "Move between chats"), keys: "↑ ↓", detail: nil),
        BuiltInKey(
          id: "listEnds", title: String(localized: "First or last chat"), keys: "⌘↑ ⌘↓",
          detail: String(localized: "Home and End too")
        ),
        BuiltInKey(
          id: "listPage", title: String(localized: "A page of chats"), keys: "⇞ ⇟",
          detail: String(localized: "Page Up and Page Down — fn↑ and fn↓ on a laptop")
        ),
        BuiltInKey(
          id: "listTab", title: String(localized: "Switch pages"), keys: "← →",
          detail: String(localized: "While the search field is empty")
        ),
        BuiltInKey(id: "listOpen", title: String(localized: "Open the chat"), keys: "↩", detail: nil),
        BuiltInKey(
          id: "listSwitch", title: String(localized: "Tick off"), keys: "Space",
          detail: String(localized: "While the search field is empty")
        ),
        BuiltInKey(
          id: "listControls", title: String(localized: "The row's buttons, then the list's"), keys: "⇥",
          detail: String(localized: "Space presses the one chosen; a letter goes back to the words")
        ),
        BuiltInKey(
          id: "listDelete", title: String(localized: "Delete the chat or to-do"), keys: "⌘⌫",
          detail: String(localized: "⌘Z brings it back while Undo Delete is shown")
        ),
        BuiltInKey(id: "listNew", title: String(localized: "New chat"), keys: PanelChord.newChat.display,
                   detail: String(localized: "A to-do on Active and Up Next, a group on Groups")),
        BuiltInKey(id: "listBack", title: String(localized: "Back"), keys: "Esc", detail: nil),
      ]),
      BuiltInKeySection(title: String(localized: "In a chat"), place: .chat, keys: [
        BuiltInKey(
          id: "send", title: String(localized: "Send"), keys: "↩",
          detail: String(localized: "While the agent works it waits in the queue")
        ),
        BuiltInKey(
          id: "steer", title: String(localized: "Add to the running turn"), keys: PanelChord.steer.display,
          detail: String(localized: "Where the agent takes messages while it works")
        ),
        BuiltInKey(id: "stop", title: String(localized: "Stop the running turn"), keys: PanelChord.stop.display, detail: nil),
        BuiltInKey(
          id: "showWork", title: String(localized: "Show what the agent is doing"), keys: PanelChord.showWork.display,
          detail: String(localized: "Opens the working line to its steps, and closes it again")
        ),
        BuiltInKey(
          id: "chatWalk", title: String(localized: "Move to what the chat holds"), keys: "⇥",
          detail: String(localized: "↑ ↓ ← → move between buttons, links and files, ↩ or Space presses, Esc goes back to your words")
        ),
        BuiltInKey(
          id: "chatScroll", title: String(localized: "Scroll the chat"), keys: "⇞ ⇟",
          detail: String(localized: "Home and End for its ends, with the field empty")
        ),
        BuiltInKey(id: "copyAnswer", title: String(localized: "Copy the last answer"), keys: ChatChord.copyAnswer.display, detail: nil),
        BuiltInKey(
          id: "chatEarlier", title: String(localized: "Earlier requests in this chat"), keys: "↑ ↓",
          detail: String(localized: "↑ with the field empty")
        ),
        BuiltInKey(
          id: "find", title: String(localized: "Find in the chat"), keys: PanelChord.find.display,
          detail: String(localized: "↩ or ↓ for the next, ⇧↩ or ↑ for the one before, Esc to go back to your words")
        ),
        BuiltInKey(
          id: "questionJump", title: String(localized: "The question before or after"), keys: "⌥↑ ⌥↓",
          detail: String(localized: "With the field empty; past the last question, the end of the chat")
        ),
        BuiltInKey(
          id: "renameChat", title: String(localized: "Rename the chat"), keys: ChatChord.rename.display,
          detail: String(localized: "Or from the menu on its name at the top; ↩ keeps it, Esc puts it back")
        ),
        BuiltInKey(id: "pinChat", title: String(localized: "Pin or unpin the chat"), keys: ChatChord.pin.display, detail: nil),
        BuiltInKey(
          id: "markUnread", title: String(localized: "Mark the chat as unread"), keys: ChatChord.markUnread.display,
          detail: String(localized: "Back to the list, with its blue dot")
        ),
        BuiltInKey(
          id: "copyChat", title: String(localized: "Copy the chat"), keys: ChatChord.copyChat.display,
          detail: String(localized: "Questions and answers, as Markdown")
        ),
        BuiltInKey(
          id: "openChange", title: String(localized: "Open a changed file at the change"), keys: String(localized: "⌘-Click"),
          detail: String(localized: "On a file in the list of what a turn changed, where its editor opens at a line")
        ),
        BuiltInKey(id: "chatNewline", title: String(localized: "New line"), keys: String(localized: "⇧↩ or ⌥↩"), detail: nil, choices: ["⇧↩", "⌥↩"]),
        BuiltInKey(
          id: "attach", title: String(localized: "Attach a file"), keys: ComposerChord.attach.display,
          detail: String(localized: "Where the agent reads files")
        ),
        BuiltInKey(
          id: "model", title: String(localized: "Choose the model"), keys: ComposerChord.model.display,
          detail: String(localized: "Applies from the next message")
        ),
        BuiltInKey(id: "chatBack", title: String(localized: "Back to the chat list"), keys: "Esc", detail: nil),
      ]),
      BuiltInKeySection(title: String(localized: "Questions and approvals"), place: .chat, keys: [
        BuiltInKey(id: "answerMove", title: String(localized: "Move between answers"), keys: "↑ ↓", detail: nil),
        BuiltInKey(id: "answerChoose", title: String(localized: "Choose the answer"), keys: "↩", detail: nil),
        BuiltInKey(
          id: "answerNumber", title: String(localized: "Answer by number"), keys: "1 – 9",
          detail: String(localized: "On a question, with the field empty")
        ),
        BuiltInKey(
          id: "answerTick", title: String(localized: "Select an option"), keys: "Space",
          detail: String(localized: "Where several may be chosen")
        ),
      ]),
      BuiltInKeySection(title: String(localized: "Ask Boltty"), place: .askBoltty, keys: [
        BuiltInKey(
          id: "ask", title: String(localized: "Ask about the screen"), keys: String(localized: "Drag"),
          detail: launchChord.map { String(localized: "Open Boltty AI with \($0), drag across an area, and speak") }
            ?? String(localized: "Open Boltty AI, drag across an area, and speak")
        ),
        BuiltInKey(
          id: "askPoint", title: String(localized: "Ask about what the pointer is on"), keys: "⌘",
          detail: String(localized: "Hold it over the screen and click. Scroll up to take more")
        ),
        BuiltInKey(
          id: "askKeys", title: String(localized: "Ask about a window without the mouse"), keys: ChatChord.actions.display,
          detail: String(localized: "Choose Ask About the Screen…, then the window")
        ),
        BuiltInKey(
          id: "askSend", title: String(localized: "Send the question"), keys: "↩",
          detail: String(localized: "Or stop speaking")
        ),
        BuiltInKey(
          id: "askCancel", title: String(localized: "Cancel dictation"), keys: "Esc",
          detail: String(localized: "While the microphone is listening")
        ),
        BuiltInKey(id: "askStop", title: String(localized: "Close the chat"), keys: "Esc", detail: nil),
      ]),
      BuiltInKeySection(title: String(localized: "Settings"), place: .app, keys: [
        BuiltInKey(id: "settingsBack", title: String(localized: "Back"), keys: "⌘[", detail: nil),
        BuiltInKey(id: "settingsForward", title: String(localized: "Forward"), keys: "⌘]", detail: nil),
      ]),
    ]
  }
}
