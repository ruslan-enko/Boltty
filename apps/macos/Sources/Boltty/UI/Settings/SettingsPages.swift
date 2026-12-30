import AppKit
import ImageIO
import SwiftUI

struct GeneralSettingsPage: View {
  @ObservedObject var model: BolttyAISettingsModel

  var body: some View {
    Form {
      Section {
        AppearancePicker(model: model)
      } header: {
        SettingsSectionHeader(String(localized: "Appearance"))
      }

      Section {
        Picker("Show Boltty in", selection: Binding(
          get: { model.language.chosen },
          set: { model.language.choose($0) }
        )) {
          Text("Follow System").tag(String?.none)
          Divider()
          ForEach(model.language.available, id: \.self) { code in
            Text(verbatim: AppLanguage.name(of: code)).tag(String?.some(code))
          }
        }
        .accessibilityIdentifier("boltty.settings.language")
        .settingsSpot(.language)
      } header: {
        SettingsSectionHeader(String(localized: "Language"))
      } footer: {
        if model.language.needsRelaunch {
          VStack(alignment: .leading, spacing: 8) {
            SettingsNote(String(localized: "Boltty shows the new language once it opens again. Chats still working are stopped."))
            Button("Relaunch Boltty") { model.language.relaunch() }
              .bolttyQuietButton()
              .accessibilityIdentifier("boltty.settings.relaunch")
          }
        }
      }

      Section {
        Toggle("Open from any app", isOn: Binding(
          get: { model.bolttyAIHotkeyEnabled },
          set: { model.bolttyAIHotkeyEnabled = $0 }
        ))
        .accessibilityIdentifier("boltty.settings.hotkeyEnabled")
        .settingsSpot(.launchKey)

        LabeledContent("Shortcut") {
          HotkeyRecorderField(
            binding: model.bolttyAIHotkey,
            isEnabled: model.bolttyAIHotkeyEnabled,
            probe: model.probeHotkey ?? { _ in .free },
            problem: $model.hotkeyProblem,
            onRecord: { model.bolttyAIHotkey = $0 },
            onRestoreDefault: { model.bolttyAIHotkey = .optionSpace }
          )
        }
        .foregroundStyle(model.bolttyAIHotkeyEnabled ? .primary : .secondary)
      } header: {
        SettingsSectionHeader(String(localized: "Boltty AI"))
      } footer: {
        hotkeyNote
      }

      Section {
        Toggle("Open Boltty at login", isOn: Binding(
          get: { model.loginItem.isOn },
          set: { model.loginItem.setEnabled($0) }
        ))
        .accessibilityIdentifier("boltty.settings.openAtLogin")
        .settingsSpot(.login)
      } header: {
        SettingsSectionHeader(String(localized: "Startup"))
      } footer: {
        loginNote
      }

      Section {
        SettingsPreview(height: NotchSampleView.height) {
          NotchSample(isOn: model.showsNotchIsland, roster: model.mascotRoster)
        }
        Toggle(isOn: Binding(
          get: { model.showsNotchIsland },
          set: { model.showsNotchIsland = $0 }
        )) {
          Text(NotchSampleView.hasNotch ? "Show agents by the notch" : "Show agents at the top of the screen")
        }
        .accessibilityIdentifier("boltty.settings.showsNotchIsland")
        .settingsSpot(.notch)
      } header: {
        SettingsSectionHeader(String(localized: "While Agents Work"))
      }

      Section {
        SettingsPreview(height: FinderSelectionSampleView.size.height + 28) {
          FinderSelectionSample(
            attaches: model.attachesFinderSelection,
            agent: model.nextChatAgent,
            look: model.mascotLook(for: model.nextChatAgent ?? model.mascotRoster.restingAgent))
          .frame(width: FinderSelectionSampleView.size.width, height: FinderSelectionSampleView.size.height)
        }
        Toggle(isOn: Binding(
          get: { model.attachesFinderSelection },
          set: { model.attachesFinderSelection = $0 }
        )) {
          Text("Use what's open in Finder")
        }
        .accessibilityIdentifier("boltty.settings.attachesFinderSelection")
        .settingsSpot(.finder)

        Toggle(isOn: Binding(
          get: { model.playsSounds },
          set: { model.playsSounds = $0 }
        )) {
          Text("Play sounds")
        }
        .accessibilityIdentifier("boltty.settings.playsSounds")
        .settingsSpot(.sounds)
      } header: {
        SettingsSectionHeader(String(localized: "Behaviour"))
      }

      Section {
        if let updater = model.updater {
          UpdateStatusRow(updater: updater, version: model.versionDescription)
        }
        Toggle("Check for updates automatically", isOn: Binding(
          get: { model.checksForUpdates },
          set: { model.checksForUpdates = $0 }
        ))
        .accessibilityIdentifier("boltty.settings.checkForUpdates")
        .settingsSpot(.updates)
      } header: {
        SettingsSectionHeader(String(localized: "Updates"))
      } footer: {
        if let updater = model.updater, let note = updatesNote(updater) {
          SettingsNote(note)
        }
      }
    }
    .settingsGroupedPage()
    .onAppear { model.loginItem.refresh() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      model.loginItem.refresh()
    }
  }

  @ViewBuilder
  private var loginNote: some View {
    if let error = model.loginItem.lastError {
      SettingsNote(String(localized: "macOS refused: \(error)"), color: .paletteFailure)
    } else if model.loginItem.status == .requiresApproval {
      VStack(alignment: .leading, spacing: 8) {
        SettingsNote(String(localized: "macOS is waiting for you to allow Boltty in System Settings › General › Login Items."), color: .paletteWaiting)
        Button("Open Login Items") { model.loginItem.openSystemSettings() }
          .bolttyQuietButton()
      }
    }
  }

  private func updatesNote(_ updater: AppUpdater) -> String? {
    if let release = updater.available, release.isInstallable {
      return String(localized: "Boltty \(release.version) is out; you have \(updater.currentVersion). Install puts it in place of this copy and opens it again.")
    }
    if let release = updater.available {
      return String(localized: "Boltty \(release.version) is out; you have \(updater.currentVersion). Download it, quit Boltty from the menu bar, and drag the new one into Applications.")
    }
    return nil
  }

  @ViewBuilder
  private var hotkeyNote: some View {
    if let problem = model.hotkeyProblem {
      SettingsNote(problem.message, color: .paletteFailure)
    } else if model.bolttyAIHotkey.isModifierOnly, model.hotkeyStandInFailed {
      SettingsNote(String(localized: "\(model.bolttyAIHotkey.displayName) needs Input Monitoring: allow Boltty in System Settings › Privacy & Security › Input Monitoring. Until then no shortcut opens Boltty — none of the others could be registered."), color: .paletteFailure)
    } else if model.hotkeyRegistrationFailed {
      SettingsNote(String(localized: "Couldn't register that shortcut — another app took it in the moment."), color: .paletteFailure)
    } else if model.bolttyAIHotkey.isModifierOnly, let standIn = model.hotkeyStandIn {
      SettingsNote(String(localized: "\(model.bolttyAIHotkey.displayName) needs Input Monitoring: allow Boltty in System Settings › Privacy & Security › Input Monitoring. Until then, \(standIn.displayName) opens Boltty."), color: .paletteFailure)
    } else if model.bolttyAIHotkey.isModifierOnly {
      SettingsNote(String(localized: "Press \(model.bolttyAIHotkey.displayName) together and let go. Uses Input Monitoring, which only this shortcut needs."))
    }
  }
}

