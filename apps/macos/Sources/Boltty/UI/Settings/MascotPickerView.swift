import AppKit
import SwiftUI

struct MascotFace: NSViewRepresentable {
  var look: MascotLook
  var emotion: MascotEmotion = .curious
  var identity: UUID = MascotStill.identity
  var ownsDisplayLink = false
  var pokes = 0
  var renderScale: CGFloat? = nil

  final class Coordinator {
    var pokes = 0
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> MascotNSView {
    let view = MascotNSView(conversationID: identity, look: look)
    view.reduceMotion = MotionPreferences.reduceMotion
    view.ownsDisplayLink = ownsDisplayLink
    view.renderScale = renderScale
    view.emotion = emotion
    context.coordinator.pokes = pokes
    return view
  }

  func updateNSView(_ view: MascotNSView, context: Context) {
    let isNewLook = view.look != look
    view.apply(look: look)
    if view.renderScale != renderScale { view.renderScale = renderScale }
    view.emotion = emotion
    if isNewLook || context.coordinator.pokes != pokes { view.poke() }
    context.coordinator.pokes = pokes
  }
}

/// A face too large for its card: it leans in from the lower left and the card's edge crops it.
struct LeaningFace: NSViewRepresentable {
  let look: MascotLook
  let mood: MascotEmotion
  var corner: CGFloat

  final class Window: NSView {
    let face: MascotNSView

    init(_ look: MascotLook, mood: MascotEmotion, corner: CGFloat) {
      face = MascotNSView(conversationID: MascotStill.identity, look: look)
      super.init(frame: .zero)
      wantsLayer = true
      layer?.masksToBounds = true
      layer?.applyPaletteCorner(radius: corner)
      layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
      face.leansIn = true
      face.reduceMotion = MotionPreferences.reduceMotion
      face.stand(as: mood)
      face.setAccessibilityElement(false)
      addSubview(face)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
      super.layout()
      let side = (bounds.height * 1.2).rounded()
      face.frame = NSRect(x: (-side * 0.08).rounded(), y: (-side * 0.2).rounded(), width: side, height: side)
    }
  }

  func makeNSView(context: Context) -> Window { Window(look, mood: mood, corner: corner) }

  func updateNSView(_ view: Window, context: Context) {
    let isNew = view.face.look != look
    view.face.apply(look: look)
    view.face.emotion = mood
    if isNew { view.face.poke() }
  }
}

struct MascotStill: View {
  let look: MascotLook
  var mood: MascotEmotion = .curious
  let size: CGFloat
  @Environment(\.displayScale) private var displayScale

  static var identity: UUID { MascotSnapshotCache.identity }

  var body: some View {
    Group {
      if let image = Self.image(look, mood: mood, size: size, scale: displayScale) {
        Image(decorative: image, scale: displayScale)
          .resizable()
          .interpolation(.high)
      } else {
        Color.clear
      }
    }
    .frame(width: size, height: size)
  }

  @MainActor
  static func image(_ look: MascotLook, mood: MascotEmotion = .curious, size: CGFloat, scale: CGFloat) -> CGImage? {
    MascotSnapshotCache.image(look, mood: mood, size: size, scale: scale)
  }
}

struct MascotPickerView: View {
  @ObservedObject var model: BolttyAISettingsModel
  let agent: AgentId

  private let shapeColumns = Array(repeating: GridItem(.fixed(60), spacing: 0), count: 5)
  private let gradientColumns = Array(repeating: GridItem(.fixed(37), spacing: 0), count: 8)

