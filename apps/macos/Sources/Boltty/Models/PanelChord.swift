import AppKit

protocol PanelKeyChord: CaseIterable {
  var key: String { get }
  var modifiers: NSEvent.ModifierFlags { get }
}

extension PanelKeyChord {
  init?(key: String, modifiers: NSEvent.ModifierFlags) {
    guard let chord = Self.allCases.first(where: { $0.key == key && $0.modifiers == modifiers }) else { return nil }
    self = chord
  }
}

enum PanelChord: PanelKeyChord {
  case newChat, find, stop, steer

  var key: String {
    switch self {
    case .newChat: "n"
    case .find: "f"
    case .stop: "."
    case .steer: "\r"
    }
  }

  var modifiers: NSEvent.ModifierFlags { [.command] }

  var display: String {
    switch self {
    case .newChat: "⌘N"
    case .find: "⌘F"
    case .stop: "⌘."
    case .steer: "⌘↵"
    }
  }
}

enum ComposerChord: PanelKeyChord {
  case dictate, folder, attach, model

  var key: String {
    switch self {
    case .dictate: "d"
    case .folder: "o"
    case .attach: "a"
    case .model: "m"
    }
  }

  var modifiers: NSEvent.ModifierFlags {
    self == .attach || self == .model ? [.command, .shift] : [.command]
  }

  var display: String {
    switch self {
    case .dictate: "⌘D"
    case .folder: "⌘O"
    case .attach: "⇧⌘A"
    case .model: "⇧⌘M"
    }
  }
}

enum ChatChord: PanelKeyChord {
  case rename, pin, markUnread, copyChat, actions

  var key: String {
    switch self {
    case .rename: "r"
    case .pin: "p"
    case .markUnread: "u"
    case .copyChat: "c"
    case .actions: "k"
    }
  }

  var modifiers: NSEvent.ModifierFlags {
    switch self {
    case .rename, .markUnread: [.command, .option]
    case .pin: [.command, .shift]
    case .copyChat: [.command, .option, .shift]
    case .actions: [.command]
    }
  }

  var display: String {
    switch self {
    case .rename: "⌥⌘R"
    case .pin: "⇧⌘P"
    case .markUnread: "⌥⌘U"
    case .copyChat: "⌥⇧⌘C"
    case .actions: "⌘K"
    }
  }
}
