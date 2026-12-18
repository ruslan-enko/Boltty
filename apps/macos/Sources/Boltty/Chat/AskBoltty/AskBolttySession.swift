import AppKit
import Combine

@MainActor
protocol AskBolttySpeaking: AnyObject {
  func canSpeak(_ language: String?) -> Bool
  func say(_ piece: String, id: String, language: String?, onStart: (() -> Void)?)
  func isSaying(_ id: String) -> Bool
  func stop()
  var isReady: Bool { get }
  func warm()
}

extension AskBolttySpeaking {
  var isReady: Bool { true }
  func warm() {}
}

extension SpeechOutput: AskBolttySpeaking {}

@MainActor
final class AskBolttySession: ObservableObject {
  enum Phase: Equatable {
    case idle
    case thinking
    case speaking
    case needsYou(String)
    case failed(String)
  }

  @Published private(set) var phase: Phase = .idle
  @Published private(set) var handOver: String?
  @Published private(set) var stepNumber: Int?
  @Published private(set) var providerID: String?
  @Published private(set) var conversationID: UUID?
  @Published private(set) var pointing: AskBolttyPointing?
  @Published private(set) var drawn: [AskBolttyStroke] = []
  @Published private(set) var readsAloud = true
  @Published private(set) var isGuiding = false
  var speaksAloud = false
  static let answerSentences = 2

  static let releaseAfter: TimeInterval = 600

  private let coordinator: ChatWorkspaceCoordinator
  private let speech: AskBolttySpeaking
  var pictureDirectory: URL = PromptAttachmentStore.shared.directory
  var now: () -> Date = Date.init

  private var answerFrame: CGRect?
  private var marks: [AskBolttyMark] = []
  private var isNewConversation = false
  private var placedModel: ModelSelection?
  private var baseline = 0
  private var turnBegan = false
  private var feed = AskBolttySpokenFeed()
  private var sentencesSaid = 0
  private var language: String?
  private var decidedVoice = false
  private var sendTask: Task<Void, Never>?
  private var storeWatch: AnyCancellable?
  private var expiry: Timer?
  private var followIsScheduled = false
  private var answerSoFar = ""
  private var asked: (words: String, selection: ScreenSelection, displayFrame: CGRect)?
  private var fallbacks: [AskBolttyTarget] = []
  private var note: String?
  private var labels: [ScreenText] = []
  private var steps = AskBolttySteps() {
    didSet { if isGuiding != steps.isGuiding { isGuiding = steps.isGuiding } }
  }
  private var lookTask: Task<Void, Never>?
  private var guideIdle: Timer?
  static let guideIdleLimit: TimeInterval = 60
  var look: (@MainActor (CGRect) async -> [ScreenText]?)?
  static let settleAfterClick: TimeInterval = 0.45
  static let lookAgainAfter: TimeInterval = 0.7
  static let lookDeadline: TimeInterval = 2
  var findPlace: (@MainActor (FinderSpot) async -> FinderPlace?)?
  var onSpent: ((String, Date?) -> Void)?

  typealias HandOverReason = AgentHandOver.Reason

  static func handOverNote(skipped: String, why: HandOverReason, next: String) -> String {
    AgentHandOver.sentence(skipped: skipped, why: why, next: next)
  }

  init(
    coordinator: ChatWorkspaceCoordinator,
    speech: AskBolttySpeaking
  ) {
    self.coordinator = coordinator
    self.speech = speech
  }

  var speechID: String? { conversationID.map { "talk-\($0.uuidString)" } }

  func warmUp(_ target: AskBolttyTarget, speaksAloud: Bool = false) {
    if speaksAloud { speech.warm() }
    interruptAnswer()
    stopTurn()
    pointing = nil
    phase = .idle
    choosePlace(for: target)
  }

  func cancel() {
    guard phase == .idle else { return }
    discardIfNew()
  }

  func letGo(keepingChat: Bool = false) {
    interruptAnswer()
    if !keepingChat { discardIfNew() }
    expiry?.invalidate()
    expiry = nil
    conversationID = nil
    drawn = []
    handOver = nil
    stepNumber = nil
    phase = .idle
    coordinator.settleAskBolttyChats()
  }

