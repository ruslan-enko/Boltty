import SwiftUI

struct SettingsSidebar: View {
  @ObservedObject var model: BolttyAISettingsModel
  @ObservedObject var navigation: SettingsNavigation
  @FocusState private var sidebarHasFocus: Bool
  @FocusState private var searchHasFocus: Bool
  @State private var walked: (query: String, stop: String)?

  private var results: SettingsSearchResults? {
    guard !navigation.search.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
    return SettingsSearch.results(for: navigation.search, in: model.searchEntries)
  }

  var body: some View {
    let results = results
    VStack(spacing: 8) {
      searchField
        .padding(.horizontal, 10)
      ScrollViewReader { reader in
        ScrollView {
          VStack(spacing: 2) {
            if let results {
              found(results)
            } else {
              pages
            }
          }
          .padding(.horizontal, 10)
          .padding(.bottom, 10)
        }
        .scrollIndicators(.never)
        .onChange(of: walked?.stop) { _, stop in
          if let stop { reader.scrollTo(stop) }
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .background(Color(nsColor: SettingsSurfacePalette.background).ignoresSafeArea())
    .background {
      Button { searchHasFocus = true } label: { Color.clear }
        .keyboardShortcut("f", modifiers: .command)
        .opacity(0)
        .accessibilityHidden(true)
    }
    .focusable()
    .focused($sidebarHasFocus)
    .focusEffectDisabled()
    .onAppear { sidebarHasFocus = true }
    .onMoveCommand { direction in
      if let results { return walk(direction, in: results) }
      let pages = SettingsPage.allCases
      guard let index = pages.firstIndex(of: navigation.current) else { return }
      switch direction {
      case .up where index > pages.startIndex: navigation.open(pages[index - 1])
      case .down where index + 1 < pages.endIndex: navigation.open(pages[index + 1])
      default: break
      }
    }
  }

  private var pages: some View {
    ForEach(SettingsPage.allCases) { page in
      SettingsSidebarRow(title: page.title, isSelected: navigation.current == page) {
        BolttyIconView(icon: page.icon, size: SettingsSidebarRow<EmptyView>.icon)
          .foregroundStyle(.secondary)
      } action: {
        navigation.open(page)
      }
      .accessibilityIdentifier("boltty.settings.page.\(page.rawValue)")
    }
  }

  @ViewBuilder
  private func found(_ results: SettingsSearchResults) -> some View {
    let lit = lit(in: results)
    if results.groups.isEmpty {
      Text("No settings match “\(navigation.search.trimmingCharacters(in: .whitespaces))”.")
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.top, 4)
    }
    ForEach(results.groups) { group in
      SettingsSidebarRow(title: group.page.title, isSelected: lit == group.id) {
        if let agent = group.page.location.agent {
          MascotStill(look: model.mascotLook(for: agent), size: 22)
        } else {
          BolttyIconView(icon: group.page.location.page.icon, size: SettingsSidebarRow<EmptyView>.icon)
            .foregroundStyle(.secondary)
        }
      } action: {
        press(group.id, in: results)
      }
      .id(group.id)
      .accessibilityIdentifier("boltty.settings.found.\(group.id)")
      ForEach(group.entries) { entry in
        line(entry.title, id: entry.id, lit: lit, in: results)
      }
      if group.more > 0 {
        line(String(localized: "\(group.more) More…"), id: SettingsSearchResults.more(of: group), lit: lit, in: results)
      }
    }
  }

  private func line(_ title: String, id: String, lit: String?, in results: SettingsSearchResults) -> some View {
    SettingsSidebarRow(title: title, isSelected: lit == id, isInside: true) {
      EmptyView()
    } action: {
      press(id, in: results)
    }
    .id(id)
    .accessibilityIdentifier("boltty.settings.found.\(id)")
  }

  private var searchField: some View {
    HStack(spacing: 6) {
      BolttyIconView(icon: .magnifier, size: 13)
        .foregroundStyle(.secondary)
      TextField(String(localized: "settings.search", defaultValue: "Search", comment: "Settings' sidebar search field"), text: $navigation.search)
        .textFieldStyle(.plain)
        .focused($searchHasFocus)
        .accessibilityIdentifier("boltty.settings.search")
        .onSubmit {
          if let results, let lit = lit(in: results) { press(lit, in: results) }
          searchHasFocus = true
        }
        .onKeyPress(keys: [.upArrow, .downArrow]) { key in
          guard let results else { return .ignored }
          walk(key.key == .upArrow ? .up : .down, in: results)
          return .handled
        }
        .onKeyPress(.escape) {
          guard !navigation.search.isEmpty else { return .ignored }
          navigation.search = ""
          return .handled
        }
      if !navigation.search.isEmpty {
        Button {
          navigation.search = ""
          searchHasFocus = true
        } label: {
          BolttyIconView(icon: .xmark, size: 11)
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help(String(localized: "Clear the filter"))
      }
    }
    .padding(.horizontal, 9)
    .frame(height: 28)
    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
  }

  private func lit(in results: SettingsSearchResults) -> String? {
    guard let walked, walked.query == navigation.search, results.stops.contains(walked.stop) else { return results.best }
    return walked.stop
  }

  private func walk(_ direction: MoveCommandDirection, in results: SettingsSearchResults) {
    let stops = results.stops
    guard let lit = lit(in: results), let index = stops.firstIndex(of: lit) else { return }
    switch direction {
    case .up where index > 0: walked = (navigation.search, stops[index - 1])
    case .down where index + 1 < stops.count: walked = (navigation.search, stops[index + 1])
    default: break
    }
  }

  private func press(_ stop: String, in results: SettingsSearchResults) {
    walked = (navigation.search, stop)
    for group in results.groups {
      if let entry = group.entries.first(where: { $0.id == stop }) {
        return navigation.land(on: entry.location, spot: entry.spot, place: entry.place)
      }
      if stop == SettingsSearchResults.more(of: group) {
        return navigation.land(on: group.page.location, filter: navigation.search)
      }
      if stop == group.id { return navigation.land(on: group.page.location) }
    }
  }
}

private struct SettingsSidebarRow<Icon: View>: View {
  let title: String
  let isSelected: Bool
  var isInside = false
  @ViewBuilder let icon: () -> Icon
  let action: () -> Void
  @State private var isHovered = false

  static var icon: CGFloat { 18 }
  private static var height: CGFloat { 32 }
  private static var insideHeight: CGFloat { 28 }
  private static var inset: CGFloat { 8 }
  private static var gap: CGFloat { 8 }
  private static var corner: CGFloat { 10 }

  var body: some View {
    Button(action: action) {
      HStack(spacing: Self.gap) {
        if !isInside {
          icon()
            .frame(width: Self.icon, height: Self.icon)
            .accessibilityHidden(true)
        }
        Text(title)
          .foregroundStyle(.primary)
          .lineLimit(isInside ? 2 : 1)
          .multilineTextAlignment(.leading)
          .padding(.vertical, isInside ? 5 : 0)
        Spacer(minLength: 0)
      }
      .padding(.leading, isInside ? Self.inset + Self.icon + Self.gap : Self.inset)
      .padding(.trailing, Self.inset)
      .frame(minHeight: isInside ? Self.insideHeight : Self.height)
      .background(
        Color.primary.opacity(isSelected ? 0.08 : (isHovered ? 0.04 : 0)),
        in: RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .pointerStyle(.link)
    .onHover { isHovered = $0 }
    .animation(SettingsMotion.quick, value: isHovered)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}
