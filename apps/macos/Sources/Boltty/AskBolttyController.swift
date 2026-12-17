import AppKit
import Carbon
import Combine

@MainActor
final class AskBolttyController: RegionAsking {
  let session: AskBolttySession
  private let overlay = AskBolttyOverlayController()
  var overlayForTesting: AskBolttyOverlayController { overlay }
  private let coordinator: ChatWorkspaceCoordinator
  private let settings: () -> AppSettings
  private var cancellables = Set<AnyCancellable>()
  private lazy var escapeKey = GlobalHotkeyService(number: 2) { [weak self] in
    MainActor.assumeIsolated { self?.escapePressed() }
  }
  private var holdsEscape = false
  private var lastRegion: CGRect?
  private var panelIsUp = false
  private var stepClicks: Any?

  var onNeedsYou: ((UUID) -> Void)?
  var onAskedConversationChange: ((UUID?) -> Void)?
  var askedConversationID: UUID? { session.conversationID }
  var onAsked: (() -> Void)?
  var launchKeyName: (() -> String?)?
  var finderSelection = FinderSelectionService()

  init(
    coordinator: ChatWorkspaceCoordinator,
    speech: SpeechOutput,
    settings: @escaping () -> AppSettings
  ) {
    self.coordinator = coordinator
    self.settings = settings
    session = AskBolttySession(coordinator: coordinator, speech: speech)

    overlay.onVisibleChange = { [weak self] in self?.syncEscapeKey() }
    overlay.restHints = { [weak self] in Self.restHints(launchKey: self?.launchKeyName?()) }
    session.onSpent = { [weak self] providerID, resetsAt in
      self?.coordinator.markSpent(providerID, until: resetsAt)
    }
    session.look = { frame in
      let middle = CGPoint(x: frame.midX, y: frame.midY)
      guard let display = NSScreen.screens.first(where: { $0.frame.contains(middle) })?.displayID
      else { return nil }
      let reading = Task { await ScreenRegionCapture.labels(onDisplay: display) }
      return await Deadline.value(of: reading, within: AskBolttySession.lookDeadline) ?? nil
    }
    session.$isGuiding
      .removeDuplicates()
      .receive(on: RunLoop.main)
      .sink { [weak self] guiding in self?.listenForStepClicks(guiding) }
      .store(in: &cancellables)
    Publishers.CombineLatest(session.$phase, session.$isGuiding)
      .receive(on: RunLoop.main)
      .sink { [weak self] phase, guiding in
        self?.overlay.setKeyHints(Self.keyHints(phase: phase, guiding: guiding))
      }
      .store(in: &cancellables)
    session.findPlace = { [weak self] spot in
      guard let self, settings().attachesFinderSelection else { return nil }
      return await self.finderSelection.place(of: spot)
    }

    Publishers.CombineLatest4(session.$phase, session.$caption, session.$step, session.$trail)
      .receive(on: RunLoop.main)
      .sink { [weak self] phase, caption, step, trail in
        guard let self else { return }
        if phase == .thinking || phase == .speaking || self.panelIsUp, let id = self.session.conversationID,
           self.coordinator.store.selectedConversationID == id {
          self.overlay.hide()
          return
        }
        self.overlay.isSaidAloud = self.session.readsAloud
        self.overlay.show(
          phase, caption: caption,
          agent: self.session.providerID.flatMap(AgentId.init(rawValue:)),
          step: step, trail: trail)
      }
      .store(in: &cancellables)
    session.$conversationID
      .removeDuplicates()
      .dropFirst()
      .receive(on: RunLoop.main)
      .sink { [weak self] id in self?.onAskedConversationChange?(id) }
      .store(in: &cancellables)
    session.$pointing
      .removeDuplicates()
      .receive(on: RunLoop.main)
      .sink { [weak self] pointing in
        guard let self else { return }
        if let pointing { self.overlay.point(at: pointing.location) } else { self.overlay.release() }
      }
      .store(in: &cancellables)
    session.$drawn
      .removeDuplicates()
      .receive(on: RunLoop.main)
      .sink { [weak self] strokes in self?.overlay.draw(strokes) }
      .store(in: &cancellables)
    session.$phase
      .removeDuplicates()
      .receive(on: RunLoop.main)
      .sink { [weak self] phase in
        guard let self, case .needsYou = phase, let id = self.session.conversationID else { return }
        self.onNeedsYou?(id)
      }
      .store(in: &cancellables)
    coordinator.settleAskBolttyChats()
    speech.$speakingID
      .removeDuplicates()
      .filter { $0 == nil }
      .receive(on: RunLoop.main)
      .sink { [weak self] _ in self?.session.speechFinished() }
      .store(in: &cancellables)
  }

