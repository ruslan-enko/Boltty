import AppKit
import SwiftUI
import XCTest
@testable import Boltty

@MainActor
struct Scene {
  let name: String
  let summary: String
  let stage: @MainActor (SceneStage) async throws -> Void

  static let all: [Scene] = [
    Scene(name: "prompt", summary: "the first screen, empty") { _ in },
    Scene(name: "prompt-no-agents", summary: "the first screen with no agent on the Mac: Boltty itself says so") { stage in
      stage.view.setInstallHints(AgentHistory.tabOrder)
      stage.view.revealInstallHintsIfNeeded()
    },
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
    Scene(name: "list-active", summary: "the list on Active: a permission and a question to answer, one working, one done unread") { stage in
      var rows = stage.conversations.rows
      @MainActor func waits(_ index: Int, _ question: AgentQuestion) {
        rows[index].state = .blocked
        rows[index].progress.ask = question.kind == .question ? .answer : .approval
        stage.conversations.previews[rows[index].id] = BolttyAISessionPreview(
          id: rows[index].id, title: rows[index].title, agent: rows[index].agent, state: .blocked,
          body: question.prompt, question: question)
      }
      waits(0, SceneText.permission)
      if rows.count > 1 { waits(1, SceneText.question) }
      if rows.count > 2 { rows[2].state = .running }
      if rows.count > 3 { rows[3].state = .finished; rows[3].hasUnread = true }
      stage.conversations.rows = rows
      _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    },
    Scene(name: "list-active-chosen", summary: "Active with the arrows on a permission: the card lit, its buttons clear of it") { stage in
      SceneRings.set(in: stage)
      _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
      stage.view.chatList.pages.onSelect?(.active)
      stage.view.chatList.move(by: 1)
      stage.view.chatList.move(by: -1)
    },
    Scene(name: "list-chats", summary: "the chat list on Chats: rows by day") { stage in
      _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
      stage.view.chatList.pages.onSelect?(.chats)
    },
    Scene(name: "list-quiet", summary: "the chat list with nothing waiting or unread: Now has no badge") { stage in
      stage.conversations.rows = stage.conversations.rows.map { row in
        var row = row
        row.hasUnread = false
        row.state = .finished
        return row
      }
      _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
      stage.view.chatList.pages.onSelect?(.active)
    },
    Scene(name: "list-folder-open", summary: "the chat list on Chats: folders open, the pointer over the first heading") { stage in
      _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
      stage.view.chatList.pages.onSelect?(.chats)
      stage.view.chatList.folderHeadersForTesting.first?.hoverForTesting()
    },
    Scene(name: "list-keys", summary: "Tab in the chat list: the keys on Settings at its foot") { stage in
      stage.press(#selector(NSResponder.moveDown(_:)))
      try await Task.sleep(for: .seconds(0.5))
      stage.press(#selector(NSResponder.insertTab(_:)))
    },
    Scene(name: "list-folder-collapsed", summary: "the chat list on Chats with every folder collapsed to its heading") { stage in
      _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
      stage.view.chatList.pages.onSelect?(.chats)
      stage.view.chatList.setAllFolders(collapsed: true)
    },
    Scene(name: "list-folders", summary: "the chat list on Chats with chats from several folders, long titles and names") { stage in
      let home = NSHomeDirectory()
      let folders = [home + "/Projects/zima-admin", home, home + "/Projects/boltty-history-pages-patch-experiment",
                     home + "/enko.work", home + "/Projects/zima-admin"]
      let titles = [
        "Server Upload Media",
        "а яка дирка тут в діаметре там де вона закінчується? flow через мембрану і далі в корпус",
        "Disable gradient animation on load (fork #1) and keep the shimmer on rows that work",
        "/emil:animation-performance",
        "3d Printer Settings",
      ]
      stage.conversations.rows = stage.conversations.rows.prefix(titles.count).enumerated().map { index, row in
        var item = BolttyAISessionItem(
          id: row.id, title: titles[index], subtitle: row.subtitle, agent: row.agent, isCurrent: false,
          updatedAt: row.updatedAt)
        item.workingDirectory = folders[index]
        item.hasUnread = index == 2
        item.state = index == 1 ? .running : row.state
        return item
      }
      _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
      stage.view.chatList.pages.onSelect?(.chats)
    },
    Scene(name: "list-rings", summary: "the chat list on Chats: chats that work, wait, failed and finished among quiet ones, a folder folded over a working chat") { stage in
      SceneRings.set(in: stage)
      _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
      stage.view.chatList.pages.onSelect?(.chats)
      stage.view.chatList.toggleFolder(AgentHistory.folderID(NSHomeDirectory() + "/enko.work"))
    },
    Scene(name: "list-rings-now", summary: "those chats on Now: a permission, a failure, two at work, one done") { stage in
      SceneRings.set(in: stage)
      _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
      stage.view.chatList.pages.onSelect?(.active)
    },
    Scene(name: "list-rings-folded", summary: "those chats with every folder folded: each says its most urgent chat") { stage in
      SceneRings.set(in: stage)
      _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
      stage.view.chatList.pages.onSelect?(.chats)
      stage.view.chatList.setAllFolders(collapsed: true)
    },
    Scene(name: "list-rings-search", summary: "those chats searched for a word some hold in their name, some in what was said") { stage in
      SceneRings.set(in: stage)
      _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
      stage.view.field.setDraft(PromptDraft("build"))
      stage.view.textDidChange(Notification(name: NSText.didChangeNotification, object: stage.view.field))
    },
    Scene(name: "list-active-rings", summary: "Active: one asks, one failed, three work, one done, each with its box") { stage in
      SceneRings.set(in: stage)
      SceneToDos.open(.active, in: stage)
    },
    Scene(name: "list-active-ticked", summary: "Active with a done and a failed row ticked off, the done one repeating") { stage in
      SceneRings.set(in: stage)
      SceneToDos.open(.active, in: stage)
      let rows = stage.conversations.rows
      if let done = rows.first(where: { $0.state == .finished && $0.hasUnread }), let failed = rows.first(where: { $0.state == .failed }) {
        stage.conversations.toDosReturn[done.id] = SceneToDos.tomorrowMorning
        SceneToDos.tick([done.id, failed.id], in: stage)
      }
    },
    Scene(name: "list-active-new", summary: "Active with a new to-do being written over its rows") { stage in
      SceneRings.set(in: stage)
      SceneToDos.open(.active, in: stage)
      SceneToDos.write("Rename the screenshots by what they show", in: stage)
    },
    Scene(name: "list-upnext", summary: "Up Next: repeating, one-time, one that waits for Start, one paused") { stage in
      SceneRings.set(in: stage)
      stage.conversations.automations = SceneToDos.page
      SceneToDos.open(.upNext, in: stage)
    },
    Scene(name: "list-upnext-states", summary: "Up Next: one ticked off, one whose last run failed, one skipped, paused by failures, by the person") { stage in
      SceneRings.set(in: stage)
      stage.conversations.automations = SceneToDos.states
      SceneToDos.open(.upNext, in: stage)
      stage.view.chatList.move(by: 1)
      _ = stage.view.chatList.tickChosen()
    },
    Scene(name: "list-upnext-new", summary: "Up Next with a repeating to-do being written, its words on two lines") { stage in
      SceneRings.set(in: stage)
      stage.conversations.automations = SceneToDos.page
      SceneToDos.open(.upNext, in: stage)
      SceneToDos.write("Check our dependencies for updates and open a pull request with the ones that are safe to take", in: stage)
      stage.view.chatList.editor?.choose(.at(.daily(hour: 9, minute: 0, weekdays: AutomationSchedule.weekdays)))
    },
    Scene(name: "list-upnext-waiting", summary: "Up Next: one-time to-dos waiting for a limit and an agent, two whose folder is gone") { stage in
      SceneRings.set(in: stage)
      stage.conversations.automations = SceneToDos.waiting
      SceneToDos.open(.upNext, in: stage)
    },
    Scene(name: "list-upnext-empty", summary: "Up Next with nothing in it: the ready-made to-dos") { stage in
      stage.conversations.automations = []
      SceneToDos.open(.upNext, in: stage)
    },
    Scene(name: "chat", summary: "a finished chat: question, answer, Copy, and the turn's work folded into one row") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true))
    },
    Scene(name: "chat-question", summary: "two turns: a follow-up of three lines, the pointer over it showing its row") { stage in
      var chat = stage.chat(state: .finished, reply: SceneText.answer, done: true)
      let later = Date().addingTimeInterval(-2)
      chat.1.append(ConversationMessage(
        id: "u2", role: .user, createdAt: later, completedAt: later,
        parts: [.text(TextPart(id: "u2-text", kind: .text, text: """
        Yes, move them into a Screenshots folder. Keep the ones from this week on the Desktop, \
        and put anything older than a month into a subfolder named by its year.
        """))]))
      chat.1.append(ConversationMessage(
        id: "a2", role: .agent, createdAt: later, completedAt: later,
        parts: [.text(TextPart(id: "a2-text", kind: .text, text: "Moved 11 into **Screenshots**, 3 stayed on the Desktop."))]))
      stage.open(chat)
      try await Task.sleep(for: .seconds(0.3))
      SceneViews.all(PaletteChatMessageView.self, in: stage.view).forEach { $0.hoverForTesting(true) }
    },
    Scene(name: "chat-answer", summary: "an answer with every kind of block: headings, a list, code, a table, a quote, a link") { stage in
      let answer = """
      ## Screenshots, sorted

      I renamed **14 files** and moved them into `~/Desktop/Screenshots`. Two were taken in the same \
      second, so the second one ends in ` (2)`.

      ### What changed

      1. Each name is the date it was *taken*, not copied.
      2. Older than a month goes into a folder by year.
      3. Nothing else on the Desktop was touched.

      ```bash
      mdls -name kMDItemContentCreationDate ~/Desktop/*.png
      mv -n "Screenshot 1.png" "2026-10-24 18.02.11.png"
      ```

      | Folder | Files |
      |---|---|
      | Screenshots | 11 |
      | Screenshots/2025 | 3 |

      > A screenshot copied from another Mac keeps the date it was taken there.

      See [Apple's guide](https://support.apple.com/102646) for where screenshots are saved.
      """
      stage.open(stage.chat(state: .finished, reply: answer, done: true))
      try await Task.sleep(for: .seconds(0.3))
      stage.view.previewCardForTesting.scrollToLatestForTesting()
    },
    Scene(name: "chat-edges", summary: "a chat scrolled between its ends: words passing under the header and the composer") { stage in
      try await Scene.named("chat-answer")?.stage(stage)
      let scroll = stage.view.previewCardForTesting.transcriptScroll
      let clip = scroll.contentView
      clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY - 95))
      scroll.reflectScrolledClipView(clip)
      try await Task.sleep(for: .seconds(0.4))
    },
    Scene(name: "chat-turn", summary: "a long finished turn folded: Worked for, the final answer, the files it edited") { stage in
      stage.open(SceneTurn.mesh(in: stage)) { $0.canUndo = true }
    },
    Scene(name: "chat-turn-open", summary: "that turn open: what was said between its runs, one folded, one open at a command that failed") { stage in
      try await SceneTurn.open(in: stage)
      try await SceneTurn.press(["x3"], in: stage)
    },
    Scene(name: "chat-turn-steps", summary: "that turn open at its first run: a file it created and a command it ran, both open") { stage in
      try await SceneTurn.open(in: stage)
      try await SceneTurn.press(["w1", "x1"], in: stage)
      let scroll = stage.view.previewCardForTesting.transcriptScroll
      scroll.contentView.scroll(to: NSPoint(x: 0, y: 130))
      scroll.reflectScrolledClipView(scroll.contentView)
      try await Task.sleep(for: .seconds(0.2))
    },
    Scene(name: "chat-turn-changes", summary: "the edited-files card with two files open to their lines") { stage in
      stage.open(SceneTurn.mesh(in: stage)) { $0.canUndo = true }
      try await Task.sleep(for: .seconds(0.3))
      for name in ["profile_mesh.py", "walls.py"] {
        let rows = SceneViews.all(PaletteChangeRowView.self, in: stage.view)
        guard let row = rows.first(where: { $0.file?.path.hasSuffix(name) == true }) else { continue }
        ScenePointer.click(row)
        try await Task.sleep(for: .seconds(0.6))
      }
      try await Task.sleep(for: .seconds(0.8))
      stage.view.previewCardForTesting.scrollToLatestForTesting()
    },
    Scene(name: "chat-turn-hover", summary: "that turn's run open, the pointer over a folded step: its chevron and lit words") { stage in
      try await SceneTurn.open(in: stage)
      try await SceneTurn.press(["x1"], in: stage)
      let rows = SceneViews.all(PaletteActivityRowView.self, in: stage.view)
      if let row = rows.first(where: { $0.activity.id == "w1" }) { ScenePointer.move(to: row) }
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
    Scene(name: "chat-files", summary: "a turn that made files for the person: a picture, a PDF, an archive") { stage in
      var (id, messages, state) = stage.chat(state: .finished, reply: "Here are the three files: the chart, the report and everything zipped.", done: true)
      let folder = FileManager.default.temporaryDirectory.appendingPathComponent("boltty-scene-files")
      try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let picture = folder.appendingPathComponent("Screenshots by month.png")
      let image = NSImage(size: NSSize(width: 640, height: 400), flipped: false) { rect in
        NSGradient(colors: [OKLCH(0.55, 0.15, 250).color, OKLCH(0.75, 0.15, 60).color])?.draw(in: rect, angle: 30)
        for index in 0..<6 {
          NSColor.white.withAlphaComponent(0.85).setFill()
          let height = CGFloat([120, 200, 160, 280, 220, 300][index])
          NSBezierPath(roundedRect: NSRect(x: 60 + CGFloat(index) * 90, y: 50, width: 56, height: height), xRadius: 8, yRadius: 8).fill()
        }
        return true
      }
      if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
         let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: picture) }
      let pdf = folder.appendingPathComponent("Screenshots report.pdf")
      let page = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 594))
      page.string = "Screenshots report\n\n14 screenshots renamed by the date they were taken.\n11 moved into Screenshots, 3 stayed on the Desktop."
      page.textColor = .black
      page.backgroundColor = .white
      page.font = NSFont(name: "Helvetica", size: 28)
      try? page.dataWithPDF(inside: page.bounds).write(to: pdf)
      let archive = folder.appendingPathComponent("Screenshots.zip")
      try? Data(repeating: 0, count: 2_400_000).write(to: archive)
      var made = AgentActivity(id: "m1", name: "bash", summary: "Made the files", state: .completed, files: [], kind: .command)
      made.made = [picture.path, pdf.path, archive.path]
      messages[1].parts.insert(.activity(made), at: 2)
      stage.open((id, messages, state))
      try await Task.sleep(for: .seconds(1.5))
    },
    Scene(name: "chat-background", summary: "a finished turn that left a dev server and a subagent running, each with its own Stop") { stage in
      stage.open(stage.chat(state: .finished, reply: "The dev server is up on localhost:5173 and a subagent is still checking the links.", done: true)) { preview in
        preview.backgroundWork = [
          BackgroundTask(id: "b1", kind: .command, summary: "npm run dev -- --port 5173"),
          BackgroundTask(id: "b2", kind: .agent, summary: "Check every link in the docs folder"),
        ]
        preview.canStopBackgroundWork = true
      }
      try await Task.sleep(for: .seconds(1))
    },
    Scene(name: "chat-work-cards", summary: "a turn of one run open: a thought, a read, a command with its output, an edit with its lines") { stage in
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
      try await SceneTurn.unfold(in: stage)
      try await SceneTurn.press(["thought:r1", "t1", "e1"], in: stage)
    },
    Scene(name: "chat-work-picture", summary: "a turn open: reads as lines, the picture the agent looked at standing under its line") { stage in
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
      try await SceneTurn.unfold(in: stage)
    },
    Scene(name: "chat-work-output", summary: "a long command opened: wrapped lines, its output cut") { stage in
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
      try await SceneTurn.unfold(in: stage)
      try await SceneTurn.press(["t1"], in: stage)
    },
    Scene(name: "chat-working", summary: "a turn at work: one line of what it does now and for how long") { stage in
      stage.open(stage.chat(state: .running, reply: nil, done: false), canStop: true)
    },
    Scene(name: "chat-working-open", summary: "a turn at work, its line open: the steps so far, the running one's output") { stage in
      var (id, messages, state) = stage.chat(state: .running, reply: nil, done: false)
      messages[1].parts.insert(.reasoning(TextPart(
        id: "r1", kind: .reasoning,
        text: "**Reading the dates**\n\nEach screenshot keeps the moment it was taken in its metadata.")), at: 0)
      messages[1].parts.append(.activity(AgentActivity(
        id: "t3", name: "bash", summary: "for f in *.png; do mv \"$f\" …; done", state: .running,
        detail: "Screenshot 2026-10-24 at 18.02.11.png → 2026-10-24 18.02.11.png", startedAt: Date())))
      stage.open((id, messages, state), canStop: true)
      try await Task.sleep(for: .seconds(0.4))
      try await SceneTurn.press(["t3"], in: stage)
    },
    Scene(name: "chat-working-plan", summary: "a turn at work with the agent's plan under its line, a note on a step") { stage in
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
    Scene(name: "chat-streaming", summary: "a reply still growing over the turn's line") { stage in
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
    Scene(name: "chat-keys", summary: "Tab into a finished chat: the keys stand on the answer's Copy") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true))
      try await Task.sleep(for: .seconds(0.4))
      stage.press(#selector(NSResponder.insertTab(_:)))
    },
    Scene(name: "chat-keys-work", summary: "the keys on a line of the turn's work, two lines up from Copy") { stage in
      try await SceneTurn.open(in: stage)
      stage.press(#selector(NSResponder.insertTab(_:)))
      for _ in 0..<3 { stage.press(#selector(NSResponder.moveUp(_:))) }
      try await Task.sleep(for: .seconds(0.5))
    },
    Scene(name: "chat-keys-foot", summary: "Tab past the chat: the keys on the model chip") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true))
      try await Task.sleep(for: .seconds(0.4))
      for _ in 0..<4 { stage.press(#selector(NSResponder.insertTab(_:))) }
    },
    Scene(name: "chat-keys-actions", summary: "⌘K while the keys stand on a link: its own actions first, then the answer's") { stage in
      let chat = stage.chat(state: .finished, reply: "The notes are in [README.md](https://example.com/readme).", done: true)
      stage.open(chat)
      try await Task.sleep(for: .seconds(0.4))
      stage.press(#selector(NSResponder.insertTab(_:)))
      stage.press(#selector(NSResponder.moveUp(_:)))
      _ = stage.controller.showActions(for: chat.0)
    },
    Scene(name: "group-add", summary: "⌘K › Add Agent: who is in the chat and who can join") { stage in
      let chat = stage.chat(state: .finished, reply: SceneText.answer, done: true)
      stage.conversations.members = GroupMembers(with: [.codex], addable: [.opencode, .grok, .antigravity])
      stage.open(chat)
      let menu = try XCTUnwrap(stage.controller.sessionMenu(for: chat.0, inChat: true))
      let add = try XCTUnwrap(MenuActions.actions(from: menu, section: "", icon: { _ in .agent })
        .first { $0.title == ForkInMenu.membersTitle })
      stage.view.showActionPalette(try XCTUnwrap(add.page)(), placeholder: ForkInMenu.membersTitle)
    },
    Scene(name: "group-new", summary: "a new group: its faces, one left out, an empty composer") { stage in
      SceneGroup.open(in: stage, .new)
    },
    Scene(name: "group-work", summary: "a group: one done, two at work, each with its own task") { stage in
      SceneGroup.open(in: stage, .work)
    },
    Scene(name: "group-at", summary: "@ in a group: its members first in the list") { stage in
      SceneGroup.open(in: stage, .done)
      stage.view.beginMention()
      try await Task.sleep(for: .seconds(0.5))
    },
    Scene(name: "group-tasks", summary: "two tasks in one message, a line for each agent") { stage in
      SceneGroup.open(in: stage, .done)
      stage.view.speak(to: .claude)
      stage.view.field.insertText("Fix the header on a phone", replacementRange: stage.view.field.selectedRange())
      stage.view.speak(to: .antigravity)
      stage.view.field.insertText("Draw a new logo", replacementRange: stage.view.field.selectedRange())
      try await Task.sleep(for: .seconds(1.2))
    },
    Scene(name: "group-asks", summary: "a group with one agent asking for permission while another works") { stage in
      SceneGroup.open(in: stage, .asks)
    },
    Scene(name: "group-failed", summary: "a group with one task broken") { stage in
      SceneGroup.open(in: stage, .failed)
    },
    Scene(name: "group-done", summary: "a group at rest from its start: each task with its answer") { stage in
      SceneGroup.open(in: stage, .done)
      try await Task.sleep(for: .seconds(0.4))
      let scroll = stage.view.previewCardForTesting.transcriptScroll
      scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
      scroll.reflectScrolledClipView(scroll.contentView)
      try await Task.sleep(for: .seconds(0.3))
    },
    Scene(name: "group-divided", summary: "a request to everyone, divided by the first agent") { stage in
      SceneGroup.open(in: stage, .divided)
    },
    Scene(name: "list-groups", summary: "the list on Groups: two at work, two at rest") { stage in
      SceneGroup.list(in: stage)
      _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
      stage.view.chatList.pages.onSelect?(.groups)
    },
    Scene(name: "list-groups-active", summary: "Active with those groups among chats") { stage in
      SceneGroup.list(in: stage)
      let groups = stage.conversations.rows
      let question = AgentQuestion(
        kind: .question, requestID: "scene", header: "", prompt: "Which plan should the shop use?",
        options: [.init(label: "Monthly", detail: nil, value: "monthly"), .init(label: "Yearly", detail: nil, value: "yearly")],
        allowsMultiple: false, allowsCustom: false)
      let asks = groups[1]
      stage.conversations.previews[asks.id] = BolttyAISessionPreview(
        id: asks.id, title: asks.title, agent: asks.agent, state: .blocked, body: question.prompt, question: question)
      SceneRings.set(in: stage)
      stage.conversations.rows = groups + stage.conversations.rows
      _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
      stage.view.chatList.pages.onSelect?(.active)
    },
    Scene(name: "list-groups-empty", summary: "Groups with none yet") { stage in
      stage.conversations.rows = stage.conversations.rows.filter { !$0.isGroup }
      _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
      stage.view.chatList.pages.onSelect?(.groups)
    },
    Scene(name: "chat-check", summary: "another agent checking the turn's work: the card at the chat's end") { stage in
      SceneCheck.open(in: stage, state: .checking)
    },
    Scene(name: "chat-check-problems", summary: "a check that found problems: Open Check, Ask Claude to Fix, the magnifier beside Copy") { stage in
      SceneCheck.open(in: stage, state: .problems(2))
    },
    Scene(name: "chat-check-clean", summary: "a check that found nothing") { stage in
      SceneCheck.open(in: stage, state: .clean)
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
    Scene(name: "prompt-help-tag", summary: "the folder's help tag on the first screen, under the panel") { stage in
      let folder = stage.view.workingDirectoryChipForTesting
      PaletteHelpPresenter.shared.schedule(for: folder, text: folder.toolTip ?? "", shortcut: "⌘O")
      try await Task.sleep(for: .seconds(1.2))
    },
    Scene(name: "model-list", summary: "the model menu's list: the chosen provider's models, then the other providers") { stage in
      stage.open(try XCTUnwrap(SceneModels.menu().model?.menu))
    },
    Scene(name: "model-search", summary: "⌘K › Model…: every provider's models, searched by name") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true))
      stage.view.showActionPalette(
        SceneModels.menu().searchable.flatMap {
          MenuActions.actions(from: $0.menu, section: $0.title, wearsImages: true, icon: { _ in .brain })
        }, placeholder: ModelMenu.searchTitle)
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
    Scene(name: "ask-point", summary: "⌘ held: what the pointer is on stands out, its name and the face beside it") { stage in
      try await stage.point(at: CGPoint(x: 420, y: 203))
    },
    Scene(name: "ask-point-wider", summary: "⌘ held and scrolled up once: the whole table round the row") { stage in
      try await stage.point(at: CGPoint(x: 420, y: 203), wider: 1)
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
    Scene(name: "failure-limit-details", summary: "that card with the CLI's own words opened over its strip") { stage in
      try await Scene.all.first { $0.name == "failure-limit" }?.stage(stage)
      try await Task.sleep(for: .seconds(0.5))
      let card = try XCTUnwrap(SceneViews.first(BolttyAIFailureCard.self, in: stage.view))
      let show = try XCTUnwrap(card.menu(for: NSEvent())?.items.first { $0.title == "Show Details" })
      NSApp.sendAction(try XCTUnwrap(show.action), to: show.target, from: show)
    },
    Scene(name: "failure-signin", summary: "a signed-out agent: the card with Copy Command and who else could go on") { stage in
      var chat = stage.chat(state: .failed, reply: nil, done: false)
      chat.1.append(ConversationMessage(
        id: "a1", role: .agent, createdAt: Date(),
        failure: MessageFailure(name: "CodexError", message: "401 Unauthorized: not logged in")))
      stage.open(chat, retry: SceneText.request) { preview in
        preview.nextAgent = .codex
        preview.forkAgents = [.codex, .grok]
      }
    },
    Scene(name: "chat-notice", summary: "a notice over the composer with the button that takes the person there") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true))
      try await Task.sleep(for: .seconds(0.5))
      stage.view.showError(
        "Boltty needs Screen Recording to see the screen.", look: .waiting(.solidLock), action: "Open System Settings")
    },
    Scene(name: "chat-handover", summary: "the line under the chat that says who took it over") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true)) { preview in
        preview.handOverNote = "Claude Code's limit is used up. Codex CLI answers."
      }
      try await Task.sleep(for: .seconds(0.6))
      if let window = stage.view.window {
        stage.shotArea = window.convertToScreen(stage.view.convert(stage.view.surfaceFrameInView, to: nil))
          .insetBy(dx: -80, dy: -80)
      }
    },
    Scene(name: "prompt-listening", summary: "the first screen listening: the orb grown round the words heard") { stage in
      stage.view.setVoiceListening(true)
      try await Task.sleep(for: .seconds(0.8))
      stage.view.applyVoiceTranscript("Find the biggest files in Downloads and tell me which are safe to delete")
    },
    Scene(name: "chat-lightbox", summary: "a picture opened over the chat, its caption and pills") { stage in
      stage.open(stage.chat(state: .finished, reply: SceneText.answer, done: true))
      try await Task.sleep(for: .seconds(0.5))
      let file = FileManager.default.temporaryDirectory.appendingPathComponent("boltty-scene-lightbox.png")
      let image = NSImage(size: NSSize(width: 640, height: 400), flipped: false) { rect in
        NSGradient(colors: [OKLCH(0.55, 0.15, 250).color, OKLCH(0.75, 0.15, 60).color])?.draw(in: rect, angle: 30)
        return true
      }
      guard let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
      try? NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])?.write(to: file)
      _ = stage.view.showLightbox(
        .picture(picture), named: file.lastPathComponent, file: file, from: stage.view.field, crop: nil)
    },
    Scene(name: "notch-working", summary: "the island by the notch: one agent at work, its plan round its face") { stage in
      let desk = try stage.desk()
      let chat = NotchDesk.chat(.claude, .working)
      desk.show([chat])
      desk.tell([chat.id: NotchDesk.works()])
    },
    Scene(name: "notch-three", summary: "the island with three agents, one waiting for approval") { stage in
      let ask = NotchDesk.chat(.codex, .waiting), claude = NotchDesk.chat(.claude, .working)
      let grok = NotchDesk.chat(.grok, .working, age: 10)
      let desk = try stage.desk()
      desk.dock.wordsDuration = 0.1
      desk.show([claude, ask, grok], waitingOn: [ask.id: NotchDesk.permission])
      desk.tell([claude.id: NotchDesk.works(), grok.id: NotchDesk.works(plan: nil, steps: 5)])
    },
    Scene(name: "notch-says", summary: "the notch grown into a card: a chat is done") { stage in
      let desk = try stage.desk()
      var chat = NotchDesk.chat(.claude, .working, "Rewrite the onboarding flow so permissions come last")
      desk.show([chat])
      desk.tell([chat.id: NotchDesk.works()])
      try await Task.sleep(for: .seconds(1))
      chat.lastKnownState = .idle
      chat.hasUnread = true
      desk.tell([chat.id: NotchDesk.done()])
      desk.show([chat])
    },
    Scene(name: "notch-asks", summary: "the notch grown into a card: a chat waits for approval, given on the card") { stage in
      try stage.notchCard(NotchDesk.asks())
    },
    Scene(name: "notch-asks-long", summary: "a command too long for the card: it is read and answered in the chat") { stage in
      try stage.notchCard(NotchDesk.asks(NotchDesk.ask(
        "find ~/Downloads -name '*.dmg' -mtime +30 -print0 | xargs -0 -I{} mv {} ~/.Trash/ && du -sh ~/Downloads")))
    },
    Scene(name: "notch-question", summary: "a question whose short answers stand on the card") { stage in
      try stage.notchCard(NotchDesk.asks(NotchDesk.question()), kind: .question(QuestionPrompt(items: [], toolCallID: nil)))
    },
    Scene(name: "notch-limit", summary: "a used-up plan: how long is left, and who could go on") { stage in
      var facts = NotchDesk.asks()
      let back = Date().addingTimeInterval(72 * 60)
      facts.failure = NotchFacts.Failure(
        words: .init(title: "Claude's limit is used up"), resets: back, window: 5 * 3600, resumesAt: back, next: .codex)
      try stage.notchCard(facts, state: .rateLimited, agent: .claude)
    },
    Scene(name: "notch-failed", summary: "a turn that did not finish, with its reason and Retry") { stage in
      var facts = NotchDesk.asks()
      facts.failure = NotchFacts.Failure(
        words: AgentFailureReport.words(for: .busy, agent: .grok, signIn: nil), retry: "Again", next: .codex)
      try stage.notchCard(facts, state: .failed, agent: .grok)
    },
    Scene(name: "notch-waits", summary: "the drop once the card has folded: its yellow lock says it still waits") { stage in
      let desk = try stage.desk()
      desk.dock.wordsDuration = 0.1
      let ask = NotchDesk.chat(.codex, .waiting)
      desk.show([ask], waitingOn: [ask.id: NotchDesk.permission])
      try await Task.sleep(for: .seconds(1.5))
    },
    Scene(name: "notch-one", summary: "the pointer on the notch with one chat at work: its plan, limit, context and steps") { stage in
      try await stage.notchWork(.claude, NotchDesk.works())
    },
    Scene(name: "notch-steps", summary: "a chat at work with no plan: the ring is its steps, by kind and length") { stage in
      try await stage.notchWork(.antigravity, NotchDesk.works(plan: nil))
    },
    Scene(name: "notch-begins", summary: "a turn just begun by an agent that reports no limit") { stage in
      try await stage.notchWork(.opencode, NotchFacts(turn: NotchDesk.turn(2, for: 8)))
    },
    Scene(name: "notch-tucked", summary: "the pointer in the menu bar: the drop goes into the notch") { stage in
      let desk = try stage.desk()
      desk.show([NotchDesk.chat(.claude, .working)])
      try await Task.sleep(for: .seconds(1))
      desk.point(desk.onMenus)
    },
    Scene(name: "notch-open", summary: "the pointer on the notch with three chats: a ring for each") { stage in
      try await stage.desk().openWithChats()
    },
    Scene(name: "notch-two", summary: "the pointer on the notch with two chats") { stage in
      try await stage.desk().openWithChats(2)
    },
    Scene(name: "notch-five", summary: "the pointer on the notch with six chats: five rings, and one more counted") { stage in
      try await stage.desk().openWithChats(6)
    },
    Scene(name: "notch-open-dark", summary: "the open island over a black window") { stage in
      let desk = try stage.desk()
      desk.window.contentView?.isHidden = true
      desk.window.backgroundColor = .black
      try await desk.openWithChats()
    },
    Scene(name: "notch-none-working", summary: "a Mac with no notch: the drop stands in the middle of the menu bar") { stage in
      let desk = try stage.desk(notch: CGSize(width: 0, height: 30))
      let claude = NotchDesk.chat(.claude, .working), grok = NotchDesk.chat(.grok, .working, age: 10)
      desk.show([claude, grok])
      desk.tell([claude.id: NotchDesk.works(), grok.id: NotchDesk.works(plan: nil, steps: 5)])
    },
    Scene(name: "notch-none-says", summary: "no notch: the island asking for approval, under the menu bar") { stage in
      try stage.notchCard(NotchDesk.asks(), notch: CGSize(width: 0, height: 30))
    },
    Scene(name: "notch-none-open", summary: "no notch: the island open under the menu bar") { stage in
      try await stage.desk(notch: CGSize(width: 0, height: 30)).openWithChats()
    },
    Scene(name: "settings", summary: "Settings' General page: the theme, the backdrop and the app icon as tiles") { stage in
      stage.show(NSHostingView(rootView: BolttyAISettingsView(
        model: stage.settings, navigation: SettingsNavigation(defaults: stage.defaults))),
        size: SettingsWindowController.defaultContentSize, titled: true)
    },
    Scene(name: "settings-notch", summary: "Settings' General page further down: the island's switch over its live preview") { stage in
      stage.show(NSHostingView(rootView: BolttyAISettingsView(
        model: stage.settings, navigation: SettingsNavigation(defaults: stage.defaults))),
        size: SettingsWindowController.defaultContentSize, titled: true)
      try await Task.sleep(for: .seconds(0.6))
      stage.scrollShown(to: 640)
      try await Task.sleep(for: .seconds(4.4))
    },
    Scene(name: "settings-search", summary: "Settings' search: what a word finds, each setting under its page") { stage in
      let navigation = SettingsNavigation(defaults: stage.defaults, landingTime: .seconds(30))
      let model = await SceneLimits.settings(in: stage)
      stage.show(NSHostingView(rootView: BolttyAISettingsView(model: model, navigation: navigation)),
        size: SettingsWindowController.defaultContentSize, titled: true)
      navigation.search = "per"
      try await Task.sleep(for: .seconds(0.6))
    },
    Scene(name: "settings-search-landed", summary: "a setting chosen in Settings' search: its page scrolled to it, its row lit") { stage in
      let navigation = SettingsNavigation(defaults: stage.defaults, landingTime: .seconds(30))
      let model = await SceneLimits.settings(in: stage)
      stage.show(NSHostingView(rootView: BolttyAISettingsView(model: model, navigation: navigation)),
        size: SettingsWindowController.defaultContentSize, titled: true)
      navigation.search = "sounds"
      try await Task.sleep(for: .seconds(0.6))
      navigation.land(on: SettingsLocation(.general), spot: SettingsSpot.sounds.rawValue)
      try await Task.sleep(for: .seconds(0.7))
    },
    Scene(name: "settings-search-shortcut", summary: "a shortcut chosen in Settings' search: the place it is in, scrolled to it") { stage in
      let navigation = SettingsNavigation(defaults: stage.defaults, landingTime: .seconds(30))
      let model = await SceneLimits.settings(in: stage)
      stage.show(NSHostingView(rootView: BolttyAISettingsView(model: model, navigation: navigation)),
        size: SettingsWindowController.defaultContentSize, titled: true)
      navigation.search = "message"
      try await Task.sleep(for: .seconds(0.6))
      let entry = model.searchEntries.last { $0.place == .chat }
      navigation.land(on: SettingsLocation(.shortcuts), spot: entry?.spot, place: .chat)
      try await Task.sleep(for: .seconds(0.7))
    },
    Scene(name: "settings-search-none", summary: "Settings' search with nothing found") { stage in
      let navigation = SettingsNavigation(defaults: stage.defaults, landingTime: .seconds(30))
      let model = await SceneLimits.settings(in: stage)
      stage.show(NSHostingView(rootView: BolttyAISettingsView(model: model, navigation: navigation)),
        size: SettingsWindowController.defaultContentSize, titled: true)
      navigation.search = "zzzz"
      try await Task.sleep(for: .seconds(0.6))
    },
    Scene(name: "settings-limits", summary: "an agent's page in Settings: its plan's windows and how much of each is left") { stage in
      let model = await SceneLimits.settings(in: stage)
      stage.show(NSHostingView(rootView: BolttyAISettingsView(
        model: model, navigation: SettingsNavigation(defaults: stage.defaults))),
        size: SettingsWindowController.defaultContentSize, titled: true)
      try await Task.sleep(for: .seconds(2.5))
    },
    Scene(name: "settings-accounts", summary: "Grok's page in Settings: the xAI and the Cursor account, each with what is left of its plan") { stage in
      let model = await SceneLimits.settings(in: stage, agent: .grok, accounts: SceneLimits.grokAccounts)
      stage.show(NSHostingView(rootView: BolttyAISettingsView(
        model: model, navigation: SettingsNavigation(defaults: stage.defaults))),
        size: SettingsWindowController.defaultContentSize, titled: true)
      try await Task.sleep(for: .seconds(2.5))
    },
    Scene(name: "settings-accounts-install", summary: "Grok's page in Settings before the xAI account's Grok is installed, Cursor signed out") { stage in
      var accounts = SceneLimits.grokAccounts
      (accounts[0].state, accounts[0].usage, accounts[0].isChosen) = (.notInstalled(GrokXAI.recipe), nil, false)
      (accounts[1].state, accounts[1].usage, accounts[1].isChosen) = (.signedOut(command: "grok login"), nil, true)
      let model = await SceneLimits.settings(in: stage, agent: .grok, accounts: accounts)
      stage.show(NSHostingView(rootView: BolttyAISettingsView(
        model: model, navigation: SettingsNavigation(defaults: stage.defaults))),
        size: SettingsWindowController.defaultContentSize, titled: true)
      try await Task.sleep(for: .seconds(2.5))
    },
    Scene(name: "settings-face", summary: "an agent's page in Settings further down: its face's shapes, gradients and finishes by name") { stage in
      let model = await SceneLimits.settings(in: stage)
      stage.show(NSHostingView(rootView: BolttyAISettingsView(
        model: model, navigation: SettingsNavigation(defaults: stage.defaults))),
        size: SettingsWindowController.defaultContentSize, titled: true)
      try await Task.sleep(for: .seconds(0.6))
      stage.scrollShown(to: 2000)
      try await Task.sleep(for: .seconds(2))
    },
    Scene(name: "settings-face-hop", summary: "an agent's page in Settings with its face at the top of a hop, whole under the card's edge") { stage in
      let model = await SceneLimits.settings(in: stage, agent: .grok, accounts: SceneLimits.grokAccounts)
      stage.show(NSHostingView(rootView: BolttyAISettingsView(
        model: model, navigation: SettingsNavigation(defaults: stage.defaults))),
        size: SettingsWindowController.defaultContentSize, titled: true)
      try await Task.sleep(for: .seconds(1))
      stage.holdFace(in: .doubleHop, at: 0.35)
    },
    Scene(name: "menu-live", summary: "the menu bar's menu: chats that ask, work and are done, the next run and the island's switch") { stage in
      stage.open(SceneTray.menu(TrayMenu(chats: SceneTray.chats, hasUpNext: true, next: Date().addingTimeInterval(22 * 60))))
      try await Task.sleep(for: .seconds(0.6))
    },
    Scene(name: "menu-more", summary: "the same menu with more chats than it has room for, one failed and one out of its limit") { stage in
      stage.open(SceneTray.menu(TrayMenu(chats: SceneTray.troubled, more: 2, hasUpNext: true, showsNotchIsland: false)))
      try await Task.sleep(for: .seconds(0.6))
    },
    Scene(name: "menu-quiet", summary: "the menu bar's menu when nothing goes on and nothing repeats") { stage in
      stage.open(SceneTray.menu(TrayMenu()))
      try await Task.sleep(for: .seconds(0.6))
    },
    Scene(name: "settings-agents-one", summary: "Settings' Agents page with one agent on this Mac: nothing to choose for new chats") { stage in
      let model = await SceneLimits.settings(in: stage)
      stage.defaults.removeObject(forKey: SettingsNavigation.agentArgumentKey)
      stage.show(NSHostingView(rootView: BolttyAISettingsView(
        model: model, navigation: SettingsNavigation(defaults: stage.defaults))),
        size: SettingsWindowController.defaultContentSize, titled: true)
      try await Task.sleep(for: .seconds(1.5))
    },
    Scene(name: "setup", summary: "the setup card's first step") { stage in
      let access = AccessPermissionsModel(probe: AccessProbe(
        status: { _ in .notAsked }, request: { _ in .notAsked }, openPane: { _ in }))
      let setup = SetupWindowController(model: stage.settings, access: access)
      stage.show(setup)
    },
  ] + [(SetupStep.agents, "agents"), (.mascots, "faces"), (.keys, "keys"), (.voice, "voice"), (.access, "access")].map { step, name in
    Scene(name: "setup-\(name)", summary: "the setup card with agents on this Mac, at its \(name)") { stage in
      let access = AccessPermissionsModel(probe: AccessProbe(
        status: { $0 == .dictation ? .allowed : .notAsked }, request: { _ in .notAsked }, openPane: { _ in }))
      stage.show(SetupWindowController(model: await SceneLimits.settings(in: stage), access: access, startingAt: step))
      try await Task.sleep(for: .seconds(1))
    }
  } + settingsPages

  private static let settingsPages: [Scene] = SettingsPage.allCases.filter { $0 != .general }.map { page in
    Scene(name: "settings-\(page.rawValue)", summary: "Settings' \(page.rawValue) page from its top") { stage in
      let model = await SceneLimits.settings(in: stage, alsoHere: page == .agents ? [.claude, .opencode] : [])
      stage.defaults.removeObject(forKey: SettingsNavigation.agentArgumentKey)
      stage.defaults.set(page.rawValue, forKey: SettingsNavigation.lastPageKey)
      model.automations = AutomationStore(automations: SceneToDos.repeating)
      stage.show(NSHostingView(rootView: BolttyAISettingsView(
        model: model, navigation: SettingsNavigation(defaults: stage.defaults))),
        size: SettingsWindowController.defaultContentSize, titled: true)
      try await Task.sleep(for: .seconds(1.5))
    }
  }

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

  init(
    controller: AgentPaletteController, conversations: FakeBolttyAIConversations, view: AgentPaletteView,
    defaults: UserDefaults
  ) {
    self.defaults = defaults
    self.controller = controller
    self.conversations = conversations
    self.view = view
  }

  let defaults: UserDefaults
  private(set) lazy var settings: BolttyAISettingsModel = {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("boltty-scene-\(UUID().uuidString)")
    let store = ConversationStore(persistence: ConversationPersistence(root: root))
    return BolttyAISettingsModel(
      appModel: AppModel(settings: AppSettings(), defaults: defaults),
      engine: ConversationEngine(store: store, registry: AgentRegistry(clients: [])))
  }()
  private var shown: (window: NSWindow, owner: AnyObject?)?

  func show(_ content: NSView, size: CGSize, titled: Bool) {
    let window = NSWindow(
      contentRect: CGRect(origin: .zero, size: size),
      styleMask: titled ? [.titled, .closable, .fullSizeContentView] : .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = content
    present(window, owner: nil)
  }

  func show(_ controller: NSWindowController) {
    if let window = controller.window { present(window, owner: controller) }
  }

  private func present(_ window: NSWindow, owner: AnyObject?) {
    controller.hide()
    window.level = .popUpMenu
    window.center()
    window.orderFrontRegardless()
    shown = (window, owner)
    shotArea = window.frame.insetBy(dx: -30, dy: -30)
  }

  /// From the run loop, so the scene goes on while the menu tracks.
  func open(_ menu: NSMenu) {
    controller.hide()
    openMenu = menu
    let screen = NSScreen.main?.frame ?? .zero
    let corner = CGPoint(x: screen.midX - 120, y: screen.midY + 220)
    shotArea = CGRect(x: corner.x - 30, y: corner.y - menu.size.height - 30, width: menu.size.width + 60, height: menu.size.height + 60)
    RunLoop.main.perform(inModes: [.common]) { [weak self] in
      MainActor.assumeIsolated { _ = self?.openMenu?.popUp(positioning: nil, at: corner, in: nil) }
    }
  }

  func close() {
    desk?.removeFromSuperview()
    openMenu?.cancelTracking()
    openMenu = nil
    shown?.window.orderOut(nil)
    shown = nil
    notchDesk?.close()
    notchDesk = nil
  }

  private var notchDesk: NotchDesk?
  private var openMenu: NSMenu?

  func desk(notch: CGSize = CGSize(width: 220, height: 38)) throws -> NotchDesk {
    controller.hide()
    let desk = try NotchDesk(notch: notch)
    notchDesk = desk
    shotArea = desk.window.frame
    return desk
  }

  func notchCard(
    _ facts: NotchFacts, state: ConversationExecutionState = .waiting, agent: AgentId = .codex,
    kind: PendingInteraction.Kind = NotchDesk.permission, notch: CGSize = CGSize(width: 220, height: 38)
  ) throws {
    let desk = try desk(notch: notch), chat = NotchDesk.chat(agent, state, "Clean up the Downloads folder")
    desk.tell([chat.id: facts])
    desk.show([chat], waitingOn: [chat.id: kind])
  }

  func notchWork(_ agent: AgentId, _ facts: NotchFacts) async throws {
    let desk = try desk(), chat = NotchDesk.chat(agent, .working, "Rewrite the onboarding flow so permissions come last")
    desk.show([chat])
    desk.tell([chat.id: facts])
    try await Task.sleep(for: .seconds(1))
    desk.point(desk.onNotch)
  }

  func scrollShown(to offset: CGFloat) {
    guard let content = shown?.window.contentView else { return }
    let scroll = SceneViews.all(NSScrollView.self, in: content).max { $0.frame.width < $1.frame.width }
    guard let scroll, let page = scroll.documentView else { return }
    let last = max(0, page.frame.height - scroll.contentView.bounds.height)
    scroll.contentView.scroll(to: CGPoint(x: 0, y: min(offset, last)))
    scroll.reflectScrolledClipView(scroll.contentView)
  }

  func holdFace(in reaction: MascotReaction, at time: Double) {
    guard let content = shown?.window.contentView,
          let face = SceneViews.all(MascotNSView.self, in: content).max(by: { $0.frame.width < $1.frame.width })
    else { return }
    MascotClock.shared.leave(face)
    face.stand(as: face.emotion)
    face.poke(reaction)
    for _ in 0..<Int((time * 60).rounded()) { face.advance(1.0 / 60) }
  }

  var region: CGRect {
    let screen = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    return CGRect(x: screen.midX - 40, y: screen.midY - 60, width: 360, height: 220)
  }

  private var desk: NSView?

  func point(at place: CGPoint, wider: Int = 0) async throws {
    let ground = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0 !== view.window && $0.frame == NSScreen.main?.frame })
    let content = try XCTUnwrap(ground.contentView)
    let desk = SceneTable(frame: CGRect(x: content.bounds.midX - 450, y: content.bounds.midY - 300, width: 900, height: 480))
    content.addSubview(desk)
    self.desk = desk
    content.layoutSubtreeIfNeeded()
    let still = try desk.frozen(in: content)
    let window = FrozenScreen.Window(
      frame: CGRect(x: desk.frame.minX, y: content.bounds.maxY - desk.frame.maxY, width: 900, height: 480), app: "Numbers")
    controller.canReadScreen = { true }
    controller.screenFreeze = { _ in still }
    controller.screenWindows = { [window] }
    let spot = CGPoint(x: desk.frame.minX + place.x, y: desk.frame.maxY - place.y)
    view.pointForTesting(at: spot)
    try await Task.sleep(for: .seconds(1))
    view.pointForTesting(at: spot, wider: wider)
    try await Task.sleep(for: .seconds(0.6))
    shotArea = desk.frame.union(CGRect(x: desk.frame.minX, y: desk.frame.maxY, width: 900, height: content.bounds.maxY - desk.frame.maxY))
      .insetBy(dx: -40, dy: -20)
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
      var made = AgentActivity(
        id: id, name: "bash", summary: summary, state: .completed, files: [],
        startedAt: start.addingTimeInterval(at), endedAt: start.addingTimeInterval(at + 3), kind: .command)
      made.input = summary
      made.exitCode = 0
      made.detail = id == "t1"
        ? "Screenshot 1.png\nScreenshot 2.png\nScreenshot 3.png"
        : "kMDItemContentCreationDate = 2026-10-24 18:02:11 +0000\nkMDItemContentCreationDate = 2026-10-24 18:02:11 +0000"
      return made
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

  func press(_ key: Selector) {
    _ = view.textView(view.field, doCommandBy: key)
  }

  func open(
    _ chat: (UUID, [ConversationMessage], AgentReportedState),
    question: AgentQuestion? = nil, canStop: Bool = false, queued: String? = nil,
    notice: String? = nil, retry: String? = nil, title: String = "Rename the screenshots",
    adjust: (inout BolttyAISessionPreview) -> Void = { _ in }
  ) {
    let (id, messages, state) = chat
    var preview = BolttyAISessionPreview(
      id: id, title: title, agent: .claude, state: state,
      body: question?.prompt ?? "", question: question, messages: messages, canStop: canStop,
      modelChip: BolttyAIModelChip(name: "Opus", effort: "High", help: ""),
      notice: notice, retryPrompt: retry, queuedPrompt: queued)
    adjust(&preview)
    conversations.previews[id] = preview
    controller.addressConversation(id)
  }
}