struct PrivacySettingsPage: View {
  @ObservedObject var model: BolttyAISettingsModel

  var body: some View {
    Form {
      Section {
        LabeledContent {
          HStack(spacing: 6) {
            Button("Show in Finder") {
              NSWorkspace.shared.activateFileViewerSelecting([model.conversationsDirectory])
            }
            .bolttyQuietButton()
            .accessibilityIdentifier("boltty.settings.revealConversations")
            Button("Clear History…", role: .destructive) { confirmClearHistory() }
              .bolttyQuietButton()
              .disabled(model.conversationCount == 0 && !model.keepsEarlierRequests)
              .accessibilityIdentifier("boltty.settings.clearHistory")
          }
        } label: {
          Text("Chats")
        }
        .settingsSpot(.chats)

        Picker(selection: Binding(
          get: { model.keepsChatsDays },
          set: { chooseKeeping($0) }
        )) {
          ForEach(HistoryRetention.choices, id: \.self) { days in
            Text(HistoryRetention.title(days)).tag(days)
          }
        } label: {
          Text("Keep chats")
          Text("A chat untouched for longer goes to the Trash; what was pasted into it is deleted.")
        }
        .accessibilityIdentifier("boltty.settings.keepChats")
        .settingsSpot(.keepChats)

        LabeledContent {
          Button("Review…") { model.onReviewAccess?() }
            .bolttyQuietButton()
            .accessibilityIdentifier("boltty.settings.reviewAccess")
        } label: {
          Text("Permissions")
        }
        .settingsSpot(.access)
      }
    }
    .settingsGroupedPage()
  }

  private func chooseKeeping(_ days: Int) {
    let count = model.chatsPast(days: days)
    guard count > 0 else {
      model.keepsChatsDays = days
      return
    }
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = count == 1
      ? String(localized: "Move one chat older than \(HistoryRetention.span(days)) to the Trash?")
      : String(localized: "Move \(count) chats older than \(HistoryRetention.span(days)) to the Trash?")
    alert.informativeText = String(localized: "From now on Boltty keeps chats for \(HistoryRetention.span(days)). Until you empty the Trash, the moved ones are kept there.")
    alert.addButton(withTitle: String(localized: "Move to Trash"))
    alert.addButton(withTitle: String(localized: "Cancel"))
    alert.buttons.first?.hasDestructiveAction = true
    guard alert.runModal() == .alertFirstButtonReturn else {
      // The menu already shows the refused choice; nothing else would redraw it.
      model.objectWillChange.send()
      return
    }
    model.keepsChatsDays = days
  }

  private func confirmClearHistory() {
    let count = model.conversationCount
    let alert = NSAlert()
    alert.alertStyle = .warning
    if count == 0 {
      alert.messageText = String(localized: "Clear earlier requests?")
      alert.informativeText = String(localized: "You won't be able to bring them back with ↑.")
      alert.addButton(withTitle: String(localized: "Clear"))
    } else {
      alert.messageText = count == 1
        ? String(localized: "Move the one saved chat to the Trash?")
        : String(localized: "Move all \(count) saved chats to the Trash?")
      alert.informativeText =
        String(localized: "Boltty forgets them. Until you empty the Trash, their transcripts are kept there in a “Boltty History” folder.")
      alert.addButton(withTitle: String(localized: "Move to Trash"))
    }
    alert.addButton(withTitle: String(localized: "Cancel"))
    alert.buttons.first?.hasDestructiveAction = true
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    model.clearHistory()
  }
}

struct AgentsSettingsPage: View {
  @ObservedObject var model: BolttyAISettingsModel
  @ObservedObject var navigation: SettingsNavigation

  var body: some View {
    Group {
      if let agent = navigation.agent,
         let row = model.adapterRows.first(where: { $0.agent == agent })
      {
        AgentSettingsDetail(model: model, row: row)
      } else {
        list
      }
    }
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        SettingsRefreshButton(
          title: String(localized: "Scan for Agents"),
          busyTitle: String(localized: "Scanning for Agents"),
          help: String(localized: "Look for installed agents again"),
          busyHelp: String(localized: "Looking for installed agents…"),
          isBusy: model.isLoadingModels || model.isRefreshingUsage,
          identifier: "boltty.settings.scanAgents"
        ) {
          Task { await model.refreshUsage() }
        }
      }
    }
  }

  private var list: some View {
    Form {
      if model.enabledAdapters.count > 1 {
        Section {
          NewChatsPicker(model: model)
        } header: {
          SettingsSectionHeader(String(localized: "New Chats")).settingsSpot(.newChats)
        } footer: {
          VStack(alignment: .leading, spacing: 8) {
            SettingsNote(NewChatsPicker.note(model))
            HStack(spacing: 6) {
              SettingsNote(String(localized: "Pick an agent for one chat on the first screen"))
              Keycap(key: "⇥", side: 18)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "Tab on the first screen picks an agent for one chat."))
          }
        }
      }
      Section {
        ForEach(model.adapterRows) { row in
          AgentSettingsListRow(model: model, row: row) {
            navigation.open(agent: row.agent)
          }
        }
      }
    }
    .settingsGroupedPage()
    .task { await model.refreshRouting() }
  }

}

extension AgentSettingsRow {
  var summary: String {
    if let failure = install?.failure { return failure }
    guard isReady else { return status }
    guard enabled else { return String(localized: "Off") }
    var parts: [String] = []
    if let model = currentModel { parts.append(model.selection.displayName) }
    if let selectedEffort, let effort = effortOptions.first(where: { $0.value == selectedEffort }) {
      parts.append(effort.label)
    }
    if let permissionMode, permissionMode != permissionModes.first { parts.append(permissionMode.title) }
    return parts.isEmpty ? String(localized: "Ready") : parts.joined(separator: ", ")
  }

  var currentModel: AgentModelOption? {
    models.option(stored: selectedModelID) ?? models.first { $0.isDefault }
  }

  // Claude Code calls its own "Default (recommended)".
  var defaultModelTitle: String {
    guard let name = models.first(where: \.isDefault)?.selection.displayName,
          !name.lowercased().hasPrefix("default")
    else { return String(localized: "Agent default") }
    return String(localized: "Default (\(name))")
  }

}

private struct NewChatsPicker: View {
  @ObservedObject var model: BolttyAISettingsModel

