import AppKit
import XCTest
@testable import Boltty

/// At the foot of the screen, clear of the system's own alerts, which its pictures would show.
@MainActor
final class NotchDesk {
  static let size = CGSize(width: 1100, height: 420)
  static let bar: CGFloat = 39

  let dock = NotchMascotController()
  private var pointer: CGPoint
  let window: NSWindow
  let geometry: NotchGeometry
  private let roster = MascotRoster()

  init(notch: CGSize = CGSize(width: 220, height: 38), at centre: CGPoint? = nil) throws {
    let screen = try XCTUnwrap(NSScreen.main).frame
    let middle = centre ?? CGPoint(x: screen.midX, y: screen.minY + Self.size.height / 2 + 20)
    let frame = CGRect(
      x: (middle.x - Self.size.width / 2).rounded(), y: (middle.y - Self.size.height / 2).rounded(),
      width: Self.size.width, height: Self.size.height)
    window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.level = .popUpMenu
    window.contentView = NotchDeskView(notch: notch)
    window.orderFrontRegardless()
    let geometry = NotchGeometry(
      screen: frame,
      notch: CGRect(x: frame.midX - notch.width / 2, y: frame.maxY - notch.height, width: notch.width, height: notch.height),
      bar: Self.bar)
    self.geometry = geometry
    pointer = CGPoint(x: geometry.screen.minX + 60, y: geometry.screen.minY + 40)
    dock.geometryProvider = { geometry }
    dock.readsPointer = { [weak self] in self?.pointer ?? .zero }
    dock.arrivalDelay = 0
    dock.windowForTesting.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
    dock.setPanelVisible(false, screen: nil, conversationID: nil)
  }

  static func chat(
    _ agent: AgentId, _ state: ConversationExecutionState, _ title: String = "Fix the login form", age: TimeInterval = 0
  ) -> Conversation {
    Conversation(
      providerID: agent.rawValue, title: title, workingDirectory: "/tmp",
      updatedAt: Date().addingTimeInterval(-age), hasUnread: state != .working, lastKnownState: state)
  }

  static let permission = PendingInteraction.Kind.permission(
    PermissionPrompt(action: "bash", resources: ["ls"], savePatterns: [], toolCallID: nil))

  func show(_ chats: [Conversation], waitingOn: [UUID: PendingInteraction.Kind] = [:]) {
    dock.update(conversations: chats, roster: roster, waitingOn: waitingOn)
  }

  static func turn(_ steps: Int = 12, plan: NotchTurn.Plan? = nil, doing: String = "Running npm test",
                   for seconds: TimeInterval = 134, isOver: Bool = false) -> NotchTurn {
    let kinds: [NotchStep.Kind] = [.read, .read, .think, .edit, .edit, .think, .run, .edit, .edit, .read, .run, .run]
    let times: [TimeInterval] = [1, 9, 0, 26, 60, 1, 48, 6, 30, 3, 60, 14]
    var turn = NotchTurn(steps: (0..<steps).map { NotchStep(kind: kinds[$0 % 12], seconds: times[$0 % 12]) }, plan: plan)
    if !isOver, steps > 0 { turn.steps[steps - 1].since = Date().addingTimeInterval(-14) }
    turn.doing = doing
    turn.since = Date().addingTimeInterval(-seconds)
    if isOver { turn.until = Date() }
    (turn.files, turn.added, turn.removed) = (steps / 3, steps * 15 + 8, steps * 2)
    return turn
  }

  static let plan = NotchTurn.Plan(done: 3, count: 7, stepsSince: 2)

  static func ask(_ command: String = "rm -r ~/Downloads/old-builds") -> AgentQuestion {
    AgentQuestion(
      kind: .permission, requestID: "ask", header: "Permission", prompt: "Run this command?", detail: "bash\n" + command,
      options: [], allowsMultiple: false, allowsCustom: false)
  }

  static func question(_ prompt: String = "Where should the notes be kept?", _ options: [String] = ["SQLite", "JSON files"]) -> AgentQuestion {
    AgentQuestion(
      kind: .question, requestID: "question", header: nil, prompt: prompt,
      options: options.map { .init(label: $0, detail: nil) }, allowsMultiple: false, allowsCustom: true)
  }

  static func works(plan: NotchTurn.Plan? = plan, steps: Int = 12) -> NotchFacts {
    NotchFacts(turn: turn(steps, plan: plan), limit: .init(used: 36), context: 22)
  }

