import AppKit
import XCTest
@testable import Boltty

@MainActor
struct Scene {
  let name: String
  let summary: String
  let stage: @MainActor (SceneStage) async throws -> Void

  static let all: [Scene] = [
    Scene(name: "prompt", summary: "the first screen, empty") { _ in },
    Scene(name: "prompt-draft", summary: "the first screen with a long draft typed") { stage in
      stage.view.field.setDraft(PromptDraft(
        "Find the biggest files in Downloads and tell me which ones are safe to delete, oldest first"))
    },
    Scene(name: "list", summary: "the chat list, All tab, rows grouped by day") { stage in
      _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    },
    Scene(name: "list-pinned", summary: "the chat list with two pinned chats over the days") { stage in
      let rows = stage.conversations.rows
      stage.conversations.rows = rows.enumerated().map { index, row in
        var row = row
        if index >= rows.count - 2 { row.pinnedAt = Date().addingTimeInterval(TimeInterval(index - rows.count)) }
        return row
      }
      stage.conversations.pinnedChats = Array(rows.suffix(2).map(\.id))
      _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    },
    Scene(name: "chat", summary: "a finished chat: question, folded work, answer, Copy") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true))
    },
    Scene(name: "chat-working", summary: "a turn at work: the working line under the question") { stage in
      stage.open(stage.chat(state: .running, reply: nil, done: false), canStop: true)
    },
    Scene(name: "chat-streaming", summary: "a reply still growing, the working line stood aside") { stage in
      stage.open(stage.chat(state: .running, reply: SceneText.partial, done: false), canStop: true)
    },
    Scene(name: "chat-queued", summary: "a turn at work with a follow-up queued behind it") { stage in
      stage.open(stage.chat(state: .running, reply: nil, done: false), canStop: true,
                 queued: "And put them in a Screenshots folder too")
    },
    Scene(name: "permission", summary: "a permission card: Allow Once, Always Allow, Reject") { stage in
      stage.open(stage.chat(state: .blocked, reply: nil, done: false), question: SceneText.permission)
    },
    Scene(name: "question", summary: "a multiple-choice question card from the agent") { stage in
      stage.open(stage.chat(state: .blocked, reply: nil, done: false), question: SceneText.question)
    },
    Scene(name: "plan", summary: "a plan card under the plan's text") { stage in
      stage.open(stage.chat(state: .blocked, reply: SceneText.plan, done: false), question: SceneText.planCard)
    },
    Scene(name: "failure", summary: "a turn that failed before any reply: the failure card") { stage in
      stage.open(stage.chat(state: .failed, reply: nil, done: false),
                 notice: "claude: API Error: 529 {\"type\":\"overloaded_error\"}",
                 retry: SceneText.request)
    },
  ]

  static func named(_ name: String) -> Scene? { all.first { $0.name == name } }
}

@MainActor
final class SceneStage {
  let controller: AgentPaletteController
  let conversations: FakeBolttyAIConversations
  let view: AgentPaletteView

  init(controller: AgentPaletteController, conversations: FakeBolttyAIConversations, view: AgentPaletteView) {
    self.controller = controller
    self.conversations = conversations
    self.view = view
  }

  func chat(state: AgentReportedState, reply: String?, done: Bool) -> (UUID, [ConversationMessage], AgentReportedState) {
    let id = UUID()
    let start = Date().addingTimeInterval(-48)
    func step(_ id: String, _ summary: String, _ at: TimeInterval) -> AgentActivity {
      AgentActivity(
        id: id, name: "bash", summary: summary, state: .completed, files: [],
        startedAt: start.addingTimeInterval(at), endedAt: start.addingTimeInterval(at + 3))
    }
    var parts: [ConversationPart] = [
      .activity(step("t1", "ls ~/Desktop", 2)),
      .activity(step("t2", "mdls -name kMDItemContentCreationDate *.png", 6)),
    ]
    if let reply { parts.append(.text(TextPart(id: "a1-text", kind: .text, text: reply))) }
    var messages = [ConversationMessage(
      id: "u1", role: .user, createdAt: start,
      parts: [.text(TextPart(id: "u1-text", kind: .text, text: SceneText.request))])]
    if state != .failed {
      messages.append(ConversationMessage(
        id: "a1", role: .agent, createdAt: start, completedAt: done ? start.addingTimeInterval(41) : nil,
        parts: parts))
    }
    conversations.conversationsByID[id] = Conversation(
      id: id, providerID: AgentId.claude.rawValue, title: SceneText.request, workingDirectory: NSHomeDirectory())
    return (id, messages, state)
  }