  var body: some View {
    let automatic = model.routesAutomatically
    AgentChoiceStrip(
      model: model, identifier: "boltty.settings.newChats", agents: model.enabledAdapters,
      isAutomatic: automatic, chosen: automatic ? nil : model.defaultAgent
    ) { model.sendNewChats(to: $0) }
  }

  static func note(_ model: BolttyAISettingsModel) -> String {
    guard let next = model.nextChatAgent else { return String(localized: "No agent is ready.") }
    return model.routesAutomatically
      ? String(localized: "Automatic gives a new chat to whoever has the most of their plan left: now \(next.shortDisplayName). If it can't answer, the next one does.")
      : String(localized: "Every new chat goes to \(next.shortDisplayName).")
  }
}

struct AgentChoiceStrip: View {
  @ObservedObject var model: BolttyAISettingsModel
  let identifier: String
  let agents: [AgentId]
  var offersAutomatic = true
  let isAutomatic: Bool
  let chosen: AgentId?
  let choose: (AgentId?) -> Void

  static let tile = (size: CGSize(width: 60, height: 60), corner: CGFloat(14))
  private static var face: CGFloat { 40 }

  var body: some View {
    ChoiceStrip(title: nil, identifier: identifier, spacing: 8) {
      if offersAutomatic {
        RingedChoice(title: String(localized: "Automatic"), isChosen: isAutomatic, tile: Self.tile) {
          guard !isAutomatic else { return }
          withAnimation(SettingsMotion.quick) { choose(nil) }
        } picture: { _ in
          stage { FaceCluster(looks: agents.map { model.mascotLook(for: $0) }, diameter: Self.face + 4) }
        }
        .accessibilityIdentifier("\(identifier).automatic")
      }
      ForEach(agents, id: \.rawValue) { agent in
        let isChosen = !isAutomatic && chosen == agent
        RingedChoice(title: agent.shortDisplayName, isChosen: isChosen, tile: Self.tile) {
          guard !isChosen else { return }
          withAnimation(SettingsMotion.quick) { choose(agent) }
        } picture: { _ in
          stage { MascotStill(look: model.mascotLook(for: agent), size: Self.face) }
        }
        .accessibilityIdentifier("\(identifier).\(agent.rawValue)")
      }
    }
  }

  private func stage<Face: View>(@ViewBuilder _ face: () -> Face) -> some View {
    face()
      .frame(width: Self.tile.size.width, height: Self.tile.size.height)
      .background(RoundedRectangle(cornerRadius: Self.tile.corner, style: .continuous).fill(Color.paletteFill))
  }
}

struct FaceCluster: View {
  let looks: [MascotLook]
  let diameter: CGFloat

  var body: some View {
    let shown = Array(looks.prefix(FaceClusterLayout.capacity))
    let natural = FaceClusterLayout.frames(count: shown.count, front: diameter)
    let box = natural.reduce(CGRect.null) { $0.union($1) }
    let longest = max(box.width, box.height)
    let scale = shown.count > 1 && longest > 0 ? diameter / longest : 1
    ZStack(alignment: .topLeading) {
      ForEach(Array(zip(shown, natural).enumerated()), id: \.offset) { _, placed in
        MascotStill(look: placed.0, size: placed.1.width * scale)
          .offset(x: placed.1.minX * scale, y: placed.1.minY * scale)
      }
    }
    .frame(width: box.width * scale, height: box.height * scale, alignment: .topLeading)
    .frame(width: diameter, height: diameter)
  }
}

private struct AgentSettingsListRow: View {
  @ObservedObject var model: BolttyAISettingsModel
  let row: AgentSettingsRow
  let open: () -> Void
  @State private var isHovered = false

  private static var reach: CGFloat { 8 }