  static func asks(_ question: AgentQuestion = ask()) -> NotchFacts {
    NotchFacts(turn: turn(4), question: question, askedAt: Date().addingTimeInterval(-24))
  }

  static func done() -> NotchFacts {
    var facts = NotchFacts(turn: turn(isOver: true), limit: .init(used: 41, grew: 5))
    facts.turn.answer = "Permissions now come last, after the first question."
    return facts
  }

  func tell(_ facts: [UUID: NotchFacts]) { dock.update(facts: facts) }

  func point(_ place: CGPoint?) {
    pointer = place ?? CGPoint(x: geometry.screen.minX + 60, y: geometry.screen.minY + 40)
    dock.pointForTesting()
  }
  var onNotch: CGPoint { CGPoint(x: geometry.notch.midX, y: geometry.screen.maxY - 6) }
  var onMenus: CGPoint { CGPoint(x: geometry.screen.minX + 120, y: geometry.screen.maxY - 12) }

  func openWithChats(_ count: Int = 3) async throws {
    let ask = Self.chat(.codex, .waiting, "Clean up the Downloads folder")
    let works = Self.chat(.claude, .working, "Rewrite the onboarding flow so permissions come last")
    let chats = [
      works, ask, Self.chat(.grok, .idle, "Regex for phone numbers", age: 10),
      Self.chat(.opencode, .working, "Sort the screenshots", age: 5), Self.chat(.antigravity, .failed, "Backup script", age: 20),
      Self.chat(.claude, .idle, "Weekly notes", age: 30),
    ].prefix(count)
    dock.wordsDuration = 0.1
    show(Array(chats), waitingOn: [ask.id: Self.permission])
    var facts = [works.id: Self.works(), ask.id: Self.asks()]
    if count > 3 { facts[chats[3].id] = Self.works(plan: .init(done: 1, count: 5), steps: 5) }
    tell(facts)
    try await Task.sleep(for: .seconds(1))
    point(onNotch)
  }

  func close() {
    dock.shutdown()
    window.orderOut(nil)
  }
}

private final class NotchDeskView: NSView {
  private let notch: CGSize

  init(notch: CGSize) {
    self.notch = notch
    super.init(frame: CGRect(origin: .zero, size: NotchDesk.size))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var isFlipped: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    NSGradient(colors: [OKLCH(0.62, 0.09, 245).color, OKLCH(0.78, 0.08, 60).color])?.draw(in: bounds, angle: 90)
    let bar = CGRect(x: 0, y: 0, width: bounds.width, height: NotchDesk.bar)
    OKLCH(0.35, 0.05, 250).color.withAlphaComponent(0.55).setFill()
    bar.fill()
    let bold = NSFont.menuBarFont(ofSize: 0)
    var x: CGFloat = 16
    for (index, title) in ["Xcode", "File", "Edit", "View", "Find", "Navigate", "Editor", "Product", "Debug"].enumerated() {
      let words = NSAttributedString(string: title, attributes: [
        .font: index == 0 ? NSFontManager.shared.convert(bold, toHaveTrait: .boldFontMask) : bold,
        .foregroundColor: NSColor.white,
      ])
      words.draw(at: CGPoint(x: x, y: 11))
      x += words.size().width + 17
    }
    var right = bounds.width - 16
    for item in ["22 Dec 15:24", "100%", "ABC", "5°C", "●", "◐", "▲", "◆"] {
      let words = NSAttributedString(string: item, attributes: [.font: bold, .foregroundColor: NSColor.white])
      right -= words.size().width
      words.draw(at: CGPoint(x: right, y: 11))
      right -= 18
    }
    let page = CGRect(x: 60, y: NotchDesk.bar, width: bounds.width - 120, height: bounds.height)
    NSColor.white.setFill()
    page.fill()
    OKLCH(0.9, 0, 0).color.setFill()
    CGRect(x: page.minX, y: page.minY, width: page.width, height: 40).fill()
    for (index, title) in ["Inbox", "boltty · Pull requests", "Swift Forums", "Release notes", "Docs"].enumerated() {
      let tab = CGRect(x: page.minX + 80 + CGFloat(index) * 176, y: page.minY + 6, width: 168, height: 28)
      (index == 1 ? NSColor.white : OKLCH(0.86, 0, 0).color).setFill()
      NSBezierPath(roundedRect: tab, xRadius: 8, yRadius: 8).fill()
      NSAttributedString(string: title, attributes: [
        .font: roundedAppFont(size: 12), .foregroundColor: NSColor.black,
      ]).draw(at: CGPoint(x: tab.minX + 12, y: tab.minY + 6))
    }
    NSAttributedString(string: String(repeating: "The page the person reads while the agent works. ", count: 40), attributes: [
      .font: roundedAppFont(size: 14), .foregroundColor: OKLCH(0.3, 0, 0).color,
    ]).draw(in: page.insetBy(dx: 60, dy: 70))
    guard notch.width > 0 else { return }
    NSColor.black.setFill()
    let hardware = CGRect(x: bounds.midX - notch.width / 2, y: -20, width: notch.width, height: notch.height + 20)
    NSBezierPath(roundedRect: hardware, xRadius: 10, yRadius: 10).fill()
  }
}