  func open(
    _ chat: (UUID, [ConversationMessage], AgentReportedState),
    question: AgentQuestion? = nil, canStop: Bool = false, queued: String? = nil,
    notice: String? = nil, retry: String? = nil
  ) {
    let (id, messages, state) = chat
    conversations.previews[id] = BolttyAISessionPreview(
      id: id, title: "Rename the screenshots", agent: .claude, state: state,
      body: question?.prompt ?? "", question: question, messages: messages, canStop: canStop,
      modelChip: BolttyAIModelChip(name: "Opus", effort: "High", help: ""),
      notice: notice, retryPrompt: retry, queuedPrompt: queued)
    controller.addressConversation(id)
  }
}

enum SceneText {
  static let request = "Rename the screenshots on my Desktop by the date they were taken"
  static let answer = """
  Done. I renamed **14 screenshots** to `2026-10-24 18.02.11.png` and so on, \
  using the date each one was taken rather than when it was copied.

  - Two were taken in the same second, so the second one ends in ` (2)`.
  - Nothing else on the Desktop was touched.

  Want me to move them into a `Screenshots` folder as well?
  """
  static let partial = "Done. I renamed **14 screenshots** to `2026-10-24 18.02.11.png` and so on, using the date"
  static let plan = """
  # Rename the screenshots

  1. List every `.png` on the Desktop.
  2. Read each one's creation date with `mdls`.
  3. Rename it to that date, adding ` (2)` where two share a second.
  """
  static let permission = AgentQuestion(
    kind: .permission, requestID: "scene", header: "Approval", prompt: "Run this command?",
    detail: "mv -n ~/Desktop/Screenshot*.png ~/Desktop/Screenshots/",
    options: [.init(label: "Allow Once", detail: nil, value: "once"),
              .init(label: "Always Allow", detail: "to this chat", value: "always"),
              .init(label: "Reject", detail: nil, value: "reject")],
    allowsMultiple: false, allowsCustom: false)
  static let question = AgentQuestion(
    kind: .question, requestID: "scene", header: "Naming",
    prompt: "Which date should the names use?",
    options: [.init(label: "When it was taken", detail: "from the picture's own record"),
              .init(label: "When it was copied", detail: "the file's date on this Mac")],
    allowsMultiple: false, allowsCustom: true)
  static let planCard = AgentQuestion(
    kind: .plan, requestID: "scene", header: PlanPrompt(markdown: plan).title, prompt: "",
    options: [.init(label: "Approve", detail: nil, value: "approve"),
              .init(label: "Request Changes", detail: nil, value: "requestChanges"),
              .init(label: "Quit", detail: nil, value: "quit")],
    allowsMultiple: false, allowsCustom: false, copyText: plan)
}

@MainActor
final class SceneShots: XCTestCase {
  private var backdrop: NSWindow?
  private var retained: [FakeBolttyAIConversations] = []

  override func setUp() async throws {
    guard ProcessInfo.processInfo.environment["BOLTTY_SCENE"] != nil else {
      throw XCTSkip("run scripts/scene.sh to photograph the panel in a named state")
    }
    ChatBackdrop.chosenForTesting = .standard
    let screen = try XCTUnwrap(NSScreen.main)
    let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
    window.collectionBehavior = [.canJoinAllSpaces, .stationary]
    let sunset = SunsetView(frame: CGRect(origin: .zero, size: screen.frame.size))
    window.contentView = sunset
    window.setFrame(screen.frame, display: true)
    window.orderFrontRegardless()
    sunset.dawn()
    backdrop = window
    CGWarpMouseCursorPosition(CGPoint(x: 2, y: screen.frame.height / 2))
    try await Task.sleep(for: .seconds(1.5))
  }

  override func tearDown() async throws {
    ChatBackdrop.chosenForTesting = nil
    backdrop?.orderOut(nil)
    backdrop = nil
    try await super.tearDown()
  }

  func testPhotographScenes() async throws {
    let environment = ProcessInfo.processInfo.environment
    let directory = try XCTUnwrap(environment["BOLTTY_SCENE_DIR"], "BOLTTY_SCENE_DIR is where pictures go")
    let asked = (environment["BOLTTY_SCENE"] ?? "").split(separator: ",").map(String.init)
    let scenes = asked == ["all"] ? Scene.all : try asked.map { name in
      try XCTUnwrap(Scene.named(name), "no scene \(name); known: \(Scene.all.map(\.name).joined(separator: ", "))")
    }
    for scene in scenes {
      let stage = makeStage()
      stage.controller.show()
      try await Task.sleep(for: .seconds(1))
      try await scene.stage(stage)
      try await Task.sleep(for: .seconds(2))
      try photograph(stage.view, to: "\(directory)/\(scene.name).png")
      try SceneReading.lines(of: stage.view).map { $0 + "\n" }.joined()
        .write(toFile: "\(directory)/\(scene.name).txt", atomically: true, encoding: .utf8)
      stage.controller.hide()
      try await Task.sleep(for: .seconds(0.8))
    }
  }

