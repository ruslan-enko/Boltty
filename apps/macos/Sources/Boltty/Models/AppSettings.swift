import Carbon
import Foundation

struct AppSettings: Equatable, Sendable {
  var bolttyAIHotkey: HotkeyBinding
  var bolttyAIHotkeyIsChosen: Bool
  var bolttyAIHotkeyEnabled: Bool
  var agentPreset: AgentId?
  var routesAutomatically: Bool
  var enabledProviderIDs: Set<String>
  var defaultModelByProvider: [String: String]
  var mascotSelections: [String: MascotSelection]
  var defaultEffortByProvider: [String: String]
  var hiddenModelsByProvider: [String: [String]] = [:]
  var permissionModeByProvider: [String: String]
  var dictationLocaleIdentifier: String
  var dictationSecondLocaleIdentifier: String
  var dictationEngine: String
  var speechRate: Double
  var speechLocalVoice: String
  var speechReadAnswers: String
  var playsSounds: Bool
  var keepsChatsDays: Int
  var attachesFinderSelection: Bool
  var checksForUpdates: Bool
  var panelClearGlass: Bool

  static let agentPresetKey = "boltty.agentPreset"
  private static let agentRoutingKey = "boltty.agentRouting"
  private static let fixedRouting = "fixed"
  private static let enabledProviderIDsKey = "boltty.enabledProviderIDs"
  private static let defaultModelByProviderKey = "boltty.defaultModelByProvider"
  private static let defaultEffortByProviderKey = "boltty.defaultEffortByProvider"
  private static let hiddenModelsByProviderKey = "boltty.hiddenModelsByProvider"
  private static let permissionModeByProviderKey = "boltty.permissionModeByProvider"
  private static let legacyAutoApproveProviderIDsKey = "boltty.autoApproveByProvider"
  private static let bolttyAIHotkeyKeyCodeKey = "boltty.askBolttyHotkey.keyCode"
  private static let bolttyAIHotkeyModifiersKey = "boltty.askBolttyHotkey.modifiers"
  private static let bolttyAIHotkeyEnabledKey = "boltty.askBolttyHotkey.enabled"
  private static let bolttyAIHotkeyChosenKey = "boltty.askBolttyHotkey.chosen"
  private static let legacyBolttyAIHotkeyKey = "boltty.askBolttyHotkey"
  private static let dictationLocaleKey = "boltty.dictationLocale"
  private static let dictationSecondLocaleKey = "boltty.dictationSecondLocale"
  private static let dictationEngineKey = "boltty.dictation.engine"
  private static let retiredAutomaticLocale = "automatic"
  private static let speechRateKey = "boltty.speech.rate"
  private static let speechLocalVoiceKey = "boltty.speech.localVoice"
  private static let speechReadAnswersKey = "boltty.speech.readAnswers"
  private static let playsSoundsKey = "boltty.sounds.enabled"
  private static let keepsChatsDaysKey = "boltty.history.keepDays"
  private static let checksForUpdatesKey = "boltty.updates.automaticChecks"
  private static let attachesFinderSelectionKey = "boltty.finderSelection.enabled"
  private static let panelClearGlassKey = "boltty.panel.clearGlass"

  static var allAdapterProviderIDs: Set<String> {
    Set(AgentId.adapterCases.map(\.rawValue))
  }

