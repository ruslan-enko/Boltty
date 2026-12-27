import AppKit
import Combine

@MainActor
final class NotchMascotController {
  private static let knocks: [TimeInterval] = [8, 16, 45, 90, 180]

  private let panel: PassivePanel
  private let view = NotchIslandView()
  private var subscriptions = Set<AnyCancellable>()
  private var menuObservers: [NSObjectProtocol] = []
  private var monitors: [Any] = []
  private var island = NotchIsland()
  private var status = NotchStatus()
  private var facts: [UUID: NotchFacts] = [:]
  private var reader: NotchReader?
  private var roster = MascotRoster()
  private var conversations: [Conversation] = []
  private var waitingOn: [UUID: PendingInteraction.Kind] = [:]
  private var preferredID: UUID?
  private var preferredScreen: NSNumber?
  private var geometry: NotchGeometry?

  private var panelIsUp = false
  private var isSuspended = false
  private var isStopped = false
  private var hasBegun = false
  private var said: NotchChat?
  private var arrival: DispatchWorkItem?
  private var hush: DispatchWorkItem?
  private var leave: DispatchWorkItem?
  private var pointerTurn: (zone: NotchIsland.Pointer, item: DispatchWorkItem)?
  private var knock: DispatchWorkItem?
  private var knockedFor: UUID?

  var wordsDuration: TimeInterval = 5
  var arrivalDelay: TimeInterval = AgentPaletteMetrics.dripOutDuration * 0.7
  var geometryProvider: (() -> NotchGeometry?)?
  var readsPointer: () -> CGPoint = { NSEvent.mouseLocation }
  var readsFullScreen: @MainActor (NSScreen) -> Bool = FullScreenSpace.isShown
  var onOpen: ((UUID?) -> Void)?
  var onAct: ((UUID, NotchAction) async -> Bool)?
  var onOpenSettings: (() -> Void)?
  private var onShow: ((UUID) -> Void)?
  var onTurnEnd: ((UUID) -> Void)?

  var isOn: Bool {
    get { island.isOn }
    set {
      guard newValue != island.isOn else { return }
      island.isOn = newValue
      apply()
    }
  }

  var posture: NotchIsland.Posture { view.posture }
  var windowForTesting: NSWindow { panel }
  var wordsForTesting: String? { view.said?.line }
  var facesForTesting: [UUID] { view.shownFaces }
  var cardForTesting: NotchCard? { view.card }
  func pressForTesting(_ action: NotchAction, in id: UUID) { act(action, in: id) }
  func pointForTesting() { pointerMoved() }
  func menuForTesting(isOpen: Bool) { menuTracked(isOpen) }

  init() {
    panel = PassivePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.isFloatingPanel = true
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    panel.animationBehavior = .none
    panel.isMovable = false
    panel.acceptsMouseMovedEvents = true
    panel.ignoresMouseEvents = true
    panel.contentView = view
    Motion.applyTimeScale(to: panel)
    panel.identifier = NSUserInterfaceItemIdentifier("boltty.notch")
    view.onOpen = { [weak self] id in self?.onOpen?(id) }
    view.onAct = { [weak self] id, action in self?.act(action, in: id) }
    view.onPointer = { [weak self] in self?.pointerMoved() }
    view.onMenu = { [weak self] event in self?.showMenu(event) }
    observe()
  }