  private func makeStage() -> SceneStage {
    let model = AppModel(settings: AppSettings(), defaults: isolatedDefaults("boltty.tests.scenes"))
    let conversations = FakeBolttyAIConversations()
    conversations.plannedProvider = AgentId.claude.rawValue
    conversations.launchable = AgentId.adapterCases.map(\.rawValue)
    conversations.inheritedDirectory = NSHomeDirectory()
    conversations.agentsAcceptingAttachments = Set(conversations.launchable)
    conversations.usages = [
      AgentId.claude.rawValue: AgentUsage(windows: [AgentUsageWindow(kind: .session, usedPercent: 38)]),
      AgentId.codex.rawValue: AgentUsage(windows: [AgentUsageWindow(kind: .weekly, usedPercent: 24)]),
    ]
    let hour: TimeInterval = 3600
    let rows: [(String, AgentId, TimeInterval, AgentReportedState?, Bool)] = [
      ("Rename the screenshots on my Desktop by date", .claude, 0.1, nil, false),
      ("Why is the build slower since Tuesday?", .codex, 0.5, .running, false),
      ("Summarise this PDF in five bullet points", .antigravity, 1.2, nil, true),
      ("Write a regex for Ukrainian phone numbers", .grok, 3, nil, false),
      ("Convert the recordings folder to m4a", .opencode, 5, nil, false),
      ("Draft a reply to the landlord about the heating", .claude, 26, nil, false),
      ("Set up a cron job that backs up ~/Notes", .codex, 30, nil, false),
      ("Which image upscaler works well on a Mac?", .opencode, 50, nil, false),
    ]
    conversations.rows = rows.map { title, agent, ago, state, unread in
      BolttyAISessionItem(
        id: UUID(), title: title, subtitle: agent.displayName, agent: agent, isCurrent: false,
        updatedAt: Date().addingTimeInterval(-ago * hour), state: state, hasUnread: unread)
    }
    conversations.deletableChats = Set(conversations.rows.map(\.id))
    let controller = AgentPaletteController(model: model, conversations: conversations)
    let view = controller.window!.contentView as! AgentPaletteView
    view.shellUsesClearGlass = true
    retained.append(conversations)
    return SceneStage(controller: controller, conversations: conversations, view: view)
  }

  private func photograph(_ view: AgentPaletteView, to path: String) throws {
    let window = try XCTUnwrap(view.window)
    view.layoutSubtreeIfNeeded()
    let surface = window.convertToScreen(view.convert(view.unifiedSurfaceFrameForTesting, to: nil))
    let area = surface.insetBy(dx: -40, dy: -40)
    let top = NSScreen.screens.first?.frame.maxY ?? area.maxY
    let clipped = area.intersection(NSScreen.main?.frame ?? area)
    let rect = "\(Int(clipped.minX)),\(Int(top - clipped.maxY)),\(Int(clipped.width)),\(Int(clipped.height))"
    let shot = Process()
    shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    shot.arguments = ["-x", "-R", rect, path]
    try shot.run()
    shot.waitUntilExit()
    let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
    XCTAssertGreaterThan(size, 0, "screencapture wrote nothing: allow Screen Recording for Xcode's test runner")
  }
}

@MainActor
enum SceneReading {
  static func lines(of view: NSView) -> [String] {
    var lines: [String] = []
    walk(view, depth: 0, into: &lines)
    return lines
  }

  private static func walk(_ element: Any, depth: Int, into lines: inout [String]) {
    guard depth < 40, let element = element as? NSObject & NSAccessibilityProtocol else { return }
    if let view = element as? NSView, view.isHiddenOrHasHiddenAncestor || view.alphaValue == 0 { return }
    let role = element.accessibilityRole()?.rawValue.replacingOccurrences(of: "AX", with: "") ?? "?"
    let words = [element.accessibilityLabel(), element.accessibilityTitle(), element.accessibilityValue() as? String]
      .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    let children = element.accessibilityChildren() ?? []
    if !words.isEmpty {
      let said = Array(NSOrderedSet(array: words)) as? [String] ?? words
      lines.append(String(repeating: "  ", count: min(depth, 12)) + "\(role): " + said.joined(separator: " · ")
        .replacingOccurrences(of: "\n", with: " ⏎ "))
    }
    for child in children { walk(child, depth: words.isEmpty ? depth : depth + 1, into: &lines) }
  }
}