  func ask(_ words: String, about selection: ScreenSelection, on displayFrame: CGRect,
           target: AskBolttyTarget, speaksAloud: Bool) {
    ask(words, about: selection, on: displayFrame, targets: [target], speaksAloud: speaksAloud)
  }

  func ask(_ words: String, about selection: ScreenSelection, on displayFrame: CGRect,
           targets: [AskBolttyTarget], note: String? = nil, speaksAloud: Bool) {
    let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !words.isEmpty, let target = targets.first else { return }
    interruptAnswer()
    stopTurn()
    self.speaksAloud = speaksAloud
    asked = (words, selection, displayFrame)
    fallbacks = Array(targets.dropFirst())
    self.note = note
    choosePlace(for: target)
    pointing = nil
    drawn = []
    handOver = note
    stepNumber = nil
    readsAloud = true
    phase = .thinking
    sendTask = Task { [weak self] in
      await self?.send(words, about: selection, on: displayFrame)
    }
  }

  func stop() {
    switch phase {
    case .thinking, .speaking, .needsYou:
      interruptAnswer()
      stopTurn()
      phase = .idle
      scheduleExpiry()
    case .idle, .failed:
      return
    }
  }

  private func stopTurn() {
    guard let id = conversationID,
          let conversation = coordinator.store.conversation(id: id), conversation.isAskBoltty,
          conversation.lastKnownState.blocksSending
    else { return }
    let engine = coordinator.engine
    Task { await engine.stop(conversationID: id) }
  }

  private func choosePlace(for target: AskBolttyTarget) {
    if let id = conversationID,
       let conversation = coordinator.store.conversation(id: id),
       conversation.isAskBoltty,
       conversation.providerID == target.providerID,
       !conversation.readOnly,
       placedModel == target.model,
       !conversation.lastKnownState.blocksSending {
      providerID = conversation.providerID
      return
    }
    discardIfNew()
    coordinator.settleAskBolttyChats()
    let conversation = coordinator.prepareAskBolttyConversation(
      providerID: target.providerID, model: target.model, effort: target.effort)
    conversationID = conversation.id
    providerID = conversation.providerID
    placedModel = target.model
    isNewConversation = true
  }

  private func send(_ words: String, about selection: ScreenSelection, on displayFrame: CGRect) async {
    guard var id = conversationID else { return }
    let directory = pictureDirectory
    // Two PNGs of a 5K screen are tens of milliseconds: off the main thread.
    let urls = await Task.detached(priority: .userInitiated) {
      (Self.writePicture(selection.screen, in: directory),
       Self.writePicture(selection.region, in: directory))
    }.value
    guard !Task.isCancelled, phase == .thinking else { return }
    guard let screenURL = urls.0, let areaURL = urls.1 else {
      return fail(String(localized: "Boltty couldn't keep a picture of the screen."))
    }
    var place: FinderPlace?
    if let spot = selection.finderSpot { place = await findPlace?(spot) }
    guard !Task.isCancelled, phase == .thinking else { return }
    if let place, let moved = reopen(id, in: URL(fileURLWithPath: place.folder).path) { id = moved }
    let wholeScreen = selection.frame.insetBy(dx: -1, dy: -1).contains(displayFrame)
    let region = AskBolttyRegion(
      screenPath: screenURL.path, areaPath: areaURL.path, context: selection.context,
      recognizedText: selection.recognizedText, isWholeScreen: wholeScreen, finderPlace: place,
      isOverUnreadFinder: selection.finderSpot != nil && place == nil,
      labels: selection.labels ?? [],
      area: Self.thousandths(of: selection.frame, in: displayFrame))
    let bracket = AskBolttyPrompt.bracket(region: region)
    func picture(_ url: URL, _ name: String, _ data: Data) -> ConversationAttachment {
      ConversationAttachment(
        id: "talk-\(url.lastPathComponent)", displayName: name, url: url,
        mimeType: "image/png", byteCount: data.count)
    }
    let pictures = wholeScreen
      ? [picture(screenURL, "Screen", selection.screen)]
      : [picture(screenURL, "Screen", selection.screen), picture(areaURL, "Area", selection.region)]
    let shown = wholeScreen ? displayFrame : selection.frame
    let asked = AskedRegion(
      screenPath: screenURL.path,
      area: wholeScreen ? nil : region.area.map {
        [Double($0.minX), Double($0.minY), Double($0.width), Double($0.height)]
      },
      width: Double(shown.width), height: Double(shown.height), place: selection.context)
    coordinator.store.recordSentFiles(
      [SentFile(path: (wholeScreen ? screenURL : areaURL).path, label: "",
                name: wholeScreen ? "Screen.png" : "Area.png", expansion: bracket, asked: asked)],
      for: id)
    if isNewConversation {
      coordinator.store.rename(id: id, to: ConversationEngine.title(from: words))
    }
    answerFrame = displayFrame
    labels = selection.labels ?? []
    marks = []
    language = SpeechOutput.language(of: words)
    decidedVoice = false
    baseline = coordinator.store.transcript(id: id).messages.count
    answerSoFar = ""
    feed = AskBolttySpokenFeed()
    turnBegan = false
    sentencesSaid = 0
    guard coordinator.sendFollowUp(bracket + words, pictures: pictures, to: id) else {
      return fail(String(localized: "That question wasn't sent."))
    }
    isNewConversation = false
    watch(id)
  }