  var body: some View {
    HStack(spacing: 12) {
      Button(action: open) {
        HStack(spacing: 12) {
          SettingsAgentTitle(
            model: model, agent: row.agent, subtitle: row.summary, isDimmed: !row.isReady, subtitleLines: 1,
            isShort: true)
          Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(SettingsRowPressStyle())
      .accessibilityLabel(row.agent.displayName)
      .accessibilityValue(row.summary)
      .accessibilityHint("Opens its model, permissions, limits and face")
      .accessibilityIdentifier("boltty.settings.agent.\(row.agent.rawValue).open")

      AgentPresence(model: model, row: row)
        .controlSize(.small)

      Button(action: open) {
        BolttyIconView(icon: .chevronRight, size: 16)
          .foregroundStyle(isHovered ? .secondary : .tertiary)
          .frame(width: 16, height: 24)
          .contentShape(Rectangle())
      }
      .buttonStyle(SettingsRowPressStyle())
      .accessibilityHidden(true)
    }
    .padding(.vertical, Self.reach)
    .contentShape(Rectangle())
    .pointerStyle(.link)
    .onTapGesture(perform: open)
    .padding(.vertical, -Self.reach)
    .onHover { isHovered = $0 }
    .animation(SettingsMotion.quick, value: isHovered)
    .contextMenu {
      Button("Open \(row.agent.shortDisplayName) Settings", action: open)
      if let install = row.install { CopyCommandButton(command: install.command) }
    }
  }
}

private struct AgentSettingsDetail: View {
  @ObservedObject var model: BolttyAISettingsModel
  let row: AgentSettingsRow
  @Environment(\.controlActiveState) private var activeState

  var body: some View {
    Form {
      Section { header }

      let accounts = model.accounts(of: row.agent)
      if row.enabled, !accounts.isEmpty {
        AgentAccountsSection(
          model: model, agent: row.agent, accounts: accounts,
          isStale: model.usageRow(row.agent)?.isStale == true)
      }

      if row.enabled {
        Section {
          if row.isReady, row.offersModels { modelRows }
          if row.isReady, !row.permissionModes.isEmpty { permissions }
        } header: {
          if row.isReady, !accounts.isEmpty { SettingsSectionHeader(String(localized: "New Chats")) }
        } footer: {
          if row.isReady, let mode = row.permissionMode, mode != row.permissionModes.first {
            SettingsNote(mode.summary)
          }
        }
      }

      if row.enabled, row.isReady, accounts.isEmpty, let usage = model.usageRow(row.agent) {
        AgentLimitsSection(usage: usage, isReading: model.isRefreshingUsage || model.awaitsUsage(row.agent))
      }

      Section {
        MascotChoiceRows(model: model, agent: row.agent)
      } header: {
        SettingsSectionHeader(String(localized: "Face")).settingsSpot(.face)
      } footer: {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          Spacer(minLength: 0)
          Button("Restore Default") { model.restoreDefaultMascot(for: row.agent) }
            .bolttyQuietButton()
            .disabled(!model.canRestoreDefaultMascot(for: row.agent))
            .accessibilityIdentifier("boltty.settings.mascot.\(row.agent.rawValue).reset")
        }
      }
    }
    .settingsGroupedPage()
    .task { await model.refreshUsageIfStale() }
    .onChange(of: activeState) { _, state in
      guard state == .key else { return }
      Task { await model.refreshUsageIfStale() }
    }
  }

  private var header: some View {
    let look = model.mascotLook(for: row.agent)
    return HStack(spacing: 16) {
      LeaningFace(
        look: look, mood: row.isReady && row.enabled ? .curious : .sleeping, corner: SettingsStageMetrics.sectionCorner)
        .frame(width: 146, height: 124)
        .opacity(row.isReady ? 1 : 0.45)
      VStack(alignment: .leading, spacing: 3) {
        Text(row.agent.displayName)
          .font(BolttyInterfaceTypography.title)
        if row.isReady {
          Text(look.shape.displayName)
            .font(BolttyInterfaceTypography.body)
            .foregroundStyle(.secondary)
            .help(row.status)
        } else {
          Text((try? AttributedString(markdown: row.status)) ?? AttributedString(row.status))
            .font(BolttyInterfaceTypography.callout)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
        }
      }
      Spacer(minLength: 12)
      if row.needsLogin, model.accounts(of: row.agent).isEmpty, let command = row.agent.signInCommand {
        CopyCommandButton(command: command)
          .bolttyQuietButton()
          .help("Copy “\(command)”")
          .accessibilityIdentifier("boltty.settings.agent.\(row.agent.rawValue).copySignIn")
      }
      AgentPresence(model: model, row: row)
        .padding(.trailing, SettingsStageMetrics.rowInset)
    }
    .padding(.horizontal, -SettingsStageMetrics.rowInset)
    .padding(.vertical, -SettingsStageMetrics.rowVerticalInset)
  }

  @ViewBuilder
  private var modelRows: some View {
    if row.models.isEmpty {
      if model.isLoadingModels {
        LabeledContent("Model") {
          ProgressView()
            .controlSize(.small)
            .accessibilityLabel("Loading models")
        }
      } else {
        LabeledContent {
          Text("Agent default")
            .foregroundStyle(.secondary)
        } label: {
          Text("Model")
          Text("\(row.agent.shortDisplayName) didn't list its models. Scan for Agents asks again.")
        }
        .accessibilityIdentifier("boltty.settings.model.\(row.agent.rawValue).unlisted")
        .settingsSpot(.model)
      }
    } else {
      Picker(
        selection: Binding(
          get: { row.shownModelID },
          set: { model.setDefaultModel($0.isEmpty ? nil : $0, for: row.agent) }
        )
      ) {
        Text(row.defaultModelTitle)
          .tag("")
        ForEach(row.models) { option in
          Text(option.selection.displayName).tag(option.id)
        }
      } label: {
        Text("Model")
        if let gone = row.modelNoLongerOffered {
          Text("\(gone) is no longer offered, so new chats use the default.")
        }
      }
      .pickerStyle(.menu)
      .accessibilityIdentifier("boltty.settings.model.\(row.agent.rawValue)")
      .settingsSpot(.model)

      if !row.effortOptions.isEmpty {
        Picker(
          "Reasoning",
          selection: Binding(
            get: { row.selectedEffort ?? "" },
            set: { model.setDefaultEffort($0.isEmpty ? nil : $0, for: row.agent) }
          )
        ) {
          Text("Model default").tag("")
          ForEach(row.effortOptions) { option in
            Text(option.label).tag(option.value)
          }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("boltty.settings.effort.\(row.agent.rawValue)")
        .settingsSpot(.effort)
      }
    }
  }

  private var permissions: some View {
    Picker(
      "Permissions",
      selection: Binding(
        get: { row.permissionMode?.id ?? row.permissionModes.first?.id ?? "" },
        set: { model.setPermissionMode($0, for: row.agent) }
      )
    ) {
      ForEach(row.permissionModes) { mode in
        Text(mode.title).tag(mode.id)
      }
    }
    .pickerStyle(.menu)
    .accessibilityIdentifier("boltty.settings.permissions.\(row.agent.rawValue)")
    .settingsSpot(.permissions)
  }
}

private struct AgentPresence: View {
  @ObservedObject var model: BolttyAISettingsModel
  let row: AgentSettingsRow

  var body: some View {
    if let install = row.install {
      AgentInstallButton(model: model, agent: row.agent, install: install)
    } else {
      AgentEnabledSwitch(model: model, row: row)
    }
  }
}

private struct AgentEnabledSwitch: View {
  @ObservedObject var model: BolttyAISettingsModel
  let row: AgentSettingsRow

  var body: some View {
    Toggle(row.agent.displayName, isOn: Binding(
      get: { row.enabled },
      set: { enabled in
        withAnimation(enabled ? SettingsMotion.arrival : SettingsMotion.departure) {
          model.setEnabled(enabled, for: row.agent)
        }
      }
    ))
    .labelsHidden()
    .toggleStyle(BolttySwitchStyle())
    .accessibilityIdentifier("boltty.settings.agent.\(row.agent.rawValue)")
  }
}

private struct SettingsRowPressStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .opacity(configuration.isPressed ? 0.55 : 1)
      .animation(configuration.isPressed ? nil : SettingsMotion.quick, value: configuration.isPressed)
      .pointerStyle(.link)
  }
}

private struct AgentAccountsSection: View {
  @ObservedObject var model: BolttyAISettingsModel
  let agent: AgentId
  let accounts: [AgentAccount]
  let isStale: Bool

  var body: some View {
    Section {
      ForEach(accounts) { account in
        if account.state == .ready {
          Button { model.choose(account, for: agent) } label: { line(account).contentShape(Rectangle()) }
            .buttonStyle(SettingsRowPressStyle())
            .accessibilityAddTraits(account.isChosen ? .isSelected : [])
            .accessibilityIdentifier("boltty.settings.account.\(account.id.rawValue)")
        } else {
          line(account)
        }
      }
    } header: {
      SettingsSectionHeader(String(localized: "Account")).settingsSpot(.account)
    } footer: {
      ForEach(accounts) { account in
        if let why = model.install(of: account)?.failure { SettingsNote(why) }
      }
    }
  }

  private func line(_ account: AgentAccount) -> some View {
    HStack(spacing: 10) {
      mark(account)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: account.name).lineLimit(1)
        if let detail = account.detail {
          Text(verbatim: detail)
            .font(BolttyInterfaceTypography.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }
      Spacer(minLength: 8)
      switch account.state {
      case .ready:
        if let window = account.usage?.pressing {
          UsageWindowFigures(window: window, isStale: isStale)
            .help(UsagePillText.windowDetails(for: AgentUsage(windows: [window])))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(UsagePillText.windowDetails(for: AgentUsage(windows: [window])))
        }
      case .notInstalled:
        if let install = model.install(of: account) {
          AgentInstallButton(
            name: "\(agent.shortDisplayName), \(account.name)", id: account.id.rawValue, install: install
          ) { model.install(account, of: agent) }
        }
      case let .signedOut(command):
        CopyCommandButton(command: command)
          .bolttyQuietButton()
          .help("Copy “\(command)”")
      case .unavailable:
        EmptyView()
      }
    }
  }