  init(
    agentPreset: AgentId? = .custom,
    routesAutomatically: Bool = true,
    enabledProviderIDs: Set<String> = AppSettings.allAdapterProviderIDs,
    defaultModelByProvider: [String: String] = [:],
    defaultEffortByProvider: [String: String] = [:],
    permissionModeByProvider: [String: String] = [:],
    mascotSelections: [String: MascotSelection] = [:],
    bolttyAIHotkey: HotkeyBinding = .optionSpace,
    bolttyAIHotkeyIsChosen: Bool = false,
    bolttyAIHotkeyEnabled: Bool = true,
    dictationLocaleIdentifier: String = DictationLanguageCatalog.followSystemIdentifier,
    dictationSecondLocaleIdentifier: String = DictationLanguageCatalog.noSecondLanguageIdentifier,
    dictationEngine: String = "",
    speechRate: Double = 1,
    speechLocalVoice: String = "",
    speechReadAnswers: String = "",
    playsSounds: Bool = true,
    keepsChatsDays: Int = 0,
    attachesFinderSelection: Bool = true,
    checksForUpdates: Bool = true,
    panelClearGlass: Bool = true
  ) {
    self.bolttyAIHotkey = bolttyAIHotkey
    self.bolttyAIHotkeyIsChosen = bolttyAIHotkeyIsChosen
    self.bolttyAIHotkeyEnabled = bolttyAIHotkeyEnabled
    self.agentPreset = agentPreset
    self.routesAutomatically = routesAutomatically
    self.enabledProviderIDs = enabledProviderIDs
    self.defaultModelByProvider = defaultModelByProvider
    self.defaultEffortByProvider = defaultEffortByProvider
    self.permissionModeByProvider = permissionModeByProvider
    self.mascotSelections = mascotSelections
    self.dictationLocaleIdentifier = dictationLocaleIdentifier
    self.dictationSecondLocaleIdentifier = dictationSecondLocaleIdentifier
    self.dictationEngine = dictationEngine
    self.speechRate = speechRate
    self.speechLocalVoice = speechLocalVoice
    self.speechReadAnswers = speechReadAnswers
    self.playsSounds = playsSounds
    self.keepsChatsDays = HistoryRetention.choices.contains(keepsChatsDays) ? keepsChatsDays : 0
    self.attachesFinderSelection = attachesFinderSelection
    self.checksForUpdates = checksForUpdates
    self.panelClearGlass = panelClearGlass
  }

  static func load(defaults: UserDefaults = .standard) -> AppSettings {
    let hotkey = loadHotkey(defaults: defaults)

    let hotkeyEnabled = defaults.object(forKey: Self.bolttyAIHotkeyEnabledKey)
      .map { _ in defaults.bool(forKey: Self.bolttyAIHotkeyEnabledKey) } ?? true

    let storedLocale = defaults.string(forKey: Self.dictationLocaleKey)
    let dictationLocaleIdentifier = storedLocale == nil || storedLocale == Self.retiredAutomaticLocale
      ? DictationLanguageCatalog.followSystemIdentifier : storedLocale!
    let dictationSecondLocaleIdentifier = defaults.string(forKey: Self.dictationSecondLocaleKey)
      ?? DictationLanguageCatalog.noSecondLanguageIdentifier
    let speechRate = defaults.object(forKey: Self.speechRateKey)
      .map { _ in defaults.double(forKey: Self.speechRateKey) } ?? 1
    let playsSounds = defaults.object(forKey: Self.playsSoundsKey)
      .map { _ in defaults.bool(forKey: Self.playsSoundsKey) } ?? true
    let checksForUpdates = defaults.object(forKey: Self.checksForUpdatesKey)
      .map { _ in defaults.bool(forKey: Self.checksForUpdatesKey) } ?? true
    let attachesFinderSelection = defaults.object(forKey: Self.attachesFinderSelectionKey)
      .map { _ in defaults.bool(forKey: Self.attachesFinderSelectionKey) } ?? true
    let panelClearGlass = defaults.object(forKey: Self.panelClearGlassKey)
      .map { _ in defaults.bool(forKey: Self.panelClearGlassKey) } ?? true

    let preset = defaults.string(forKey: Self.agentPresetKey)
      .flatMap { AgentId(rawValue: $0) }

    let enabledProviderIDs: Set<String>
    if let stored = defaults.array(forKey: enabledProviderIDsKey) as? [String] {
      enabledProviderIDs = Set(stored)
    } else {
      enabledProviderIDs = Self.allAdapterProviderIDs
    }
    let defaultModelByProvider: [String: String]
    if let data = defaults.data(forKey: defaultModelByProviderKey),
       let decoded = try? JSONDecoder().decode([String: String].self, from: data)
    {
      defaultModelByProvider = decoded
    } else {
      defaultModelByProvider = [:]
    }
    let defaultEffortByProvider: [String: String]
    if let data = defaults.data(forKey: defaultEffortByProviderKey),
       let decoded = try? JSONDecoder().decode([String: String].self, from: data)
    {
      defaultEffortByProvider = decoded
    } else {
      defaultEffortByProvider = [:]
    }
    var loaded = AppSettings(
      agentPreset: preset,
      routesAutomatically: defaults.string(forKey: agentRoutingKey) != fixedRouting,
      enabledProviderIDs: enabledProviderIDs,
      defaultModelByProvider: defaultModelByProvider,
      defaultEffortByProvider: defaultEffortByProvider,
      permissionModeByProvider: permissionModes(defaults),
      mascotSelections: MascotRoster.load(defaults: defaults).selections,
      bolttyAIHotkey: hotkey,
      bolttyAIHotkeyIsChosen: defaults.bool(forKey: Self.bolttyAIHotkeyChosenKey),
      bolttyAIHotkeyEnabled: hotkeyEnabled,
      dictationLocaleIdentifier: dictationLocaleIdentifier,
      dictationSecondLocaleIdentifier: dictationSecondLocaleIdentifier,
      dictationEngine: defaults.string(forKey: Self.dictationEngineKey) ?? "",
      speechRate: speechRate,
      speechLocalVoice: defaults.string(forKey: Self.speechLocalVoiceKey) ?? "",
      speechReadAnswers: defaults.string(forKey: Self.speechReadAnswersKey) ?? "",
      playsSounds: playsSounds,
      keepsChatsDays: defaults.integer(forKey: Self.keepsChatsDaysKey),
      attachesFinderSelection: attachesFinderSelection,
      checksForUpdates: checksForUpdates,
      panelClearGlass: panelClearGlass
    )
    if let data = defaults.data(forKey: hiddenModelsByProviderKey),
       let decoded = try? JSONDecoder().decode([String: [String]].self, from: data) {
      loaded.hiddenModelsByProvider = decoded
    }
    return loaded
  }

