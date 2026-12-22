import Foundation

enum ChatBackdrop: String, CaseIterable, Identifiable, Sendable {
  case standard
  case dark
  case sky
  case space

  var id: String { rawValue }

  var title: String {
    switch self {
    case .standard: String(localized: "Glass")
    case .dark: String(localized: "Solid")
    case .sky: String(localized: "Sky")
    case .space: String(localized: "Space")
    }
  }

  var sceneIndex: Float {
    switch self {
    case .standard, .dark: 0
    case .sky: 1
    case .space: 2
    }
  }

  var drawsScene: Bool { sceneIndex > 0 }

  func pixelsPerPoint(backing: CGFloat) -> CGFloat {
    self == .space ? backing : 0.5
  }

  static let storageKey = "boltty.backdrop"

  nonisolated(unsafe) static var chosenForTesting: ChatBackdrop?

  static func chosen(defaults: UserDefaults = .standard) -> ChatBackdrop {
    if let chosenForTesting { return chosenForTesting }
    return defaults.string(forKey: storageKey).flatMap(ChatBackdrop.init(rawValue:)) ?? .standard
  }
}
