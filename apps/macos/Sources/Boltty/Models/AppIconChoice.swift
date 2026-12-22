import Foundation

enum AppIconLook: String, CaseIterable, Sendable {
  case light
  case dark
}

struct AppIconArt: Codable, Hashable, Sendable {
  let name: String

  static let standard = AppIconArt(name: "standard")

  private init(name: String) { self.name = name }

  init(_ face: MascotLook) {
    name = "\(face.shape.rawValue)-\(face.palette.nearestCurrent.id)"
  }

  var catalog: URL? { self == .standard ? nil : Self.resource(name, "car") }

  func picture(_ look: AppIconLook) -> URL? { Self.resource("\(name)-\(look.rawValue)", "png") }

  private static func resource(_ name: String, _ kind: String) -> URL? {
    Bundle.main.url(forResource: name, withExtension: kind, subdirectory: "AppIcons")
  }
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

  func worn(enabled: Set<String>) -> AppIconChoice {
    guard case let .agent(agent) = self, !enabled.contains(agent.rawValue) else { return self }
    return .standard
  }

  func art(in roster: MascotRoster) -> AppIconArt {
    switch self {
    case .standard: .standard
    case let .agent(agent): AppIconArt(roster.look(for: agent))
    }
  }

  static func offered(enabled: Set<String>, installed: Set<String>?, chosen: AppIconChoice) -> [AppIconChoice] {
    [.standard] + AgentHistory.tabOrder.filter { agent in
      enabled.contains(agent.rawValue)
        && (installed?.contains(agent.rawValue) ?? true || chosen == .agent(agent))
    }.map(AppIconChoice.agent)
  }

  static func wornArt(defaults: UserDefaults = .standard) -> AppIconArt {
    AppIconChoice(stored: defaults.string(forKey: storageKey))
      .worn(enabled: AppSettings.enabledProviderIDs(in: defaults))
      .art(in: MascotRoster.load(defaults: defaults))
  }
}

/// Notification Center reads an app's icon once and keeps it for as long as it runs.
struct BannerIcon: Codable, Equatable, Sendable {
  static let storageKey = "boltty.icon.banner"

  var art: AppIconArt
  var since: TimeInterval

  static func shown(_ stored: BannerIcon?, bundle: AppIconArt?, since: TimeInterval) -> BannerIcon {
    if let stored, stored.since == since { return stored }
    guard stored != nil else { return BannerIcon(art: .standard, since: since) }
    return BannerIcon(art: bundle ?? stored?.art ?? .standard, since: since)
  }
}
