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
    automations = stored.filter { $0.hasRequest && $0.tickedAt == nil }
    if automations.count != stored.count, !isReadOnly { save(automations) }
  }

  init(automations: [Automation] = [], isReadOnly: Bool = false, save: @escaping ([Automation]) -> Void = { _ in }) {
    self.save = save
    self.isReadOnly = isReadOnly
    self.automations = automations
  }

  var repeating: Set<UUID> { Set(automations.filter(\.repeats).map(\.id)) }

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

  func reschedule(_ id: UUID, to schedule: AutomationSchedule?, now: Date = Date()) {
    update(id) {
      $0.schedule = schedule
      $0.pausedBecause = nil
      $0.tickedThrough = nil
      $0.tickedAt = nil
      $0.handledThrough = now
      $0.scheduledAt = now
    }
  }

  func pause(_ id: UUID, because reason: AutomationRun.Skip) {
    update(id) { $0.pausedBecause = reason }
  }

  func delete(_ id: UUID) { delete { $0.id == id } }

  func delete(where isGone: (Automation) -> Bool) {
    let kept = automations.filter { !isGone($0) }
    guard kept.count != automations.count else { return }
    automations = kept
    save(automations)
  }

  func record(_ run: AutomationRun, for id: UUID) {
    update(id) { $0.record(run) }
  }
}
