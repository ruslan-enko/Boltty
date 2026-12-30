import AppKit
import SwiftUI

enum SettingsSurfacePalette {
  static let background = NSColor.themed(light: OKLCH(0.985, 0, 0).color, dark: OKLCH(0.235, 0, 0).color)
}

extension View {
  func bolttyInterfaceTypography() -> some View {
    font(BolttyInterfaceTypography.body)
  }
}

extension Color {
  static let paletteFaintFill = Color(nsColor: PaletteInk.faintFill)
  static let paletteFill = Color(nsColor: PaletteInk.fill)
  static let paletteSelectedFill = Color(nsColor: PaletteInk.selectedFill)
  static let paletteTrack = Color(nsColor: PaletteInk.track)
  static let paletteFailure = Color(nsColor: BolttyBrand.failure)
  static let paletteWaiting = Color(nsColor: BolttyBrand.waiting)
}

enum SettingsMotion {
  static var quick: Animation { Animation.easeOut(duration: Motion.quick) }

  static var arrival: Animation? {
    MotionPreferences.reduceMotion ? nil : .easeOut(duration: Motion.standard)
  }

  static var departure: Animation? {
    MotionPreferences.reduceMotion ? nil : .easeOut(duration: Motion.quick)
  }

  static var press: Animation? {
    MotionPreferences.reduceMotion
      ? nil
      : .spring(duration: Motion.pressSpring.duration, bounce: Motion.pressSpring.bounce)
  }
}

extension EnvironmentValues {
  @Entry var settingsControlIsPressed = false
  @Entry var settingsWordButtonsInRows = false
}

extension View {
  func bolttyProminentButton() -> some View {
    bolttyWordButton(primary: true)
  }

  func bolttyQuietButton() -> some View {
    bolttyWordButton(primary: false)
  }

  func bolttyWordButton(primary: Bool) -> some View {
    buttonStyle(BolttyWordButtonStyle(primary: primary))
      .focusEffectDisabled()
  }
}

struct BolttyWordButtonStyle: ButtonStyle {
  var primary: Bool

  func makeBody(configuration: Configuration) -> some View {
    BolttyWordButtonFace(primary: primary, isPressed: configuration.isPressed) {
      configuration.label
    }
    .pointerStyle(.link)
  }
}

private struct BolttyWordButtonFace<Content: View>: View {
  var primary: Bool
  var isPressed: Bool
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.controlSize) private var controlSize
  @Environment(\.settingsWordButtonsInRows) private var inRows
  @State private var hovered = false
  @ViewBuilder var content: Content

  private var compact: Bool { inRows || controlSize == .small || controlSize == .mini }
  private var height: CGFloat { compact ? (inRows ? 24 : 22) : AgentPaletteMetrics.glassButtonHeight }
  private var inset: CGFloat { compact ? 12 : AgentPaletteMetrics.wordButtonInset }

  var body: some View {
    content
      .font(BolttyInterfaceTypography.fixed(size: compact ? 12 : 13, weight: .medium))
      .foregroundStyle(ink)
      .padding(.horizontal, inset)
      .frame(height: height)
      .background(fill, in: Capsule())
      .opacity(isEnabled ? 1 : 0.4)
      .scaleEffect(isPressed && isEnabled ? 0.98 : 1, anchor: .center)
      .animation(motion, value: isPressed)
      .animation(motion, value: hovered)
      .onHover { hovered = $0 }
  }

  private var motion: Animation? {
    MotionPreferences.reduceMotion ? nil : SettingsMotion.press
  }

  private var ink: Color { Color(nsColor: primary ? PaletteInk.onAction : PaletteInk.solid) }

  private var fill: Color {
    let isLit = hovered || isPressed
    if primary { return Color(nsColor: isLit ? PaletteInk.actionHover : PaletteInk.action) }
    return isLit ? .paletteSelectedFill : .paletteFill
  }
}

struct SettingsPressStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .environment(\.settingsControlIsPressed, configuration.isPressed)
      .pointerStyle(.link)
  }
}

struct SettingsRefreshButton: View {
  let title: String
  let busyTitle: String
  let help: String
  let busyHelp: String
  let isBusy: Bool
  let identifier: String
  let action: () -> Void

  @State private var wasPressed = false

  var body: some View {
    Button {
      wasPressed = true
      action()
    } label: {
      Label {
        Text(isBusy ? busyTitle : title)
      } icon: {
        if isBusy, wasPressed {
          ProgressView().controlSize(.small)
        } else {
          BolttyIconView(icon: .reload, size: 16)
        }
      }
    }
    .onChange(of: isBusy) { _, busy in
      if !busy { wasPressed = false }
    }
    .help(isBusy ? busyHelp : help)
    .accessibilityIdentifier(identifier)
  }
}

struct SettingsFilterField: View {
  let prompt: String
  @Binding var text: String

  var body: some View {
    HStack(spacing: 6) {
      BolttyIconView(icon: .magnifier, size: 14)
        .foregroundStyle(.secondary)
      TextField(prompt, text: $text)
        .textFieldStyle(.plain)
        .onExitCommand { text = "" }
      if !text.isEmpty {
        Button {
          text = ""
        } label: {
          BolttyIconView(icon: .xmark, size: 10)
            .foregroundStyle(.secondary)
            .frame(width: 18, height: 18)
            .background(Circle().fill(Color.paletteFill))
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help("Clear the filter")
        .transition(.opacity)
      }
    }
    .padding(.horizontal, 10)
    .frame(height: 30)
    .background(Color.paletteFill, in: Capsule())
    .animation(SettingsMotion.quick, value: text.isEmpty)
    .accessibilityIdentifier("boltty.settings.filter")
  }
}
