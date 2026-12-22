import AppKit

@MainActor
final class AppThemeWearer {
  static let shared = AppThemeWearer()

  private var observations: [NSKeyValueObservation] = []

  func start(defaults: UserDefaults = .standard) {
    wear(AppTheme.chosen(defaults: defaults))
    observations = [
      NSApp.observe(\.effectiveAppearance) { _, _ in
        MainActor.assumeIsolated { AppThemeWearer.shared.repaintWindows() }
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

  /// Heard before the change reaches the views, so the theme is handed down, not read off them.
  private func repaintWindows() {
    for window in NSApp.windows {
      window.contentView?.layer?.repaint(in: window.appearance ?? NSApp.effectiveAppearance)
    }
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
    setValue(color, forKey: place.kept)
    themedAppearance.performAsCurrentDrawingAppearance {
      setValue(color?.cgColor, forKey: place.rawValue)
    }
  }

  func repaint(in appearance: NSAppearance? = nil) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    repaintTree(in: appearance ?? themedAppearance)
    CATransaction.commit()
  }

  private func repaintTree(in inherited: NSAppearance) {
    let appearance = (delegate as? NSView)?.appearance ?? inherited
    appearance.performAsCurrentDrawingAppearance {
      for place in Paint.allCases {
        if let color = value(forKey: place.kept) as? NSColor { setValue(color.cgColor, forKey: place.rawValue) }
      }
    }
    sublayers?.forEach { $0.repaintTree(in: appearance) }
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
