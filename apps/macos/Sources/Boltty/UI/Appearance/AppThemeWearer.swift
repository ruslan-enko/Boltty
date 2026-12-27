import AppKit

@MainActor
final class AppThemeWearer {
  static let shared = AppThemeWearer()

  private var observations: [NSKeyValueObservation] = []
  fileprivate let painted = NSHashTable<CALayer>(options: [.weakMemory, .objectPointerPersonality])

  func start(defaults: UserDefaults = .standard) {
    wear(AppTheme.chosen(defaults: defaults))
    observations = [
      NSApp.observe(\.effectiveAppearance) { _, _ in
        MainActor.assumeIsolated { AppThemeWearer.shared.repaint() }
      },
    ]
  }

  func choose(_ theme: AppTheme, defaults: UserDefaults = .standard) {
    defaults.set(theme.rawValue, forKey: AppTheme.storageKey)
    wear(theme)
  }

  private func wear(_ theme: AppTheme) {
    guard NSApp.appearance?.name != theme.appearance?.name else { return }
    NSApp.appearance = theme.appearance
  }

  /// Every painted layer, not a walk of the windows: a card waits outside them until it is needed.
  private func repaint() {
    painted.allObjects.forEach { $0.repaint() }
  }
}

@MainActor
extension CALayer {
  enum Paint: String, CaseIterable {
    case backgroundColor, borderColor, fillColor, strokeColor, shadowColor

    fileprivate var kept: String { "boltty.paint.\(rawValue)" }
  }

  /// A layer holds a resolved colour, so the themed one is kept beside it for the next change of theme.
  func paint(_ color: NSColor?, _ place: Paint = .backgroundColor) {
    AppThemeWearer.shared.painted.add(self)
    setValue(color, forKey: place.kept)
    themedAppearance.performAsCurrentDrawingAppearance {
      setValue(color?.cgColor, forKey: place.rawValue)
    }
  }

  func repaint() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    themedAppearance.performAsCurrentDrawingAppearance {
      for place in Paint.allCases {
        if let color = value(forKey: place.kept) as? NSColor { setValue(color.cgColor, forKey: place.rawValue) }
      }
    }
    CATransaction.commit()
  }

  private var themedAppearance: NSAppearance {
    var layer: CALayer? = self
    while let here = layer {
      if let view = here.delegate as? NSView { return view.wornAppearance }
      layer = here.superlayer
    }
    return NSApp.effectiveAppearance
  }
}

@MainActor
private extension NSView {
  /// A child's effectiveAppearance is still the old one while its parent hears of a change.
  var wornAppearance: NSAppearance {
    var view: NSView? = self
    while let here = view {
      if let own = here.appearance { return own }
      view = here.superview
    }
    return window?.appearance ?? NSApp.effectiveAppearance
  }
}