  private static func loadHotkey(defaults: UserDefaults) -> HotkeyBinding {
    if defaults.object(forKey: bolttyAIHotkeyKeyCodeKey) != nil {
      return HotkeyBinding(
        keyCode: UInt32(bitPattern: Int32(defaults.integer(forKey: bolttyAIHotkeyKeyCodeKey))),
        carbonModifiers: UInt32(
          bitPattern: Int32(defaults.integer(forKey: bolttyAIHotkeyModifiersKey))
        )
      )
    }

    switch defaults.string(forKey: legacyBolttyAIHotkeyKey) {
    case "controlOptionSpace":
      return HotkeyBinding(
        keyCode: UInt32(kVK_Space),
        carbonModifiers: UInt32(controlKey) | UInt32(optionKey)
      )
    default:
      return .optionSpace
    }
  }

  private static func permissionModes(_ defaults: UserDefaults) -> [String: String] {
    if let data = defaults.data(forKey: permissionModeByProviderKey),
       let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
      return decoded
    }
    let legacy = defaults.stringArray(forKey: legacyAutoApproveProviderIDsKey) ?? []
    return Dictionary(uniqueKeysWithValues: legacy.map { ($0, PermissionMode.legacyAuto) })
  }

  func save(defaults: UserDefaults = .standard) {
    defaults.set(agentPreset?.rawValue, forKey: Self.agentPresetKey)
    defaults.set(routesAutomatically ? "automatic" : Self.fixedRouting, forKey: Self.agentRoutingKey)
    defaults.set(Array(enabledProviderIDs).sorted(), forKey: Self.enabledProviderIDsKey)
    if let data = try? JSONEncoder().encode(defaultModelByProvider) {
      defaults.set(data, forKey: Self.defaultModelByProviderKey)
    }
    if let data = try? JSONEncoder().encode(defaultEffortByProvider) {
      defaults.set(data, forKey: Self.defaultEffortByProviderKey)
    }
    if hiddenModelsByProvider.values.contains(where: { !$0.isEmpty }) {
      if let data = try? JSONEncoder().encode(hiddenModelsByProvider.filter { !$0.value.isEmpty }) {
        defaults.set(data, forKey: Self.hiddenModelsByProviderKey)
      }
    } else {
      defaults.removeObject(forKey: Self.hiddenModelsByProviderKey)
    }
    if let data = try? JSONEncoder().encode(permissionModeByProvider) {
      defaults.set(data, forKey: Self.permissionModeByProviderKey)
    }
    if let data = try? JSONEncoder().encode(mascotSelections) {
      defaults.set(data, forKey: MascotRoster.storageKey)
    }
    defaults.set(Int(bolttyAIHotkey.keyCode), forKey: Self.bolttyAIHotkeyKeyCodeKey)
    defaults.set(Int(bolttyAIHotkey.carbonModifiers), forKey: Self.bolttyAIHotkeyModifiersKey)
    defaults.set(bolttyAIHotkeyEnabled, forKey: Self.bolttyAIHotkeyEnabledKey)
    defaults.set(bolttyAIHotkeyIsChosen, forKey: Self.bolttyAIHotkeyChosenKey)
    defaults.set(dictationLocaleIdentifier, forKey: Self.dictationLocaleKey)
    defaults.set(dictationSecondLocaleIdentifier, forKey: Self.dictationSecondLocaleKey)
    defaults.set(dictationEngine, forKey: Self.dictationEngineKey)
    defaults.set(speechRate, forKey: Self.speechRateKey)
    defaults.set(speechLocalVoice, forKey: Self.speechLocalVoiceKey)
    defaults.set(speechReadAnswers, forKey: Self.speechReadAnswersKey)
    defaults.set(playsSounds, forKey: Self.playsSoundsKey)
    if keepsChatsDays == 0 {
      defaults.removeObject(forKey: Self.keepsChatsDaysKey)
    } else {
      defaults.set(keepsChatsDays, forKey: Self.keepsChatsDaysKey)
    }
    defaults.set(attachesFinderSelection, forKey: Self.attachesFinderSelectionKey)
    defaults.set(checksForUpdates, forKey: Self.checksForUpdatesKey)
    defaults.set(panelClearGlass, forKey: Self.panelClearGlassKey)
  }

  func isProviderEnabled(_ providerID: String) -> Bool {
    enabledProviderIDs.contains(providerID)
  }

  mutating func setProvider(_ providerID: String, enabled: Bool) {
    if enabled {
      enabledProviderIDs.insert(providerID)
    } else {
      enabledProviderIDs.remove(providerID)
      if agentPreset?.rawValue == providerID {
        agentPreset = AgentId.adapterCases.first { enabledProviderIDs.contains($0.rawValue) }
      }
    }
  }
}

