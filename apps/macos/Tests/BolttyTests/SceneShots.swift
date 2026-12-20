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
    Scene(name: "prompt-repo-draft", summary: "the first screen in a repository, a draft beside folder and branch") { stage in
      stage.view.setWorkingDirectory(WorkingDirectoryChip(path: NSHomeDirectory() + "/enko.work", isEditable: true, branch: "main"))
      stage.view.field.setDraft(PromptDraft("Lets disable a gradient animation when load projects and"))
      stage.view.textDidChange(Notification(name: NSText.didChangeNotification, object: stage.view.field))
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
    Scene(name: "chat", summary: "a finished chat: question, answer, Copy, and the turn's work folded into one row") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true))
    },
    Scene(name: "chat-turn-open", summary: "a finished turn's work row opened: its steps, one opened in place") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true))
      try await Task.sleep(for: .seconds(0.3))
      guard let row = SceneViews.first(PaletteTurnWorkView.self, in: stage.view) else { return }
      row.pressForTesting()
      try await Task.sleep(for: .seconds(0.2))
      SceneViews.all(TurnStepRow.self, in: stage.view).last?.accessibilityPerformPress()
      try await Task.sleep(for: .seconds(0.3))
      stage.view.previewCardForTesting.scrollToLatestForTesting()
    },
    Scene(name: "chat-changes", summary: "a finished turn that edited files: the summary's +added −removed") { stage in
      var (id, messages, state) = stage.chat(state: .finished, reply: SceneText.answer, done: true)
      let folder = NSHomeDirectory() + "/enko.work/"
      func edit(_ id: String, _ path: String, _ old: String, _ new: String) -> ConversationPart {
        .activity(AgentActivity(
          id: id, name: "edit", summary: "Edited", state: .completed, files: [folder + path],
          diff: FileDiff.between(old, new), kind: .edit))
      }
      messages[1].parts.insert(contentsOf: [
        edit("e1", "styles.css", "a {\n  will-change: transform, width;\n}\n", "a {\n  will-change: transform;\n}\n"),
        edit("e2", "assets/js/work-reel.js", "one\ntwo\nthree\n", "one\n2\n2b\nthree\nfour\n"),
      ], at: 2)
      stage.open((id, messages, state))
    },
    Scene(name: "chat-work-cards", summary: "a finished turn's work open: a thought, a read on one line, a command with output, an edit's diff") { stage in
      let start = Date().addingTimeInterval(-48)
      func ran(_ id: String, _ command: String, _ output: String?, _ at: TimeInterval, _ took: TimeInterval) -> ConversationPart {
        .activity(AgentActivity(
          id: id, name: "bash", summary: command, state: .completed, detail: output,
          startedAt: start.addingTimeInterval(at), endedAt: start.addingTimeInterval(at + took),
          kind: .command, input: command))
      }
      let parts: [ConversationPart] = [
        .reasoning(TextPart(id: "r1", kind: .reasoning, text: "**Reading the dates**\n\nEach screenshot keeps its moment in the metadata, not in the copy date.")),
        .activity(AgentActivity(id: "d1", name: "read", summary: "rename.sh", state: .completed, kind: .read)),
        ran("t1", "ls ~/Desktop", "14 screenshots, 3 folders", 2, 0.3),
        .activity(AgentActivity(
          id: "e1", name: "edit", summary: "Edited rename.sh", state: .completed,
          files: [NSHomeDirectory() + "/Desktop/rename.sh"],
          diff: FileDiff.between(
            "for f in *.png; do\n  mv -n \"$f\" \"$d.png\"\ndone\n",
            "for f in *.png; do\n  d=$(mdls -raw -name kMDItemContentCreationDate \"$f\")\n  mv -n \"$f\" \"$d.png\"\ndone\n"),
          kind: .edit)),
        .text(TextPart(id: "a1-text", kind: .text, text: "Done. I renamed **14 screenshots** to `2026-10-24 18.02.11.png` and so on.")),
      ]
      let id = UUID()
      let messages = [
        ConversationMessage(id: "u1", role: .user, createdAt: start,
          parts: [.text(TextPart(id: "u1-text", kind: .text, text: SceneText.request))]),
        ConversationMessage(id: "a1", role: .agent, createdAt: start, completedAt: start.addingTimeInterval(41), parts: parts),
      ]
      stage.conversations.conversationsByID[id] = Conversation(
        id: id, providerID: AgentId.claude.rawValue, title: SceneText.request, workingDirectory: NSHomeDirectory())
      stage.open((id, messages, .finished))
      try await Task.sleep(for: .seconds(0.3))
      stage.view.previewCardForTesting.transcriptScroll.contentView.scroll(to: .zero)
      try await Task.sleep(for: .seconds(0.2))
    },
    Scene(name: "chat-work-picture", summary: "reads folded to lines, a picture the agent looked at standing in its block") { stage in
      let start = Date().addingTimeInterval(-30)
      let shot = try XCTUnwrap(Bundle.main.url(forResource: "stage-wallpaper", withExtension: "webp"))
      func read(_ id: String, _ command: String, _ kind: AgentActivity.Kind) -> ConversationPart {
        .activity(AgentActivity(
          id: id, name: "bash", summary: command, state: .completed, detail: "1  body {\n2    margin: 0;\n3  }",
          startedAt: start, endedAt: start.addingTimeInterval(0.4), kind: kind, input: command))
      }
      let parts: [ConversationPart] = [
        .reasoning(TextPart(id: "r1", kind: .reasoning, text: "**Verifying hover styles and CSS structure**")),
        read("n1", "nl -ba styles.css | sed -n '2780,2975p;3365,3450p;3680,3735p'", .read),
        read("n2", "rg -n \"@media \\(hover: hover\\)\" styles.css assets/css ai/index.html", .search),
        read("n3", "nl -ba styles.css | sed -n '3860,4070p'", .read),
        .activity(AgentActivity(
          id: "p1", name: "view_image", summary: "Viewed " + shot.lastPathComponent, state: .completed,
          files: [shot.path], startedAt: start, endedAt: start.addingTimeInterval(0.2), kind: .read)),
        .text(TextPart(id: "a1-text", kind: .text, text: "The hover styles only apply where a pointer can hover, and the backdrop reads as intended.")),
      ]
      let id = UUID()
      let messages = [
        ConversationMessage(id: "u1", role: .user, createdAt: start,
          parts: [.text(TextPart(id: "u1-text", kind: .text, text: "Check the hover styles against the backdrop"))]),
        ConversationMessage(id: "a1", role: .agent, createdAt: start, completedAt: start.addingTimeInterval(12), parts: parts),
      ]
      stage.conversations.conversationsByID[id] = Conversation(
        id: id, providerID: AgentId.codex.rawValue, title: "Hover styles", workingDirectory: NSHomeDirectory())
      stage.open((id, messages, .finished))
      try await Task.sleep(for: .seconds(0.8))
    },
    Scene(name: "chat-work-output", summary: "a long command standing open by itself: wrapped lines, the preview cut") { stage in
      let start = Date().addingTimeInterval(-20)
      let command = "git status --short && rg -n -C 3 \"work-reel|role=.*button|tabindex|data-media-has-detail\" assets/js index.html | sed -n '1,260p'"
      let output = [
        "M assets/js/work-reel.js",
        "M assets/js/feed-filters.js",
        "assets/js/work-reel.js-29-",
        "assets/js/work-reel.js-30-  function createTile(item, index, reduceMotion) {",
        "assets/js/work-reel.js-31-    var tile = document.createElement(\"div\");",
        "assets/js/work-reel.js:32:    tile.className = \"work-reel-tile\";",
        "assets/js/work-reel.js-33-    tile.setAttribute(\"role\", \"button\");",
        "assets/js/work-reel.js:34:    tile.setAttribute(\"tabindex\", \"-1\");",
        "assets/js/work-reel.js-35-    tile.setAttribute(\"aria-label\", \"Open \" + labelFor(item, index) + \", \" + kindFor(item));",
        "assets/js/work-reel.js-36-    tile.setAttribute(\"aria-haspopup\", \"dialog\");",
        "assets/js/work-reel.js-37-    tile.dataset.mediaType = item.type;",
        "--",
        "assets/js/work-reel.js-150-  }",
        "assets/js/work-reel.js-151-  for (var copy = 0; copy < REPEATS; copy++) {",
        "assets/js/work-reel.js-152-    for (var item = 0; item < tilesForCopy * media.length; item++) {",
        "assets/js/work-reel.js-153-      if (!matches(item)) continue;",
        "assets/js/work-reel.js-154-      wrap.appendChild(createTile(item, index, reduceMotion));",
        "assets/js/work-reel.js-155-    }",
        "assets/js/work-reel.js-156-  }",
        "assets/js/feed-filters.js:12:  var tile = document.querySelector(\".work-reel-tile\");",
        "assets/js/feed-filters.js-13-  if (!tile) return;",
        "assets/js/feed-filters.js-14-  tile.setAttribute(\"aria-pressed\", String(active));",
      ].joined(separator: "\n")
      let id = UUID()
      let messages = [
        ConversationMessage(id: "u1", role: .user, createdAt: start,
          parts: [.text(TextPart(id: "u1-text", kind: .text, text: SceneText.request))]),
        ConversationMessage(id: "a1", role: .agent, createdAt: start, completedAt: start.addingTimeInterval(4), parts: [
          .activity(AgentActivity(
            id: "t1", name: "bash", summary: command, state: .completed, detail: output,
            startedAt: start.addingTimeInterval(1), endedAt: start.addingTimeInterval(4),
            kind: .command, input: command)),
          .text(TextPart(id: "a1-text", kind: .text, text: "The reel's tiles now carry the button role.")),
        ]),
      ]
      stage.conversations.conversationsByID[id] = Conversation(
        id: id, providerID: AgentId.claude.rawValue, title: SceneText.request, workingDirectory: NSHomeDirectory())
      stage.open((id, messages, .finished))
      try await Task.sleep(for: .seconds(0.4))
    },
    Scene(name: "chat-working", summary: "a turn at work: the deck under the question, its edges over the Now card") { stage in
      stage.open(stage.chat(state: .running, reply: nil, done: false), canStop: true)
    },
    Scene(name: "chat-working-open", summary: "a turn at work: a command running in the Now card, Stop and Skip this step") { stage in
      var (id, messages, state) = stage.chat(state: .running, reply: nil, done: false)
      messages[1].parts.insert(.reasoning(TextPart(
        id: "r1", kind: .reasoning,
        text: "**Reading the dates**\n\nEach screenshot keeps the moment it was taken in its metadata.")), at: 0)
      messages[1].parts.append(.activity(AgentActivity(
        id: "t3", name: "bash", summary: "for f in *.png; do mv \"$f\" …; done", state: .running,
        detail: "Screenshot 2026-10-24 at 18.02.11.png → 2026-10-24 18.02.11.png", startedAt: Date())))
      stage.open((id, messages, state), canStop: true)
      try await Task.sleep(for: .seconds(0.4))
    },
    Scene(name: "chat-working-plan", summary: "a turn at work with the agent's plan under the Now card, a note on a step") { stage in
      var (id, messages, state) = stage.chat(state: .running, reply: nil, done: false)
      messages[1].parts.append(.activity(AgentPlan.activity(id: "plan", steps: [
        PlanStep(text: "Read the screenshots' dates", status: .completed),
        PlanStep(text: "Rename every screenshot", status: .inProgress),
        PlanStep(text: "Move them into a Screenshots folder", status: .pending),
        PlanStep(text: "Check nothing was overwritten", status: .pending),
        PlanStep(text: "List what changed", status: .pending),
        PlanStep(text: "Empty the Trash", status: .pending),
      ])))
      messages[1].parts.append(.activity(AgentActivity(
        id: "t3", name: "bash", summary: "Renaming the screenshots", state: .running,
        detail: "Screenshot 2026-10-24 at 18.02.11.png → 2026-10-24 18.02.11.png", startedAt: Date(),
        kind: .command, input: "for f in *.png; do mv \"$f\" …; done")))
      stage.open((id, messages, state), canStop: true)
      try await Task.sleep(for: .seconds(0.3))
      guard let row = SceneViews.first(DeckPlanRow.self, in: stage.view) else { return }
      _ = row.accessibilityPerformPress()
      _ = stage.view.notePlanStep("keep the original names in a list", delivered: true)
      try await Task.sleep(for: .seconds(0.3))
    },
    Scene(name: "chat-streaming", summary: "a reply still growing, the deck stood aside") { stage in
      stage.open(stage.chat(state: .running, reply: SceneText.partial, done: false), canStop: true)
    },
    Scene(name: "chat-queued", summary: "a turn at work with a follow-up queued behind it") { stage in
      stage.open(stage.chat(state: .running, reply: nil, done: false), canStop: true,
                 queued: "And put them in a Screenshots folder too")
    },
    Scene(name: "chat-dictating", summary: "a finished chat dictating: the composer's foot is the take, ×, wave, time, microphone") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true))
      try await Task.sleep(for: .seconds(0.5))
      stage.view.setVoiceListening(true)
      stage.view.applyVoiceTranscript("And sort them by date")
    },
    Scene(name: "chat-actions", summary: "⌘K over a finished chat: the chat's, composer's and panel's actions") { stage in
      let chat = stage.chat(state: .finished, reply: SceneText.answer, done: true)
      stage.open(chat)
      _ = stage.controller.showActions(for: chat.0)
    },
    Scene(name: "chat-selection", summary: "words selected in an answer, the bar over them, a question typed in its field") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true))
      try await Task.sleep(for: .seconds(0.5))
      guard let answer = SceneViews.first(PaletteAnswerTextView.self, in: stage.view) else { return }
      answer.window?.makeFirstResponder(answer)
      answer.setSelectedRange(NSRange(location: 0, length: min(24, (answer.string as NSString).length)))
      stage.view.answerSelectionEnded(in: answer)
      try await Task.sleep(for: .seconds(0.5))
      guard let bar = SceneViews.first(PaletteSelectionBar.self, in: stage.view),
            let ask = SceneViews.first(NSTextField.self, in: bar),
            let window = bar.window
      else { return }
      window.makeFirstResponder(ask)
      for letter in "why" {
        let key = NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
          context: nil, characters: String(letter), charactersIgnoringModifiers: String(letter),
          isARepeat: false, keyCode: 0)
        if let key { window.sendEvent(key) }
      }
      try await Task.sleep(for: .seconds(0.5))
    },
    Scene(name: "chat-attach", summary: "the + list over a chat's composer") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true))
      stage.view.perform(Selector(("attachButtonPressed")))
    },
    Scene(name: "chat-mention", summary: "the @ list over a chat's composer, files and chats") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true))
      stage.view.field.setDraft(PromptDraft("Compare with @"))
      stage.view.textDidChange(Notification(name: NSText.didChangeNotification, object: stage.view.field))
      try await Task.sleep(for: .seconds(1.5))
    },
    Scene(name: "chat-mention-repeat", summary: "@rep in a chat's composer: Repeat's rows over the rest") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true))
      stage.view.field.setDraft(PromptDraft("Check this again @rep"))
      stage.view.textDidChange(Notification(name: NSText.didChangeNotification, object: stage.view.field))
      try await Task.sleep(for: .seconds(1.5))
    },
    Scene(name: "chat-minimal", summary: "the open chat at its barest, as beside a region: no header, Expand and Close") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true))
      stage.view.previewCardForTesting.isMinimal = true
    },
    Scene(name: "help-tag", summary: "a help tag over the model chip, on the help tags' grey") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true))
      try await Task.sleep(for: .seconds(0.3))
      PaletteHelpPresenter.shared.schedule(
        for: stage.view.modelChipButtonForTesting, text: "Model", shortcut: "⇧⌘M", rows: [])
      try await Task.sleep(for: .seconds(1.2))
    },
    Scene(name: "chat-repeat", summary: "a chat that repeats: the Repeat chip after the model chip") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true))
      stage.view.pendingRepeat = .daily(hour: 9, minute: 0, weekdays: AutomationSchedule.weekdays)
    },
    Scene(name: "prompt-repeat", summary: "the first screen with a schedule waiting for the send: the Repeat chip") { stage in
      stage.view.field.setDraft(PromptDraft("Check my unfinished work"))
      stage.view.textDidChange(Notification(name: NSText.didChangeNotification, object: stage.view.field))
      stage.view.pendingRepeat = .daily(hour: 15, minute: 47, weekdays: [6])
    },
    Scene(name: "prompt-mention-preview", summary: "the @ list on the first screen, the chosen file previewed over its row") { stage in
      stage.view.field.setDraft(PromptDraft("@"))
      stage.view.textDidChange(Notification(name: NSText.didChangeNotification, object: stage.view.field))
      try await Task.sleep(for: .seconds(1.5))
      for _ in 0..<7 { _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:))) }
      try await Task.sleep(for: .seconds(1.5))
    },
    Scene(name: "prompt-mention-picture", summary: "the @ list in a folder of pictures, the chosen one previewed") { stage in
      stage.view.setWorkingDirectory(WorkingDirectoryChip(path: NSHomeDirectory() + "/Pictures/Screenshots", isEditable: true))
      stage.view.field.setDraft(PromptDraft("@"))
      stage.view.textDidChange(Notification(name: NSText.didChangeNotification, object: stage.view.field))
      try await Task.sleep(for: .seconds(2))
      for _ in 0..<5 { _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:))) }
      try await Task.sleep(for: .seconds(2))
    },
    Scene(name: "prompt-actions", summary: "⌘K on the first screen") { stage in
      _ = stage.controller.showActions(for: nil)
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
    Scene(name: "ask-region", summary: "a region drawn: its small chat beside it, listening") { stage in
      _ = try await stage.askAbout()
    },
    Scene(name: "ask-answer", summary: "a region's chat answered, a pointer and a circle on the screen") { stage in
      let id = try await stage.askAbout()
      stage.answer(id, question: SceneText.askQuestion, reply: SceneText.askAnswer)
      let region = stage.region
      stage.marks.wear(.claude)
      stage.marks.draw([AskBolttyStroke(
        shape: AskBolttyShape(kind: .circle(center: CGPoint(x: 300, y: 500), radius: 120)),
        frame: region)])
      stage.marks.point(at: CGPoint(x: region.minX + region.width * 0.7, y: region.midY))
    },
    Scene(name: "ask-steps", summary: "steps: the screen freed, a pointer at step 2 and its hint") { stage in
      let id = try await stage.askAbout()
      stage.answer(id, question: SceneText.askHow, reply: SceneText.askSteps)
      stage.asker.onGuiding?(true)
      stage.marks.wear(.claude)
      stage.marks.setHints(AskBolttyController.stepHints(guiding: true, number: 2))
      stage.marks.point(at: CGPoint(x: stage.region.maxX + 120, y: stage.region.maxY + 40))
    },
    Scene(name: "failure-limit", summary: "a used-up plan: the limit card with Continue at, Ask and Choose Agent") { stage in
      var chat = stage.chat(state: .failed, reply: nil, done: false)
      chat.1.append(ConversationMessage(
        id: "a1", role: .agent, createdAt: Date(),
        failure: MessageFailure(
          name: "AntigravityError",
          message: "Individual quota reached. Please upgrade your subscription to increase your quota.",
          rateLimit: RateLimitHit(resetsAt: Date().addingTimeInterval(2 * 86_400)))))
      stage.open(chat, retry: SceneText.request) { preview in
        preview.nextAgent = .grok
        preview.forkAgents = [.grok, .codex]
        preview.canResume = true
      }
    },
  ]

  static func named(_ name: String) -> Scene? { all.first { $0.name == name } }
}

