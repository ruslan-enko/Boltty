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

struct SettingsLocation: Hashable {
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
  @Published private(set) var landing: SettingsLanding?
  @Published var search = ""

  private let defaults: UserDefaults
  private let landingTime: Duration
  private var landings = 0

  init(defaults: UserDefaults = .standard, landingTime: Duration = .seconds(1.8)) {
    self.defaults = defaults
    self.landingTime = landingTime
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

  func land(on location: SettingsLocation, spot: String? = nil, place: ShortcutPlace? = nil, filter: String = "") {
    open(location)
    landings += 1
    let landing = SettingsLanding(serial: landings, spot: spot, place: place, filter: filter)
    self.landing = landing
    Task { [weak self, landingTime] in
      try? await Task.sleep(for: landingTime)
      if self?.landing == landing { self?.landing = nil }
    }
  }

  private func open(_ location: SettingsLocation) {
    landing = nil
    guard location != self.location else { return }
    history = Array(history.prefix(position + 1)) + [location]
    position = history.count - 1
    remember()
  }

  func goBack() {
    guard canGoBack else { return }
    landing = nil
    position -= 1
    remember()
  }

  func goForward() {
    guard canGoForward else { return }
    landing = nil
    position += 1
    remember()
  }

  private func remember() {
    defaults.set(current.rawValue, forKey: Self.lastPageKey)
  }
}
