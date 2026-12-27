import Foundation

/// One row of the Automations page: who runs it, what its last run said, and how it stands now.
struct AutomationListRow: Equatable, Identifiable, Sendable {
  /// What its chats have to say: the last run's, what it asks, and the one a press opens.
  struct Chat {
    var run: BolttyAISessionItem?
    var asks: String?
    var latest: UUID?
  }

  static let saidLimit = 160

  let id: UUID
  let name: String
  let agent: AgentId?
  let ring: ChatRing?
  let says: String
  let figure: RowFigure
  let isOn: Bool
  let latestChat: UUID?
  /// What is left of the schedule's period; none while it is off.
  let countdown: ChatRing.Share?

  var next: Date? { if case let .left(_, to) = countdown { to } else { nil } }

  static var offWords: String {
    String(localized: "automation.off", defaultValue: "Off",
           comment: "Under an automation's name in the chat list: the person switched it off")
  }

  private enum Rank: Int { case asks, failed, works, done, counts, paused, off }

  /// What needs the person first, then what works, then the soonest run; the ones that are off last.
  static func rows(
    _ automations: [Automation], now: Date = Date(), calendar: Calendar = .current,
    chat: (Automation) -> Chat = { _ in Chat() }
  ) -> [AutomationListRow] {
    automations
      .map { row(for: $0, chat: chat($0), now: now, calendar: calendar) }
      .sorted { a, b in
        a.rank != b.rank ? a.rank.rawValue < b.rank.rawValue : (a.next ?? .distantFuture) < (b.next ?? .distantFuture)
      }
  }

  private var rank: Rank {
    switch ring?.tone {
    case .waiting: .asks
    case .failed: isOn ? .failed : .paused
    case .working: .works
    case .done: .done
    case .idle: .counts
    case nil: isOn ? .counts : .off
    }
  }

  static func row(
    for automation: Automation, chat: Chat = Chat(), now: Date = Date(), calendar: Calendar = .current
  ) -> AutomationListRow {
    let chip = LiveWords.words(AutomationWords.chip(automation.schedule, calendar: calendar))
    let next = automation.next(after: now, calendar: calendar)
    let countdown = next.map {
      ChatRing.Share.left(from: automation.schedule.last(before: $0, calendar: calendar) ?? now, to: $0)
    }
    var ring: ChatRing?, says: String, figure: RowFigure
    if let run = chat.run, let live = ChatRing.of(run, now: now),
       !automation.isPaused || live.tone == .working || run.state == .blocked {
      (ring, says) = (live, words(of: automation, run, chat))
      figure = NowFeed.saysWhy(run, asks: chat.asks) ? RowFigure("") : live.figure
      if live.tone != .waiting, live.tone != .working { figure.caption = chip }
    } else if let reason = automation.pausedBecause, reason != .byPerson {
      let isFailures = reason == .failedTooOften
      let why = isFailures ? automation.lastRun?.why?.words : nil
      says = why ?? AutomationWords.skip(reason)
      figure = why == nil ? RowFigure("", chip) : RowFigure(String(localized: "\(Automation.failuresBeforePause) failures"))
      ring = ChatRing(
        tone: .failed, parts: isFailures ? Automation.failuresBeforePause : 1, icon: .solidAlert, figure: figure)
    } else if automation.isPaused {
      says = offWords
      figure = RowFigure("", chip)
    } else {
      says = automation.lastWords ?? next.map { AutomationWords.next($0, now: now, calendar: calendar) } ?? ""
      figure = RowFigure(next.map { .left(until: $0) } ?? .words(""), chip)
      ring = countdown.map { ChatRing(tone: .idle, share: $0, icon: .solidClock, figure: figure) }
    }
    ring?.figure = figure
    let provider = automation.lastRun?.providerID ?? automation.providerID
    return AutomationListRow(
      id: automation.id, name: automation.shownName, agent: provider.flatMap(AgentId.init(rawValue:)), ring: ring,
      says: says, figure: figure, isOn: !automation.isPaused, latestChat: chat.latest, countdown: countdown)
  }

  private static func words(of automation: Automation, _ run: BolttyAISessionItem, _ chat: Chat) -> String {
    if NowFeed.urgency(run) == .done, let said = automation.lastRun?.said { return said }
    return NowFeed.says(run, asks: chat.asks)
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