  private func mark(_ account: AgentAccount) -> some View {
    ZStack {
      Circle().fill(account.isChosen ? Color.bolttyAccent : .paletteSelectedFill)
      if account.isChosen { BolttyIconView(icon: .check, size: 14).foregroundStyle(.black) }
    }
    .frame(width: 18, height: 18)
    .opacity(account.isChosen || account.state == .ready ? 1 : 0)
    .animation(SettingsMotion.quick, value: account.isChosen)
    .accessibilityHidden(true)
  }
}

private struct AgentLimitsSection: View {
  let usage: UsageGlanceRow
  let isReading: Bool

  var body: some View {
    switch usage.content {
    case let .limits(limits):
      Section {
        if limits.windows.isEmpty {
          ForEach(limits.notes, id: \.self) { note in
            Text((try? AttributedString(markdown: note)) ?? AttributedString(note))
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        } else {
          ForEach(limits.windows.sorted { $0.kind.order < $1.kind.order }, id: \.title) { window in
            UsageWindowLine(window: window, isStale: usage.isStale)
          }
        }
      } header: {
        HStack(spacing: 6) {
          SettingsSectionHeader(String(localized: "Limits")).settingsSpot(.limits)
          if limits.pressing?.severity == .exhausted {
            UsageChip(text: String(localized: "Limit used up"))
          }
        }
      } footer: {
        UsageReadLine(usage: usage)
      }
    case .waiting:
      Section {
        Text(UsageGlanceText.waiting(isReading: isReading))
          .foregroundStyle(.secondary)
      } header: {
        SettingsSectionHeader(String(localized: "Limits")).settingsSpot(.limits)
      }
    case .signedOut, .noPlanLimit:
      EmptyView()
    }
  }
}

private struct UsageWindowFigures: View {
  let window: AgentUsageWindow
  let isStale: Bool

  static let meter: CGFloat = 150
  static let percent: CGFloat = {
    let full = AgentUsageWindow(kind: .weekly, usedPercent: 0)
    let font: NSFont = appFont(size: NSFont.preferredFont(forTextStyle: .body).pointSize, weight: .medium)
    return ceil((UsageGlanceText.left(full) as NSString).size(withAttributes: [.font: font]).width) + 4
  }()
  static let time: CGFloat = {
    let font: NSFont = appFont(size: NSFont.preferredFont(forTextStyle: .callout).pointSize)
    let now = Date()
    let days: TimeInterval = 29 * 86_400 + 23 * 3_600
    let hours: TimeInterval = 23 * 3_600 + 59 * 60
    var widest: CGFloat = 0
    for wait in [days, hours] {
      let date = now.addingTimeInterval(wait)
      let countdown = AgentUsageWindow.countdown(to: date, now: now)
      for words in [String(localized: "resets in \(countdown)"),
                    String(localized: "back \(AgentUsageWindow.resetPhrase(date, now: now))")] {
        widest = max(widest, ceil((words as NSString).size(withAttributes: [.font: font]).width))
      }
    }
    return widest + 2
  }()

  var body: some View {
    HStack(spacing: 10) {
      UsageMeter(window: window)
        .frame(width: Self.meter)
        .opacity(isStale ? 0.4 : 1)
      Text(UsageGlanceText.left(window))
        .fontWeight(.medium)
        .lineLimit(1)
        .frame(width: Self.percent, alignment: .trailing)
      Text(UsageGlanceText.reset(window) ?? "")
        .font(BolttyInterfaceTypography.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .frame(width: Self.time, alignment: .trailing)
    }
    .monospacedDigit()
  }
}

private struct UsageWindowLine: View {
  let window: AgentUsageWindow
  let isStale: Bool

  var body: some View {
    HStack(spacing: 10) {
      Text(window.title)
        .lineLimit(1)
      Spacer(minLength: 8)
      UsageWindowFigures(window: window, isStale: isStale)
    }
    .help(UsagePillText.windowDetails(for: AgentUsage(windows: [window])))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(window.title)
    .accessibilityValue(UsagePillText.windowDetails(for: AgentUsage(windows: [window])))
  }

}

private struct UsageChip: View {
  let text: String

  var body: some View {
    Text(text)
      .font(BolttyInterfaceTypography.fixed(size: 11, weight: .medium))
      .lineLimit(1)
      .fixedSize()
      .padding(.horizontal, 7)
      .padding(.vertical, 2)
      .background(Capsule().fill(Color(nsColor: LimitRing(left: 0).ink.fill).opacity(0.22)))
  }
}

private struct UsageReadLine: View {
  let usage: UsageGlanceRow

  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { context in
      if let line = line(now: context.date) {
        Text(line)
          .font(BolttyInterfaceTypography.callout)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .trailing)
      }
    }
  }

  private func line(now: Date) -> String? {
    guard let readAt = usage.readAt else { return nil }
    let ago = UpdateStatusRow.ago(readAt, now: now)
    guard usage.isStale else { return nil }
    return String(localized: "Couldn't read \(usage.agent.displayName). Showing limits from \(ago).")
  }
}

private struct UpdateStatusRow: View {
  @ObservedObject var updater: AppUpdater
  @ObservedObject private var appIcon = AppIconWearer.shared
  let version: String

  static let iconSide: CGFloat = 56
  static let badgeSide: CGFloat = 20
  static let badgeShift: CGFloat = -1
  static let badgeGlyphShare: CGFloat = 0.65