  static func keyHints(phase: AskBolttySession.Phase, guiding: Bool) -> [PaletteKeyHints.Hint] {
    let stop = PaletteKeyHints.Hint(key: "esc", words: String(localized: "Stop"))
    if guiding { return [PaletteKeyHints.Hint(key: nil, words: String(localized: "Click to go on")), stop] }
    return phase == .thinking ? [stop] : []
  }

  static func restHints(launchKey: String?) -> [PaletteKeyHints.Hint] {
    let close = PaletteKeyHints.Hint(key: "esc", words: String(localized: "Close"))
    guard let launchKey else { return [close] }
    return [PaletteKeyHints.Hint(key: launchKey, words: String(localized: "Ask more")), close]
  }

  var answeringAgent: AgentId? {
    lineup(for: nil).targets.first.flatMap { AgentId(rawValue: $0.providerID) }
  }

  func regionReady(agent: AgentId?) {
    guard let target = lineup(for: agent).targets.first else { return }
    overlay.hide()
    session.warmUp(target, speaksAloud: reading != .off)
  }

  var questionToContinue: (region: CGRect, agent: AgentId?)? {
    guard overlay.isFaceUp, let lastRegion else { return nil }
    switch session.phase {
    case .idle, .thinking, .speaking: break
    case .needsYou, .failed: return nil
    }
    let middle = CGPoint(x: lastRegion.midX, y: lastRegion.midY)
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }),
          screen.frame.contains(middle)
    else { return nil }
    return (lastRegion, session.providerID.flatMap(AgentId.init(rawValue:)))
  }

  private var reading: AnswerReading { AnswerReading(rawValue: settings().speechReadAnswers) ?? .off }

  func ask(
    _ words: String, about selection: ScreenSelection, on displayFrame: CGRect, agent: AgentId?, byVoice: Bool
  ) -> Bool {
    let lineup = lineup(for: agent)
    guard !lineup.targets.isEmpty else { return false }
    lastRegion = selection.frame
    overlay.region = selection.frame
    overlay.holdForArrival()
    session.ask(
      words, about: selection, on: displayFrame, targets: lineup.targets, note: lineup.note,
      speaksAloud: reading.reads(askedByVoice: byVoice))
    onAsked?()
    return true
  }

  func faceLeft(from point: CGPoint?) {
    overlay.arrive(from: point)
  }

  func regionDropped() {
    session.cancel()
  }

  private func lineup(for agent: AgentId?) -> AskBolttyLineup {
    let current = settings()
    let engine = coordinator.engine
    let candidates = AgentHistory.tabOrder
      .filter { current.isProviderEnabled($0.rawValue) }
      .compactMap { agent -> String? in
        guard let installation = engine.registry.installation(for: agent), installation.isReady,
              AskBolttyConfiguration.canAnswer(installation.capabilities)
        else { return nil }
        return agent.rawValue
      }
    return AskBolttyConfiguration.lineup(
      settings: current, candidates: candidates, chosen: agent?.rawValue,
      routed: { [coordinator] in coordinator.routingOrder(among: $0) },
      isSpent: { [coordinator] in coordinator.isSpent($0) })
  }

  func apply(_ settings: AppSettings) {
    overlay.makesSounds = settings.playsSounds
    overlay.usesClearGlass = settings.panelClearGlass
  }

  func setPanelVisible(_ visible: Bool) {
    panelIsUp = visible
    if visible, session.phase == .idle { overlay.giveWay() }
    syncEscapeKey()
  }

  private func syncEscapeKey() {
    let wanted = overlay.isVisible && !panelIsUp
    guard wanted != holdsEscape else { return }
    if wanted {
      holdsEscape = escapeKey.register(
        HotkeyBinding(keyCode: UInt32(kVK_Escape), carbonModifiers: 0)
      ).isFree
    } else {
      escapeKey.stop()
      holdsEscape = false
    }
  }

  private func listenForStepClicks(_ listens: Bool) {
    if let stepClicks { NSEvent.removeMonitor(stepClicks) }
    stepClicks = nil
    guard listens else { return }
    stepClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
      MainActor.assumeIsolated { self?.session.nextStep() }
    }
  }

  private func escapePressed() {
    session.stop()
    overlay.hide()
  }

  func shutDown() {
    listenForStepClicks(false)
    escapeKey.stop()
    holdsEscape = false
    session.cancel()
    overlay.hide()
  }
}
