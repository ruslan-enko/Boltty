import Foundation

/// One row of the Automations page: who runs it, its schedule and next run, and whether it is on.
struct AutomationListRow: Equatable, Identifiable, Sendable {
  let id: UUID
  let name: String
  let agent: AgentId?
  let caption: String
  let isOn: Bool
  let isWarning: Bool
  let latestChat: UUID?

  /// On first, the soonest run first; then the ones that are off.
  static func rows(
    _ automations: [Automation], chats: [UUID: UUID] = [:], now: Date = Date(), calendar: Calendar = .current
  ) -> [AutomationListRow] {
    automations
      .map { (row: row(for: $0, chat: chats[$0.id], now: now, calendar: calendar), next: $0.next(after: now, calendar: calendar)) }
      .sorted { a, b in
        if a.row.isOn != b.row.isOn { return a.row.isOn }
        return (a.next ?? .distantFuture) < (b.next ?? .distantFuture)
      }
      .map(\.row)
  }

  static func row(
    for automation: Automation, chat: UUID? = nil, now: Date = Date(), calendar: Calendar = .current
  ) -> AutomationListRow {
    let chip = AutomationWords.chip(automation.schedule, calendar: calendar)
    let caption: String
    if let paused = automation.pausedBecause {
      caption = paused == .byPerson ? "\(chip) · \(AutomationWords.skip(paused))" : AutomationWords.skip(paused)
    } else if let next = automation.next(after: now, calendar: calendar) {
      caption = "\(chip) · \(AutomationWords.next(next, now: now, calendar: calendar))"
    } else {
      caption = chip
    }
    let provider = automation.providerID ?? automation.lastRun?.providerID
    return AutomationListRow(
      id: automation.id,
      name: automation.shownName,
      agent: provider.flatMap(AgentId.init(rawValue:)),
      caption: caption,
      isOn: !automation.isPaused,
      isWarning: automation.pausedBecause.map { $0 != .byPerson } ?? false,
      latestChat: automation.lastRun?.conversationID ?? chat
    )
  }
}