  var body: some View {
    let current = model.mascotLook(for: agent)
    VStack(spacing: 18) {
      VStack(spacing: 6) {
        MascotFace(look: current)
          .frame(width: 96, height: 96)
        Text(current.displayName)
          .font(BolttyInterfaceTypography.headline)
          .fixedSize(horizontal: false, vertical: true)
      }

      VStack(alignment: .leading, spacing: 6) {
        Text("Shape")
          .font(BolttyInterfaceTypography.callout)
          .foregroundStyle(.secondary)
        LazyVGrid(columns: shapeColumns, alignment: .leading, spacing: 4) {
          ForEach(MascotShape.allCases) { shape in
            cell(
              MascotLook(shape: shape, palette: current.palette, finish: current.finish),
              name: shape.displayName,
              size: 46, identifier: "shape.\(shape.rawValue)"
            )
          }
        }
      }

      VStack(alignment: .leading, spacing: 6) {
        Text("Gradient")
          .font(BolttyInterfaceTypography.callout)
          .foregroundStyle(.secondary)
        LazyVGrid(columns: gradientColumns, alignment: .leading, spacing: 4) {
          ForEach(MascotPalette.catalog) { palette in
            cell(
              MascotLook(shape: current.shape, palette: palette, finish: current.finish),
              name: palette.displayName,
              size: 32, identifier: "gradient.\(palette.id)"
            )
          }
        }
      }

      VStack(alignment: .leading, spacing: 6) {
        Text("Finish")
          .font(BolttyInterfaceTypography.callout)
          .foregroundStyle(.secondary)
        HStack(spacing: 4) {
          ForEach(MascotFinish.allCases) { finish in
            cell(
              MascotLook(shape: current.shape, palette: current.palette, finish: finish),
              name: finish.displayName,
              size: 46, identifier: "finish.\(finish.rawValue)"
            )
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      HStack {
        Spacer()
        Button("Restore Default") { model.restoreDefaultMascot(for: agent) }
          .bolttyQuietButton()
          .disabled(!model.canRestoreDefaultMascot(for: agent))
          .accessibilityIdentifier("boltty.settings.mascot.\(agent.rawValue).reset")
      }
    }
    .padding(20)
    .frame(width: 340)
  }

  private func cell(
    _ look: MascotLook, name: String, size: CGFloat, identifier: String
  ) -> some View {
    MascotChoice(model: model, agent: agent, look: look, name: name, size: size, identifier: identifier)
  }
}

struct MascotChoiceRows: View {
  @ObservedObject var model: BolttyAISettingsModel
  let agent: AgentId

  static let tile = (size: CGSize(width: 48, height: 48), corner: CGFloat(12))
  static var face: CGFloat { 34 }

  var body: some View {
    let current = model.mascotLook(for: agent)
    strip(String(localized: "Shape"), kind: "shape", MascotShape.allCases.map { shape in
      MascotOption(
        look: MascotLook(shape: shape, palette: current.palette, finish: current.finish),
        name: shape.displayName, id: "shape.\(shape.rawValue)")
    })
    strip(String(localized: "Gradient"), kind: "gradient", chosen: "gradient.\(current.palette.id)", MascotPalette.catalog.map { palette in
      MascotOption(
        look: MascotLook(shape: current.shape, palette: palette, finish: current.finish),
        name: palette.displayName, id: "gradient.\(palette.id)")
    })
    strip(String(localized: "Finish"), kind: "finish", MascotFinish.allCases.map { finish in
      MascotOption(
        look: MascotLook(shape: current.shape, palette: current.palette, finish: finish),
        name: finish.displayName, id: "finish.\(finish.rawValue)")
    })
  }

  private func strip(_ title: String, kind: String, chosen: String? = nil, _ options: [MascotOption]) -> some View {
    ChoiceStrip(title: title, identifier: "boltty.settings.mascot.\(agent.rawValue).\(kind)", chosen: chosen, centresChosen: false, spacing: 8) {
      ForEach(options) { option in
        MascotTile(model: model, agent: agent, option: option)
      }
    }
  }
}

struct MascotOption: Identifiable {
  let look: MascotLook
  let name: String
  let id: String
}

private struct MascotTile: View {
  @ObservedObject var model: BolttyAISettingsModel
  let agent: AgentId
  let option: MascotOption

  var body: some View {
    let owner = model.mascotOwner(of: option.look, besides: agent).map(model.name(of:))
    let isChosen = option.look == model.mascotLook(for: agent)
    let tile = MascotChoiceRows.tile
    RingedChoice(
      title: option.name, isChosen: isChosen,
      help: owner.map { String(localized: "\(option.name) — worn by \($0)") } ?? option.name,
      tile: tile
    ) {
      guard !isChosen else { return }
      withAnimation(SettingsMotion.quick) { model.chooseMascot(option.look, for: agent) }
    } picture: { _ in
      MascotStill(look: option.look, size: MascotChoiceRows.face)
        .opacity(owner == nil ? 1 : 0.3)
        .frame(width: tile.size.width, height: tile.size.height)
        .background(
          RoundedRectangle(cornerRadius: tile.corner, style: .continuous).fill(Color.paletteFill))
    }
    .disabled(owner != nil)
    .accessibilityIdentifier("boltty.settings.mascot.\(agent.rawValue).\(option.id)")
  }
}

struct MascotChoice: View {
  @ObservedObject var model: BolttyAISettingsModel
  let agent: AgentId
  let look: MascotLook
  let name: String
  let size: CGFloat
  let identifier: String

  var body: some View {
    let owner = model.mascotOwner(of: look, besides: agent)
    MascotCell(
      look: look, name: name, size: size,
      isChosen: look == model.mascotLook(for: agent),
      takenBy: owner.map(model.name(of:))
    ) {
      model.chooseMascot(look, for: agent)
    }
    .accessibilityIdentifier("boltty.settings.mascot.\(agent.rawValue).\(identifier)")
  }
}

extension BolttyAISettingsModel {
  func canRestoreDefaultMascot(for agent: AgentId) -> Bool {
    guard let standard = MascotRoster.defaultLook(for: agent), standard != mascotLook(for: agent) else {
      return false
    }
    return mascotOwner(of: standard, besides: agent) == nil
  }

  func restoreDefaultMascot(for agent: AgentId) {
    guard canRestoreDefaultMascot(for: agent), let standard = MascotRoster.defaultLook(for: agent) else {
      return
    }
    chooseMascot(standard, for: agent)
  }
}

private struct MascotCell: View {
  let look: MascotLook
  let name: String
  let size: CGFloat
  let isChosen: Bool
  let takenBy: String?
  let action: () -> Void
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      MascotStill(look: look, size: size)
        .opacity(takenBy == nil ? 1 : 0.3)
    }
    .buttonStyle(MascotCellStyle(isHovered: isHovered && takenBy == nil, isChosen: isChosen))
    .disabled(takenBy != nil)
    .onHover { isHovered = $0 }
    .help(takenBy.map { String(localized: "\(name) — worn by \($0)") } ?? name)
    .accessibilityLabel(name)
    .accessibilityValue(isChosen ? String(localized: "Selected") : takenBy.map { String(localized: "Worn by \($0)") } ?? "")
  }
}

private struct MascotCellStyle: ButtonStyle {
  let isHovered: Bool
  let isChosen: Bool

  func makeBody(configuration: Configuration) -> some View {
    let isPressed = configuration.isPressed
    configuration.label
      .scaleEffect(
        isPressed && !MotionPreferences.reduceMotion ? AgentPaletteMetrics.controlPressedScale : 1
      )
      .animation(SettingsMotion.press, value: isPressed)
      .padding(3)
      .background(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(isPressed ? Color.paletteTrack : isChosen ? .paletteSelectedFill : isHovered ? .paletteFill : .clear)
          .animation(isPressed ? nil : SettingsMotion.quick, value: isPressed)
          .animation(SettingsMotion.quick, value: isChosen)
      )
      .contentShape(Rectangle())
      .pointerStyle(.link)
  }
}
