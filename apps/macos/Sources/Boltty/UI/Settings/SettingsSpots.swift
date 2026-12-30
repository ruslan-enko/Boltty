import SwiftUI

enum SettingsSpot: String, CaseIterable {
  case theme, backdrop, appIcon, language, launchKey, login, notch, finder, sounds, updates
  case newChats, account, model, effort, permissions, limits, face
  case dictation, dictationLanguage, secondLanguage, readingAloud, voice, readAnswers
  case chats, keepChats, access

  static func shortcut(_ id: String) -> String { "shortcut.\(id)" }
  static func key(_ id: String) -> String { "key.\(id)" }

  @MainActor
  var title: LocalizedStringResource {
    switch self {
    case .theme: "Theme"
    case .backdrop: "Backdrop"
    case .appIcon: "App icon"
    case .language, .dictationLanguage: "Language"
    case .launchKey: "Open from any app"
    case .login: "Open Boltty at login"
    case .notch: NotchSampleView.hasNotch ? "Show agents by the notch" : "Show agents at the top of the screen"
    case .finder: "Use what's open in Finder"
    case .sounds: "Play sounds"
    case .updates: "Check for updates automatically"
    case .newChats: "New Chats"
    case .account: "Account"
    case .model: "Model"
    case .effort: "Reasoning"
    case .permissions, .access: "Permissions"
    case .limits: "Limits"
    case .face: "Face"
    case .dictation: "Dictation"
    case .secondLanguage: "Second language"
    case .readingAloud: "Reading aloud"
    case .voice: "Voice"
    case .readAnswers: "Read answers"
    case .chats: "Chats"
    case .keepChats: "Keep chats"
    }
  }