@MainActor
enum SceneGroup {
  enum State { case new, work, asks, failed, done, divided }

  private static let start = Date().addingTimeInterval(-140)

  private static func text(_ text: String, _ id: String) -> ConversationPart {
    .text(TextPart(id: id + "-text", kind: .text, text: text))
  }

  private static func edit(_ id: String, _ file: String, _ added: Int, _ removed: Int) -> ConversationPart {
    var step = AgentActivity(
      id: id, name: "edit", summary: "Edited", state: .completed, files: ["/tmp/site/" + file],
      startedAt: start, endedAt: start, kind: .edit)
    step.diff = FileDiff(lines: "+a\n-b", added: added, removed: removed, hunks: [.init(old: 1, new: 1)])
    return .activity(step)
  }

  private static func step(_ id: String, _ kind: AgentActivity.Kind, _ file: String) -> ConversationPart {
    .activity(AgentActivity(
      id: id, name: "\(kind)", state: .running, files: ["/tmp/site/" + file], startedAt: Date().addingTimeInterval(-9), kind: kind))
  }

  private static func asked(_ id: String, _ to: AgentId?, _ words: String, at: TimeInterval) -> ConversationMessage {
    var message = ConversationMessage(id: id, role: .user, createdAt: start.addingTimeInterval(at), parts: [text(words, id)])
    message.member = to?.rawValue
    return message
  }