@MainActor
final class SceneStage {
  let controller: AgentPaletteController
  let conversations: FakeBolttyAIConversations
  let view: AgentPaletteView
  let asker = SceneRegionAsker()
  let marks = AskBolttyMarks()
  var shotArea: CGRect?

  init(controller: AgentPaletteController, conversations: FakeBolttyAIConversations, view: AgentPaletteView) {
    self.controller = controller
    self.conversations = conversations
    self.view = view
  }

  var region: CGRect {
    let screen = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    return CGRect(x: screen.midX - 40, y: screen.midY - 60, width: 360, height: 220)
  }

  func askAbout() async throws -> UUID {
    let id = try await RegionChatStage.open(controller, conversations, about: region, asker: asker)
    shotArea = RegionChatStage.area(around: region, in: view)
    return id
  }

  func answer(_ id: UUID, question: String, reply: String) {
    RegionChatStage.answer(id, question: question, reply: reply, in: controller, conversations)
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
    notice: String? = nil, retry: String? = nil,
    adjust: (inout BolttyAISessionPreview) -> Void = { _ in }
  ) {
    let (id, messages, state) = chat
    var preview = BolttyAISessionPreview(
      id: id, title: "Rename the screenshots", agent: .claude, state: state,
      body: question?.prompt ?? "", question: question, messages: messages, canStop: canStop,
      modelChip: BolttyAIModelChip(name: "Opus", effort: "High", help: ""),
      notice: notice, retryPrompt: retry, queuedPrompt: queued)
    adjust(&preview)
    conversations.previews[id] = preview
    controller.addressConversation(id)
  }
}