  private func reopen(_ id: UUID, in folder: String) -> UUID? {
    guard let old = coordinator.store.conversation(id: id), old.workingDirectory != folder else { return nil }
    discardIfNew()
    coordinator.settleAskBolttyChats()
    let new = coordinator.prepareAskBolttyConversation(
      providerID: old.providerID, model: old.model, effort: old.reasoningEffort, workingDirectory: folder)
    conversationID = new.id
    providerID = new.providerID
    isNewConversation = true
    return new.id
  }

  nonisolated private static func writePicture(_ data: Data, in directory: URL) -> URL? {
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let url = directory.appendingPathComponent("talk-\(UUID().uuidString.prefix(8)).png")
      try data.write(to: url, options: .atomic)
      return url
    } catch {
      return nil
    }
  }

  private func watch(_ id: UUID) {
    storeWatch = coordinator.store.objectWillChange
      .sink { [weak self] _ in
        guard let self, !self.followIsScheduled else { return }
        self.followIsScheduled = true
        DispatchQueue.main.async { [weak self] in
          guard let self else { return }
          self.followIsScheduled = false
          if self.storeWatch != nil { self.follow(id) }
        }
      }
    follow(id)
  }

  func follow(_ id: UUID) {
    guard id == conversationID, let speechID else { return }
    guard let conversation = coordinator.store.conversation(id: id) else { return finish() }
    let read = AskBolttyAnswer.read(coordinator.store.transcript(id: id).messages.dropFirst(baseline))
    if read.text != answerSoFar {
      answerSoFar = read.text
      marks = AskBolttyMark.all(in: read.text)
      let pieces = feed.take(read.text)
      if !pieces.isEmpty {
        for piece in pieces { say(piece, id: speechID) }
        phase = .speaking
      }
    }

    if coordinator.outbox.failedPrompt(id) != nil {
      return handOver(from: conversation, failure: nil)
    }
    if coordinator.outbox.isSending(id) { return }
    let failure = read.failure
    if conversation.lastKnownState == .working || feed.hasBegun || failure != nil {
      turnBegan = true
    }
    guard turnBegan else { return }

    switch conversation.lastKnownState {
    case .working:
      if case .needsYou = phase { phase = .thinking }
      let live = BolttyAISessionList.liveStep(in: coordinator.store.transcript(id: id))
      if phase == .speaking, !isGuiding, live != nil, !isSaying(speechID) {
        phase = .thinking
        sentencesSaid = 0
      }
      return
    case .waiting:
      if conversation.readOnly,
         case .permission? = coordinator.store.transcript(id: id).openInteraction?.kind { return }
      phase = .needsYou(String(localized: "\(name(of: conversation)) needs your answer in Boltty."))
      return
    case .failed, .rateLimited:
      if !feed.hasBegun { return handOver(from: conversation, failure: failure) }
    case .idle, .interrupted:
      break
    }
    for piece in feed.finish() { say(piece, id: speechID) }
    scheduleExpiry()
    guard steps.turnEnded() else {
      phase = .speaking
      return
    }
    if isSaying(speechID) {
      phase = .speaking
      return
    }
    finish()
  }

  private func handOver(from conversation: Conversation, failure: MessageFailure?) {
    let who = name(of: conversation)
    let decision = AgentHandOver.decide(
      state: conversation.lastKnownState, failure: failure,
      turn: coordinator.store.transcript(id: conversation.id).messages.dropFirst(baseline),
      readOnly: conversation.readOnly,
      markSpent: { [weak self] in self?.onSpent?(conversation.providerID, $0) },
      next: { [weak self] in self?.fallbacks.first?.providerID })
    let why = decision.verdict.reason
    guard let asked, case .moves = decision else {
      switch why {
      case .spent:
        let reset = failure?.rateLimit?.resetsAt.flatMap { $0 > now() ? $0 : nil }
        return fail(reset.map {
          String(localized: "\(who)'s limit is used up until \(AgentUsageWindow.resetPhrase($0, now: now())).")
        } ?? String(localized: "\(who)'s limit is used up."))
      case .modelGone:
        return fail(String(localized: "\(who)'s model isn't available any more."))
      case .failed:
        return fail(String(localized: "\(who) couldn't answer that."))
      }
    }
    let next = fallbacks.removeFirst()
    storeWatch = nil
    isNewConversation = false
    choosePlace(for: next)
    note = AgentId(rawValue: next.providerID).map {
      Self.handOverNote(skipped: who, why: why, next: $0.displayName)
    }
    handOver = note
    sendTask = Task { [weak self] in
      await self?.send(asked.words, about: asked.selection, on: asked.displayFrame)
    }
  }

  private func decideVoice(for text: String) {
    guard !decidedVoice else { return }
    decidedVoice = true
    readsAloud = speaksAloud && speech.isReady && speech.canSpeak(language ?? SpeechOutput.language(of: text))
  }

  private func say(_ piece: String, id: String) {
    let (text, indices) = AskBolttyPoint.split(piece)
    let carried = indices.compactMap { index in index < marks.count ? marks[index] : nil }
    if let step = carried.lazy.compactMap({ mark -> AskBolttyPoint? in
      if case let .step(target) = mark { return target }
      return nil
    }).first {
      if let index = steps.add(text, target: step) { presentStep(index) }
      return
    }
    let filled = steps.fillLast(text)
    if filled.took {
      if let index = filled.show { presentStep(index) }
      return
    }
    if isGuiding { return }
    guard !text.isEmpty else {
      show(carried)
      return
    }
    decideVoice(for: text)
    guard readsAloud, sentencesSaid < Self.answerSentences else {
      show(carried)
      return
    }
    sentencesSaid += 1
    speech.say(text, id: id, language: language) { [weak self] in
      guard let self, self.speechID == id else { return }
      self.show(carried)
    }
  }

  private func isSaying(_ id: String) -> Bool { readsAloud && speech.isSaying(id) }

  private func show(_ carried: [AskBolttyMark]) {
    var flewTo = false
    for mark in carried {
      switch mark {
      case let .point(target) where !flewTo:
        flewTo = true
        point(at: target)
      case .point, .step:
        break
      case let .shape(shape):
        guard let answerFrame else { continue }
        drawn.append(AskBolttyStroke(shape: shape, frame: answerFrame))
      case let .board(shapes):
        drawn += shapes.map { AskBolttyStroke(shape: $0, frame: nil) }
      }
    }
  }

  private func point(at target: AskBolttyPoint) {
    guard let answerFrame, let target = target.placed(among: labels) else { return }
    pointing = AskBolttyPointing(
      location: target.location(in: answerFrame), label: target.label,
      sequence: (pointing?.sequence ?? 0) + 1)
  }

  static func thousandths(of frame: CGRect, in display: CGRect) -> CGRect? {
    guard display.width > 0, display.height > 0 else { return nil }
    return CGRect(
      x: (frame.minX - display.minX) / display.width * 1000,
      y: (display.maxY - frame.maxY) / display.height * 1000,
      width: frame.width / display.width * 1000,
      height: frame.height / display.height * 1000)
  }

  func nextStep() {
    let id = conversationID
    let working = id.flatMap { coordinator.store.conversation(id: $0) }?.lastKnownState == .working
    switch steps.next(turnIsWorking: working) {
    case .ignore:
      return
    case .wait:
      lookTask?.cancel()
    case .end:
      lookTask?.cancel()
      endGuide()
    case let .show(next):
      lookTask?.cancel()
      lookTask = Task { [weak self] in
        try? await Task.sleep(for: .seconds(Self.settleAfterClick))
        guard let self, !Task.isCancelled, self.conversationID == id else { return }
        self.presentStep(next)
      }
    }
  }

  private func presentStep(_ index: Int) {
    guard let speechID, let step = steps.show(index) else { return }
    restartGuideIdle()
    stepNumber = index + 1
    decideVoice(for: step.words)
    phase = .speaking
    if readsAloud { speech.say(step.words, id: speechID, language: language, onStart: nil) }
    if index == 0, let target = step.target.placed(among: labels) {
      return point(at: target)
    }
    lookTask?.cancel()
    lookTask = Task { [weak self] in await self?.find(step.target, for: index) }
  }

  private func find(_ target: AskBolttyPoint, for index: Int) async {
    guard let text = target.text, let frame = answerFrame, let look else {
      pointAtItsPlace(target)
      return
    }
    let near = target.hasPosition ? CGPoint(x: target.x * 1000, y: target.y * 1000) : nil
    for attempt in 0..<2 {
      if attempt > 0 { try? await Task.sleep(for: .seconds(Self.lookAgainAfter)) }
      guard !Task.isCancelled, steps.isShowing(index) else { return }
      guard let lines = await look(frame), !Task.isCancelled, steps.isShowing(index),
            let box = ScreenText.find(text, near: near, in: lines)
      else { continue }
      let found = AskBolttyPoint(x: box.midX / 1000, y: box.midY / 1000, label: target.label)
      pointing = AskBolttyPointing(
        location: found.location(in: frame), label: found.label,
        sequence: (pointing?.sequence ?? 0) + 1)
      return
    }
    if !Task.isCancelled, steps.isShowing(index) { pointAtItsPlace(target) }
  }

  private func pointAtItsPlace(_ target: AskBolttyPoint) {
    guard target.hasPosition else {
      pointing = nil
      return
    }
    var placed = target
    placed.text = nil
    point(at: placed)
  }

  private func restartGuideIdle() {
    guideIdle?.invalidate()
    guideIdle = Timer.scheduledTimer(withTimeInterval: Self.guideIdleLimit, repeats: false) {
      [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.isGuiding else { return }
        self.endGuide()
      }
    }
  }

  private func endGuide() {
    guideIdle?.invalidate()
    guideIdle = nil
    lookTask?.cancel()
    lookTask = nil
    steps.end()
    stepNumber = nil
    if let id = conversationID { follow(id) }
  }

  private func clearGuide() {
    guideIdle?.invalidate()
    guideIdle = nil
    lookTask?.cancel()
    lookTask = nil
    steps.clear()
    stepNumber = nil
  }

  func speechFinished() {
    guard phase == .speaking, let id = conversationID else { return }
    follow(id)
  }

  private func finish() {
    storeWatch = nil
    note = nil
    phase = .idle
  }

  private func scheduleExpiry() {
    expiry?.invalidate()
    expiry = Timer.scheduledTimer(withTimeInterval: Self.releaseAfter, repeats: false) {
      [weak self] _ in
      MainActor.assumeIsolated { self?.expire() }
    }
  }

  private func expire() {
    expiry = nil
    switch phase {
    case .thinking, .speaking, .needsYou: return
    case .idle, .failed: break
    }
    if let id = conversationID, coordinator.store.selectedConversationID == id {
      scheduleExpiry()
      return
    }
    coordinator.settleAskBolttyChats()
    conversationID = nil
  }

  private func interruptAnswer() {
    clearGuide()
    speech.stop()
    pointing = nil
    storeWatch = nil
    sendTask?.cancel()
  }

  private func discardIfNew() {
    guard isNewConversation, let id = conversationID else { return }
    coordinator.discardAskBolttyConversation(id)
    conversationID = nil
    isNewConversation = false
  }

  private func fail(_ message: String) {
    discardIfNew()
    storeWatch = nil
    note = nil
    fallbacks = []
    phase = .failed(message)
    scheduleExpiry()
  }

  private func name(of conversation: Conversation) -> String {
    AgentId(rawValue: conversation.providerID)?.displayName ?? String(localized: "The agent")
  }
}

struct AskBolttyPointing: Equatable {
  var location: CGPoint
  var label: String?
  var sequence: Int
}
