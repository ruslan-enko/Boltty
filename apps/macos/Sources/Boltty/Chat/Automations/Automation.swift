import Foundation

struct Automation: Codable, Identifiable, Equatable, Sendable {
  let id: UUID
  var name: String
  var request: String
  var providerID: String?
  var model: ModelSelection?
  var reasoningEffort: String?
  var permissionMode: String?
  var readOnly = false
  var workingDirectory: String
  var schedule: AutomationSchedule?
  var createdAt: Date
  var handledThrough: Date?
  var runs: [AutomationRun] = []
  var pausedBecause: AutomationRun.Skip?
  var scheduledAt: Date?
  var tickedThrough: Date?
  var tickedAt: Date?

  private enum CodingKeys: String, CodingKey {
    case id, name, request, providerID, model, reasoningEffort, permissionMode, readOnly, workingDirectory, schedule
    case createdAt, handledThrough, runs, pausedBecause, scheduledAt, tickedAt
    case tickedThrough = "skips"
  }

  static let keptRuns = 30
  static let failuresBeforePause = 3

  init(
    id: UUID = UUID(),
    name: String,
    request: String,
    providerID: String? = nil,
    model: ModelSelection? = nil,
    reasoningEffort: String? = nil,
    permissionMode: String? = nil,
    readOnly: Bool = false,
    workingDirectory: String,
    schedule: AutomationSchedule?,
    createdAt: Date = Date()
  ) {
    self.id = id
    self.name = name
    self.request = request
    self.providerID = providerID
    self.model = model
    self.reasoningEffort = reasoningEffort
    self.permissionMode = permissionMode
    self.readOnly = readOnly
    self.workingDirectory = workingDirectory
    self.schedule = schedule
    self.createdAt = createdAt
  }

  var isPaused: Bool { pausedBecause != nil }

  var repeats: Bool { schedule?.repeats ?? false }

  var hasRequest: Bool { !request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

  var lastRun: AutomationRun? { runs.last { $0.conversationID != nil } }

  var standing: UUID? { lastRun.flatMap { $0.stands == true ? $0.conversationID : nil } }

  var shownName: String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? ChatTitle.clean(request) : trimmed
  }

  /// A one-off that could not start still has its time to come.
  mutating func record(_ run: AutomationRun) {
    if repeats || run.started != nil { handledThrough = max(handledThrough ?? .distantPast, run.due) }
    if run.skipped != nil, let last = runs.last, last.skipped == run.skipped, last.due == run.due { return }
    runs.append(run)
    if runs.count > Self.keptRuns { runs.removeFirst(runs.count - Self.keptRuns) }
  }

  func isOverdue(at now: Date) -> Bool {
    guard !repeats, case .run = due(at: now) else { return false }
    return true
  }

  var hasRunAsScheduled: Bool {
    guard let started = lastRun?.started else { return lastRun != nil }
    return started >= scheduledAt ?? .distantPast
  }

  var lacksFolder: Bool { pausedBecause == .folderGone || !repeats && runs.last?.skipped == .folderGone }

  mutating func move(to folder: String) {
    workingDirectory = folder
    if pausedBecause == .folderGone { pausedBecause = nil }
    runs.removeAll { $0.skipped == .folderGone }
  }

  mutating func tickOff(_ isTicked: Bool, now: Date, calendar: Calendar = .current) {
    guard repeats else { return tickedAt = isTicked ? now : nil }
    if isTicked {
      tickedThrough = next(after: now, calendar: calendar)
    } else {
      let before = tickedThrough.flatMap { schedule?.last(before: $0, calendar: calendar) }
      tickedThrough = before.flatMap { $0 > now ? $0 : nil }
    }
  }

  /// What a run came to is kept with it: its chat may be gone, or not read yet.
  mutating func finish(chat: UUID, said: String?, failed: Bool, why: AgentFailureReport.Brief? = nil) {
    guard let index = runs.lastIndex(where: { $0.conversationID == chat }) else { return }
    (runs[index].said, runs[index].failed, runs[index].why) = (said, failed, why)
  }

  mutating func stand(_ stands: Bool, chat: UUID) {
    guard let index = runs.lastIndex(where: { $0.conversationID == chat }) else { return }
    runs[index].stands = stands
  }