@MainActor
enum RegionChatStage {
  static func open(
    _ controller: AgentPaletteController, _ conversations: FakeBolttyAIConversations,
    about region: CGRect, asker: SceneRegionAsker, frozen: FrozenScreen? = nil
  ) async throws -> UUID {
    asker.makeChat = { [conversations] in
      let id = UUID()
      conversations.conversationsByID[id] = Conversation(
        id: id, providerID: AgentId.claude.rawValue, title: SceneText.askQuestion,
        workingDirectory: NSHomeDirectory())
      conversations.previews[id] = BolttyAISessionPreview(
        id: id, title: SceneText.askQuestion, agent: .claude, state: .finished, body: "")
      return id
    }
    controller.regionAsker = asker
    controller.screenRecordingAccess = { true }
    let still = try frozen ?? SceneScreen.frozen()
    controller.screenFreeze = { _ in still }
    let view = try XCTUnwrap(controller.window?.contentView as? AgentPaletteView)
    let window = try XCTUnwrap(view.window)
    view.selectScreenRegionForTesting(view.convert(window.convertFromScreen(region), from: nil))
    for _ in 0..<100 where view.addressedSessionIDForTesting == nil {
      try await Task.sleep(for: .milliseconds(20))
    }
    return try XCTUnwrap(view.addressedSessionIDForTesting)
  }

