import AppKit
import SwiftUI

enum BolttyBrand {
  static let accentOnLight = OKLCH(0.845, 0.2, 82.7)
  static let accentOnDark = ColorScale.yellow.step(300)
  static let accent = NSColor.themed(light: accentOnLight.color, dark: accentOnDark.color)

  static let onAccent = NSColor.black

  static let accentHover = NSColor.themed(
    light: NSColor(oklch: 0.8, 0.19, 80), dark: NSColor(oklch: 0.9, 0.17, 87.2))

  static let failure = NSColor.themed(light: ColorScale.red.color(500), dark: ColorScale.red.color(400))

  static let waitingLight = NSColor(oklch: 0.62, 0.175, 45)
  static let waiting = NSColor.themed(light: waitingLight, dark: ColorScale.orange.color(400))
}

extension Color {
  static var bolttyAccent: Color { Color(nsColor: BolttyBrand.accent) }
  static let bolttyOnAccent = Color(nsColor: BolttyBrand.onAccent)
}

struct BolttySwitchStyle: ToggleStyle {
  func makeBody(configuration: Configuration) -> some View {
    Toggle(configuration)
      .toggleStyle(.switch)
      .tint(Color(nsColor: BolttyBrand.accent))
  }
}
