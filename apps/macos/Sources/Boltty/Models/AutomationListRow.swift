import Foundation

struct AutomationListRow: Equatable, Identifiable, Sendable {
  enum Press: Equatable, Sendable { case start, resume, chooseFolder }

  static let saidLimit = 160

  let id: UUID
  let name: String
  let agent: AgentId?
  let ring: ChatRing?
  let says: String
  let figure: RowFigure
  let press: Press?
  let isPaused: Bool
  let isTicked: Bool
  let latestChat: UUID?
  let countdown: ChatRing.Share?

  var next: Date? { if case let .left(_, to) = countdown { to } else { nil } }

  static func rows(
    _ automations: [Automation], planned: AgentId? = nil, now: Date = Date(), calendar: Calendar = .current,
    comesBack: (Automation) -> Date? = { _ in nil }, latest: (Automation) -> UUID? = { _ in nil }
  ) -> [AutomationListRow] {
    automations
      .map { row(
          for: $0, planned: planned, latest: latest($0), comesBack: comesBack($0), now: now, calendar: calendar) }
      .sorted { a, b in
        a.isPaused != b.isPaused ? b.isPaused : (a.next ?? .distantFuture) < (b.next ?? .distantFuture)
      }
  }

  static func row(
    for automation: Automation, planned: AgentId? = nil, latest: UUID? = nil, comesBack: Date? = nil,
    now: Date = Date(), calendar: Calendar = .current
  ) -> AutomationListRow {
    let repeats = automation.repeats
    let chip = LiveWords.words(automation.schedule.map { AutomationWords.chip($0, calendar: calendar) } ?? "")
    let next = automation.next(after: now, calendar: calendar)
    var countdown = next.map { to in
      ChatRing.Share.left(
        from: automation.schedule?.last(before: to, calendar: calendar) ?? automation.scheduledAt ?? automation.createdAt,
        to: to)
    }
    var ring: ChatRing?, says = automation.lastWords, figure: RowFigure, press: Press?
    if let reason = automation.pausedBecause {
      let why = reason == .failedTooOften ? automation.lastRun?.why?.words : nil
      says = why ?? AutomationWords.skip(reason)
      figure = RowFigure("", chip, repeats: repeats)
      press = .resume
      if reason != .byPerson {
        let parts = reason == .failedTooOften ? Automation.failuresBeforePause : 1
        ring = ChatRing(tone: .failed, parts: parts, icon: .solidAlert, figure: figure)
      }
    } else if automation.isOverdue(at: now), let skipped = automation.runs.last?.skipped {
      says = AutomationWords.waiting(skipped)
      figure = RowFigure("")
      if skipped == .agentSpent, let comesBack, comesBack > now {
        figure = .limit(until: comesBack, now: now)
        countdown = .left(from: automation.runs.last?.due ?? now, to: comesBack)
        ring = ChatRing(tone: .waiting, share: countdown, icon: .solidHourglass, figure: figure)
      } else {
        press = .start
      }
    } else if let next {
      says = says ?? (repeats ? AutomationWords.next(next, now: now, calendar: calendar) : AutomationWords.once)
      figure = RowFigure(.left(until: next), chip, repeats: repeats)
      ring = ChatRing(tone: .idle, share: countdown, icon: .solidClock, figure: figure)
    } else {
      figure = RowFigure("")
      press = .start
    }
    if automation.lacksFolder {
      says = AutomationWords.folderGone
      press = .chooseFolder
    }
    let provider = automation.lastRun?.providerID ?? automation.providerID
    return AutomationListRow(
      id: automation.id, name: automation.shownName, agent: provider.flatMap(AgentId.init(rawValue:)) ?? planned,
      ring: ring, says: says ?? "", figure: figure, press: press,
      isPaused: automation.isPaused, isTicked: automation.tickedAt != nil,
      latestChat: latest, countdown: countdown)
  }
}

private extension Automation {
  var lastWords: String? {
    guard let last = runs.last else { return nil }
    if let skipped = last.skipped { return AutomationWords.skip(skipped) }
    if last.failed == true {
      return last.why?.words ?? Attention.words(for: .failed, ask: nil)
    }
    return last.said.flatMap { $0.isEmpty ? nil : $0 }
  }
}