  static func area(around region: CGRect, in view: AgentPaletteView) -> CGRect? {
    guard let window = view.window else { return nil }
    view.layoutSubtreeIfNeeded()
    return region.union(window.convertToScreen(view.convert(view.unifiedSurfaceFrameForTesting, to: nil)))
      .insetBy(dx: -160, dy: -80)
  }

  static func answer(
    _ id: UUID, question: String, reply: String,
    in controller: AgentPaletteController, _ conversations: FakeBolttyAIConversations
  ) {
    let at = Date().addingTimeInterval(-12)
    let messages = [
      ConversationMessage(
        id: "u1", role: .user, createdAt: at,
        parts: [.text(TextPart(id: "u1-text", kind: .text, text: question))]),
      ConversationMessage(
        id: "a1", role: .agent, createdAt: at, completedAt: at.addingTimeInterval(6),
        parts: [.text(TextPart(id: "a1-text", kind: .text, text: reply))]),
    ]
    conversations.previews[id] = BolttyAISessionPreview(
      id: id, title: question, agent: .claude, state: .finished, body: "", messages: messages)
    controller.addressConversation(id)
  }
}

@MainActor
final class SceneRegionAsker: RegionAsking {
  var makeChat: (() -> UUID)?
  private var chat: UUID?
  var answeringAgent: AgentId? { .claude }
  func regionReady(agent: AgentId?) { if chat == nil { chat = makeChat?() } }
  func regionDropped() { chat = nil }
  func regionExpanded() { chat = nil }
  func ask(
    _ words: String, about selection: ScreenSelection, on displayFrame: CGRect, agent: AgentId?, byVoice: Bool
  ) -> Bool { true }
  var askedConversationID: UUID? { chat }
  var onAskedConversationChange: ((UUID?) -> Void)?
  var onNotice: ((_ message: String, _ isFailure: Bool) -> Void)?
  var onGuiding: ((Bool) -> Void)?
}

