import AppKit
import SwiftUI

enum SettingsSurfacePalette {
  static let background = NSColor.windowBackgroundColor
}

extension View {
  func bolttyInterfaceTypography() -> some View {
    font(BolttyInterfaceTypography.body)
      .fontDesign(.rounded)
  }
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
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.controlSize) private var controlSize
  @Environment(\.settingsWordButtonsInRows) private var inRows
  @State private var hovered = false
  @ViewBuilder var content: Content

  private var compact: Bool { inRows || controlSize == .small || controlSize == .mini }
  private var height: CGFloat { compact ? (inRows ? 24 : 22) : AgentPaletteMetrics.glassButtonHeight }
  private var corner: CGFloat { height * AgentPaletteMetrics.wordButtonCorner / AgentPaletteMetrics.glassButtonHeight }
  private var inset: CGFloat { compact ? 10 : AgentPaletteMetrics.wordButtonInset }

  var body: some View {
    content
      .font(BolttyInterfaceTypography.fixed(size: compact ? 12 : 13, weight: .medium))
      .foregroundStyle(ink)
      .padding(.horizontal, inset)
      .frame(height: height)
      .background(fill, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
      .overlay {
        if showsEdge {
          RoundedRectangle(cornerRadius: corner, style: .continuous)
            .strokeBorder(edge, lineWidth: AgentPaletteMetrics.wordButtonHairline)
        }
      }
      .opacity(isEnabled ? 1 : 0.4)
      .scaleEffect(isPressed && isEnabled ? 0.98 : 1, anchor: .center)
      .animation(motion, value: isPressed)
      .animation(motion, value: hovered)
      .onHover { hovered = $0 }
  }

  private var motion: Animation? {
    MotionPreferences.reduceMotion ? nil : SettingsMotion.press
  }

  private var dark: Bool { colorScheme == .dark }

  private var showsEdge: Bool { !primary }

  private var ink: Color {
    if primary { return dark ? .black : .white }
    return dark ? .white : .black
  }

  private var fill: Color {
    let hot = hovered || isPressed
    if primary {
      return dark ? Color.white.opacity(hot ? 0.85 : 1) : Color(white: hot ? 0.24 : 0.11)
    }
    let alpha = PaletteInk.contrasted(hot ? (dark ? 0.09 : 0.07) : 0.04)
    return (dark ? Color.white : Color.black).opacity(alpha)
  }

  private var edge: Color {
    (dark ? Color.white : Color.black).opacity(PaletteInk.contrasted(0.16))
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
            .background(Circle().fill(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help("Clear the filter")
        .transition(.opacity)
      }
    }
    .padding(.horizontal, 10)
    .frame(height: 30)
    .background(Color.primary.opacity(0.06), in: Capsule())
    .animation(SettingsMotion.quick, value: text.isEmpty)
    .accessibilityIdentifier("boltty.settings.filter")
  }
}
