import AppKit
import Carbon
import Combine

@MainActor
final class AskBolttyController: RegionAsking {
  let session: AskBolttySession
  private let marks = AskBolttyMarks()
  private let coordinator: ChatWorkspaceCoordinator
  private let settings: () -> AppSettings
  private var cancellables = Set<AnyCancellable>()
  private lazy var escapeKey = GlobalHotkeyService(number: 2) { [weak self] in
    MainActor.assumeIsolated { self?.escapePressed() }
  }
  private var holdsEscape = false
  private var stepClicks: Any?

  var onNeedsYou: ((UUID) -> Void)?
  var onAskedConversationChange: ((UUID?) -> Void)?
  var onNotice: ((_ message: String, _ isFailure: Bool) -> Void)?
  var onGuiding: ((Bool) -> Void)?
  var askedConversationID: UUID? { session.conversationID }
  var onAsked: (() -> Void)?
  var finderSelection = FinderSelectionService()

  init(
    coordinator: ChatWorkspaceCoordinator,
    speech: SpeechOutput,
    settings: @escaping () -> AppSettings
  ) {
    self.coordinator = coordinator
    self.settings = settings
    session = AskBolttySession(coordinator: coordinator, speech: speech)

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
    session.findPlace = { [weak self] spot in
      guard let self, settings().attachesFinderSelection else { return nil }
      return await self.finderSelection.place(of: spot)
    }
    session.$isGuiding
      .removeDuplicates()
      .receive(on: RunLoop.main)
      .sink { [weak self] guiding in
        guard let self else { return }
        self.listenForStepClicks(guiding)
        self.syncEscapeKey()
        self.onGuiding?(guiding)
      }
      .store(in: &cancellables)
    Publishers.CombineLatest(session.$isGuiding, session.$stepNumber)
      .receive(on: RunLoop.main)
      .sink { [weak self] guiding, number in
        self?.marks.setHints(Self.stepHints(guiding: guiding, number: number))
      }
      .store(in: &cancellables)
    session.$conversationID
      .removeDuplicates()
      .dropFirst()
      .receive(on: RunLoop.main)
      .sink { [weak self] id in self?.onAskedConversationChange?(id) }
      .store(in: &cancellables)
    session.$providerID
      .removeDuplicates()
      .receive(on: RunLoop.main)
      .sink { [weak self] id in self?.marks.wear(id.flatMap(AgentId.init(rawValue:))) }
      .store(in: &cancellables)
    session.$pointing
      .removeDuplicates()
      .receive(on: RunLoop.main)
      .sink { [weak self] pointing in
        guard let self else { return }
        if let pointing { self.marks.point(at: pointing.location) } else { self.marks.release() }
      }
      .store(in: &cancellables)
    session.$drawn
      .removeDuplicates()
      .receive(on: RunLoop.main)
      .sink { [weak self] strokes in self?.marks.draw(strokes) }
      .store(in: &cancellables)
    session.$handOver
      .compactMap { $0 }
      .receive(on: RunLoop.main)
      .sink { [weak self] note in self?.onNotice?(note, false) }
      .store(in: &cancellables)
    session.$phase
      .removeDuplicates()
      .receive(on: RunLoop.main)
      .sink { [weak self] phase in
        guard let self else { return }
        switch phase {
        case .needsYou:
          if let id = self.session.conversationID { self.onNeedsYou?(id) }
        case let .failed(message):
          self.onNotice?(message, true)
        default:
          break
        }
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

  static func stepHints(guiding: Bool, number: Int?) -> [PaletteKeyHints.Hint] {
    guard guiding else { return [] }
    let stop = PaletteKeyHints.Hint(key: "esc", words: String(localized: "Stop"))
    let go = PaletteKeyHints.Hint(key: nil, words: String(localized: "Click to go on"))
    guard let number else { return [go, stop] }
    return [PaletteKeyHints.Hint(key: nil, words: String(localized: "Step \(number)")), go, stop]
  }

  var answeringAgent: AgentId? {
    lineup(for: nil).targets.first.flatMap { AgentId(rawValue: $0.providerID) }
  }

  func regionReady(agent: AgentId?) {
    guard let target = lineup(for: agent).targets.first else { return }
    session.warmUp(target, speaksAloud: reading != .off)
  }

  private var reading: AnswerReading { AnswerReading(rawValue: settings().speechReadAnswers) ?? .off }

  func ask(
    _ words: String, about selection: ScreenSelection, on displayFrame: CGRect, agent: AgentId?, byVoice: Bool
  ) -> Bool {
    let lineup = lineup(for: agent)
    guard !lineup.targets.isEmpty else { return false }
    marks.region = selection.frame
    session.ask(
      words, about: selection, on: displayFrame, targets: lineup.targets, note: lineup.note,
      speaksAloud: reading.reads(askedByVoice: byVoice))
    onAsked?()
    return true
  }

  func regionDropped() {
    session.letGo()
    marks.clear()
  }

  func regionExpanded() {
    session.letGo(keepingChat: true)
    marks.clear()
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

  private func syncEscapeKey() {
    let wanted = session.isGuiding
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
    marks.release()
  }

  func shutDown() {
    listenForStepClicks(false)
    escapeKey.stop()
    holdsEscape = false
    session.cancel()
    marks.clear()
  }
}
