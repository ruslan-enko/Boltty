import AppKit
import Carbon
import SwiftUI

enum ShortcutRecorderMetrics {
  static let size = CGSize(width: 128, height: 24)
  static let corner: CGFloat = 7
}

struct ShortcutRecorderCapsule: View {
  let display: String
  let isEnabled: Bool
  let accessibilityName: String
  var accessibilityIdentifier: String?
  var isConflicting = false
  var isRowHovered = false
  var restoreAlwaysShown = false
  var canClear = false
  var showsKeycaps = false
  let onEvent: (NSEvent) -> Bool
  var onRestoreDefault: (() -> Void)?

  var status: (text: String, isWarning: Bool)? = nil

  @State private var isRecording = false
  @State private var heldModifiers = ""
  @State private var isRestoreHovered = false
  @State private var isHovered = false

  var body: some View {
    HStack(spacing: 8) {
      if let status {
        Text(status.text)
          .font(BolttyInterfaceTypography.callout)
          .foregroundStyle(status.isWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
          .lineLimit(1)
          .fixedSize()
          .transition(.opacity)
      }
      restoreButton
      ZStack {
        if showsKeycaps {
          keycapFace
        } else {
          Color.clear.frame(width: ShortcutRecorderMetrics.size.width, height: ShortcutRecorderMetrics.size.height)
        }
      }
      .overlay(recorder)
      .background(
        RoundedRectangle(cornerRadius: showsKeycaps ? KeyCaps.corner + 3 : ShortcutRecorderMetrics.corner, style: .continuous)
          .fill(fill)
      )
      .onHover { isHovered = $0 }
      .animation(SettingsMotion.quick, value: isHovered)
      .animation(SettingsMotion.quick, value: isRecording)
    }
    .animation(SettingsMotion.quick, value: isRowHovered)
    .animation(SettingsMotion.quick, value: status?.text)
    .onChange(of: isEnabled) { _, enabled in
      if !enabled { isRecording = false }
    }
    .onChange(of: isRecording) { _, recording in
      BolttyShortcutRouter.setSuspended(recording)
    }
    .onDisappear {
      BolttyShortcutRouter.setSuspended(false)
    }
  }

  @ViewBuilder private var keycapFace: some View {
    let keys = isRecording ? heldModifiers : display
    if keys.isEmpty {
      Text(isRecording ? ShortcutRecorderButton.recordingTitle : ShortcutRecorderButton.unboundTitle)
        .font(BolttyInterfaceTypography.callout)
        .foregroundStyle(isRecording ? AnyShapeStyle(Color(nsColor: BolttyBrand.onAccent)) : AnyShapeStyle(.secondary))
        .fixedSize()
        .padding(.horizontal, 10)
        .frame(height: KeyCaps.side + 6)
    } else {
      KeyCaps(choices: [keys]).padding(3)
    }
  }

  private var recorder: some View {
      RecorderButton(
        display: display,
        hidesTitle: showsKeycaps,
        onModifiers: { heldModifiers = $0 },
        isRecording: isRecording,
        isEnabled: isEnabled,
        isConflicting: isConflicting,
        accessibilityName: accessibilityName,
        accessibilityIdentifier: accessibilityIdentifier,
        help: isRecording
          ? (canClear
              ? String(localized: "Type the new shortcut. Esc cancels, Delete removes it.")
              : String(localized: "Type the new shortcut, or press Esc to cancel."))
          : String(localized: "Click to change this shortcut"),
        onArm: { isRecording = true },
        onEvent: handle(event:),
        onCancel: { isRecording = false }
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var fill: Color {
    if isRecording { return .bolttyAccent }
    if showsKeycaps, isConflicting { return Color.orange.opacity(isHovered ? 0.26 : 0.18) }
    guard isEnabled else { return Color.primary.opacity(0.04) }
    return Color.primary.opacity(isHovered ? 0.11 : 0.07)
  }

  private var restoreButton: some View {
    let isShown = restoreAlwaysShown
      || (onRestoreDefault != nil && (isRowHovered || isRecording))
    let canRestore = isShown && onRestoreDefault != nil && isEnabled
    return Button {
      isRecording = false
      onRestoreDefault?()
    } label: {
      RestoreGlyph()
    }
    .buttonStyle(SettingsPressStyle())
    .foregroundStyle(isRestoreHovered ? .primary : .secondary)
    .onHover { isRestoreHovered = $0 && canRestore }
    .disabled(!canRestore)
    .opacity(isShown ? (canRestore ? 1 : 0.45) : 0)
    .allowsHitTesting(isShown)
    .accessibilityHidden(!isShown)
    .help("Restore the default shortcut")
    .accessibilityLabel("Restore default shortcut for \(accessibilityName)")
  }

  private func handle(event: NSEvent) {
    if event.keyCode == UInt16(kVK_Escape), event.hasNoChordModifiers {
      isRecording = false
      return
    }
    if onEvent(event) {
      isRecording = false
    }
  }
}

extension NSEvent {
  var hasNoChordModifiers: Bool {
    modifierFlags
      .intersection(.deviceIndependentFlagsMask)
      .intersection([.command, .option, .control, .shift])
      .isEmpty
  }
}

private struct RecorderButton: NSViewRepresentable {
  let display: String
  var hidesTitle = false
  var onModifiers: (String) -> Void = { _ in }
  let isRecording: Bool
  let isEnabled: Bool
  let isConflicting: Bool
  let accessibilityName: String
  let accessibilityIdentifier: String?
  let help: String
  let onArm: () -> Void
  let onEvent: (NSEvent) -> Void
  let onCancel: () -> Void

  func makeNSView(context: Context) -> ShortcutRecorderButton {
    let view = ShortcutRecorderButton()
    apply(to: view)
    return view
  }

  func updateNSView(_ view: ShortcutRecorderButton, context: Context) {
    apply(to: view)

    guard let window = view.window else { return }
    if isRecording {
      DispatchQueue.main.async { [weak view] in
        guard let view, view.isRecording, let window = view.window else { return }
        if window.firstResponder !== view { window.makeFirstResponder(view) }
      }
    } else if window.firstResponder === view {
      window.makeFirstResponder(nil)
    }
  }

  private func apply(to view: ShortcutRecorderButton) {
    view.onArm = onArm
    view.onEvent = onEvent
    view.onCancel = onCancel
    view.isEnabled = isEnabled
    view.chord = display
    view.hidesTitle = hidesTitle
    view.onModifiers = onModifiers
    view.focusRingType = hidesTitle ? .none : .default
    view.isConflicting = isConflicting
    view.isRecording = isRecording
    view.toolTip = help
    view.setAccessibilityLabel(accessibilityName)
    view.setAccessibilityValue(isRecording ? String(localized: "Recording") : (display.isEmpty ? String(localized: "None") : display))
    view.setAccessibilityHelp(help)
    view.setAccessibilityIdentifier(accessibilityIdentifier ?? "")
  }
}

final class ShortcutRecorderButton: NSButton {
  var onArm: (() -> Void)?
  var onEvent: ((NSEvent) -> Void)?
  var onCancel: (() -> Void)?
  var onModifiers: ((String) -> Void)?

  var chord = "" {
    didSet { if chord != oldValue { refreshTitle() } }
  }
  var isConflicting = false {
    didSet { if isConflicting != oldValue { refreshTitle() } }
  }
  var hidesTitle = false {
    didSet { if hidesTitle != oldValue { refreshTitle() } }
  }
  var isRecording = false {
    didSet {
      guard isRecording != oldValue else { return }
      heldModifiers = []
      onModifiers?("")
      refreshTitle()
    }
  }
  override var isEnabled: Bool {
    didSet { if isEnabled != oldValue { refreshTitle() } }
  }

  private var heldModifiers: NSEvent.ModifierFlags = []

  static let unboundTitle = String(localized: "Record Shortcut")
  static let recordingTitle = String(localized: "Type Shortcut")

  init() {
    super.init(frame: .zero)
    isBordered = false
    setButtonType(.momentaryChange)
    target = self
    action = #selector(clicked)
    refreshTitle()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  @objc private func clicked() {
    if isRecording {
      onCancel?()
    } else {
      onArm?()
    }
  }

  private func refreshTitle() {
    let title: String
    let ink: NSColor
    if hidesTitle {
      title = ""
      ink = .labelColor
    } else if isRecording {
      title = heldModifiers.isEmpty ? Self.recordingTitle : Self.glyphs(for: heldModifiers)
      ink = BolttyBrand.onAccent
    } else if chord.isEmpty || chord == String(localized: "None") {
      title = Self.unboundTitle
      ink = .secondaryLabelColor
    } else {
      title = chord
      ink = !isEnabled ? .disabledControlTextColor : (isConflicting ? .systemOrange : .labelColor)
    }
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    paragraph.lineBreakMode = .byTruncatingMiddle
    attributedTitle = NSAttributedString(string: title, attributes: [
      .font: roundedAppFont(size: NSFont.systemFontSize),
      .foregroundColor: ink,
      .paragraphStyle: paragraph,
    ])
  }

  static func glyphs(for flags: NSEvent.ModifierFlags) -> String {
    KeyChordSymbols.modifiers(
      control: flags.contains(.control), option: flags.contains(.option),
      shift: flags.contains(.shift), command: flags.contains(.command))
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override var focusRingMaskBounds: NSRect { bounds }

  override func drawFocusRingMask() {
    let corner = ShortcutRecorderMetrics.corner
    NSBezierPath(roundedRect: bounds, xRadius: corner, yRadius: corner).fill()
  }

  override var acceptsFirstResponder: Bool { isRecording || super.acceptsFirstResponder }

  override func keyDown(with event: NSEvent) {
    guard isRecording else {
      super.keyDown(with: event)
      return
    }
    onEvent?(event)
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard isRecording else { return super.performKeyEquivalent(with: event) }
    onEvent?(event)
    return true
  }

  override func flagsChanged(with event: NSEvent) {
    guard isRecording else {
      super.flagsChanged(with: event)
      return
    }
    heldModifiers = event.modifierFlags
      .intersection(.deviceIndependentFlagsMask)
      .intersection([.command, .option, .control, .shift])
    onModifiers?(Self.glyphs(for: heldModifiers))
    refreshTitle()
  }

  override func resignFirstResponder() -> Bool {
    if isRecording {
      DispatchQueue.main.async { [weak self] in
        guard let self, self.isRecording else { return }
        guard self.window?.firstResponder !== self else { return }
        self.onCancel?()
      }
    }
    return super.resignFirstResponder()
  }
}

private struct RestoreGlyph: View {
  @Environment(\.settingsControlIsPressed) private var isPressed

  var body: some View {
    BolttyIconView(icon: .undoCircle, size: 18)
      .foregroundStyle(.secondary)
      .opacity(isPressed ? 0.55 : 1)
      .animation(isPressed ? nil : SettingsMotion.quick, value: isPressed)
  }
}
