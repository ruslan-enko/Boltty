import SwiftUI

struct AutomationsSettingsPage: View {
  @ObservedObject var model: BolttyAISettingsModel

  var body: some View {
    if let store = model.automations {
      AutomationsList(store: store, open: model.openAutomation, start: model.startSuggestion)
    }
  }
}

private struct AutomationsList: View {
  @ObservedObject var store: AutomationStore
  let open: ((UUID) -> Void)?
  let start: ((AutomationSuggestion) -> Void)?

  var body: some View {
    Form {
      Section {
        let repeating = store.automations.filter(\.repeats)
        if repeating.isEmpty {
          SettingsNote(String(localized: "todo.settings.empty", defaultValue: "To-dos that repeat are listed here.",
                              comment: "Settings, To-Dos page, while no to-do repeats"))
        } else {
          ForEach(repeating) { automation in
            AutomationRow(automation: automation, store: store, open: open)
          }
        }
      }
      let added = AutomationSuggestion.added(among: store.automations)
      let offered = AutomationSuggestion.all.filter { !added.contains($0.id) }
      if !offered.isEmpty {
        Section(String(localized: "automations.suggestions", defaultValue: "Suggestions", comment: "Heading over ready-made to-dos in Settings")) {
          ForEach(offered) { suggestion in
            SuggestionRow(suggestion: suggestion) { start?(suggestion) }
          }
        }
      }
    }
    .settingsGroupedPage()
    .disabled(store.isReadOnly)
  }
}

private enum Frequency: Hashable {
  case everyDay, weekdays, weekly, hourly, none
}

private struct AutomationRow: View {
  let automation: Automation
  @ObservedObject var store: AutomationStore
  let open: ((UUID) -> Void)?

  private var weekday: Int {
    if case let .daily(_, _, days) = automation.schedule, days.count == 1, let only = days.first { return only }
    return Calendar.current.component(.weekday, from: automation.createdAt)
  }

  private var frequency: Frequency {
    switch automation.schedule {
    case .every: .hourly
    case .once, nil: .none
    case let .daily(_, _, days):
      days == AutomationSchedule.everyDay ? .everyDay : days == AutomationSchedule.weekdays ? .weekdays : .weekly
    }
  }

  private var time: (hour: Int, minute: Int) { automation.schedule?.time ?? (9, 0) }

  var body: some View {
    HStack(spacing: 12) {
      Button { open?(automation.id) } label: {
        VStack(alignment: .leading, spacing: 2) {
          Text(automation.shownName)
            .lineLimit(1)
          Text(AutomationWords.caption(for: AutomationRepetition(
            schedule: automation.schedule, anchor: automation.createdAt,
            pausedBecause: automation.pausedBecause)) ?? "")
            .font(BolttyInterfaceTypography.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .pointerStyle(.link)
      .help(String(localized: "Open Chat"))

      Picker("Repeat", selection: Binding(get: { frequency }, set: choose)) {
        Text(AutomationWords.everyDay).tag(Frequency.everyDay)
        Text(AutomationWords.everyWeekday).tag(Frequency.weekdays)
        Text(AutomationWords.everyWeek(on: weekday)).tag(Frequency.weekly)
        Text(AutomationWords.everyHour).tag(Frequency.hourly)
        Divider()
        Text(AutomationWords.dontRepeat).tag(Frequency.none)
      }
      .labelsHidden()
      .pickerStyle(.menu)
      .fixedSize()

      if frequency != .hourly {
        DatePicker("Time", selection: Binding(
          get: { Calendar.current.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: Date()) ?? Date() },
          set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            store.reschedule(automation.id, to: automation.schedule?.at(hour: parts.hour ?? 9, minute: parts.minute ?? 0))
          }), displayedComponents: .hourAndMinute)
          .labelsHidden()
          .fixedSize()
      }
    }
  }

  private func choose(_ frequency: Frequency) {
    let (hour, minute) = time
    switch frequency {
    case .everyDay: store.reschedule(automation.id, to: .daily(hour: hour, minute: minute, weekdays: AutomationSchedule.everyDay))
    case .weekdays: store.reschedule(automation.id, to: .daily(hour: hour, minute: minute, weekdays: AutomationSchedule.weekdays))
    case .weekly: store.reschedule(automation.id, to: .daily(hour: hour, minute: minute, weekdays: [weekday]))
    case .hourly: store.reschedule(automation.id, to: AutomationSchedule.hourly)
    case .none: store.delete(automation.id)
    }
  }
}

struct AutomationSuggestion: Identifiable {
  let id: String
  let icon: BolttyIcon
  let name: String
  /// What it does, in a few words under its name.
  let says: String
  let request: String
  let schedule: AutomationSchedule

  static func added(among automations: [Automation]) -> Set<String> {
    Set(all.filter { suggestion in automations.contains { $0.request == suggestion.request } }.map(\.id))
  }

  static let all: [AutomationSuggestion] = [
    AutomationSuggestion(
      id: "git", icon: .gitBranch,
      name: String(localized: "suggestion.git.name", defaultValue: "Unfinished Work", comment: "A ready-made to-do's name"),
      says: String(localized: "suggestion.git.says", defaultValue: "Finds work not committed or pushed",
                   comment: "What the ready-made to-do 'Unfinished Work' does, under its name on one line: at most six words"),
      request: "Find the git repositories in my home folder that have uncommitted changes or commits not pushed yet, and list them with one line each on what is left.",
      schedule: .daily(hour: 18, minute: 0, weekdays: AutomationSchedule.weekdays)),
    AutomationSuggestion(
      id: "downloads", icon: .folder,
      name: String(localized: "suggestion.downloads.name", defaultValue: "Downloads Clean-Up", comment: "A ready-made to-do's name"),
      says: String(localized: "suggestion.downloads.says", defaultValue: "Lists old files that look safe to delete",
                   comment: "What the ready-made to-do 'Downloads Clean-Up' does, under its name on one line: at most six words"),
      request: "Look through my Downloads folder and list what is older than a month and looks safe to delete, biggest first. Don't delete anything.",
      schedule: .daily(hour: 9, minute: 0, weekdays: [2])),
    AutomationSuggestion(
      id: "disk", icon: .hexGrid,
      name: String(localized: "suggestion.disk.name", defaultValue: "Disk Space", comment: "A ready-made to-do's name"),
      says: String(localized: "suggestion.disk.says", defaultValue: "Says what is free and what takes room",
                   comment: "What the ready-made to-do 'Disk Space' does, under its name on one line: at most six words"),
      request: "Tell me how much free space this Mac's disk has, and which folders in my home folder take the most room.",
      schedule: .daily(hour: 9, minute: 0, weekdays: [6])),
  ]
}

private struct SuggestionRow: View {
  let suggestion: AutomationSuggestion
  let start: () -> Void

  var body: some View {
    Button(action: start) {
      HStack(spacing: 10) {
        BolttyIconView(icon: suggestion.icon, size: 18)
          .foregroundStyle(.secondary)
        VStack(alignment: .leading, spacing: 2) {
          Text(suggestion.name)
          Text(AutomationWords.schedule(suggestion.schedule))
            .foregroundStyle(.secondary)
            .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .pointerStyle(.link)
    .help(suggestion.request)
  }
}
