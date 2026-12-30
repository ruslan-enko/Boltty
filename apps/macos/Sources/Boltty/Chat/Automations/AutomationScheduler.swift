import AppKit
import Combine
import Foundation

@MainActor
final class AutomationScheduler {
  private let automations: AutomationStore
  private weak var coordinator: ChatWorkspaceCoordinator?
  private let clock: () -> Date
  private let keepAwake = BackgroundActivityAssertion(
    options: .userInitiated,
    reason: "A Boltty automation is running")
  private var tick: Task<Void, Never>?
  private var lastStarted: Date?
  private var cancellables: Set<AnyCancellable> = []
  private var observers: [(NotificationCenter, NSObjectProtocol)] = []

  static let stagger: TimeInterval = 20
  static let longestWait: TimeInterval = 60
  static let waitForAgents: TimeInterval = 5

  init(
    automations: AutomationStore,
    coordinator: ChatWorkspaceCoordinator,
    clock: @escaping () -> Date = Date.init
  ) {
    self.automations = automations
    self.coordinator = coordinator
    self.clock = clock
  }

  func start() {
    guard !automations.isReadOnly else { return }
    let workspace = NSWorkspace.shared.notificationCenter
    let local = NotificationCenter.default
    for (center, name) in [
      (workspace, NSWorkspace.didWakeNotification),
      (local, .NSSystemClockDidChange),
      (local, .NSSystemTimeZoneDidChange),
      (local, .NSCalendarDayChanged),
    ] {
      let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.check() }
      }
      observers.append((center, token))
    }
    automations.$automations
      .dropFirst()
      .receive(on: RunLoop.main)
      .sink { [weak self] _ in self?.check() }
      .store(in: &cancellables)
    coordinator?.store.$conversations
      .map { $0.contains { $0.automationID != nil && $0.lastKnownState.blocksSending } }
      .removeDuplicates()
      .sink { [weak self] running in self?.keepAwake.setNeeded(running) }
      .store(in: &cancellables)
    check()
  }

  func stop() {
    tick?.cancel()
    tick = nil
    for (center, token) in observers { center.removeObserver(token) }
    observers = []
    cancellables = []
    keepAwake.setNeeded(false)
  }

  func runNow(_ id: UUID) {
    guard let automation = automations.automation(id: id), automation.hasRequest else { return }
    // Started before its time, a one-off does not run again when that comes.
    let due: Date = if case let .once(at)? = automation.schedule { max(at, clock()) } else { clock() }
    launch(automation, due: due)
  }

  func check() {
    guard !automations.isReadOnly, let coordinator else { return }
    let now = clock()
    guard coordinator.engine.hasProbed else { return wait(Self.waitForAgents) }
    var started = lastStarted.map { now.timeIntervalSince($0) < Self.stagger } ?? false
    var soonest = now.addingTimeInterval(Self.longestWait)
    for automation in automations.automations {
      switch automation.due(at: now) {
      case let .later(next):
        if let next { soonest = min(soonest, next) }
      case let .missed(due):
        automations.record(AutomationRun(due: due, skipped: .missed), for: automation.id)
      case let .run(due):
        if started {
          soonest = min(soonest, (lastStarted ?? now).addingTimeInterval(Self.stagger))
        } else {
          started = launch(automation, due: due)
        }
      }
    }
    wait(max(soonest.timeIntervalSince(now), 1))
  }

  @discardableResult
  private func launch(_ automation: Automation, due: Date) -> Bool {
    guard let coordinator else { return false }
    let run = coordinator.startAutomationRun(automation, due: due, now: clock())
    if run.started != nil { lastStarted = run.started }
    automations.record(run, for: automation.id)
    if automation.repeats, let skipped = run.skipped, skipped == .folderGone || skipped == .failedTooOften {
      automations.pause(automation.id, because: skipped)
    }
    return run.started != nil
  }

  private func wait(_ seconds: TimeInterval) {
    tick?.cancel()
    tick = Task { [weak self] in
      try? await Task.sleep(for: .seconds(seconds))
      guard !Task.isCancelled else { return }
      self?.check()
    }
  }
}