  var body: some View {
    HStack(spacing: 12) {
      icon
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(BolttyInterfaceTypography.headline)
        Text(detail)
          .font(BolttyInterfaceTypography.callout)
          .foregroundStyle(.secondary)
          .textSelection(.enabled)
      }
      .help(checked)
      Spacer(minLength: 12)
      Button(buttonTitle) { updater.checkForUpdates() }
        .bolttyWordButton(primary: updater.available?.isInstallable == true)
        .disabled(updater.isChecking || updater.isInstalling)
        .accessibilityIdentifier("boltty.settings.checkNow")
    }
    .padding(.vertical, 4)
    .accessibilityElement(children: .contain)
  }

  private var icon: some View {
    Image(nsImage: appIcon.dockPicture ?? NSApp.applicationIconImage)
      .resizable()
      .frame(width: Self.iconSide, height: Self.iconSide)
      .overlay(alignment: .bottomTrailing) {
        badge.offset(x: Self.badgeShift, y: Self.badgeShift)
      }
  }

  @ViewBuilder
  private var badge: some View {
    if updater.isChecking || updater.isInstalling {
      ZStack {
        Circle().fill(.background)
        ProgressView().controlSize(.mini)
      }
      .frame(width: Self.badgeSide, height: Self.badgeSide)
    } else if updater.available != nil {
      disc(Color.bolttyAccent, icon: .solidArrowDown, ink: Color.bolttyOnAccent)
    }
  }

  private func disc(_ fill: Color, icon: BolttyIcon, ink: Color) -> some View {
    ZStack {
      Circle().fill(fill)
      BolttyIconView(icon: icon, size: Self.badgeSide * Self.badgeGlyphShare)
        .foregroundStyle(ink)
    }
    .frame(width: Self.badgeSide, height: Self.badgeSide)
  }

  private var title: String {
    if updater.isChecking { return String(localized: "Checking for updates…") }
    if let release = updater.available {
      return updater.isInstalling
        ? String(localized: "Installing Boltty \(release.version)…")
        : String(localized: "Boltty \(release.version) is available")
    }
    return updater.lastUpdateCheckDate == nil
      ? String(localized: "Boltty \(version)") : String(localized: "Boltty is up to date")
  }

  private var checked: String {
    updater.lastUpdateCheckDate.map { String(localized: "Last checked \(UpdateStatusRow.ago($0))") }
      ?? String(localized: "Not checked yet")
  }

  private var detail: String {
    if updater.available != nil { return String(localized: "You have \(version)") }
    return updater.lastUpdateCheckDate == nil ? checked : String(localized: "Version \(version)")
  }

  private var buttonTitle: String {
    guard let release = updater.available else { return String(localized: "Check Now") }
    if updater.isInstalling { return String(localized: "Installing…") }
    return release.isInstallable ? String(localized: "Install…") : String(localized: "Download…")
  }

  static func ago(_ date: Date, now: Date = Date()) -> String {
    guard now.timeIntervalSince(date) >= 60 else { return String(localized: "just now") }
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .full
    return formatter.localizedString(for: date, relativeTo: now)
  }
}

struct UsageMeter: NSViewRepresentable {
  let window: AgentUsageWindow
  var height: CGFloat = 4

  func makeNSView(context: Context) -> SegmentedUsageMeter {
    let meter = SegmentedUsageMeter()
    meter.translatesAutoresizingMaskIntoConstraints = false
    meter.setContentHuggingPriority(.defaultLow, for: .horizontal)
    meter.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return meter
  }

  func updateNSView(_ meter: SegmentedUsageMeter, context: Context) {
    meter.segments = UsageSegments.count(for: window.kind)
    meter.show(window)
  }

  func sizeThatFits(_ proposal: ProposedViewSize, nsView: SegmentedUsageMeter, context: Context) -> CGSize? {
    CGSize(width: proposal.width ?? 100, height: height)
  }
}

struct VoiceSettingsPage: View {
  @ObservedObject var model: BolttyAISettingsModel

  var body: some View {
    Form {
      dictation
      if let speech = model.speech {
        reading(speech)
      }
    }
    .settingsGroupedPage()
  }

  private var dictation: some View {
    Section {
      SettingsPreview(height: DictationSampleView.size.height + 28) {
        DictationSample(
          phrase: SampleText.spoken,
          look: model.mascotLook(for: model.mascotRoster.restingAgent))
        .frame(width: DictationSampleView.size.width, height: DictationSampleView.size.height)
      }
      if model.localModels != nil {
        Picker("Engine", selection: Binding(
          get: { model.usesLocalDictation }, set: { model.chooseLocalDictation($0) }
        )) {
          Text("Apple Dictation").tag(false)
          Text(modelTitle("Parakeet", .parakeetUltra)).tag(true)
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("boltty.settings.dictationEngine")
        LocalModelProgress(model: model, id: .parakeetUltra, chosen: model.usesLocalDictation)
      }

      if !model.usesLocalDictation {
        Picker(
          "Language",
          selection: Binding(
            get: { model.dictationLocaleIdentifier },
            set: { identifier in
              Task { await model.selectDictationLanguage(identifier) }
            }
          )
        ) {
          Text("Follow System").tag(DictationLanguageCatalog.followSystemIdentifier)
          Divider()
          ForEach(model.dictationLanguages) { language in
            Text(language.isInstalled ? language.displayName : String(localized: "\(language.displayName) (download)"))
              .tag(language.identifier)
          }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("boltty.settings.dictationLocale")
        .settingsSpot(.dictationLanguage)
        .disabled(model.dictationLanguages.isEmpty)

        Picker(
          "Second language",
          selection: Binding(
            get: { model.dictationSecondLocaleIdentifier },
            set: { identifier in
              Task { await model.selectSecondDictationLanguage(identifier) }
            }
          )
        ) {
          Text("None").tag(DictationLanguageCatalog.noSecondLanguageIdentifier)
          Divider()
          ForEach(model.secondDictationLanguages) { language in
            Text(language.isInstalled ? language.displayName : String(localized: "\(language.displayName) (download)"))
              .tag(language.identifier)
          }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("boltty.settings.dictationSecondLocale")
        .settingsSpot(.secondLanguage)
        .disabled(model.dictationLanguages.isEmpty)

        download
      }
    } header: {
      SettingsSectionHeader(String(localized: "Dictation")).settingsSpot(.dictation)
    }
  }

  @ViewBuilder
  private func reading(_ speech: SpeechOutput) -> some View {
    if model.localModels != nil {
      Section {
        if model.supertonicState == .ready {
          VoicePicker(model: model)
            .settingsSpot(.voice)

          Picker("Read answers", selection: $model.readAnswers) {
            Text("Never").tag(AnswerReading.off)
            Text("When I Asked by Voice").tag(AnswerReading.askedByVoice)
            Text("Always").tag(AnswerReading.always)
          }
          .pickerStyle(.menu)
          .accessibilityIdentifier("boltty.settings.readAnswers")
          .settingsSpot(.readAnswers)
        } else {
          LabeledContent {
            LocalModelProgress(model: model, id: .supertonic3, chosen: true)
          } label: {
            Text("Supertonic")
            Text("Reads answers aloud in 31 languages, on this Mac.")
          }
        }
      } header: {
        SettingsSectionHeader(String(localized: "Reading aloud")).settingsSpot(.readingAloud)
      }
    }
  }

  private func modelTitle(_ name: String, _ id: LocalVoiceModel.ID) -> String {
    switch model.modelState(id) {
    case .notInstalled, .failed: String(localized: "\(name) (\(model.modelSize(id)) download)")
    case .downloading, .preparing, .ready: name
    }
  }

  @ViewBuilder
  private var download: some View {
    switch model.dictationDownload {
    case .idle:
      EmptyView()
    case let .downloading(language, fraction):
      ProgressView(value: fraction) {
        Text("Downloading \(language)…")
          .font(BolttyInterfaceTypography.callout)
      }
      .tint(Color.bolttyAccent)
      .accessibilityIdentifier("boltty.settings.dictationDownload")
    case let .failed(message):
      SettingsNote(message, color: .paletteFailure)
    }
  }
}

struct ShortcutsSettingsPage: View {
  @ObservedObject var model: BolttyAISettingsModel
  @State private var hoveredID: String?
  @State private var filter = ""
  @State private var place: ShortcutPlace = .panel
  @Environment(\.settingsLanding) private var landing

  private var query: String { filter.trimmingCharacters(in: .whitespaces) }

  var body: some View {
    let searching = !query.isEmpty
    let sections = model.shortcutSections.compactMap { section -> KeyboardShortcutSection? in
      guard searching || place == .app else { return nil }
      let shown = section.shortcuts.filter { SettingsSearch.matches(query, model.words(for: $0, in: section)) }
      return shown.isEmpty ? nil : KeyboardShortcutSection(title: section.title, shortcuts: shown)
    }
    let builtIn = model.builtInKeySections.compactMap { section -> BuiltInKeySection? in
      guard searching || section.place == place else { return nil }
      let shown = section.keys.filter { SettingsSearch.matches(query, model.words(for: $0, in: section)) }
      return shown.isEmpty ? nil : BuiltInKeySection(title: section.title, place: section.place, keys: shown)
    }
    VStack(spacing: 0) {
      SettingsFilterField(prompt: String(localized: "Filter Shortcuts"), text: $filter)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 4)
      if !searching {
        GlassSegments(
          title: String(localized: "Shortcuts"),
          options: ShortcutPlace.allCases.map { (value: $0, title: $0.title) },
          selection: $place
        )
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .accessibilityIdentifier("boltty.settings.shortcuts.place")
      }
      if sections.isEmpty, builtIn.isEmpty {
        Text("No shortcut matches “\(query)”.")
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        form(sections, builtIn, showsReset: !searching && place == .app)
      }
    }
    .onChange(of: landing, initial: true) {
      guard let landing else { return }
      filter = landing.filter
      if let landed = landing.place { place = landed }
    }
  }

  private func form(_ sections: [KeyboardShortcutSection], _ builtIn: [BuiltInKeySection], showsReset: Bool) -> some View {
    Form {
      ForEach(sections) { section in
        Section {
          ForEach(section.shortcuts) { shortcut in
            row(shortcut)
          }
        } header: {
          SettingsSectionHeader(section.title)
        }
      }
      ForEach(builtIn) { section in
        Section {
          ForEach(section.keys) { key in
            builtInRow(key)
          }
        } header: {
          SettingsSectionHeader(section.title)
        }
      }
      if showsReset {
        Section {
        } footer: {
          footer
        }
      }
    }
    .settingsGroupedPage()
  }

  private var footer: some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      Spacer(minLength: 0)
      Button("Restore Defaults") { model.restoreAllDefaultShortcuts() }
        .bolttyQuietButton()
        .disabled(!model.hasCustomizedShortcuts)
        .accessibilityIdentifier("boltty.settings.shortcuts.reset")
    }
  }

