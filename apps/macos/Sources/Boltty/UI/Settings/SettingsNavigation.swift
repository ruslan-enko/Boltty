import AppKit
import Combine

enum SettingsPage: String, CaseIterable, Identifiable {
  case general
  case agents
  case voice
  case automations
  case shortcuts
  case privacy

  var id: String { rawValue }

  var title: String {
    switch self {
    case .general: String(localized: "General")
    case .agents: String(localized: "Agents")
    case .voice: String(localized: "Voice")
    case .automations: String(localized: "settings.toDos", defaultValue: "To-Dos", comment: "Settings page of the to-dos that repeat")
    case .shortcuts: String(localized: "Shortcuts")
    case .privacy: String(localized: "Privacy")
    }
  }

  var searchTerms: String {
    switch self {
    case .general: String(
      localized: "settings.terms.general",
      defaultValue: "launch key, hotkey, language, appearance, theme, light, dark, backdrop, app icon, notch, Finder, sounds, updates, login",
      comment: "Words Settings' search finds the General page by")
    case .agents: String(
      localized: "settings.terms.agents",
      defaultValue: "new chats, model, effort, permissions, limits, usage, face, install, sign in",
      comment: "Words Settings' search finds the Agents page by")
    case .voice: String(
      localized: "settings.terms.voice",
      defaultValue: "dictation, microphone, language, Parakeet, Supertonic, read aloud, speech",
      comment: "Words Settings' search finds the Voice page by")
    case .automations: String(
      localized: "settings.terms.automations",
      defaultValue: "repeat, schedule, every day, every hour, run",
      comment: "Words Settings' search finds the To-Dos page by")
    case .shortcuts: String(
      localized: "settings.terms.shortcuts",
      defaultValue: "keys, keyboard, chord, hotkey, menu",
      comment: "Words Settings' search finds the Shortcuts page by")
    case .privacy: String(
      localized: "settings.terms.privacy",
      defaultValue: "keep chats, history, delete, trash, permissions, screen recording, microphone",
      comment: "Words Settings' search finds the Privacy page by")
    }
  }

  func matches(_ query: String) -> Bool {
    let needle = query.trimmingCharacters(in: .whitespaces)
    guard !needle.isEmpty else { return true }
    return (title + " " + searchTerms).localizedStandardContains(needle)
  }

  var icon: BolttyIcon {
    switch self {
    case .general: .settings
    case .agents: .terminal
    case .voice: .mic
    case .automations: .clock
    case .shortcuts: .keyboard
    case .privacy: .lock
    }
  }
}

struct SettingsLocation: Equatable {
  var page: SettingsPage
  var agent: AgentId?

  init(_ page: SettingsPage, agent: AgentId? = nil) {
    self.page = page
    self.agent = page == .agents ? agent : nil
  }
}

@MainActor
final class SettingsNavigation: ObservableObject {
  static let lastPageKey = "boltty.settings.page"
  static let agentArgumentKey = "boltty.settings.agent"

  @Published private(set) var history: [SettingsLocation]
  @Published private(set) var position = 0

  private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    let stored = defaults.string(forKey: Self.lastPageKey).flatMap(SettingsPage.init(rawValue:))
    let page = stored ?? .general
    history = [SettingsLocation(page)]
    if page == .agents,
       let agent = defaults.string(forKey: Self.agentArgumentKey).flatMap(AgentId.init(rawValue:)),
       AgentId.adapterCases.contains(agent)
    {
      history.append(SettingsLocation(.agents, agent: agent))
      position = 1
    }
  }

  var location: SettingsLocation { history[position] }
  var current: SettingsPage { location.page }
  var agent: AgentId? { location.agent }
  var canGoBack: Bool { position > 0 }
  var canGoForward: Bool { position < history.count - 1 }

  var title: String { agent?.displayName ?? current.title }

  func open(_ page: SettingsPage) {
    open(SettingsLocation(page))
  }

  func open(agent: AgentId) {
    open(SettingsLocation(.agents, agent: agent))
  }

  private func open(_ location: SettingsLocation) {
    guard location != self.location else { return }
    history = Array(history.prefix(position + 1)) + [location]
    position = history.count - 1
    remember()
  }

  func goBack() {
    guard canGoBack else { return }
    position -= 1
    remember()
  }

  func goForward() {
    guard canGoForward else { return }
    position += 1
    remember()
  }

  private func remember() {
    defaults.set(current.rawValue, forKey: Self.lastPageKey)
  }
}
