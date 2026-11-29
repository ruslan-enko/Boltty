import Foundation

enum AppIconLook: String, CaseIterable, Sendable {
  case light
  case dark
  case clear
}

enum AppIconChoice: Hashable, Identifiable, Sendable {
  case standard
  case agent(AgentId)

  static let storageKey = "boltty.icon"

  init(stored: String?) {
    let agent = stored.flatMap(AgentId.init(rawValue:)).flatMap { AgentHistory.tabOrder.contains($0) ? $0 : nil }
    self = agent.map(AppIconChoice.agent) ?? .standard
  }

  var stored: String {
    switch self {
    case .standard: "standard"
    case let .agent(agent): agent.rawValue
    }
  }

  var id: String { stored }

  var looks: [AppIconLook] {
    self == .standard ? AppIconLook.allCases : [.light, .dark]
  }

  static func chosen(defaults: UserDefaults = .standard) -> AppIconChoice {
    AppIconChoice(stored: defaults.string(forKey: storageKey))
  }

  static func resource(_ name: String) -> URL? {
    Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "AppIcons")
  }

  static func standardPicture(_ look: AppIconLook) -> URL? {
    resource("standard-\(look.rawValue)")
  }
}
