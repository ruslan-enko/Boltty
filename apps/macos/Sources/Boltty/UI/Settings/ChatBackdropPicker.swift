import AppKit
import SwiftUI

struct AppearancePicker: View {
  @ObservedObject var model: BolttyAISettingsModel
  @AppStorage(AppTheme.storageKey) private var storedTheme = AppTheme.auto.rawValue
  @AppStorage(ChatBackdrop.storageKey) private var stored = ChatBackdrop.standard.rawValue
  @AppStorage(AppIconChoice.storageKey) private var storedIcon = AppIconChoice.standard.stored
  @ObservedObject private var iconWearer = AppIconWearer.shared

  static let tile = (size: CGSize(width: 96, height: 60), corner: CGFloat(14))
  private static var gap: CGFloat { 10 }

  private var chosenTheme: AppTheme { AppTheme(rawValue: storedTheme) ?? .auto }
  private var chosen: ChatBackdrop { ChatBackdrop(rawValue: stored) ?? .standard }
  private var wornIcon: AppIconChoice { model.wornIcon(AppIconChoice(stored: storedIcon)) }
  private var look: MascotLook { model.mascotLook(for: model.mascotRoster.restingAgent) }

  var body: some View {
    Group {
      theme.padding(.vertical, 4).settingsSpot(.theme)
      backdrop.padding(.vertical, 4).settingsSpot(.backdrop)
      appIcon.padding(.vertical, 4).settingsSpot(.appIcon)
    }
  }

  private var theme: some View {
    cluster(String(localized: "Theme")) {
      ForEach(AppTheme.allCases) { theme in
        RingedChoice(title: theme.title, isChosen: chosenTheme == theme, tile: Self.tile) {
          AppThemeWearer.shared.choose(theme)
        } picture: { _ in
          SettingsStage(width: Self.tile.size.width, height: Self.tile.size.height, corner: Self.tile.corner) {
            ThemeSwatch(theme: theme, corner: Self.tile.corner)
          }
        }
        .accessibilityIdentifier("boltty.settings.theme.\(theme.rawValue)")
      }
    }
    .accessibilityIdentifier("boltty.settings.theme")
  }

  private var backdrop: some View {
    cluster(String(localized: "Backdrop")) {
      ForEach(ChatBackdrop.allCases, id: \.self) { backdrop in
        RingedChoice(title: backdrop.title, isChosen: chosen == backdrop, tile: Self.tile) {
          withAnimation(SettingsMotion.quick) { stored = backdrop.rawValue }
        } picture: { _ in
          SettingsStage(width: Self.tile.size.width, height: Self.tile.size.height, corner: Self.tile.corner) {
            BackdropSwatch(
              backdrop: backdrop, palette: look.palette,
              corner: Self.tile.corner)
          }
        }
        .accessibilityIdentifier("boltty.settings.backdrop.\(backdrop.rawValue)")
      }
    }
    .accessibilityIdentifier("boltty.settings.backdrop")
  }

  private var appIcon: some View {
    let offered = model.offeredIcons(chosen: wornIcon)
    return VStack(alignment: .leading, spacing: 6) {
      cluster(String(localized: "App icon")) {
        ChoiceStrip(
          title: nil, identifier: "boltty.settings.appIcon", chosen: wornIcon.id, spacing: Self.gap
        ) {
          ForEach(offered) { icon in
            iconChoice(icon, among: offered)
          }
        }
        .padding(.vertical, -ChoiceStrip<EmptyView>.choiceInset)
      }
      if iconWearer.bannersAreBehind {
        Text("Notifications may show the old icon until you next log in.")
          .font(BolttyInterfaceTypography.callout)
          .foregroundStyle(.secondary)
      }
    }
  }

  private func iconChoice(_ icon: AppIconChoice, among offered: [AppIconChoice]) -> some View {
    let art = icon.art(in: model.mascotRoster)
    return RingedChoice(
      title: title(of: icon, among: offered), isChosen: wornIcon == icon, help: help(for: icon), tile: Self.tile
    ) {
      withAnimation(SettingsMotion.quick) { storedIcon = icon.stored }
    } picture: { _ in
      SettingsStage(width: Self.tile.size.width, height: Self.tile.size.height, corner: Self.tile.corner) {
        HStack(spacing: Self.squircleGap) {
          ForEach(AppIconLook.allCases, id: \.self) { look in
            if let picture = Self.picture(art, look) {
              Image(nsImage: picture)
                .resizable()
                .interpolation(.high)
                .frame(width: Self.squircle, height: Self.squircle)
                .shadow(color: .black.opacity(0.28), radius: 1.5, y: 0.5)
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

  private static var pictures: [URL: NSImage] = [:]

  private static func picture(_ art: AppIconArt, _ look: AppIconLook) -> NSImage? {
    guard let url = art.picture(look) else { return nil }
    if let kept = pictures[url] { return kept }
    pictures[url] = NSImage(contentsOf: url)
    return pictures[url]
  }

  private func title(of icon: AppIconChoice, among offered: [AppIconChoice]) -> String {
    guard case let .agent(agent) = icon else { return "Boltty" }
    let face = model.mascotLook(for: agent)
    let alike = offered.filter { other in
      guard case let .agent(other) = other else { return false }
      return model.mascotLook(for: other).shape == face.shape
    }
    return alike.count > 1 ? "\(face.shape.displayName) \(face.palette.displayName)" : face.shape.displayName
  }

  private func help(for icon: AppIconChoice) -> String? {
    guard case let .agent(agent) = icon else { return nil }
    return agent.displayName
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
