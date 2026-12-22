import CoreGraphics
import Foundation

@MainActor
final class RegionSession {
  enum Event {
    case changed(RegionChat?)
    case answeredIn(UUID)
    case notice(String, isFailure: Bool)
  }

  enum Ending {
    case letGo
    case expanded
  }

  var onEvent: ((Event) -> Void)?
  var hasChat: (UUID) -> Bool = { _ in false }

  weak var asker: RegionAsking? {
    didSet {
      asker?.onAskedConversationChange = { [weak self] in self?.move(to: $0) }
      asker?.onNotice = { [weak self] in self?.onEvent?(.notice($0, isFailure: $1)) }
      asker?.onGuiding = { [weak self] in self?.chat?.isGuiding = $0 }
    }
  }

  private(set) var chat: RegionChat? {
    didSet { if chat != oldValue { onEvent?(.changed(chat)) } }
  }
  private(set) var draftBefore = PromptDraft()
  private var isHeld = false
  private var asking: Task<Void, Never>?
  private let grab: ScreenGrab

  init(grab: ScreenGrab = ScreenGrab()) { self.grab = grab }

  var freeze: (CGDirectDisplayID) async throws -> FrozenScreen {
    get { grab.freeze }
    set { grab.freeze = newValue }
  }
  var isDrawing: Bool { grab.isActive }
  var isAsking: Bool { asking != nil }

  @discardableResult
  func begin(over draft: PromptDraft, inChat: Bool) -> Bool {
    guard !isDrawing else { return false }
    draftBefore = draft
    isHeld = !inChat
    return true
  }

  func freeze(
    display: CGDirectDisplayID, screenHeight: CGFloat, inChat: Bool,
    onFrozen: @escaping (FrozenScreen, CGRect) -> Void, onFailure: @escaping (Error) -> Void
  ) {
    dropQuestion()
    grab.begin(
      display: display, screenHeight: screenHeight, cancelsReading: !inChat,
      onFrozen: onFrozen, onFailure: onFailure)
  }

  func readAhead(_ region: CGRect) {
    grab.read(region, readsLabels: true)
  }

  func card(of region: CGRect, then: @escaping (_ selection: ScreenSelection?, _ isLatest: Bool) -> Void) {
    let reading = grab.read(region, readsLabels: false)
    Task { [weak self] in
      let selection = await reading.selection(waitingForWords: AgentPaletteMetrics.regionCardWordsWait)
      guard let self else { return }
      then(selection, self.grab.isCurrent(reading))
    }
  }

  func answeringChat(for agent: AgentId?) -> UUID? {
    asker?.regionReady(agent: agent)
    return asker?.askedConversationID.flatMap { hasChat($0) ? $0 : nil }
  }

  func open(_ id: UUID, beside region: CGRect) {
    chat = RegionChat(region: region, sessionID: id)
  }

  func resize(to region: CGRect) {
    chat?.region = region
  }

  func switchAgent(to agent: AgentId) {
    asker?.regionReady(agent: agent)
  }

  private func move(to id: UUID?) {
    guard let chat, let id, id != chat.sessionID, hasChat(id) else { return }
    self.chat?.sessionID = id
    onEvent?(.answeredIn(id))
  }

  func ask(
    _ words: String, display: CGDirectDisplayID, screenHeight: CGFloat, agent: AgentId?, byVoice: Bool,
    onRefused: @escaping () -> Void
  ) {
    guard let region = chat?.region else { return }
    freeze(display: display, screenHeight: screenHeight, inChat: false, onFrozen: { _, _ in }, onFailure: { _ in })
    asking = Task { [weak self] in
      guard let grab = self?.grab else { return }
      let question = await grab.question(about: region, waitingForWords: AgentPaletteMetrics.regionWordsWait)
      guard let self, !Task.isCancelled else { return }
      grab.end()
      self.asking = nil
      guard let question,
            self.asker?.ask(
              words, about: question.selection, on: question.displayFrame, agent: agent, byVoice: byVoice) == true
      else { return onRefused() }
    }
  }

  func doneDrawing() {
    grab.end()
    dropQuestion()
  }

  func end(_ ending: Ending = .letGo) {
    chat = nil
    doneDrawing()
    guard isHeld else { return }
    isHeld = false
    switch ending {
    case .letGo: asker?.regionDropped()
    case .expanded: asker?.regionExpanded()
    }
  }

  private func dropQuestion() {
    asking?.cancel()
    asking = nil
  }
}