  private var handled: Date { max(handledThrough ?? createdAt, tickedThrough ?? .distantPast) }

  func next(after now: Date, calendar: Calendar = .current) -> Date? {
    guard !isPaused, tickedAt == nil else { return nil }
    return schedule?.next(after: max(handled, now), calendar: calendar)
  }
}

struct AutomationRun: Codable, Equatable, Sendable {
  enum Skip: String, Codable, Equatable, Sendable {
    case missed
    case stillWorking
    case noAgent
    case agentSpent
    case folderGone
    case failedTooOften
    case byPerson
  }

  var due: Date
  var started: Date?
  var conversationID: UUID?
  /// A run stored before to-dos has none.
  var stands: Bool?
  var providerID: String?
  var skipped: Skip?
  var said: String?
  var failed: Bool?
  var why: AgentFailureReport.Brief?
}

enum AutomationSchedule: Codable, Equatable, Hashable, Sendable {
  case daily(hour: Int, minute: Int, weekdays: Set<Int>)
  case every(minutes: Int)
  case once(Date)

  static let everyDay: Set<Int> = Set(1...7)
  static let weekdays: Set<Int> = Set(2...6)
  static let hourly = AutomationSchedule.every(minutes: 60)

  var repeats: Bool { if case .once = self { false } else { true } }

  var time: (hour: Int, minute: Int)? {
    if case let .daily(hour, minute, _) = self { return (hour, minute) }
    return nil
  }

  func at(hour: Int, minute: Int) -> AutomationSchedule {
    if case let .daily(_, _, weekdays) = self { return .daily(hour: hour, minute: minute, weekdays: weekdays) }
    return .daily(hour: hour, minute: minute, weekdays: Self.everyDay)
  }

  func next(after date: Date, calendar: Calendar = .current) -> Date? {
    switch self {
    case let .daily(hour, minute, weekdays):
      guard !weekdays.isEmpty else { return nil }
      let start = calendar.startOfDay(for: date)
      for offset in 0...8 {
        guard let day = calendar.date(byAdding: .day, value: offset, to: start),
              weekdays.contains(calendar.component(.weekday, from: day)),
              let at = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
              at > date
        else { continue }
        return at
      }
      return nil
    case let .every(minutes):
      guard minutes > 0 else { return nil }
      let start = calendar.startOfDay(for: date)
      let elapsed = calendar.dateComponents([.minute], from: start, to: date).minute ?? 0
      return calendar.date(byAdding: .minute, value: (elapsed / minutes + 1) * minutes, to: start)
    case let .once(at):
      return at > date ? at : nil
    }
  }

  func last(before date: Date, calendar: Calendar = .current) -> Date? {
    switch self {
    case let .daily(hour, minute, weekdays):
      let start = calendar.startOfDay(for: date)
      for offset in 0...8 {
        guard let day = calendar.date(byAdding: .day, value: -offset, to: start),
              weekdays.contains(calendar.component(.weekday, from: day)),
              let at = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
              at < date
        else { continue }
        return at
      }
      return nil
    case let .every(minutes):
      return next(after: date.addingTimeInterval(-1), calendar: calendar)
        .flatMap { calendar.date(byAdding: .minute, value: -minutes, to: $0) }
    case .once:
      return nil
    }
  }

  var grace: TimeInterval {
    switch self {
    case .daily: 12 * 60 * 60
    case let .every(minutes): TimeInterval(minutes * 60) / 2
    case .once: .infinity
    }
  }
}

enum AutomationDue: Equatable {
  case later(Date?)
  case run(due: Date)
  case missed(due: Date)
}

extension Automation {
  func due(at now: Date, calendar: Calendar = .current) -> AutomationDue {
    guard !isPaused, tickedAt == nil, hasRequest, let schedule,
          var latest = schedule.next(after: handled, calendar: calendar)
    else { return .later(nil) }
    guard latest <= now else { return .later(latest) }
    var steps = 0
    while let following = schedule.next(after: latest, calendar: calendar), following <= now, steps < 10_000 {
      latest = following
      steps += 1
    }
    return now.timeIntervalSince(latest) > schedule.grace ? .missed(due: latest) : .run(due: latest)
  }
}
