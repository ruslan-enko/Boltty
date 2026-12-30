import Foundation

enum AutomationWords {
  static let repeatTitle = String(localized: "Repeat")
  static let everyDay = String(localized: "Every Day")
  static let everyWeekday = String(localized: "Every Weekday")
  static let everyHour = String(localized: "Every Hour")
  static let dontRepeat = String(localized: "Don't Repeat")
  static let timeTitle = String(localized: "Time")
  static let once = String(localized: "todo.once", defaultValue: "Once",
                           comment: "A to-do that runs one time, at a day and time: a choice in its When menu, and the line under its name")
  static let start = String(localized: "todo.now", defaultValue: "Start Now",
                            comment: "An agent starts on a to-do at once: its button, its menu item, and the choice for a new one")
  static let resume = String(localized: "todo.resume", defaultValue: "Resume",
                             comment: "Button on a paused repeating to-do, and its menu item: it runs again on its schedule")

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
    case let .once(date):
      return "\(day(date, locale: locale)), \(time(date, locale: locale))"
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
    case let .once(date):
      let at = time(date, locale: locale)
      let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: date).day ?? 0
      return (0..<7).contains(days)
        ? "\(calendar.shortStandaloneWeekdaySymbols[calendar.component(.weekday, from: date) - 1]) \(at)"
        : "\(formatter("MMMd", locale: locale).string(from: date)) \(at)"
    }
  }

  static func caption(for repetition: AutomationRepetition, now: Date = Date()) -> String? {
    guard let schedule = repetition.schedule else { return nil }
    if let paused = repetition.pausedBecause { return skip(paused) }
    return schedule.next(after: now).map { next($0, now: now) }
  }

  static func next(_ date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
    let at = time(date, locale: locale)
    if calendar.isDate(date, inSameDayAs: now) { return String(localized: "Next today at \(at)") }
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
      return String(localized: "Next tomorrow at \(at)")
    }
    return String(localized: "Next \(day(date, locale: locale)) at \(at)")
  }

  static func back(_ date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
    let at = time(date, locale: locale)
    if calendar.isDate(date, inSameDayAs: now) {
      return String(localized: "todo.back.today", defaultValue: "Back today at \(at)",
                    comment: "Under a repeating to-do just ticked off: when it is on the list again")
    }
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
      return String(localized: "todo.back.tomorrow", defaultValue: "Back tomorrow at \(at)",
                    comment: "Under a repeating to-do just ticked off: when it is on the list again")
    }
    return String(localized: "todo.back.day", defaultValue: "Back \(day(date, locale: locale)) at \(at)",
                  comment: "Under a repeating to-do just ticked off: a day such as 'Mon, Jan 4', then a time")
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

  static func waiting(_ skip: AutomationRun.Skip) -> String {
    switch skip {
    case .noAgent: String(localized: "todo.waits.agent", defaultValue: "Waits for an agent",
                          comment: "Under a one-time to-do whose time has come while no agent is ready")
    case .agentSpent: String(localized: "todo.waits.limit", defaultValue: "Waits for the limit to reset",
                             comment: "Under a one-time to-do whose time has come while its agent's limit is used up")
    case .stillWorking: String(localized: "todo.waits.run", defaultValue: "Waits for its last run to end",
                               comment: "Under a one-time to-do whose time has come while its last run still works")
    case .folderGone: folderGone
    case .missed, .failedTooOften, .byPerson: Self.skip(skip)
    }
  }

  static let folderGone = String(localized: "todo.folderGone", defaultValue: "Its folder is gone",
                                 comment: "Under a to-do that can't start, beside Choose Folder…")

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

  static func dayName(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
    if calendar.isDate(date, inSameDayAs: now) {
      return String(localized: "todo.today", defaultValue: "Today", comment: "The day a one-time to-do runs, in a menu")
    }
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
      return String(localized: "todo.tomorrow", defaultValue: "Tomorrow", comment: "The day a one-time to-do runs, in a menu")
    }
    let name = calendar.standaloneWeekdaySymbols[calendar.component(.weekday, from: date) - 1]
    return name.prefix(1).uppercased() + name.dropFirst()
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
