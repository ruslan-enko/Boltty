import Foundation

struct RepeatMention: Equatable {
  let title: String
  let schedule: AutomationSchedule
  var keywords: [String] = []

  static let shortestQuery = 2
  private static let englishWords = ["repeat", "schedule", "automation"]

  static func matching(_ query: String, now: Date = Date(), calendar: Calendar = .current) -> [RepeatMention] {
    let typed = fold(query.trimmingCharacters(in: .whitespaces))
    guard typed.count >= shortestQuery else { return [] }
    let all = choices(now: now, calendar: calendar)
    if words(AutomationWords.repeatTitle).contains(where: { $0.hasPrefix(typed) })
      || englishWords.contains(where: { $0.hasPrefix(typed) }) {
      return all
    }
    return all.filter { (words($0.title) + $0.keywords).contains { $0.hasPrefix(typed) } }
  }

  static func choices(now: Date = Date(), calendar: Calendar = .current) -> [RepeatMention] {
    let at = calendar.dateComponents([.hour, .minute, .weekday], from: now)
    let hour = at.hour ?? 9
    let minute = at.minute ?? 0
    let weekday = at.weekday ?? 2
    return [
      RepeatMention(title: AutomationWords.everyDay,
                    schedule: .daily(hour: hour, minute: minute, weekdays: AutomationSchedule.everyDay),
                    keywords: ["every", "day", "daily"]),
      RepeatMention(title: AutomationWords.everyWeekday,
                    schedule: .daily(hour: hour, minute: minute, weekdays: AutomationSchedule.weekdays),
                    keywords: ["every", "weekdays"]),
      RepeatMention(title: AutomationWords.everyWeek(on: weekday, calendar: calendar),
                    schedule: .daily(hour: hour, minute: minute, weekdays: [weekday]),
                    keywords: ["every", "week", "weekly"]),
      RepeatMention(title: AutomationWords.everyHour, schedule: AutomationSchedule.hourly,
                    keywords: ["every", "hour", "hourly"]),
    ]
  }

  private static func words(_ text: String) -> [String] {
    fold(text).split(whereSeparator: { !$0.isLetter }).map(String.init)
  }

  private static func fold(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
  }
}
