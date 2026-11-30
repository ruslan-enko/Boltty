import AppKit
import SwiftUI

struct AppearancePicker: View {
  @ObservedObject var model: BolttyAISettingsModel
  @AppStorage(ChatBackdrop.storageKey) private var stored = ChatBackdrop.standard.rawValue
  @AppStorage(AppIconChoice.storageKey) private var storedIcon = AppIconChoice.standard.stored

  static let tile = (size: CGSize(width: 96, height: 60), corner: CGFloat(14))
  private static var gap: CGFloat { 10 }

  private var chosen: ChatBackdrop { ChatBackdrop(rawValue: stored) ?? .standard }
  private var chosenIcon: AppIconChoice { AppIconChoice(stored: storedIcon) }
  private var look: MascotLook { model.mascotLook(for: model.mascotRoster.restingAgent) }

  var body: some View {
    Group {
      glass.padding(.vertical, 4)
      backdrop.padding(.vertical, 4)
      appIcon.padding(.vertical, 4)
    }
  }

  private var glass: some View {
    cluster(String(localized: "Panel glass")) {
      ForEach([true, false], id: \.self) { clear in
        RingedChoice(
          title: clear ? String(localized: "Clear") : String(localized: "Frosted"), isChosen: model.panelClearGlass == clear, tile: Self.tile
        ) {
          withAnimation(SettingsMotion.quick) { model.panelClearGlass = clear }
        } picture: { _ in
          SettingsStage(width: Self.tile.size.width, height: Self.tile.size.height, corner: Self.tile.corner) {
            GlassSwatch(clearGlass: clear, look: look)
          }
        }
        .accessibilityIdentifier("boltty.settings.panelGlass.\(clear ? "clear" : "frosted")")
      }
    }
    .accessibilityIdentifier("boltty.settings.panelGlass")
  }

  private var backdrop: some View {
    cluster(String(localized: "Backdrop")) {
      ForEach(ChatBackdrop.allCases, id: \.self) { backdrop in
        RingedChoice(title: backdrop.title, isChosen: chosen == backdrop, tile: Self.tile) {
          withAnimation(SettingsMotion.quick) { stored = backdrop.rawValue }
        } picture: { _ in
          SettingsStage(width: Self.tile.size.width, height: Self.tile.size.height, corner: Self.tile.corner) {
            BackdropSwatch(
              backdrop: backdrop, palette: look.palette, clearGlass: model.panelClearGlass,
              corner: Self.tile.corner)
          }
        }
        .accessibilityIdentifier("boltty.settings.backdrop.\(backdrop.rawValue)")
      }
    }
    .accessibilityIdentifier("boltty.settings.backdrop")
  }

  private var appIcon: some View {
    cluster(String(localized: "App icon")) {
      ChoiceStrip(
        title: nil, identifier: "boltty.settings.appIcon", chosen: chosenIcon.id, spacing: Self.gap
      ) {
        iconChoice(.standard)
        Rectangle()
          .fill(Color(nsColor: .separatorColor))
          .frame(width: 1, height: Self.tile.size.height - 2 * Self.ruleInset)
          .padding(.top, RingedChoice<EmptyView>.ringGap + RingedChoice<EmptyView>.ringWidth + Self.ruleInset)
        ForEach(AgentHistory.tabOrder, id: \.self) { agent in
          iconChoice(.agent(agent), help: agent.displayName)
        }
      }
      .padding(.vertical, -ChoiceStrip<EmptyView>.choiceInset)
    }
  }

  private func iconChoice(_ icon: AppIconChoice, help: String? = nil) -> some View {
    let tile = Self.iconTile(looks: icon.looks.count)
    return RingedChoice(title: title(of: icon), isChosen: chosenIcon == icon, help: help, tile: tile) {
      withAnimation(SettingsMotion.quick) { storedIcon = icon.stored }
    } picture: { _ in
      SettingsStage(width: tile.size.width, height: tile.size.height, corner: tile.corner) {
        HStack(spacing: Self.squircleGap - (Self.picture - Self.squircle)) {
          ForEach(icon.looks, id: \.self) { look in
            if let picture = picture(of: icon, look: look) {
              Image(nsImage: picture)
                .resizable()
                .interpolation(.high)
                .frame(width: Self.picture, height: Self.picture)
            }
          }
        }
      }
    }
    .id(icon.id)
    .accessibilityIdentifier("boltty.settings.appIcon.\(icon.id)")
  }

  private static var squircle: CGFloat { 40 }
  private static var squircleGap: CGFloat { 4 }
  private static var picture: CGFloat { (squircle / AgentAppIcon.squircleShare).rounded() }
  private static var ruleInset: CGFloat { 8 }

  private static func iconTile(looks: Int) -> (size: CGSize, corner: CGFloat) {
    let margins = tile.size.width - (2 * squircle + squircleGap)
    let width = CGFloat(looks) * squircle + CGFloat(max(looks - 1, 0)) * squircleGap + margins
    return (CGSize(width: max(width, tile.size.width), height: tile.size.height), tile.corner)
  }

  private static let standardPictures = Dictionary(uniqueKeysWithValues: AppIconLook.allCases.compactMap { look in
    AppIconChoice.standardPicture(look).flatMap(NSImage.init(contentsOf:)).map { (look, $0) }
  })

  private func picture(of icon: AppIconChoice, look: AppIconLook) -> NSImage? {
    switch icon {
    case .standard: Self.standardPictures[look]
    case let .agent(agent): AgentAppIcon.image(agent, look: look, pixels: AgentAppIcon.tilePixels)
    }
  }

  private static let standardTitle = "Boltty"

  private func title(of icon: AppIconChoice) -> String {
    guard case let .agent(agent) = icon else { return Self.standardTitle }
    let face = MascotLook.face(for: agent)
    let name = face.shape.displayName
    let names = AgentHistory.tabOrder.map { MascotLook.face(for: $0).shape.displayName } + [Self.standardTitle]
    return names.filter { $0 == name }.count > 1 ? "\(name) · \(face.palette.displayName)" : name
  }

  private func cluster<Choices: View>(
    _ title: String, @ViewBuilder choices: () -> Choices
  ) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title)
        .font(BolttyInterfaceTypography.callout)
        .foregroundStyle(.secondary)
      HStack(alignment: .top, spacing: Self.gap) {
        choices()
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(title)
  }
}
