import AppKit

@MainActor
enum RepeatMenu {
  static func item(
    _ repetition: AutomationRepetition,
    calendar: Calendar = .current,
    choose: @escaping (AutomationSchedule?) -> Void,
    runNow: (() -> Void)?
  ) -> NSMenuItem {
    let item = NSMenuItem(title: AutomationWords.repeatTitle, action: nil, keyEquivalent: "")
    item.submenu = menu(repetition, calendar: calendar, choose: choose, runNow: runNow)
    return item
  }

  static func menu(
    _ repetition: AutomationRepetition,
    calendar: Calendar = .current,
    choose: @escaping (AutomationSchedule?) -> Void,
    runNow: (() -> Void)?
  ) -> NSMenu {
    let current = repetition.schedule
    let anchor = calendar.dateComponents([.hour, .minute, .weekday], from: repetition.anchor)
    let time = current?.time ?? (anchor.hour ?? 9, anchor.minute ?? 0)
    let weekday: Int = {
      if case let .daily(_, _, days)? = current, days.count == 1, let only = days.first { return only }
      return anchor.weekday ?? 2
    }()
    let chosen = ChosenTime(hour: time.hour, minute: time.minute)
    let menu = NSMenu(title: AutomationWords.repeatTitle)
    menu.autoenablesItems = false
    func add(_ title: String, _ schedule: @escaping (ChosenTime) -> AutomationSchedule) {
      let row = WorkingDirectoryMenuItem(title: title) { choose(schedule(chosen)) }
      row.state = current == schedule(chosen) ? .on : .off
      menu.addItem(row)
    }
    add(AutomationWords.everyDay) { .daily(hour: $0.hour, minute: $0.minute, weekdays: AutomationSchedule.everyDay) }
    add(AutomationWords.everyWeekday) { .daily(hour: $0.hour, minute: $0.minute, weekdays: AutomationSchedule.weekdays) }
    add(AutomationWords.everyWeek(on: weekday, calendar: calendar)) {
      .daily(hour: $0.hour, minute: $0.minute, weekdays: [weekday])
    }
    add(AutomationWords.everyHour) { _ in AutomationSchedule.hourly }

    if current != AutomationSchedule.hourly {
      menu.addItem(.separator())
      let row = NSMenuItem()
      row.view = RepeatTimeView(hour: time.hour, minute: time.minute, calendar: calendar) { hour, minute in
        chosen.hour = hour
        chosen.minute = minute
        if let current { choose(current.at(hour: hour, minute: minute)) }
      }
      menu.addItem(row)
    }

    if current != nil {
      menu.addItem(.separator())
      if let paused = repetition.pausedBecause {
        let note = NSMenuItem(title: AutomationWords.skip(paused), action: nil, keyEquivalent: "")
        note.isEnabled = false
        menu.addItem(note)
      }
      if let runNow { menu.addItem(WorkingDirectoryMenuItem(title: AutomationWords.runNow) { runNow() }) }
      menu.addItem(WorkingDirectoryMenuItem(title: AutomationWords.dontRepeat) { choose(nil) })
    }
    return menu
  }
}

@MainActor
final class ChosenTime {
  var hour: Int
  var minute: Int

  init(hour: Int, minute: Int) {
    self.hour = hour
    self.minute = minute
  }
}

final class RepeatTimeView: NSView {
  private let label = NSTextField(labelWithString: AutomationWords.timeTitle)
  private let picker = NSDatePicker()
  private let changed: (Int, Int) -> Void
  private let calendar: Calendar

  init(hour: Int, minute: Int, calendar: Calendar, changed: @escaping (Int, Int) -> Void) {
    self.changed = changed
    self.calendar = calendar
    super.init(frame: NSRect(x: 0, y: 0, width: 220, height: 30))
    label.font = .menuFont(ofSize: 0)
    label.textColor = .labelColor
    addSubview(label)
    picker.datePickerStyle = .textFieldAndStepper
    picker.datePickerElements = .hourMinute
    picker.isBezeled = false
    picker.isBordered = false
    picker.drawsBackground = false
    picker.font = .menuFont(ofSize: 0)
    picker.calendar = calendar
    picker.dateValue = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
    picker.target = self
    picker.action = #selector(pick)
    addSubview(picker)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layout() {
    super.layout()
    let pickerSize = picker.fittingSize
    picker.frame = NSRect(
      x: bounds.width - pickerSize.width - 12, y: ((bounds.height - pickerSize.height) / 2).rounded(),
      width: pickerSize.width, height: pickerSize.height)
    let labelSize = label.fittingSize
    label.frame = NSRect(
      x: 14, y: ((bounds.height - labelSize.height) / 2).rounded(),
      width: max(0, picker.frame.minX - 30), height: labelSize.height)
  }

  @objc private func pick() {
    let parts = calendar.dateComponents([.hour, .minute], from: picker.dateValue)
    changed(parts.hour ?? 0, parts.minute ?? 0)
  }
}