@MainActor
enum SceneScreen {
  static func frozen() throws -> FrozenScreen {
    let screen = try XCTUnwrap(NSScreen.main)
    let file = NSTemporaryDirectory() + "boltty-scene-\(UUID().uuidString).png"
    defer { try? FileManager.default.removeItem(atPath: file) }
    let shot = Process()
    shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    shot.arguments = ["-x", "-m", file]
    try shot.run()
    shot.waitUntilExit()
    let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil))
    let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    return FrozenScreen(image: image, displayFrame: CGRect(origin: .zero, size: screen.frame.size), windows: [])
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
  static let askQuestion = "What is this chart showing?"
  static let askAnswer = """
  Monthly sign-ups for **2026**: the dip in March is the pricing change, \
  and the climb after it is the new free plan.
  """
  static let askHow = "How do I export this as a PDF?"
  static let askSteps = """
  Three clicks:
  1. Open the **File** menu.
  2. Choose **Export as PDF…**.
  3. Click **Save**.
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
      try photograph(stage.view, area: stage.shotArea, to: "\(directory)/\(scene.name).png")
      try SceneReading.lines(of: stage.view).map { $0 + "\n" }.joined()
        .write(toFile: "\(directory)/\(scene.name).txt", atomically: true, encoding: .utf8)
      stage.marks.clear()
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

  private func photograph(_ view: AgentPaletteView, area wanted: CGRect?, to path: String) throws {
    let window = try XCTUnwrap(view.window)
    view.layoutSubtreeIfNeeded()
    let floating = view.subviews.filter { $0 is ComposerSuggestionList || $0 is MentionPreview }
      .reduce(view.unifiedSurfaceFrameForTesting) { $0.union($1.frame) }
    let surface = window.convertToScreen(view.convert(floating, to: nil))
    let area = wanted ?? surface.insetBy(dx: -40, dy: -40)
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

@MainActor
enum SceneViews {
  static func first<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
    if let match = view as? T { return match }
    for child in view.subviews { if let match = first(type, in: child) { return match } }
    return nil
  }

  static func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
    (view as? T).map { [$0] } ?? view.subviews.flatMap { all(type, in: $0) }
  }
}
