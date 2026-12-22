import AppKit

enum AppTheme: String, CaseIterable, Identifiable, Sendable {
  case light
  case dark
  case auto

  var id: String { rawValue }

  var title: String {
    switch self {
    case .light: String(localized: "Light")
    case .dark: String(localized: "Dark")
    case .auto: String(localized: "Auto")
    }
  }

  var appearance: NSAppearance? {
    switch self {
    case .light: NSAppearance(named: .aqua)
    case .dark: NSAppearance(named: .darkAqua)
    case .auto: nil
    }
  }

  static let storageKey = "boltty.theme"

  static func chosen(defaults: UserDefaults = .standard) -> AppTheme {
    defaults.string(forKey: storageKey).flatMap(AppTheme.init(rawValue:)) ?? .auto
  }
}

extension NSAppearance {
  var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

extension NSColor {
  static func themed(light: NSColor, dark: NSColor) -> NSColor {
    NSColor(name: nil) { $0.isDark ? dark : light }
  }
}