  private func builtInRow(_ key: BuiltInKey) -> some View {
    HStack(alignment: .center) {
      VStack(alignment: .leading, spacing: 2) {
        Text(key.title)
        if let detail = key.detail {
          Text(detail)
            .font(BolttyInterfaceTypography.callout)
            .foregroundStyle(.secondary)
        }
      }
      Spacer(minLength: 12)
      KeyCaps(choices: key.choices)
    }
    .accessibilityElement(children: .combine)
    .accessibilityValue(key.keys)
    .accessibilityIdentifier("boltty.settings.builtInKey.\(key.id)")
    .settingsSpot(SettingsSpot.key(key.id))
  }

  private func row(_ shortcut: KeyboardShortcut) -> some View {
    let isHovered = hoveredID == shortcut.id
    let conflict = model.shortcutConflictCaption(for: shortcut.id)
    return HStack(alignment: .center) {
      VStack(alignment: .leading, spacing: 2) {
        Text(shortcut.title)
        if let conflict {
          Text(conflict)
            .font(BolttyInterfaceTypography.callout)
            .foregroundStyle(.secondary)
        }
      }
      Spacer(minLength: 0)
      MenuShortcutRecorderField(
        id: shortcut.id,
        binding: model.shortcutBinding(for: shortcut.id),
        isConflicting: conflict != nil,
        isRowHovered: isHovered,
        canRestore: model.isShortcutCustomized(shortcut.id),
        onRecord: { model.setShortcutBinding($0, for: shortcut.id) },
        onRestoreDefault: { model.restoreDefaultShortcut(shortcut.id) },
        owner: { model.shortcutOwner(of: $0, except: shortcut.id) }
      )
      .accessibilityIdentifier("boltty.settings.shortcut.\(shortcut.id)")
    }
    .settingsSpot(SettingsSpot.shortcut(shortcut.id))
    .onHover { hoveredID = $0 ? shortcut.id : (hoveredID == shortcut.id ? nil : hoveredID) }
  }
}

struct LocalModelProgress: View {
  @ObservedObject var model: BolttyAISettingsModel
  let id: LocalVoiceModel.ID
  let chosen: Bool
  @State private var confirmsRemoval = false

  private var name: String { id == .parakeetUltra ? "Parakeet" : "Supertonic" }

  var body: some View {
    switch model.modelState(id) {
    case .notInstalled:
      if chosen {
        Button("Download (\(model.modelSize(id)))") { model.download(id) }
          .bolttyQuietButton()
      }
    case let .downloading(fraction):
      HStack(spacing: 8) {
        ProgressView(value: fraction)
          .tint(Color.bolttyAccent)
          .frame(width: 140)
          .accessibilityIdentifier("boltty.settings.\(id.rawValue).progress")
        Text("\(Int(fraction * 100)) % of \(model.modelSize(id))")
          .font(BolttyInterfaceTypography.callout)
          .foregroundStyle(.secondary)
          .monospacedDigit()
        Button("Stop") { model.stopDownload(id) }
          .bolttyQuietButton()
          .controlSize(.small)
      }
    case .preparing:
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text("Getting ready, about a minute…")
          .font(BolttyInterfaceTypography.callout)
          .foregroundStyle(.secondary)
      }
    case .ready:
      if !chosen {
        HStack(spacing: 4) {
          Text("\(name) takes \(model.modelSize(id)) on this Mac.")
            .font(BolttyInterfaceTypography.callout)
            .foregroundStyle(.secondary)
          Button("Remove…") { confirmsRemoval = true }
            .buttonStyle(.link)
            .font(BolttyInterfaceTypography.callout)
            .accessibilityIdentifier("boltty.settings.\(id.rawValue).remove")
        }
        .confirmationDialog("Remove \(name) from this Mac?", isPresented: $confirmsRemoval) {
          Button("Remove", role: .destructive) { model.remove(id) }
        } message: {
          Text("Choosing it again downloads it again.")
        }
      }
    case let .failed(message):
      if chosen {
        VStack(alignment: .leading, spacing: 6) {
          SettingsNote(message, color: .paletteFailure)
          Button("Try Again") { model.download(id) }
            .bolttyQuietButton()
        }
      }
    }
  }
}