/// TEST_RUNNER_BOLTTY_NOTCH_FILM=<dir> films the island going through its states.
@MainActor
final class NotchFilmOnScreen: XCTestCase {
  func testFilmTheIsland() async throws {
    guard let directory = ProcessInfo.processInfo.environment["BOLTTY_NOTCH_FILM"] else {
      throw XCTSkip("set TEST_RUNNER_BOLTTY_NOTCH_FILM=<dir> to film it")
    }
    let hangs = ProcessInfo.processInfo.environment["BOLTTY_NOTCH_FILM_HANGING"] != nil
    let desk = try NotchDesk(notch: hangs ? CGSize(width: 0, height: 30) : CGSize(width: 220, height: 38))
    defer { desk.close() }
    let reel = try record(desk.window.frame, seconds: 20, to: "\(directory)/notch\(hangs ? "-hanging" : "").mov")
    try await Task.sleep(for: .seconds(1.5))
    var claude = NotchDesk.chat(.claude, .working, "Rewrite the onboarding flow so permissions come last")
    var plan = NotchTurn.Plan(done: 0, count: 5)
    func facts(_ steps: Int, doing: String = "Editing Onboarding.swift") -> [UUID: NotchFacts] {
      var facts = NotchFacts(turn: NotchDesk.turn(steps, plan: plan, doing: doing), limit: .init(used: 36), context: 22)
      facts.askedAt = Date()
      facts.question = NotchDesk.ask("git push origin onboarding")
      return [claude.id: facts]
    }
    desk.show([claude])
    desk.tell(facts(0))
    for step in 1...3 {
      try await Task.sleep(for: .seconds(0.8))
      (plan.done, plan.stepsSince) = (step / 2, step % 2)
      desk.tell(facts(step))
    }
    try await Task.sleep(for: .seconds(0.8))
    desk.point(desk.onNotch)
    for step in 4...6 {
      try await Task.sleep(for: .seconds(1))
      (plan.done, plan.stepsSince) = (step / 2, step % 2)
      desk.tell(facts(step, doing: step == 6 ? "Running npm test" : "Editing Tour.swift"))
    }
    try await Task.sleep(for: .seconds(0.8))
    claude.lastKnownState = .waiting
    desk.show([claude], waitingOn: [claude.id: NotchDesk.permission])
    try await Task.sleep(for: .seconds(2.4))
    claude.lastKnownState = .working
    desk.show([claude])
    plan.done = 4
    desk.tell(facts(8, doing: "Running git push"))
    try await Task.sleep(for: .seconds(1.6))
    claude.lastKnownState = .idle
    claude.hasUnread = true
    desk.tell([claude.id: NotchDesk.done()])
    desk.show([claude])
    try await Task.sleep(for: .seconds(2.6))
    desk.point(nil)
    while reel.isRunning { try await Task.sleep(for: .seconds(0.1)) }
  }

  private func record(_ area: CGRect, seconds: Int, to path: String) throws -> Process {
    let screen = try XCTUnwrap(NSScreen.main).frame
    XCTAssertFalse(FileManager.default.fileExists(atPath: path), "a film already there is not written over")
    let reel = Process()
    reel.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    reel.arguments = ["-x", "-v", "-V", "\(seconds)", "-R",
                      "\(Int(area.minX)),\(Int(screen.maxY - area.maxY)),\(Int(area.width)),\(Int(area.height))", path]
    try reel.run()
    return reel
  }
}
