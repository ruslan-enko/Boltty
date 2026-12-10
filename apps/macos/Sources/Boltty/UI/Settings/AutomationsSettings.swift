import SwiftUI

struct AutomationsSettingsPage: View {
  @ObservedObject var model: BolttyAISettingsModel

  var body: some View {
    if let store = model.automations {
      AutomationsList(store: store, open: model.openAutomation)
    }
  }
}

private struct AutomationsList: View {
  @ObservedObject var store: AutomationStore
  let open: ((UUID) -> Void)?

  var body: some View {
    Form {
      Section {
        if store.automations.isEmpty {
          SettingsNote(String(localized: "Press the clock at the top of a chat, or choose Repeat in its menu, and it runs again by itself."))
        } else {
          ForEach(store.automations) { automation in
            AutomationRow(automation: automation, store: store, open: open)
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
    case let .daily(_, _, days):
      days == AutomationSchedule.everyDay ? .everyDay : days == AutomationSchedule.weekdays ? .weekdays : .weekly
    }
  }

  private var time: (hour: Int, minute: Int) { automation.schedule.time ?? (9, 0) }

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
            store.reschedule(automation.id, to: automation.schedule.at(hour: parts.hour ?? 9, minute: parts.minute ?? 0))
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