  private static func said(_ id: String, _ by: AgentId, at: TimeInterval, for seconds: TimeInterval?, _ parts: [ConversationPart]) -> ConversationMessage {
    var message = ConversationMessage(
      id: id, role: .agent, createdAt: start.addingTimeInterval(at),
      completedAt: seconds.map { start.addingTimeInterval(at + $0) }, parts: parts)
    message.member = by.rawValue
    return message
  }

  static func open(in stage: SceneStage, _ state: State) {
    let id = UUID()
    var room = GroupRoom(), messages: [ConversationMessage] = []
    typealias Member = GroupRoom.Member
    var title = "Shop Before the Sale", question: AgentQuestion?
    let answer = "Fixed. Safari dropped the cookie, since it had no `SameSite`, so every page asked to sign in again."
    switch state {
    case .new:
      title = "New Group"
      room.isNew = true
      room.members = [
        Member(agent: .claude), Member(agent: .codex), Member(agent: .antigravity),
        Member(agent: .opencode, mood: .asleep, isIn: false),
      ]
    case .divided:
      messages = [
        asked("u1", nil, "Redo the landing page: new words, new pictures, and make it work on a phone", at: 0),
        said("a1", .claude, at: 3, for: 9, [text("Codex takes the layout. Antigravity draws the pictures.", "a1")]),
      ]
      room.turns = ["u1": .init(agent: .claude, state: .works, doing: "Waiting for the others")]
      room.members = [
        Member(agent: .claude), Member(agent: .codex, mood: .atWork, line: "Editing index.css"),
        Member(agent: .antigravity, mood: .atWork, line: "Drawing the second picture"),
      ]
      room.leadIsFree = false
    case .work, .asks, .failed, .done:
      let isOver = state == .done || state == .failed
      messages = [
        asked("job-1", .claude, "Fix the login on Safari", at: 0),
        said("job-1-1", .claude, at: 1, for: 72, [edit("e1", "login.ts", 24, 6), edit("e2", "cookies.ts", 7, 2), text(answer, "a1")]),
        asked("job-2", .antigravity, "Draw three pictures for the pricing page", at: 0.001),
        asked("job-3", .opencode, "Write tests for the cart", at: 80),
      ]
      if isOver {
        messages.insert(said("job-2-1", .antigravity, at: 2, for: 95, [text("Three pictures are in `assets/pricing`, each under 90 KB.", "a2")]), at: 3)
        messages.append(said("job-3-1", .opencode, at: 81, for: 50, [text(state == .failed ? "" : "14 tests, all of them pass.", "a3")]))
        if state == .failed { messages[messages.count - 1].failure = MessageFailure(name: "Error", message: "The model is overloaded") }
      } else {
        messages.insert(said("job-2-1", .antigravity, at: 2, for: nil, [step("s2", .command, "")]), at: 3)
        messages.append(said("job-3-1", .opencode, at: 81, for: nil, [step("s3", .read, "cart.ts")]))
      }
      room.turns = [
        "job-1": .init(agent: .claude),
        "job-2": .init(agent: .antigravity, state: isOver ? .over : .works, doing: isOver ? "" : "Drawing the second picture"),
        "job-3": .init(agent: .opencode, state: state == .failed ? .broke : isOver ? .over : .works, doing: isOver ? "" : "Reading cart.ts"),
      ]
      room.members = isOver ? [Member(agent: .claude), Member(agent: .antigravity), Member(agent: .opencode)] : [
        Member(agent: .claude, mood: .done, line: "Done"),
        Member(agent: .antigravity, mood: .atWork, line: "Drawing the second picture"),
        Member(agent: .opencode, mood: .atWork, line: "Reading cart.ts"),
      ]
      if state == .failed {
        room.members[2] = Member(agent: .opencode, mood: .failed, line: "Failed")
        room.failing = .opencode
      }
      if state == .asks {
        room.members[1] = Member(agent: .antigravity, mood: .asks, line: "Asks you", ask: .approval)
        for (id, turn) in room.turns where turn.agent == .antigravity { room.turns[id]?.doing = "Asks you" }
        question = AgentQuestion(
          kind: .permission, requestID: "ask", header: "Permission", prompt: "Run this command?",
          detail: "npm install --save-dev playwright", options: [
            .init(label: "Allow Once", detail: nil, value: "once"), .init(label: "Always Allow", detail: nil, value: "always"),
            .init(label: "Deny", detail: nil, value: "reject"),
          ], allowsMultiple: false, allowsCustom: false)
      }
    }
    stage.conversations.conversationsByID[id] = Conversation(
      id: id, providerID: AgentId.claude.rawValue, title: title, workingDirectory: "/tmp/site")
    let isBusy = state == .work || state == .divided
    stage.open(
      (id, messages, isBusy ? .running : question != nil ? .blocked : state == .failed ? .failed : .finished),
      question: question, canStop: isBusy, notice: state == .failed ? "The model is overloaded" : nil,
      retry: state == .failed ? "@OpenCode Write tests for the cart" : nil, title: title
    ) { preview in
      preview.folder = "/tmp/site"
      preview.modelChip = nil
      preview.group = room
    }
  }

