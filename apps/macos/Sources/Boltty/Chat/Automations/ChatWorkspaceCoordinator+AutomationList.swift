import Foundation

extension ChatWorkspaceCoordinator {
  func automationRows(now: Date) -> [AutomationListRow] {
    guard !store.isReadOnly else { return [] }
    var chats: [UUID: (id: UUID, at: Date)] = [:]
    for chat in store.conversations {
      guard let automation = chat.automationID, chats[automation].map({ $0.at < chat.updatedAt }) ?? true else { continue }
      chats[automation] = (chat.id, chat.updatedAt)
    }
    return AutomationListRow.rows(automations.automations, chats: chats.mapValues(\.id), now: now)
  }

  /// Off pauses it; on goes on from now, so nothing missed meanwhile runs (`reschedule`).
  func setAutomation(_ id: UUID, isOn: Bool) {
    guard !store.isReadOnly, let automation = automations.automation(id: id) else { return }
    if isOn {
      automations.reschedule(id, to: automation.schedule)
    } else {
      automations.pause(id, because: .byPerson)
    }
  }

  func runAutomation(_ id: UUID) {
    guard automations.automation(id: id) != nil else { return }
    onRunAutomationNow?(id)
  }
}