  private func observe() {
    func on(_ center: NotificationCenter, _ names: [Notification.Name], _ act: @escaping (NotchMascotController) -> Void) {
      for name in names {
        center.publisher(for: name).receive(on: RunLoop.main)
          .sink { [weak self] _ in if let self { act(self) } }
          .store(in: &subscriptions)
      }
    }
    on(.default, [NSApplication.didChangeScreenParametersNotification]) { $0.apply(animated: false) }
    let workspace = NSWorkspace.shared.notificationCenter
    on(workspace, [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification]) {
      $0.isSuspended = true
      $0.apply(animated: false)
    }
    on(workspace, [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification]) {
      $0.isSuspended = false
      $0.apply(animated: false)
    }
    on(workspace, [NSWorkspace.activeSpaceDidChangeNotification]) { $0.apply() }

    for (name, isOpen) in [("beginMenuTracking", true), ("endMenuTracking", false)] {
      menuObservers.append(DistributedNotificationCenter.default().addObserver(
        forName: .init("com.apple.HIToolbox.\(name)Notification"), object: nil, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.menuTracked(isOpen) }
      })
    }
  }

  func follow(_ chat: ChatWorkspaceCoordinator, settings: Published<AppSettings>.Publisher) {
    let reader = NotchReader(chat)
    self.reader = reader
    onAct = { [weak reader] id, action in await reader?.perform(action, in: id) ?? false }
    onShow = { [weak chat] id in
      chat?.refreshContext(for: id)
      chat?.refreshUsage(for: id)
    }
    onTurnEnd = { [weak chat] id in chat?.refreshUsage(for: id) }
    let store = chat.store
    let asks = store.objectWillChange
      .receive(on: RunLoop.main)
      .prepend(())
      .map { [weak store] in NotchStatus.asks(in: store?.transcripts ?? [:]) }
      .removeDuplicates()
    store.$conversations.combineLatest(settings, asks)
      .sink { [weak self] conversations, settings, waitingOn in
        self?.isOn = settings.showsNotchIsland
        self?.update(
          conversations: conversations,
          roster: MascotRoster(selections: settings.mascotSelections, preferred: settings.agentPreset),
          waitingOn: waitingOn)
      }
      .store(in: &subscriptions)
    reader.changes
      .receive(on: RunLoop.main)
      .throttle(for: .milliseconds(250), scheduler: RunLoop.main, latest: true)
      .sink { [weak self] in
        guard let self, isOn, let next = self.reader?.facts(of: status.chats) else { return }
        update(facts: next)
      }
      .store(in: &subscriptions)
  }

  func update(conversations: [Conversation], roster: MascotRoster,
              waitingOn: [UUID: PendingInteraction.Kind] = [:]) {
    self.conversations = conversations
    self.roster = roster
    self.waitingOn = waitingOn
    read()
  }

  func update(facts next: [UUID: NotchFacts]) {
    guard next != facts else { return }
    facts = next
    view.show(status, facts: facts, roster: roster)
  }

  private func act(_ action: NotchAction, in id: UUID) {
    guard action != .open, let onAct else { return onOpen?(id) ?? () }
    Task { [weak self] in
      let isDone = await onAct(id, action)
      guard let self, !isDone else { return }
      view.takeBackPress()
      onOpen?(id)
    }
  }

  func setPanelVisible(_ visible: Bool, screen: NSScreen?, conversationID: UUID?) {
    panelIsUp = visible
    hasBegun = true
    arrival?.cancel()
    arrival = nil
    guard !visible else { return say(nil) }
    preferredID = conversationID
    preferredScreen = screen.flatMap(Self.number)
    // The panel drips into the notch: the island comes out of it as the drop goes in.
    guard arrivalDelay > 0, !MotionPreferences.reduceMotion else { return arrive() }
    let item = DispatchWorkItem { [weak self] in self?.arrive() }
    arrival = item
    DispatchQueue.main.asyncAfter(deadline: .now() + Motion.scaled(arrivalDelay), execute: item)
  }

  private func arrive() {
    arrival = nil
    read()
    guard posture != .away else { return }
    view.swallow()
  }

  private func read() {
    let old = status
    status = .select(from: conversations, preferredID: preferredID, waitingOn: waitingOn)
    if status.isUnderWay { hasBegun = true }
    if let reader { facts = reader.facts(of: status.chats) }
    let wasOut = posture != .away
    if let id = said?.id {
      said = status.chats.first { $0.id == id && $0.isNews }
      if said == nil { say(nil) }
    }
    view.show(status, facts: facts, roster: roster)
    apply()
    if wasOut, posture != .away, let news = status.news(since: old) {
      say(news)
      readLimit(of: news)
      switch news.state {
      case .idle: view.celebrate(news)
      case .waiting: view.knock(news)
      case .working, .interrupted, .rateLimited, .failed: break
      }
    } else if !wasOut, posture != .away, arrival == nil, let front = status.front, front.isNews {
      say(front)
      readLimit(of: front)
    }
    scheduleKnocks()
  }

  private func readLimit(of chat: NotchChat) {
    if chat.badge == .done || chat.badge == .stopped { onTurnEnd?(chat.id) }
  }

  private func say(_ news: NotchChat?) {
    // An answer is about to be pressed: what is under the pointer does not change to another chat's.
    if island.pointer == .island, let said, let news, news.id != said.id { return }
    let news = news.flatMap { wouldCoverThePointer($0) ? nil : $0 }
    hush?.cancel()
    hush = nil
    said = news
    island.isSpeaking = news != nil
    apply()
    guard news != nil, island.pointer != .island else { return }
    let item = DispatchWorkItem { [weak self] in self?.say(nil) }
    hush = item
    DispatchQueue.main.asyncAfter(deadline: .now() + wordsDuration, execute: item)
  }

  private func wouldCoverThePointer(_ news: NotchChat) -> Bool {
    geometry?.cardWouldCover(readsPointer(), card: .of(news, facts[news.id] ?? NotchFacts())) == true
  }

  private func scheduleKnocks(_ turn: Int = 0) {
    let waiting = status.front.flatMap { $0.state == .waiting ? $0 : nil }
    if turn == 0 {
      guard waiting?.id != knockedFor else { return }
      knock?.cancel()
      knock = nil
      knockedFor = waiting?.id
    }
    guard let waiting, turn < Self.knocks.count else { return }
    let item = DispatchWorkItem { [weak self] in
      guard let self, knockedFor == waiting.id else { return }
      if posture == .resting || posture == .speaking { view.knock(waiting) }
      scheduleKnocks(turn + 1)
    }
    knock = item
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.knocks[turn], execute: item)
  }

  private static func number(of screen: NSScreen) -> NSNumber? {
    screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
  }

  private func place() -> (geometry: NotchGeometry, isFullScreen: Bool)? {
    if let geometryProvider { return geometryProvider().map { ($0, false) } }
    let screens = NSScreen.screens.sorted {
      Self.number(of: $0) == preferredScreen && Self.number(of: $1) != preferredScreen
    }
    for screen in screens {
      if let geometry = NotchGeometry(notchOf: screen) { return (geometry, readsFullScreen(screen)) }
    }
    return screens.first.map { (NotchGeometry(topEdgeOf: $0), readsFullScreen($0)) }
  }

  private func apply(animated: Bool = true) {
    let place = isStopped ? nil : place()
    island.isNeeded = !status.isQuiet && hasBegun && place != nil
    island.isHeld = panelIsUp || isSuspended || arrival != nil
    island.isFullScreen = place?.isFullScreen ?? false
    if let place {
      island.hasNotch = place.geometry.hasNotch
      if place.geometry != geometry {
        geometry = place.geometry
        panel.setFrame(place.geometry.window, display: false)
        view.frame = CGRect(origin: .zero, size: place.geometry.window.size)
        view.stand(in: place.geometry)
      }
    }
    let next = island.posture
    guard next != view.posture || (next == .speaking && said != view.said) else { return }
    if next != .away, !panel.isVisible || leave != nil {
      leave?.cancel()
      leave = nil
      panel.orderFrontRegardless()
      watchPointer(true)
    }
    let isAppearing = view.posture == .away
    view.take(next, said: said, animated: animated)
    syncPress()
    if next == .away { goAway(animated: animated) }
    if isAppearing, next != .away { pointerMoved() }
  }

  private func goAway(animated: Bool) {
    watchPointer(false)
    island.pointer = .elsewhere
    island.menuIsOpen = false
    leave?.cancel()
    let item = DispatchWorkItem { [weak self] in
      guard let self, posture == .away else { return }
      leave = nil
      view.settle()
      panel.orderOut(nil)
      view.stopAnimating()
    }
    leave = item
    guard animated, !MotionPreferences.reduceMotion else { return item.perform() }
    DispatchQueue.main.asyncAfter(deadline: .now() + Motion.scaled(Motion.standard * 2), execute: item)
  }

  private func watchPointer(_ watches: Bool) {
    guard watches == monitors.isEmpty else { return }
    guard watches else {
      monitors.forEach(NSEvent.removeMonitor)
      monitors.removeAll()
      pointerTurn?.item.cancel()
      pointerTurn = nil
      return
    }
    let kinds: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
    if let monitor = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: { [weak self] _ in
      MainActor.assumeIsolated { self?.pointerMoved() }
    }) { monitors.append(monitor) }
    if let monitor = NSEvent.addLocalMonitorForEvents(matching: kinds, handler: { [weak self] event in
      MainActor.assumeIsolated { self?.pointerMoved() }
      return event
    }) { monitors.append(monitor) }
  }

  private func pointerMoved() {
    guard let geometry, posture != .away else { return }
    let point = readsPointer()
    view.pointerMoved(to: panel.convertPoint(fromScreen: point))
    syncPress()
    let zone = geometry.zone(of: point, posture: posture, pose: view.pose)
    guard zone != island.pointer else {
      pointerTurn?.item.cancel()
      pointerTurn = nil
      return
    }
    guard zone != pointerTurn?.zone else { return }
    pointerTurn?.item.cancel()
    let item = DispatchWorkItem { [weak self] in
      guard let self else { return }
      pointerTurn = nil
      let leaves = island.pointer == .island
      island.pointer = zone
      if zone == .island {
        hush?.cancel()
        hush = nil
        apply()
        if posture == .open, status.rows.count == 1, let front = status.front { onShow?(front.id) }
      } else if leaves, said != nil {
        say(nil)
      } else {
        apply()
      }
    }
    let delay = NotchIsland.delay(from: island.pointer, to: zone)
    guard delay > 0 else { return item.perform() }
    pointerTurn = (zone, item)
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
  }

  private func syncPress() {
    guard let geometry else { return }
    let takes = geometry.takesPress(at: readsPointer(), posture: posture, pose: view.pose)
    if panel.ignoresMouseEvents == takes { panel.ignoresMouseEvents = !takes }
  }

  private func menuTracked(_ isOpen: Bool) {
    guard let geometry, posture != .away || island.menuIsOpen else { return }
    let point = readsPointer()
    let isInBar = point.y >= geometry.screen.maxY - geometry.bar && geometry.screen.insetBy(dx: 0, dy: -1).contains(point)
    let next = isOpen && (isInBar || island.menuIsOpen)
    guard next != island.menuIsOpen else { return }
    island.menuIsOpen = next
    apply()
  }

  private func showMenu(_ event: NSEvent) {
    let menu = NSMenu()
    let actions: [(String, () -> Void)] = [
      (String(localized: "Open Boltty AI"), { [weak self] in self?.onOpen?(nil) }),
      (String(localized: "Settings…"), { [weak self] in self?.onOpenSettings?() }),
    ]
    for (title, act) in actions { menu.addItem(NotchMenuItem(title: title, act: act)) }
    NSMenu.popUpContextMenu(menu, with: event, for: view)
  }

  func shutdown() {
    isStopped = true
    [arrival, hush, knock].forEach { $0?.cancel() }
    apply(animated: false)
    subscriptions.removeAll()
    menuObservers.forEach(DistributedNotificationCenter.default().removeObserver)
    menuObservers.removeAll()
  }
}

private final class NotchMenuItem: NSMenuItem {
  private let act: () -> Void

  init(title: String, act: @escaping () -> Void) {
    self.act = act
    super.init(title: title, action: #selector(choose), keyEquivalent: "")
    target = self
  }

  @available(*, unavailable)
  required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func choose() { act() }
}