  static func list(in stage: SceneStage) {
    typealias Member = GroupRoom.Member
    func row(_ title: String, _ state: AgentReportedState?, _ said: String, _ members: [Member], ago: TimeInterval) -> BolttyAISessionItem {
      var item = BolttyAISessionItem(
        id: UUID(), title: title, subtitle: said, agent: members[0].agent, isCurrent: false,
        updatedAt: Date().addingTimeInterval(-ago), state: state)
      item.progress = ChatProgress(startedAt: state == .running ? Date().addingTimeInterval(-ago) : nil)
      return item.gathering(members)
    }
    stage.conversations.rows = [
      row("Shop Before the Sale", .running, "", [
        Member(agent: .claude, mood: .done), Member(agent: .antigravity, mood: .atWork, line: "Drawing the second picture"),
        Member(agent: .opencode, mood: .atWork, line: "Reading cart.ts"),
      ], ago: 68),
      row("Move the Shop to Stripe", .blocked, "", [
        Member(agent: .codex, mood: .asks, ask: .answer), Member(agent: .grok, mood: .atWork, line: "Editing pay.ts"),
        Member(agent: .claude, mood: .asleep),
      ], ago: 520),
      row("Lisbon in April", .finished, "Nine days, two hotels, and the trains", [
        Member(agent: .claude), Member(agent: .grok), Member(agent: .opencode),
      ], ago: 9_000),
      row("Three Names for the App", .finished, "Boltty, Volt and Spark", [Member(agent: .codex), Member(agent: .antigravity)], ago: 90_000),
    ]
  }
}

