import AppKit

@MainActor
enum ToDoMenu {
  static let dayTitle = String(localized: "todo.day", defaultValue: "Day", comment: "Beside a date field in the menu that says when a one-time to-do runs")
  static let editTitle = String(localized: "todo.edit", defaultValue: "Edit…", comment: "A to-do's menu item: change its words, agent, time or folder")
  static let pauseTitle = String(localized: "todo.pause", defaultValue: "Pause", comment: "A repeating to-do's menu item: it does not run until resumed")
  static let deleteTitle = String(localized: "todo.delete", defaultValue: "Delete To-Do", comment: "A to-do's menu item")
  static let automaticTitle = String(localized: "Automatic")
  private static let daysAhead = 7
  private static let morning = 9

  static func when(
    _ current: AutomationSchedule?, now: Date = Date(), calendar: Calendar = .current,
    choose: @escaping (AutomationSchedule) -> Void
  ) -> NSMenu {
    let at: Date = if case let .once(date)? = current { date } else {
      calendar.date(
        bySettingHour: current?.time?.hour ?? morning, minute: current?.time?.minute ?? 0, second: 0, of: now) ?? now
    }
    let repeating = current.flatMap { $0.repeats ? $0 : nil }
    let menu = RepeatMenu.menu(
      AutomationRepetition(schedule: repeating, anchor: at, pausedBecause: nil), calendar: calendar,
      stops: false, choose: { if let schedule = $0 { choose(schedule) } }, runNow: nil)
    let once = NSMenuItem(title: AutomationWords.once, action: nil, keyEquivalent: "")
    once.submenu = days(current, at: at, now: now, calendar: calendar, choose: choose)
    once.state = current?.repeats == false ? .on : .off
    menu.insertItem(once, at: 0)
    menu.insertItem(.separator(), at: 1)
    return menu
  }

  private static func days(
    _ current: AutomationSchedule?, at: Date, now: Date, calendar: Calendar, choose: @escaping (AutomationSchedule) -> Void
  ) -> NSMenu {
    let menu = NSMenu(title: AutomationWords.once)
    menu.autoenablesItems = false
    let time = calendar.dateComponents([.hour, .minute], from: at)
    let chosen = ChosenTime(hour: time.hour ?? morning, minute: time.minute ?? 0)
    let chosenDay: Date? = if case let .once(date)? = current { date } else { nil }
    func moment(on day: Date) -> Date {
      let there = calendar.date(bySettingHour: chosen.hour, minute: chosen.minute, second: 0, of: day) ?? day
      return there > now ? there : nextHour(after: now, calendar: calendar)
    }
    for offset in 0..<daysAhead {
      guard let day = calendar.date(byAdding: .day, value: offset, to: now) else { continue }
      let item = WorkingDirectoryMenuItem(title: AutomationWords.dayName(day, now: now, calendar: calendar)) {
        choose(.once(moment(on: day)))
      }
      item.state = chosenDay.map { calendar.isDate($0, inSameDayAs: day) } == true ? .on : .off
      menu.addItem(item)
    }
    menu.addItem(.separator())
    let day = NSMenuItem()
    day.view = RepeatTimeView(
      dayTitle, date: chosenDay ?? moment(on: now), elements: .yearMonthDay, from: now, calendar: calendar
    ) { date in choose(.once(moment(on: date))) }
    menu.addItem(day)
    let clock = NSMenuItem()
    clock.view = RepeatTimeView(hour: chosen.hour, minute: chosen.minute, calendar: calendar) { hour, minute in
      (chosen.hour, chosen.minute) = (hour, minute)
      if let chosenDay { choose(.once(moment(on: chosenDay))) }
    }
    menu.addItem(clock)
    return menu
  }

  private static func nextHour(after now: Date, calendar: Calendar) -> Date {
    calendar.nextDate(after: now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(3600)
  }

  static func agents(_ agents: [AgentId], chosen: AgentId?, choose: @escaping (AgentId?) -> Void) -> NSMenu {
    let menu = NSMenu(title: ToDoMenu.automaticTitle)
    menu.autoenablesItems = false
    let automatic = WorkingDirectoryMenuItem(title: ToDoMenu.automaticTitle) { choose(nil) }
    automatic.state = chosen == nil ? .on : .off
    menu.addItem(automatic)
    menu.addItem(.separator())
    for agent in agents {
      let item = WorkingDirectoryMenuItem(title: agent.shortDisplayName) { choose(agent) }
      item.image = ForkInMenu.face(of: agent)
      if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
      item.state = chosen == agent ? .on : .off
      menu.addItem(item)
    }
    return menu
  }

  struct Actions {
    var openChat: (() -> Void)?
    var start, edit, delete: () -> Void
    var setPaused: (Bool) -> Void
  }

  static func toDo(_ toDo: Automation, _ actions: Actions) -> NSMenu {
    let menu = NSMenu(title: toDo.shownName)
    menu.autoenablesItems = false
    if let open = actions.openChat {
      menu.addItem(WorkingDirectoryMenuItem(title: AgentPaletteController.openChatTitle, handler: open))
    }
    menu.addItem(WorkingDirectoryMenuItem(
      title: toDo.repeats ? AutomationWords.runNow : AutomationWords.start, handler: actions.start))
    menu.addItem(WorkingDirectoryMenuItem(title: editTitle, handler: actions.edit))
    if toDo.repeats || toDo.isPaused {
      let pauses = !toDo.isPaused
      menu.addItem(WorkingDirectoryMenuItem(title: pauses ? pauseTitle : AutomationWords.resume) {
        actions.setPaused(pauses)
      })
    }
    menu.addItem(.separator())
    let delete = WorkingDirectoryMenuItem(title: deleteTitle, handler: actions.delete)
    delete.keyEquivalent = "\u{8}"
    delete.keyEquivalentModifierMask = [.command]
    menu.addItem(delete)
    return menu
  }
}
