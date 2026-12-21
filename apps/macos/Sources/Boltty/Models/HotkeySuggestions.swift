import Carbon

enum HotkeySuggestions {
  struct Suggestion: Identifiable, Equatable, Sendable {
    let binding: HotkeyBinding
    var rationale: String? = nil
    var id: String { binding.displayName }
  }

  static let all: [Suggestion] = [
    suggestion(kVK_Space, optionKey),
    suggestion(kVK_Space, controlKey | optionKey),
    suggestion(kVK_Space, cmdKey | shiftKey),
    suggestion(kVK_ANSI_E, optionKey),
    suggestion(kVK_ANSI_F, optionKey),
    suggestion(kVK_ANSI_E, controlKey | optionKey, String(localized: "Harder to press by accident")),
  ]

  static let modifierOnly: [Suggestion] = [
    Suggestion(
      binding: .optionCommand,
      rationale: String(localized: "⌥ and ⌘ pressed together and let go. Needs Input Monitoring.")
    ),
  ]

  static let defaultBinding = HotkeyBinding.optionSpace

  static var fallbacks: [HotkeyBinding] {
    all.map(\.binding).filter {
      $0 != defaultBinding && $0.carbonModifiers != UInt32(optionKey)
    }
  }

  static func firstFree(isFree: (HotkeyBinding) -> Bool) -> HotkeyBinding? {
    fallbacks.first { HotkeyValidation.reject($0) == nil && isFree($0) }
  }

  private static func suggestion(_ keyCode: Int, _ modifiers: Int, _ rationale: String? = nil) -> Suggestion {
    Suggestion(
      binding: HotkeyBinding(keyCode: UInt32(keyCode), carbonModifiers: UInt32(modifiers)),
      rationale: rationale
    )
  }
}