enum HistoryRetention {
  static let choices = [0, 7, 14, 30, 182, 365]

  static func title(_ days: Int) -> String {
    switch days {
    case 0: String(localized: "Forever")
    case 7: String(localized: "1 Week")
    case 14: String(localized: "2 Weeks")
    case 30: String(localized: "1 Month")
    case 182: String(localized: "6 Months")
    case 365: String(localized: "1 Year")
    default: String(localized: "\(days) Days")
    }
  }

  static func span(_ days: Int) -> String {
    switch days {
    case 7: String(localized: "1 week")
    case 14: String(localized: "2 weeks")
    case 30: String(localized: "1 month")
    case 182: String(localized: "6 months")
    case 365: String(localized: "1 year")
    default: String(localized: "\(days) days")
    }
  }

  static func cutoff(days: Int, now: Date = Date()) -> Date? {
    days > 0 ? now.addingTimeInterval(-Double(days) * 86_400) : nil
  }
}

struct AgentPreferences: Equatable, Sendable {
  var model: String?
  var effort: String?
  var permissionMode: String?
  var hiddenModels: Set<String> = []
}

extension AppSettings {
  func preferences(for providerID: String) -> AgentPreferences {
    AgentPreferences(
      model: defaultModelByProvider[providerID],
      effort: defaultEffortByProvider[providerID],
      permissionMode: permissionModeByProvider[providerID],
      hiddenModels: Set(hiddenModelsByProvider[providerID] ?? []))
  }

  mutating func setPreferences(_ preferences: AgentPreferences, for providerID: String) {
    defaultModelByProvider[providerID] = preferences.model.flatMap { $0.isEmpty ? nil : $0 }
    defaultEffortByProvider[providerID] = preferences.effort.flatMap { $0.isEmpty ? nil : $0 }
    permissionModeByProvider[providerID] = preferences.permissionMode
    hiddenModelsByProvider[providerID] = preferences.hiddenModels.isEmpty ? nil : preferences.hiddenModels.sorted()
  }

  mutating func updatePreferences(for providerID: String, _ change: (inout AgentPreferences) -> Void) {
    var preferences = preferences(for: providerID)
    change(&preferences)
    setPreferences(preferences, for: providerID)
  }
}