  private var terms: LocalizedStringResource? {
    switch self {
    case .theme: LocalizedStringResource(
      "settings.find.theme", defaultValue: "appearance, light mode, dark mode, auto, night",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .backdrop: LocalizedStringResource(
      "settings.find.backdrop", defaultValue: "appearance, background, wallpaper, glass, solid, sky, space, transparency",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .appIcon: LocalizedStringResource(
      "settings.find.appIcon", defaultValue: "appearance, Dock, logo",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .language: LocalizedStringResource(
      "settings.find.language", defaultValue: "translation, interface",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .launchKey: LocalizedStringResource(
      "settings.find.launchKey", defaultValue: "launch key, hotkey, shortcut, keyboard",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .login: LocalizedStringResource(
      "settings.find.login", defaultValue: "startup, autostart, launch",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .notch: LocalizedStringResource(
      "settings.find.notch", defaultValue: "island, notch, menu bar, progress",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .finder: LocalizedStringResource(
      "settings.find.finder", defaultValue: "files, folder, selection, attach",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .sounds: LocalizedStringResource(
      "settings.find.sounds", defaultValue: "audio, mute, silence, notification",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .updates: LocalizedStringResource(
      "settings.find.updates", defaultValue: "version, new version, upgrade, install",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .newChats: LocalizedStringResource(
      "settings.find.newChats", defaultValue: "automatic, default agent, preferred agent",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .account: LocalizedStringResource(
      "settings.find.account", defaultValue: "sign in, log in, subscription",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .model: LocalizedStringResource(
      "settings.find.model", defaultValue: "default model",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .effort: LocalizedStringResource(
      "settings.find.effort", defaultValue: "effort, thinking",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .permissions: LocalizedStringResource(
      "settings.find.permissions", defaultValue: "mode, access, approve, ask, allow",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .limits: LocalizedStringResource(
      "settings.find.limits", defaultValue: "usage, plan, quota, reset",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .face: LocalizedStringResource(
      "settings.find.face", defaultValue: "mascot, avatar, shape, gradient, color, finish",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .dictation: LocalizedStringResource(
      "settings.find.dictation", defaultValue: "microphone, engine, speech recognition, Parakeet, Apple",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .dictationLanguage, .secondLanguage: LocalizedStringResource(
      "settings.find.dictationLanguage", defaultValue: "dictation, speech",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .readingAloud, .voice, .readAnswers: LocalizedStringResource(
      "settings.find.readingAloud", defaultValue: "read aloud, speak, speech, speaker, Supertonic",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .chats: LocalizedStringResource(
      "settings.find.chats", defaultValue: "history, clear, delete, trash",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .keepChats: LocalizedStringResource(
      "settings.find.keepChats", defaultValue: "history, delete old, trash, days, forever",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    case .access: LocalizedStringResource(
      "settings.find.access", defaultValue: "access, microphone, screen recording, notifications, Finder",
      comment: "Other words Settings' search finds this setting by, separated by commas; none is shown")
    }
  }

  @MainActor
  func entry(in location: SettingsLocation, within: [String]) -> SettingsSearchEntry {
    SettingsSearchEntry(
      id: [location.page.rawValue, location.agent?.rawValue, rawValue].compactMap(\.self).joined(separator: "."),
      location: location, title: String(localized: title),
      words: SettingsSearchWords(
        String(localized: title),
        also: [Self.english(title)] + (terms.map { [String(localized: $0), Self.english($0)] } ?? []),
        within: within),
      spot: rawValue)
  }

  static func english(_ resource: LocalizedStringResource) -> String {
    var resource = resource
    resource.locale = Locale(identifier: "en")
    return String(localized: resource)
  }
}

extension SettingsPage {
  var searchTerms: LocalizedStringResource? {
    switch self {
    case .agents: LocalizedStringResource(
      "settings.find.agents", defaultValue: "install, sign in, turn on, turn off",
      comment: "Words Settings' search finds the Agents page by")
    case .automations: LocalizedStringResource(
      "settings.terms.automations", defaultValue: "repeat, schedule, every day, every hour, run",
      comment: "Words Settings' search finds the To-Dos page by")
    case .shortcuts: LocalizedStringResource(
      "settings.terms.shortcuts", defaultValue: "keys, keyboard, chord, hotkey, menu",
      comment: "Words Settings' search finds the Shortcuts page by")
    case .general, .voice, .privacy: nil
    }
  }
}

extension BolttyAISettingsModel {
  var searchEntries: [SettingsSearchEntry] {
    SettingsPage.allCases.flatMap { page -> [SettingsSearchEntry] in
      let location = SettingsLocation(page)
      let head = SettingsSearchEntry(
        id: page.rawValue, location: location, title: page.title,
        words: SettingsSearchWords(
          page.title,
          also: [page.rawValue] + (page.searchTerms.map { [String(localized: $0), SettingsSpot.english($0)] } ?? [])))
      let inside = spots(on: page).map { $0.entry(in: location, within: [page.title, page.rawValue]) }
      switch page {
      case .agents: return [head] + inside + adapterRows.flatMap(searchEntries(for:))
      case .shortcuts: return [head] + shortcutEntries
      default: return [head] + inside
      }
    }
  }

  private func spots(on page: SettingsPage) -> [SettingsSpot] {
    switch page {
    case .general:
      return [.theme, .backdrop, .appIcon, .language, .launchKey, .login, .notch, .finder, .sounds, .updates]
    case .agents:
      return enabledAdapters.count > 1 ? [.newChats] : []
    case .voice:
      let languages: [SettingsSpot] = usesLocalDictation ? [] : [.dictationLanguage, .secondLanguage]
      let reading: [SettingsSpot] = speech == nil || localModels == nil ? []
        : supertonicState == .ready ? [.voice, .readAnswers] : [.readingAloud]
      return [.dictation] + languages + reading
    case .privacy:
      return [.chats, .keepChats, .access]
    case .automations, .shortcuts:
      return []
    }
  }

  private func searchEntries(for row: AgentSettingsRow) -> [SettingsSearchEntry] {
    let location = SettingsLocation(.agents, agent: row.agent)
    let names = [row.agent.shortDisplayName, row.agent.displayName, row.agent.rawValue]
    let head = SettingsSearchEntry(
      id: "agents.\(row.agent.rawValue)", location: location, title: row.agent.shortDisplayName,
      words: SettingsSearchWords(names[0], also: names, within: [SettingsPage.agents.title, SettingsPage.agents.rawValue]))
    var spots: [SettingsSpot] = []
    if row.enabled {
      let accounts = accounts(of: row.agent)
      if !accounts.isEmpty { spots.append(.account) }
      if row.isReady {
        if row.offersModels { spots.append(.model) }
        if row.offersModels, !row.models.isEmpty, !row.effortOptions.isEmpty { spots.append(.effort) }
        if !row.permissionModes.isEmpty { spots.append(.permissions) }
        if accounts.isEmpty {
          switch usageRow(row.agent)?.content {
          case .limits, .waiting: spots.append(.limits)
          case .signedOut, .noPlanLimit, nil: break
          }
        }
      }
    }
    spots.append(.face)
    return [head] + spots.map { $0.entry(in: location, within: names + [SettingsPage.agents.title]) }
  }

  private var shortcutEntries: [SettingsSearchEntry] {
    let location = SettingsLocation(.shortcuts)
    let keys = builtInKeySections.flatMap { section in
      section.keys.map { key in
        SettingsSearchEntry(
          id: "shortcuts.key.\(key.id)", location: location, title: key.title,
          words: words(for: key, in: section), spot: SettingsSpot.key(key.id), place: section.place)
      }
    }
    let menu = shortcutSections.flatMap { section in
      section.shortcuts.map { shortcut in
        SettingsSearchEntry(
          id: "shortcuts.menu.\(shortcut.id)", location: location, title: shortcut.title,
          words: words(for: shortcut, in: section), spot: SettingsSpot.shortcut(shortcut.id), place: .app)
      }
    }
    return keys + menu
  }

  func words(for key: BuiltInKey, in section: BuiltInKeySection) -> SettingsSearchWords {
    SettingsSearchWords(
      key.title, also: [key.keys, key.detail ?? ""],
      within: [section.title, section.place.title, SettingsPage.shortcuts.title, SettingsPage.shortcuts.rawValue])
  }

  func words(for shortcut: KeyboardShortcut, in section: KeyboardShortcutSection) -> SettingsSearchWords {
    SettingsSearchWords(
      shortcut.title, also: [shortcutBinding(for: shortcut.id).displayName],
      within: [section.title, SettingsPage.shortcuts.title, SettingsPage.shortcuts.rawValue])
  }
}

struct SettingsLanding: Equatable {
  let serial: Int
  var spot: String?
  var place: ShortcutPlace?
  var filter = ""
}

extension EnvironmentValues {
  @Entry var settingsLanding: SettingsLanding?
}

extension View {
  func settingsSpot(_ spot: SettingsSpot) -> some View { settingsSpot(spot.rawValue) }

  func settingsSpot(_ id: String) -> some View { modifier(SettingsSpotMark(spot: id)) }

  func settingsLandingScroll() -> some View { modifier(SettingsLandingScroll()) }
}

private struct SettingsSpotMark: ViewModifier {
  let spot: String
  @Environment(\.settingsLanding) private var landing

  func body(content: Content) -> some View {
    let isLit = landing?.spot == spot
    content
      .background {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(isLit ? Color.paletteSelectedFill : .clear)
          .padding(.horizontal, -6)
          .padding(.vertical, -5)
          .animation(.easeOut(duration: Motion.standard), value: isLit)
      }
      .id(spot)
  }
}

private struct SettingsLandingScroll: ViewModifier {
  @Environment(\.settingsLanding) private var landing
  @State private var hasStood = false

  func body(content: Content) -> some View {
    ScrollViewReader { reader in
      content.task(id: landing) {
        let stood = hasStood
        hasStood = true
        guard let spot = landing?.spot else { return }
        // The form lays its rows out a pass after it comes, and scrollTo passes over one not there yet.
        try? await Task.sleep(for: .milliseconds(60))
        guard !Task.isCancelled else { return }
        withAnimation(stood ? SettingsMotion.arrival : nil) { reader.scrollTo(spot, anchor: .center) }
      }
    }
  }
}