struct VoicePicker: View {
  @ObservedObject var model: BolttyAISettingsModel

  var body: some View {
    ChoiceStrip(title: String(localized: "Voice"), identifier: "boltty.settings.localVoice", chosen: model.localVoice) {
      ForEach(BolttyAISettingsModel.localVoices, id: \.id) { voice in
        let chosen = voice.id == model.localVoice
        let playing = chosen && model.isPreviewingLocalVoice
        RingedChoice(
          title: voice.title, isChosen: chosen,
          help: playing ? String(localized: "Stop")
            : chosen ? String(localized: "Hear this voice again") : String(localized: "Use this voice")
        ) {
          if chosen {
            model.previewLocalVoice()
          } else {
            withAnimation(SettingsMotion.quick) { model.localVoice = voice.id }
          }
        } picture: { _ in
          VoiceSwatch(id: voice.id)
            .overlay {
              if playing {
                BolttyIconView(icon: .stop, size: 16)
                  .foregroundStyle(.white)
                  .frame(width: 28, height: 28)
                  .background(Circle().fill(.black.opacity(0.45)))
              }
            }
        }
        .id(voice.id)
        .accessibilityIdentifier("boltty.settings.localVoice.\(voice.id)")
      }
    }
  }
}

private struct VoiceSwatch: View {
  let id: String

  private static let mixes: [String: (main: String, accent: String, turn: Double)] = [
    "F1": ("sunset", "rose", 20),
    "F2": ("candy", "ultraviolet", 140),
    "F3": ("ember", "solar", 250),
    "F4": ("cotton", "orchid", 60),
    "F5": ("dusk", "electric", 300),
    "M1": ("tide", "lagoon", 200),
    "M2": ("fjord", "lime", 90),
    "M3": ("aurora", "frost", 330),
    "M4": ("abyss", "daybreak", 160),
    "M5": ("slate", "sunset", 280),
  ]

  private static func inks(_ id: String) -> [Color] {
    let palette = MascotPalette.palette(withID: id) ?? .standard
    return palette.colors.compactMap { color -> Color? in
      guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
      guard rgb.brightnessComponent < 0.985 || rgb.saturationComponent > 0.12 else { return nil }
      return Color(nsColor: NSColor(
        hue: rgb.hueComponent,
        saturation: min(1, rgb.saturationComponent * 1.25 + 0.08),
        brightness: rgb.brightnessComponent * 0.94,
        alpha: 1))
    }
  }

  var body: some View {
    let mix = Self.mixes[id] ?? ("daybreak", "ember", 0)
    let main = Self.inks(mix.main)
    let accent = Self.inks(mix.accent)
    let pick = { (inks: [Color], index: Int) in inks.isEmpty ? Color.gray : inks[index % inks.count] }
    MeshGradient(
      width: 3, height: 3,
      points: [
        [0, 0], [0.5, 0], [1, 0],
        [0, 0.5], [0.58, 0.42], [1, 0.5],
        [0, 1], [0.5, 1], [1, 1],
      ],
      colors: [
        pick(main, 0), pick(main, 1), pick(accent, 0),
        pick(main, 2), pick(accent, 1), pick(accent, 2),
        pick(main, 4), pick(accent, 4), pick(main, 5),
      ]
    )
    .rotationEffect(.degrees(mix.turn))
    .scaleEffect(1.42)
    .clipShape(Circle())
  }
}

struct ChoiceStrip<Choices: View>: View {
  let title: String?
  let identifier: String
  var chosen: String? = nil
  var spacing: CGFloat = 14
  @ViewBuilder let choices: () -> Choices

  static var choiceInset: CGFloat { 6 }
  private static var rowInset: CGFloat { SettingsStageMetrics.rowInset }
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let title { Text(title) }
      ScrollViewReader { reader in
        ScrollView(.horizontal) {
          HStack(alignment: .top, spacing: spacing) {
            choices()
          }
          .padding(.horizontal, Self.rowInset)
          .padding(.vertical, Self.choiceInset)
        }
        .scrollIndicators(.never)
        .onAppear {
          guard let chosen else { return }
          reader.scrollTo(chosen, anchor: .center)
        }
      }
      .padding(.horizontal, -Self.rowInset)
      .accessibilityIdentifier(identifier)
    }
    .padding(.vertical, title == nil ? 0 : 8)
  }
}

struct RingedChoice<Picture: View>: View {
  let title: String
  let isChosen: Bool
  var help: String?
  var diameter: CGFloat = 52
  var tile: (size: CGSize, corner: CGFloat)?
  let action: () -> Void
  @ViewBuilder let picture: (_ presses: Int) -> Picture
  @State private var isHovered = false
  @State private var presses = 0

  static var ringGap: CGFloat { 3 }
  static var ringWidth: CGFloat { 2.5 }

  private var size: CGSize { tile?.size ?? CGSize(width: diameter, height: diameter) }

  var body: some View {
    Button {
      presses += 1
      action()
    } label: {
      VStack(spacing: 7) {
        picture(presses)
          .frame(width: size.width, height: size.height)
          .padding(Self.ringGap + Self.ringWidth)
          .overlay(
            ring
              .opacity(isChosen ? 1 : 0)
              .scaleEffect(isChosen ? 1 : 0.9)
          )
          .scaleEffect(scale)
          .animation(.spring(duration: 0.35, bounce: 0.35), value: isChosen)
          .animation(.spring(duration: 0.3, bounce: 0.4), value: isHovered)
        Text(title)
          .font(BolttyInterfaceTypography.callout)
          .foregroundStyle(labelInk)
          .fixedSize()
          .padding(.horizontal, 7)
          .padding(.vertical, 1.5)
          .background(Capsule().fill(Color.bolttyAccent.opacity(isChosen ? 1 : 0)))
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(RingedChoiceStyle())
    .onHover { isHovered = $0 }
    .help(help ?? "")
    .accessibilityLabel(title)
    .accessibilityValue(isChosen ? String(localized: "Selected") : "")
  }

  private var labelInk: Color { isChosen ? Color.bolttyOnAccent : .secondary }

  @ViewBuilder
  private var ring: some View {
    if let tile {
      RoundedRectangle(cornerRadius: tile.corner + Self.ringGap + Self.ringWidth, style: .continuous)
        .strokeBorder(Color.bolttyAccent, lineWidth: Self.ringWidth)
    } else {
      Circle().strokeBorder(Color.bolttyAccent, lineWidth: Self.ringWidth)
    }
  }

  private var scale: CGFloat {
    guard !MotionPreferences.reduceMotion, isHovered, !isChosen else { return 1 }
    return 1 + 3 / max(size.width, size.height)
  }
}

private struct RingedChoiceStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed && !MotionPreferences.reduceMotion ? 0.94 : 1)
      .animation(.spring(duration: 0.25, bounce: 0.3), value: configuration.isPressed)
      .pointerStyle(.link)
  }
}
