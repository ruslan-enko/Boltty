import Combine
import Foundation

@MainActor
final class AutomationStore: ObservableObject {
  @Published private(set) var automations: [Automation]

  private let save: ([Automation]) -> Void
  let isReadOnly: Bool

  init(conversations: ConversationStore) {
    save = { [weak conversations] in conversations?.saveAutomations($0) }
    isReadOnly = conversations.isReadOnly
    let stored = conversations.storedAutomations()
    automations = stored.filter(\.hasRequest)
    if automations.count != stored.count, !isReadOnly { save(automations) }
  }

  init(automations: [Automation] = [], isReadOnly: Bool = false, save: @escaping ([Automation]) -> Void = { _ in }) {
    self.save = save
    self.isReadOnly = isReadOnly
    self.automations = automations
  }

  var ids: Set<UUID> { Set(automations.map(\.id)) }

  func automation(id: UUID) -> Automation? {
    automations.first { $0.id == id }
  }

  @discardableResult
  func add(_ automation: Automation) -> Automation {
    automations.append(automation)
    save(automations)
    return automation
  }

  func update(_ id: UUID, _ body: (inout Automation) -> Void) {
    guard let index = automations.firstIndex(where: { $0.id == id }) else { return }
    var changed = automations[index]
    body(&changed)
    guard changed != automations[index] else { return }
    automations[index] = changed
    save(automations)
  }

  func reschedule(_ id: UUID, to schedule: AutomationSchedule, now: Date = Date()) {
    update(id) {
      $0.schedule = schedule
      $0.pausedBecause = nil
      $0.handledThrough = now
      $0.scheduledAt = now
    }
  }

  func pause(_ id: UUID, because reason: AutomationRun.Skip) {
    update(id) { $0.pausedBecause = reason }
  }

  func delete(_ id: UUID) {
    guard automations.contains(where: { $0.id == id }) else { return }
    automations.removeAll { $0.id == id }
    save(automations)
  }

  func record(_ run: AutomationRun, for id: UUID) {
    update(id) { $0.record(run) }
  }
}