@MainActor
enum SceneCheck {
  static func open(in stage: SceneStage, state: WorkCheckReport.State) {
    let chat = SceneTurn.mesh(in: stage)
    stage.open(chat) { preview in
      preview.checkers = state == .checking ? [] : [.codex, .grok]
      preview.canUndo = true
      preview.canBranch = true
      preview.check = WorkCheckReport(
        check: UUID(), source: preview.id, checker: .codex, author: .claude, state: state)
    }
  }
}

final class SceneTable: NSView {
  private static let rows = [
    ["Order", "Customer", "City", "Total"], ["1041", "Olena Koval", "Lviv", "1 240"], ["1042", "Marko Bondar", "Kyiv", "380"],
    ["1043", "Iryna Melnyk", "Odesa", "2 115"], ["1044", "Taras Shevchuk", "Dnipro", "690"], ["1045", "Nadia Lysenko", "Poltava", "1 780"],
  ]
  private static let places = ["All Orders", "Open", "Shipped", "Returns"]

  override var isFlipped: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    NSColor.white.setFill()
    bounds.fill()
    NSColor(white: 0.93, alpha: 1).setFill()
    CGRect(x: 0, y: 0, width: 200, height: bounds.height).fill()
    let words: [NSAttributedString.Key: Any] = [.font: appFont(size: 15), .foregroundColor: NSColor.black]
    for (at, place) in Self.places.enumerated() { place.draw(at: CGPoint(x: 24, y: 54 + CGFloat(at) * 34), withAttributes: words) }
    for (at, row) in Self.rows.enumerated() {
      for (column, word) in row.enumerated() {
        word.draw(at: CGPoint(x: 236 + [0, 120, 340, 540][column], y: 114 + CGFloat(at) * 40), withAttributes: words)
      }
    }
  }

  func frozen(in content: NSView) throws -> FrozenScreen {
    let image = NSImage(size: content.bounds.size, flipped: false) { _ in
      NSColor.gray.setFill()
      content.bounds.fill()
      guard let map = self.bitmapImageRepForCachingDisplay(in: self.bounds) else { return false }
      self.cacheDisplay(in: self.bounds, to: map)
      return map.draw(in: self.frame)
    }
    let still = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    return FrozenScreen(image: still, displayFrame: CGRect(origin: .zero, size: content.bounds.size), windows: [])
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

@MainActor
enum SceneRings {
  static let home = NSHomeDirectory()
  static let boltty = home + "/Projects/boltty"

  static func set(in stage: SceneStage) {
    let asks = row("Clean up Downloads", .codex, home, .blocked, step: "Waiting for you")
    var failed = row("Summarise this PDF in five points", .antigravity, home, .failed, step: "Failed")
    failed.hasUnread = true
    var done = row("Regex for Ukrainian phones", .grok, boltty, .finished, step: "It takes +380 and nine digits")
    done.hasUnread = true
    var copy = row("Rewrite the onboarding copy", .claude, boltty, .running, step: "Running npm test")
    var recordings = row("Convert the recordings to m4a", .opencode, home, .running, step: "Reading 14 files")
    var site = row("Move the site to the new host", .claude, home + "/enko.work", .running, step: "Editing deploy.yml")
    let now = Date()
    failed.progress = ChatProgress(done: 3, steps: 4, end: .broke, why: .busy)
    done.progress = ChatProgress(added: 41, removed: 3, files: 2)
    copy.progress = ChatProgress(
      done: 3, steps: 7, startedAt: now.addingTimeInterval(-134), added: 96, removed: 12, files: 4)
    recordings.progress = ChatProgress(startedAt: now.addingTimeInterval(-41))
    site.progress = ChatProgress(done: 5, steps: 6, startedAt: now.addingTimeInterval(-320))
    let quiet = [
      row("Draft a reply to the landlord about the heating", .claude, home),
      row("Which image upscaler works well on a Mac?", .opencode, home),
      row("Set up a cron job that backs up ~/Notes", .codex, home, step: "First build the list of folders to copy"),
      row("Why is the build slower since Tuesday?", .codex, boltty, step: "The new asset step runs on every build"),
      row("Notch corner on macOS 27", .claude, boltty, step: "The next build keeps the old mask"),
      row("Sort the icons by weight", .claude, boltty),
      row("Pick a font for the headings", .claude, home + "/enko.work"),
      row("3D printer settings", .opencode, home + "/Projects/zima-admin", step: "Set the build plate to 60 degrees"),
    ]
    stage.conversations.rows = [asks, recordings, failed, copy, done, site] + quiet
    stage.conversations.usages[AgentId.claude.rawValue] = AgentUsage(windows: [
      AgentUsageWindow(kind: .session, usedPercent: 36, resetsAt: now.addingTimeInterval(49 * 60 - 5)),
    ])
    stage.conversations.usages[AgentId.codex.rawValue] = AgentUsage(windows: [
      AgentUsageWindow(kind: .session, usedPercent: 22, resetsAt: now.addingTimeInterval(3 * 3600)),
      AgentUsageWindow(kind: .weekly, usedPercent: 86, resetsAt: now.addingTimeInterval(2 * 86_400)),
    ])
    stage.conversations.usages[AgentId.antigravity.rawValue] = AgentUsage(windows: [
      AgentUsageWindow(kind: .weekly, usedPercent: 48, resetsAt: now.addingTimeInterval(4 * 86_400)),
    ])
    stage.conversations.usages[AgentId.grok.rawValue] = AgentUsage(windows: [
      AgentUsageWindow(kind: .weekly, usedPercent: 18, resetsAt: now.addingTimeInterval(3 * 86_400)),
    ])
    for (chat, percent) in [(copy, 22), (recordings, 12), (done, 6)] {
      stage.conversations.contexts[chat.id] = AgentContextUsage(usedTokens: percent * 2000, limitTokens: 200_000)
    }
    let question = AgentQuestion(
      kind: .permission, requestID: "scene", header: "Approval", prompt: "Run this command?",
      detail: "rm -r ~/Downloads/old-builds",
      options: [.init(label: "Allow Once", detail: nil, value: "once"),
                .init(label: "Deny", detail: nil, value: "reject")],
      allowsMultiple: false, allowsCustom: false)
    var broken = BolttyAISessionPreview(
      id: failed.id, title: failed.title, agent: failed.agent, state: .failed, body: "")
    broken.retryPrompt = failed.title
    stage.conversations.previews[failed.id] = broken
    stage.conversations.previews[asks.id] = BolttyAISessionPreview(
      id: asks.id, title: asks.title, agent: asks.agent, state: .blocked, body: question.prompt, question: question)
  }

  private static var made = 0

  static func row(
    _ title: String, _ agent: AgentId, _ folder: String, _ state: AgentReportedState = .finished, step: String = ""
  ) -> BolttyAISessionItem {
    made += 1
    var item = BolttyAISessionItem(
      id: UUID(), title: title, subtitle: step, agent: agent, isCurrent: false,
      updatedAt: Date().addingTimeInterval(TimeInterval(-60 * made)))
    item.state = state
    item.workingDirectory = folder
    return item
  }
}

/// Rows made as the product makes them, from automations and their last chats.
@MainActor
enum SceneLimits {

  private static func row(_ agent: AgentId, _ windows: [(AgentUsageWindow.Kind, Int, TimeInterval)]) -> UsageGlanceRow {
    UsageGlanceRow(agent: agent, content: .limits(AgentUsage(windows: windows.map { kind, used, hours in
      AgentUsageWindow(kind: kind, usedPercent: used, resetsAt: Date().addingTimeInterval(hours * 3600 + 30))
    })), readAt: Date())
  }

  private static var rows: [UsageGlanceRow] {
    [row(.claude, [(.session, 36, 0.8), (.weekly, 58, 70)]), row(.codex, [(.session, 22, 3), (.weekly, 86, 48)]),
     row(.antigravity, [(.weekly, 100, 96)])]
  }

  static var grokAccounts: [AgentAccount] {
    [
      AgentAccount(
        id: GrokAccounts.xai, name: "xAI", serves: "SuperGrok, X Premium", state: .ready,
        usage: AgentUsage(windows: [
          AgentUsageWindow(kind: .weekly, usedPercent: 4, resetsAt: Date().addingTimeInterval(47 * 3600 + 30))
        ], plan: "X Premium"), isChosen: true),
      AgentAccount(
        id: GrokAccounts.cursor, name: "Cursor", state: .ready,
        usage: AgentUsage(windows: [
          AgentUsageWindow(kind: .named("Free", order: 3), usedPercent: 100, resetsAt: Date().addingTimeInterval(26 * 86_400 + 30))
        ], plan: "Free"), isChosen: false),
    ]
  }

  static func settings(
    in stage: SceneStage, agent: AgentId = .codex, accounts: [AgentAccount] = [], alsoHere others: [AgentId] = []
  ) async -> BolttyAISettingsModel {
    stage.defaults.set(SettingsPage.agents.rawValue, forKey: SettingsNavigation.lastPageKey)
    stage.defaults.set(agent.rawValue, forKey: SettingsNavigation.agentArgumentKey)
    let client = FakeAgentClient()
    client.provider = agent
    client.listedAccounts = accounts
    let clients = [client] + others.map { other in
      let client = FakeAgentClient()
      client.provider = other
      return client
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("boltty-scene-\(UUID().uuidString)")
    let model = BolttyAISettingsModel(
      appModel: AppModel(settings: AppSettings(), defaults: stage.defaults),
      engine: ConversationEngine(
        store: ConversationStore(persistence: ConversationPersistence(root: root)),
        registry: AgentRegistry(clients: clients)))
    model.usageRow = { agent in rows.first { $0.agent == agent } }
    await model.refreshAgents()
    await model.engine.refreshAccounts()
    return model
  }
}

@MainActor
enum SceneTray {
  private static let bar = StatusBarController()

  static func menu(_ says: TrayMenu) -> NSMenu {
    let items = TrayMenuItems()
    items.reads = { says }
    items.launchKey = { "⌥Space" }
    bar.install()
    bar.updateOffer = .check(enabled: true)
    bar.live = items
    return bar.menuItemsForTesting.first?.menu ?? NSMenu()
  }

  private static func chat(
    _ title: String, _ agent: AgentId, _ state: AgentReportedState, _ step: String, _ progress: ChatProgress, asks: String? = nil
  ) -> TrayMenu.Chat? {
    var item = SceneRings.row(title, agent, SceneRings.home, state, step: step)
    (item.hasUnread, item.progress) = (state != .running, progress)
    return TrayMenu.Chat(item, asks: asks)
  }

  static var chats: [TrayMenu.Chat] {
    [
      chat("Clean up Downloads", .codex, .blocked, "", ChatProgress(ask: .approval), asks: "Run this command?"),
      chat("Rewrite the onboarding copy so permissions come last", .claude, .running, "Running npm test",
           ChatProgress(done: 3, steps: 7, startedAt: Date().addingTimeInterval(-43))),
      chat("Regex for phone numbers", .grok, .finished, "It takes +380 and nine digits, with or without spaces", ChatProgress()),
    ].compactMap { $0 }
  }

  static var troubled: [TrayMenu.Chat] {
    chats.prefix(1) + [
      chat("Translate the changelog", .antigravity, .failed, "Limit used up",
           ChatProgress(end: .limit(until: Date().addingTimeInterval(72 * 60)))),
      chat("Compare the prices", .opencode, .failed, "", ChatProgress(done: 3, steps: 4, end: .broke, why: .busy)),
      chat("Fix the login form", .claude, .running, "Thinking…", ChatProgress(startedAt: Date().addingTimeInterval(-131))),
    ].compactMap { $0 } + chats.suffix(1)
  }
}

@MainActor
enum SceneToDos {
  private static let now = Date()
  private static let calendar = Calendar.current

  static func open(_ page: HistoryPage, in stage: SceneStage) {
    stage.view.chatList.reads.draft = { _ in
      ToDoDraft(folder: SceneRings.boltty, when: page == .active ? .now : .later)
    }
    stage.view.chatList.reads.planned = { .claude }
    _ = stage.view.textView(stage.view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    stage.view.chatList.pages.onSelect?(page)
  }

  static func write(_ words: String, in stage: SceneStage) {
    _ = stage.view.chatList.beginToDo()
    stage.view.chatList.editor?.text.insertPlainText(words)
    stage.view.chatList.editor?.text.restTrailingHintForTesting()
  }

  static func tick(_ chats: [UUID], in stage: SceneStage) {
    let list = stage.view.chatList
    for id in chats {
      list.reselect(id)
      _ = list.tickChosen()
    }
  }

  static var tomorrowMorning: Date {
    let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
    return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
  }

  private static func daily(in minutes: Int) -> AutomationSchedule {
    let time = calendar.dateComponents([.hour, .minute], from: now.addingTimeInterval(TimeInterval(minutes * 60)))
    return .daily(hour: time.hour ?? 9, minute: time.minute ?? 0, weekdays: AutomationSchedule.everyDay)
  }

  private static func made(
    _ name: String, _ agent: AgentId?, _ schedule: AutomationSchedule?, said: String? = nil,
    why: AgentFailureReport.Brief? = nil, skipped: AutomationRun.Skip? = nil, paused: AutomationRun.Skip? = nil
  ) -> Automation {
    var automation = Automation(
      name: name, request: name, providerID: agent?.rawValue, workingDirectory: SceneRings.home, schedule: schedule,
      createdAt: now.addingTimeInterval(-3600))
    if said != nil || why != nil || skipped != nil {
      automation.record(AutomationRun(
        due: now, conversationID: skipped == nil ? UUID() : nil, providerID: agent?.rawValue, skipped: skipped,
        said: said, failed: why != nil, why: why))
    }
    automation.pausedBecause = paused
    return automation
  }

  private static func rows(_ all: [Automation]) -> [AutomationListRow] {
    AutomationListRow.rows(
      all, planned: .claude, now: now, comesBack: { _ in now.addingTimeInterval(49 * 60) },
      latest: { $0.lastRun?.conversationID })
  }

  static var repeating: [Automation] {
    [
      made("Check the build", .opencode, .hourly), made("Morning inbox summary", .claude, daily(in: 1_080)),
      made("Weekly notes", .grok, daily(in: 500), paused: .byPerson),
    ]
  }

  static var page: [AutomationListRow] {
    rows([
      made("Check the build", .opencode, .hourly, said: "All 412 tests pass"),
      made("Morning inbox summary", .claude, daily(in: 1_080), said: "Two need an answer today"),
      made("Send the September report", .grok, .once(now.addingTimeInterval(2 * 86_400 + 3600))),
      made("Rename the screenshots by what they show", nil, nil),
      made("Weekly notes", .grok, daily(in: 500), said: "Written to Notes", paused: .byPerson),
    ])
  }

  static var states: [AutomationListRow] {
    rows([
      made("Check the site's links", .grok, daily(in: 90), said: "All 212 pages answer"),
      made("Translate the changelog", .codex, daily(in: 200), why: .busy),
      made("Tidy the Downloads folder every single evening before the Mac sleeps", .claude, daily(in: 340), skipped: .missed),
      made("Compare the prices", .antigravity, daily(in: 700), why: .signedOut, paused: .failedTooOften),
      made("Weekly notes", .grok, daily(in: 500), paused: .byPerson),
    ])
  }

  static var waiting: [AutomationListRow] {
    rows([
      made("Send the September report", .claude, .once(now.addingTimeInterval(-60)), skipped: .agentSpent),
      made("Prepare the slides", .codex, .once(now.addingTimeInterval(-60)), skipped: .noAgent),
      made("Rename the screenshots by what they show", .grok, nil, skipped: .folderGone),
      made("Check the site's links", .grok, daily(in: 90), skipped: .folderGone, paused: .folderGone),
    ])
  }
}

@MainActor
enum SceneTurn {
  static func mesh(in stage: SceneStage) -> (UUID, [ConversationMessage], AgentReportedState) {
    let id = UUID()
    stage.conversations.conversationsByID[id] = Conversation(
      id: id, providerID: AgentId.codex.rawValue, title: "Printing the bracket", workingDirectory: NSHomeDirectory())
    return (id, messages, .finished)
  }

  static var messages: [ConversationMessage] {
    let start = Date().addingTimeInterval(-600)
    func said(_ id: String, _ text: String) -> ConversationPart { .text(TextPart(id: id, kind: .text, text: text)) }
    func ran(_ id: String, _ command: String, _ output: String, at: TimeInterval, took: TimeInterval, exit: Int = 0) -> ConversationPart {
      .activity(AgentActivity(
        id: id, name: "bash", summary: command, state: exit == 0 ? .completed : .failed, detail: output,
        startedAt: start.addingTimeInterval(at), endedAt: start.addingTimeInterval(at + took),
        kind: .command, input: command, exitCode: exit))
    }
    func edited(_ id: String, _ path: String, _ old: String?, _ new: String) -> ConversationPart {
      .activity(AgentActivity(
        id: id, name: old == nil ? "write" : "edit", state: .completed, files: [path],
        diff: FileDiff.between(old, new, isNewFile: old == nil), kind: .edit))
    }
    let analyze = """
    import bpy, sys
    from mathutils import Vector

    path = "/Users/me/Downloads/bracket.stl"
    bpy.ops.wm.stl_import(filepath=path)
    mesh = bpy.context.object.data

    lo = Vector((min(v.co[i] for v in mesh.vertices) for i in range(3)))
    hi = Vector((max(v.co[i] for v in mesh.vertices) for i in range(3)))
    print("size", [round(x, 2) for x in hi - lo])  # millimetres
    for face in mesh.polygons:
        if face.normal.z < -0.7 and face.area > 20:
            print("overhang", face.index, round(face.area, 1))
    print("faces", len(mesh.polygons))
    """
    func lines(_ count: Int, _ word: String) -> String {
      (1...count).map { "\(word)_\($0) = profile[\($0)]" }.joined(separator: "\n")
    }
    let blender = "blender -b --python /tmp/analyze_mesh.py"
    return [
      ConversationMessage(id: "u1", role: .user, createdAt: start, parts: [
        said("u1-text", "Look at bracket.stl: which way up should I print it, and with what settings?"),
      ]),
      ConversationMessage(id: "a1", role: .agent, createdAt: start.addingTimeInterval(4), parts: [
        said("s1", "I'll measure the part first, then look at where it would need support."),
      ]),
      ConversationMessage(id: "a2", role: .agent, createdAt: start.addingTimeInterval(20), parts: [
        edited("w1", "/tmp/analyze_mesh.py", nil, analyze),
        ran("x1", blender, "size [84.0, 32.0, 41.5]\noverhang 118 212.4\noverhang 342 96.0\nfaces 1284\nBlender quit", at: 22, took: 9),
        edited("w2", "/tmp/profile_mesh.py", nil, lines(10, "layer")),
        ran("x2", "blender -b --python /tmp/profile_mesh.py", "layers 208", at: 40, took: 8),
        said("s2", "The flat back is the largest face, and only two faces overhang when it lies on it. Next I'll check the walls round the screw holes."),
      ]),
      ConversationMessage(id: "a3", role: .agent, createdAt: start.addingTimeInterval(200), parts: [
        .activity(AgentActivity(
          id: "b1", name: "webSearch", summary: "Searched PETG bracket wall thickness screw holes", state: .completed,
          kind: .browse, input: "PETG bracket wall thickness screw holes")),
        edited("w3", "/tmp/walls.py", "a = 1\nb = 2\n", lines(24, "wall")),
        edited("w4", "/tmp/settings.json", nil, lines(41, "setting")),
        edited("w5", "/tmp/slice.sh", "slice --infill 20\nslice --walls 3\nslice --layer 0.2\nslice --brim 0\n", lines(99, "slice")),
        ran("x3", "sh /tmp/slice.sh", "error: no profile named PETG", at: 420, took: 3, exit: 2),
      ]),
      ConversationMessage(id: "a4", role: .agent, createdAt: start.addingTimeInterval(560),
        completedAt: start.addingTimeInterval(583), parts: [
          said("s4", """
          Print it lying on its flat back, with no supports.

          - **Layer height:** 0.2 mm
          - **Walls:** 5, so the screw holes are solid all the way round
          - **Infill:** 30% gyroid

          The two small overhangs are under 45° and bridge cleanly.
          """),
        ]),
    ]
  }

  static func open(in stage: SceneStage) async throws {
    stage.open(mesh(in: stage)) { $0.canUndo = true }
    try await unfold(in: stage)
  }

  static func unfold(in stage: SceneStage) async throws {
    try await Task.sleep(for: .seconds(0.3))
    if let turn = SceneViews.first(PaletteTurnWorkView.self, in: stage.view) { ScenePointer.click(turn) }
    try await Task.sleep(for: .seconds(0.3))
    let scroll = stage.view.previewCardForTesting.transcriptScroll
    scroll.contentView.scroll(to: .zero)
    scroll.reflectScrolledClipView(scroll.contentView)
    try await Task.sleep(for: .seconds(0.3))
  }

  static func press(_ steps: [String], in stage: SceneStage) async throws {
    func runs() -> [PaletteActivityGroupView] {
      SceneViews.all(PaletteActivityGroupView.self, in: stage.view)
        .filter { run in steps.contains { step in run.activities.contains { $0.id == step } } }
    }
    for run in runs() where !run.isOpenForTesting {
      if let line = SceneViews.first(PaletteWorkLine.self, in: run) { ScenePointer.click(line) }
      try await Task.sleep(for: .seconds(0.2))
    }
    for id in steps {
      guard let row = runs().flatMap(\.rows).first(where: { $0.activity.id == id }),
            let line = SceneViews.first(PaletteWorkLine.self, in: row) else { continue }
      ScenePointer.click(line)
      try await Task.sleep(for: .seconds(0.2))
    }
    try await Task.sleep(for: .seconds(0.4))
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
              .init(label: "Deny", detail: nil, value: "reject")],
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
    ChatBackdrop.chosenForTesting = ProcessInfo.processInfo.environment["BOLTTY_SCENE_BACKDROP"]
      .flatMap(ChatBackdrop.init(rawValue:)) ?? .standard
    if ProcessInfo.processInfo.environment["BOLTTY_SCENE_THEME"] == "light" { NSApp.appearance = AppTheme.light.appearance }
    let screen = try XCTUnwrap(NSScreen.main)
    let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
    window.collectionBehavior = [.canJoinAllSpaces, .stationary]
    let sunset = SunsetView(frame: CGRect(origin: .zero, size: screen.frame.size))
    window.contentView = switch ProcessInfo.processInfo.environment["BOLTTY_SCENE_GROUND"] {
    case "page": Self.page(screen.frame.size, isDark: false)
    case "terminal": Self.page(screen.frame.size, isDark: true)
    default: sunset
    }
    window.setFrame(screen.frame, display: true)
    window.orderFrontRegardless()
    sunset.dawn()
    backdrop = window
    CGWarpMouseCursorPosition(CGPoint(x: 2, y: screen.frame.height / 2))
    try await Task.sleep(for: .seconds(1.5))
  }

  private static func page(_ size: CGSize, isDark: Bool) -> NSView {
    let view = NSTextView(frame: CGRect(origin: .zero, size: size))
    view.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    view.font = .systemFont(ofSize: 15)
    view.string = String(repeating: "A white page of black words stands behind the panel, and the chat is read over it. ", count: 400)
    return view
  }

  override func tearDown() async throws {
    ChatBackdrop.chosenForTesting = nil
    NSApp.appearance = AppTheme.dark.appearance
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
    let switches = environment["BOLTTY_SCENE_THEME"] == "switch"
    let nightfall = environment["BOLTTY_SCENE_THEME"] == "nightfall"
    for scene in scenes {
      if nightfall { NSApp.appearance = AppTheme.light.appearance }
      let stage = makeStage()
      if switches {
        AppThemeWearer.shared.choose(.dark, defaults: stage.defaults)
        AppThemeWearer.shared.start(defaults: stage.defaults)
      }
      if nightfall {
        AppThemeWearer.shared.choose(.light, defaults: stage.defaults)
        AppThemeWearer.shared.start(defaults: stage.defaults)
        stage.controller.show()
        try await Task.sleep(for: .seconds(1))
        stage.controller.hide()
        try await Task.sleep(for: .seconds(1))
        AppThemeWearer.shared.choose(.dark, defaults: stage.defaults)
        try await Task.sleep(for: .seconds(0.5))
      }
      stage.controller.show()
      try await Task.sleep(for: .seconds(1))
      try await scene.stage(stage)
      if switches {
        try await Task.sleep(for: .seconds(1))
        AppThemeWearer.shared.choose(.light, defaults: stage.defaults)
      }
      try await Task.sleep(for: .seconds(2))
      try photograph(stage.view, area: stage.shotArea, to: "\(directory)/\(scene.name).png")
      try SceneReading.lines(of: stage.view).map { $0 + "\n" }.joined()
        .write(toFile: "\(directory)/\(scene.name).txt", atomically: true, encoding: .utf8)
      stage.marks.clear()
      stage.close()
      stage.controller.hide()
      try await Task.sleep(for: .seconds(0.8))
    }
  }

  private func makeStage() -> SceneStage {
    let defaults = isolatedDefaults("boltty.tests.scenes")
    let model = AppModel(settings: AppSettings(), defaults: defaults)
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
    retained.append(conversations)
    return SceneStage(controller: controller, conversations: conversations, view: view, defaults: defaults)
  }

  private func photograph(_ view: AgentPaletteView, area wanted: CGRect?, to path: String) throws {
    let window = try XCTUnwrap(view.window)
    view.layoutSubtreeIfNeeded()
    let tag = PaletteHelpPresenter.shared.bubbleForTesting
    let floating = view.subviews.filter { $0 is ComposerSuggestionList || $0 is MentionPreview || $0 === tag }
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
enum ScenePointer {
  @discardableResult
  static func click(_ view: NSView, flags: NSEvent.ModifierFlags = []) -> Bool {
    view.window?.contentView?.layoutSubtreeIfNeeded()
    _ = view.scrollToVisible(view.bounds)
    let seen = view.visibleRect.intersection(view.bounds)
    guard let window = view.window, let root = window.contentView?.superview, !seen.isEmpty else { return false }
    let point = view.convert(NSPoint(x: seen.midX, y: seen.midY), to: nil)
    guard let hit = root.hitTest(root.convert(point, from: nil)), hit.isDescendant(of: view),
          let down = event(.leftMouseDown, at: point, flags, in: window),
          let up = event(.leftMouseUp, at: point, flags, in: window) else { return false }
    if hit is NSControl { NSApp.postEvent(up, atStart: false) }
    window.sendEvent(down)
    if !(hit is NSControl) { window.sendEvent(up) }
    return true
  }

  static func move(to view: NSView) {
    guard let window = view.window, let top = NSScreen.screens.first?.frame.maxY else { return }
    let place = window.convertPoint(toScreen: view.convert(NSPoint(x: 90, y: view.bounds.midY), to: nil))
    let point = CGPoint(x: place.x, y: top - place.y)
    CGWarpMouseCursorPosition(point)
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
      .post(tap: .cghidEventTap)
  }

  private static func event(
    _ type: NSEvent.EventType, at point: NSPoint, _ flags: NSEvent.ModifierFlags, in window: NSWindow
  ) -> NSEvent? {
    NSEvent.mouseEvent(
      with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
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

@MainActor
private enum SceneModels {
  static func menu() -> ModelMenu {
    let listed = [
      "opencode": [
        "deepseek-v4.1-flash-free", "flint-v1.1-free", "hy4-flash-free", "iceman-free", "mimo-v2.6-flash-free",
        "muse-ember-1.1-free", "nemotron-3.5-lightning-free", "nemotron-3.5-super-vl-free",
      ],
      "openai": ["gpt-6-luna", "gpt-6.1-terra", "gpt-6.2-sol", "gpt-6.3-astra"],
      "openrouter": [
        "anthropic/claude-opus-5.6", "google/gemini-3-pro", "x-ai/grok-5", "mistralai/devstral-3", "z-ai/glm-5",
        "moonshotai/kimi-k3", "minimax/minimax-m3", "qwen/qwen3.8-flash",
      ],
    ]
    let models = ["opencode", "openai", "openrouter"].flatMap { provider in
      listed[provider, default: []].map {
        AgentModelOption(selection: ModelSelection(providerID: provider, modelID: $0), isDefault: $0.hasPrefix("deepseek"))
      }
    }
    return ModelMenu(
      BolttyAIModelMenu(
        agent: .opencode, models: models, current: models.first, goneName: nil,
        efforts: [AgentEffortOption(value: "low"), AgentEffortOption(value: "high")], effort: "high"),
      chooseModel: { _ in }, chooseEffort: { _ in }, setPermissionMode: { _ in })
  }
}
