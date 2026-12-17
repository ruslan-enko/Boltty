import SwiftUI

struct KeyCaps: View {
  let choices: [String]

  static let side: CGFloat = 20
  static var corner: CGFloat { side * AgentPaletteMetrics.keycapCornerRatio }

  var body: some View {
    HStack(spacing: 8) {
      ForEach(Array(choices.enumerated()), id: \.offset) { index, choice in
        if index > 0 {
          Text("or", comment: "Between two keys that do the same thing")
            .font(BolttyInterfaceTypography.callout)
            .foregroundStyle(.secondary)
        }
        HStack(spacing: 3) {
          ForEach(Array(KeyCapPart.parts(of: choice).enumerated()), id: \.offset) { _, part in
            switch part {
            case let .cap(key): KeyCapFace(key: key)
            case let .text(words): Text(words).foregroundStyle(.secondary)
            case .gap: Color.clear.frame(width: 5, height: 1)
            }
          }
        }
      }
    }
    .fixedSize()
    .accessibilityHidden(true)
  }
}

private struct KeyCapFace: View {
  let key: String

  private static let icons: [String: BolttyIcon] = [
    "↵": .keyReturn, "⏎": .keyReturn, "↩": .keyReturn, "⌘": .keyCommand, "⇧": .keyShift,
    "⌥": .keyOption, "⌃": .keyControl, "⌫": .keyDelete, "⇥": .keyTab,
  ]

  var body: some View {
    Group {
      if let icon = Self.icons[key] {
        BolttyIconView(icon: icon, size: 12)
      } else {
        Text(verbatim: key).font(BolttyInterfaceTypography.fixed(size: 12))
      }
    }
    .foregroundStyle(.secondary)
    .padding(.horizontal, 4)
    .frame(minWidth: KeyCaps.side, minHeight: KeyCaps.side, maxHeight: KeyCaps.side)
    .overlay(
      RoundedRectangle(cornerRadius: KeyCaps.corner, style: .continuous)
        .strokeBorder(Color.secondary.opacity(0.45), lineWidth: 1)
    )
  }
}
