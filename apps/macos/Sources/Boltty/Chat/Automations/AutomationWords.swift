import Foundation

enum AutomationWords {
  static let repeatTitle = String(localized: "Repeat")
  static let everyDay = String(localized: "Every Day")
  static let everyWeekday = String(localized: "Every Weekday")
  static let everyHour = String(localized: "Every Hour")
  static let dontRepeat = String(localized: "Don't Repeat")
  static let runNow = String(localized: "Run Now")
  static let timeTitle = String(localized: "Time")

  static func everyWeek(on weekday: Int, calendar: Calendar = .current) -> String {
    String(localized: "Every Week on \(calendar.standaloneWeekdaySymbols[weekday - 1])")
  }

  static func schedule(_ schedule: AutomationSchedule, calendar: Calendar = .current, locale: Locale = .current) -> String {
    switch schedule {
    case let .daily(hour, minute, weekdays):
      let at = time(hour: hour, minute: minute, calendar: calendar, locale: locale)
      if weekdays == AutomationSchedule.everyDay { return String(localized: "Every day at \(at)") }
      if weekdays == AutomationSchedule.weekdays { return String(localized: "Weekdays at \(at)") }
      let days = orderedWeekdays(weekdays, calendar: calendar)
        .map { calendar.standaloneWeekdaySymbols[$0 - 1] }
        .joined(separator: ", ")
      return String(localized: "Every week on \(days) at \(at)")
    case .every:
      return String(localized: "Every hour")
    }
  }

  static func chip(_ schedule: AutomationSchedule, calendar: Calendar = .current, locale: Locale = .current) -> String {
    switch schedule {
    case let .daily(hour, minute, weekdays):
      let at = time(hour: hour, minute: minute, calendar: calendar, locale: locale)
      if weekdays == AutomationSchedule.everyDay {
        return String(localized: "repeat.chip.daily", defaultValue: "Daily \(at)",
                      comment: "Repeat chip in the composer: every day at this time")
      }
      if weekdays == AutomationSchedule.weekdays {
        return String(localized: "repeat.chip.weekdays", defaultValue: "Weekdays \(at)",
                      comment: "Repeat chip in the composer: Monday to Friday at this time")
      }
      if weekdays.count == 1, let day = weekdays.first {
        let name = calendar.shortStandaloneWeekdaySymbols[day - 1]
        return String(localized: "repeat.chip.week", defaultValue: "\(name) \(at)",
                      comment: "Repeat chip in the composer: a short weekday name, then the time")
      }
      return String(localized: "repeat.chip.weekly", defaultValue: "Weekly \(at)",
                    comment: "Repeat chip in the composer: on some weekdays at this time")
    case .every:
      return String(localized: "repeat.chip.hourly", defaultValue: "Hourly",
                    comment: "Repeat chip in the composer: every hour")
    }
  }

  static func caption(for repetition: AutomationRepetition, now: Date = Date()) -> String? {
    guard let schedule = repetition.schedule else { return nil }
    let when = self.schedule(schedule)
    if let paused = repetition.pausedBecause { return "\(when) · \(skip(paused))" }
    guard let next = schedule.next(after: now) else { return when }
    return "\(when) · \(self.next(next, now: now))"
  }

  static func next(_ date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
    let at = time(date, locale: locale)
    if calendar.isDate(date, inSameDayAs: now) { return String(localized: "Next today at \(at)") }
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
      return String(localized: "Next tomorrow at \(at)")
    }
    return String(localized: "Next \(day(date, locale: locale)) at \(at)")
  }

  static func skip(_ skip: AutomationRun.Skip) -> String {
    switch skip {
    case .missed: String(localized: "Missed while this Mac was asleep")
    case .stillWorking: String(localized: "Skipped: the last run was still going")
    case .noAgent: String(localized: "Skipped: no agent was ready")
    case .agentSpent: String(localized: "Skipped: the agent's limit was used up")
    case .folderGone: String(localized: "Paused: its folder is gone")
    case .failedTooOften: String(localized: "Paused after three failures in a row")
    case .byPerson: String(localized: "automation.paused.byPerson", defaultValue: "Paused", comment: "An automation the person switched off in the chat list")
    }
  }

  static func orderedWeekdays(_ weekdays: Set<Int>, calendar: Calendar = .current) -> [Int] {
    (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }.filter(weekdays.contains)
  }

  static func time(hour: Int, minute: Int, calendar: Calendar = .current, locale: Locale = .current) -> String {
    let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
    return time(date, locale: locale)
  }

  static func time(_ date: Date, locale: Locale = .current) -> String {
    formatter("jmm", locale: locale).string(from: date)
  }

  static func day(_ date: Date, locale: Locale = .current) -> String {
    formatter("EEEMMMd", locale: locale).string(from: date)
  }

  private static func formatter(_ template: String, locale: Locale) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.setLocalizedDateFormatFromTemplate(template)
    return formatter
  }
}
