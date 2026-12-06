import AppKit
import XCTest
@testable import Boltty

@MainActor
final class AgentPaletteViewTests: XCTestCase {
  func testTheMascotKeepsItsDriftWhenTheAgentChanges() {
    let view = makeView(targets: [.opencode])
    view.prepareForPresentation()
    let conversationID = view.pendingConversationID
    XCTAssertEqual(view.mascotIdentityForTesting, conversationID)

    view.render(agent: .codex, animated: false)
    XCTAssertEqual(
      view.mascotIdentityForTesting,
      conversationID,
      "changing the agent must not restart the conversation's drift"
    )
  }

  func testConversationStateChoosesMascotEmotion() {
    XCTAssertEqual(MascotEmotion(executionState: .idle), .curious)
    XCTAssertEqual(MascotEmotion(executionState: .working), .thinking)
    XCTAssertEqual(MascotEmotion(executionState: .waiting), .concerned)
    XCTAssertEqual(MascotEmotion(executionState: .failed), .sad)
  }

  func testReturningFromANewChatWithoutHidingUsesANewConversationID() {
    let view = makeScreenSizedView()
    let usedID = view.pendingConversationID
    view.enterAddressing(.init(id: usedID, title: "First", agent: .opencode,
      state: .finished, body: "Done"))
    view.leaveAddressing(animated: false)
    XCTAssertNotEqual(view.pendingConversationID, usedID)
    XCTAssertEqual(view.mascotIdentityForTesting, view.pendingConversationID)
  }

  func testBolttyAIMintsANewMascotForEveryPresentation() {
    let view = makeView(targets: [.opencode])
    let first = view.pendingConversationID
    view.prepareForPresentation()

    XCTAssertNotEqual(first, view.pendingConversationID)
    XCTAssertEqual(view.mascotIdentityForTesting, view.pendingConversationID)
    XCTAssertEqual(view.mascotEmotionForTesting, .curious)
  }

  func testListeningAndErrorsChangeTheMascotEmotion() {
    let view = makeView()
    view.setVoiceListening(true)
    XCTAssertEqual(view.mascotEmotionForTesting, .listening)

    view.showError("Microphone unavailable")
    XCTAssertEqual(view.mascotEmotionForTesting, .sad)
  }

  private func makeScreenSizedView(
    targets: [AgentId] = [.opencode]
  ) -> AgentPaletteView {
    let view = makeView(targets: targets)
    view.frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
    view.layoutSubtreeIfNeeded()
    return view
  }

  private func makeView(
    targets: [AgentId] = [.opencode]
  ) -> AgentPaletteView {
    let view = AgentPaletteView()
    view.appearance = NSAppearance(named: .darkAqua)
    view.frame = CGRect(origin: .zero, size: AgentPaletteMetrics.panelSize())
    view.setAgentChoices(targets, planned: targets.first)
    view.prepareForPresentation()
    view.layoutSubtreeIfNeeded()
    return view
  }

  private func reviewQuestion(custom: Bool = false, multiple: Bool = false, count: Int = 3) -> AgentQuestion {
    AgentQuestion(
      kind: .question, requestID: "review",
      header: "Choice", prompt: "Choose an option",
      options: (1...count).map { .init(label: "Option \($0)", detail: nil) },
      allowsMultiple: multiple, allowsCustom: custom
    )
  }

  func testTypedWordsOnAClosedChoiceAreNeverSentAsAPrompt() {
    let view = makeScreenSizedView()
    view.enterAddressing(.init(id: UUID(), title: "Agent", agent: .opencode,
                              state: .blocked, body: "Choose", question: reviewQuestion()))
    view.field.setDraft(PromptDraft("some text"))
    var submitted = false
    view.onSubmit = { _ in submitted = true }
    _ = view.textView(view.field, doCommandBy: #selector(NSResponder.insertNewline(_:)))
    XCTAssertFalse(submitted)
    XCTAssertNotNil(view.visibleErrorForTesting)
    XCTAssertEqual(view.field.string, "some text")
  }

  func testEmptyMultipleChoiceDoesNotOpenTheSessionOrSubmitAPrompt() {
    let view = makeScreenSizedView()
    view.enterAddressing(.init(id: UUID(), title: "Agent", agent: .opencode,
                              state: .blocked, body: "Choose", question: reviewQuestion(multiple: true)))
    var submitted = false
    view.onSubmit = { _ in submitted = true }
    _ = view.textView(view.field, doCommandBy: #selector(NSResponder.insertNewline(_:)))
    XCTAssertFalse(submitted)
    XCTAssertNotNil(view.visibleErrorForTesting)
  }

  func testReplyCardRemeasuresWhenThePanelGetsItsScreenFrame() {
    let view = makeView()
    view.enterAddressing(.init(id: UUID(), title: "Agent", agent: .opencode,
                              state: .blocked, body: String(repeating: "Answer. ", count: 150),
                              question: reviewQuestion()))
    let before = view.previewCardHeightForTesting
    view.frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
    view.layoutSubtreeIfNeeded()
    XCTAssertGreaterThan(view.previewCardHeightForTesting, before)
  }

  func testEditingTheDictatedDraftKeepsCorrectionsWhenAFinalResultArrives() {
    let view = makeView()
    view.setVoiceListening(true)
    view.applyVoiceTranscript("fix log in")
    view.field.setDraft(PromptDraft("fix login, please"))
    view.applyVoiceTranscript("fix logging")
    XCTAssertEqual(view.field.string, "fix login, please")
    XCTAssertFalse(view.isVoiceListeningForTesting)
  }

  func testSpaceCanChooseSeveralOptionsWithoutTypingIntoThePrompt() {
    let view = makeScreenSizedView()
    view.enterAddressing(.init(id: UUID(), title: "Agent", agent: .opencode,
                              state: .blocked, body: "Choose", question: reviewQuestion(multiple: true)))
    var answers: [String] = []
    view.onAnswerQuestion = { _, _, chosen in answers = chosen.values }
    XCTAssertFalse(view.textView(view.field, shouldChangeTextIn: .init(location: 0, length: 0),
                                 replacementString: " "))
    _ = view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    XCTAssertFalse(view.textView(view.field, shouldChangeTextIn: .init(location: 0, length: 0),
                                 replacementString: " "))
    view.confirmCurrentDraft()
    XCTAssertEqual(answers, ["Option 1", "Option 2"])
    XCTAssertTrue(view.field.isEmptyPrompt)
  }

  func testInitialPromptContentNotificationsNeverPublishATallerPanel() {
    let view = hostOffscreen(makeView())
    let collapsed = view.fittingSize.height
    var notifiedHeights: [CGFloat] = []
    view.onContentSizeChange = { [weak view] in
      if let view { notifiedHeights.append(view.fittingSize.height) }
    }

    view.field.insertPlainText(
      String(repeating: "dsadasdasdsdfhsbdajhfbhsdjabfhjsab ", count: 4)
    )

    settlePromptLayout(view)
    let settled = view.fittingSize.height
    XCTAssertGreaterThan(settled, collapsed)
    for height in notifiedHeights {
      XCTAssertLessThanOrEqual(height, settled + 0.5)
      XCTAssertGreaterThanOrEqual(height, collapsed - 0.5)
    }
  }

  func testEnterWithHighlightedSessionSelectsItInsteadOfSubmitting() {
    let view = makeView()
    let agent = BolttyAISessionItem.row("hello", .codex)
    view.setSessions([agent], activeSessionID: agent.id)

    var selected: UUID?
    var submitted: PromptDraft?
    view.onSelectSession = { selected = $0 }
    view.onSubmit = { submitted = $0 }

    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    )
    XCTAssertEqual(view.selectedResultIndexForTesting, 0)
    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.insertNewline(_:)))
    )

    XCTAssertEqual(selected, agent.id)
    XCTAssertNil(submitted)
  }

  func testConfirmingASwitcherRowGoesThroughOnConfirmSession() {
    let view = makeView()
    let agent = BolttyAISessionItem.row("hello", .claude)
    view.setSessions([agent], activeSessionID: agent.id)

    var confirmed: UUID?
    view.onConfirmSession = { confirmed = $0 }
    view.onSelectSession = { _ in XCTFail("confirm should win over select") }

    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    )
    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.insertNewline(_:)))
    )
    XCTAssertEqual(confirmed, agent.id)
  }

  func testCommandPeriodStopsARunningTurnAndIsOtherwiseEscape() throws {
    let view = makeScreenSizedView()
    var stops = 0
    view.onStop = { stops += 1 }
    let commandPeriod = try XCTUnwrap(NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
      windowNumber: 0, context: nil, characters: ".", charactersIgnoringModifiers: ".",
      isARepeat: false, keyCode: 0x2F  // kVK_ANSI_Period
    ))

    view.enterAddressing(.init(id: UUID(), title: "Chat", agent: .codex, state: .finished, body: "done"))
    XCTAssertFalse(view.field.performKeyEquivalent(with: commandPeriod), "nothing running: AppKit's Escape")
    XCTAssertEqual(stops, 0)

    var running = BolttyAISessionPreview(id: UUID(), title: "Chat", agent: .codex, state: .running, body: "")
    running.canStop = true
    view.enterAddressing(running)
    XCTAssertTrue(view.field.performKeyEquivalent(with: commandPeriod))
    XCTAssertEqual(stops, 1)
    XCTAssertEqual(view.stopHelpShortcutForTesting, "⌘.")
  }

  func testStopRequiresBothARunningTurnAndDeclaredSupport() {
    let view = makeView()
    var preview = BolttyAISessionPreview(id: UUID(), title: "Chat", agent: .opencode, state: .running, body: "Working")
    view.enterAddressing(preview)
    XCTAssertFalse(view.sendSlotStopsForTesting)
    preview.canStop = true
    view.updateAddressing(preview)
    XCTAssertTrue(view.sendSlotStopsForTesting, "the Send slot turns into Stop")
    view.leaveAddressing(animated: false)
    XCTAssertFalse(view.sendSlotStopsForTesting)
  }

  func testEnterAddressingShowsThePreviewCardAndHidesTheList() {
    let view = makeView()
    view.setSessions([.row("session")], activeSessionID: nil)
    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    )
    XCTAssertTrue(view.isResultsExpandedForTesting)

    let preview = BolttyAISessionPreview(
      id: UUID(),
      title: "fix login",
      agent: .claude,
      state: .blocked,
      body: "Found 3 issues"
    )
    view.enterAddressing(preview)

    XCTAssertTrue(view.isAddressingForTesting)
    XCTAssertEqual(view.addressedSessionIDForTesting, preview.id)
    XCTAssertTrue(view.isPreviewCardVisibleForTesting)
    XCTAssertFalse(view.isResultsExpandedForTesting)
    XCTAssertTrue(view.previewBodyForTesting.contains("Found 3 issues"))
  }

  func testDownArrowWalksADraftOfSeveralLinesBeforeOpeningTheList() {
    let view = makeScreenSizedView()
    view.setSessions([.row("claude", .claude)], activeSessionID: nil)
    view.setChatDraft(PromptDraft("first line\nsecond line\nthird line"))
    view.field.setSelectedRange(NSRange(location: 2, length: 0))

    XCTAssertFalse(view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:))))
    XCTAssertFalse(view.isResultsExpandedForTesting)

    view.field.setSelectedRange(NSRange(location: (view.field.string as NSString).length, length: 0))
    XCTAssertTrue(view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:))))
    XCTAssertTrue(view.isResultsExpandedForTesting)
  }

  func testDownArrowDoesNotOpenTheSwitcherUnderTheCard() {
    let view = makeScreenSizedView()
    view.setSessions([.row("claude", .claude)], activeSessionID: nil)
    view.enterAddressing(
      BolttyAISessionPreview(
        id: UUID(),
        title: "fix login",
        agent: .claude,
        state: .blocked,
        body: "Found 3 issues"
      )
    )

    XCTAssertFalse(
      view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    )
    XCTAssertFalse(view.isResultsExpandedForTesting)
    XCTAssertTrue(view.isAddressingForTesting)
  }

  func testUpArrowInAChatWalksThatChatsEarlierRequests() {
    let view = makeScreenSizedView()
    view.setSessions([.row("claude", .claude)], activeSessionID: nil)
    view.earlierRequests = { ["from another chat"] }
    func message(_ id: String, _ role: ConversationMessage.Role, _ text: String) -> ConversationMessage {
      ConversationMessage(
        id: id, role: role, createdAt: Date(),
        parts: [.text(TextPart(id: "text-\(id)", kind: .text, text: text))])
    }
    view.enterAddressing(BolttyAISessionPreview(
      id: UUID(), title: "fix login", agent: .claude, state: .finished, body: "Done.",
      messages: [
        message("q1", .user, "fix the login"), message("a1", .agent, "Fixed."),
        message("q2", .user, "and the tests"), message("a2", .agent, "Done."),
      ]))
    func key(_ selector: Selector) -> Bool { view.textView(view.field, doCommandBy: selector) }

    XCTAssertTrue(key(#selector(NSResponder.moveUp(_:))))
    XCTAssertEqual(view.field.string, "and the tests")
    XCTAssertEqual(view.field.selectedRange(), NSRange(location: 0, length: 13), "selected, as Spotlight shows it")
    XCTAssertTrue(view.field.showsSoftSelection, "on a faint ground, not the system's selection colour")
    XCTAssertFalse(view.field.softSelectionFramesForTesting.isEmpty)
    XCTAssertTrue(key(#selector(NSResponder.moveUp(_:))))
    XCTAssertEqual(view.field.string, "fix the login")
    XCTAssertTrue(key(#selector(NSResponder.moveUp(_:))))
    XCTAssertEqual(view.field.string, "fix the login", "the oldest holds")
    XCTAssertTrue(key(#selector(NSResponder.moveDown(_:))))
    XCTAssertEqual(view.field.string, "and the tests")
    XCTAssertTrue(key(#selector(NSResponder.moveDown(_:))))
    XCTAssertEqual(view.field.string, "", "past the newest the field is as it was")
    XCTAssertFalse(view.isRecallingForTesting)
    XCTAssertFalse(view.field.showsSoftSelection)
    XCTAssertTrue(view.field.softSelectionFramesForTesting.isEmpty)
    XCTAssertTrue(view.isAddressingForTesting)
    XCTAssertFalse(view.isResultsExpandedForTesting)
  }

  func testAQuoteMarksEveryLineForTheAgent() {
    XCTAssertEqual(PromptExpansion.quoting("First line\n\nSecond line\n"), "> First line\n>\n> Second line")
  }

  func testUpArrowOnTheFirstScreenWalksWhatWasAskedThereAndDownGivesTheListBack() {
    let view = makeView()
    view.setSessions([.row("claude", .claude)], activeSessionID: nil)
    view.earlierRequests = { ["newest", "older"] }
    func key(_ selector: Selector) -> Bool { view.textView(view.field, doCommandBy: selector) }

    XCTAssertTrue(key(#selector(NSResponder.moveUp(_:))))
    XCTAssertEqual(view.field.string, "newest")
    XCTAssertTrue(key(#selector(NSResponder.moveUp(_:))))
    XCTAssertEqual(view.field.string, "older")
    XCTAssertTrue(key(#selector(NSResponder.moveDown(_:))))
    XCTAssertTrue(key(#selector(NSResponder.moveDown(_:))))
    XCTAssertEqual(view.field.string, "")
    XCTAssertFalse(view.isResultsExpandedForTesting)

    XCTAssertTrue(key(#selector(NSResponder.moveDown(_:))))
    XCTAssertTrue(view.isResultsExpandedForTesting, "the walk over, ↓ opens the list")
  }

  func testEscapeLetsARecalledRequestGoAndTypingKeepsIt() {
    let view = makeView()
    view.earlierRequests = { ["summarize my notes"] }
    func key(_ selector: Selector) -> Bool { view.textView(view.field, doCommandBy: selector) }

    XCTAssertTrue(key(#selector(NSResponder.moveUp(_:))))
    XCTAssertTrue(key(#selector(NSResponder.cancelOperation(_:))))
    XCTAssertEqual(view.field.string, "", "Escape takes the recalled words away, not the panel")

    XCTAssertTrue(key(#selector(NSResponder.moveUp(_:))))
    view.field.setSelectedRange(NSRange(location: view.field.string.utf16.count, length: 0))
    XCTAssertFalse(view.field.showsSoftSelection, "the ground goes with the selection")
    view.field.insertPlainText(" from today")
    XCTAssertFalse(view.isRecallingForTesting)
    view.letRecallGo()
    XCTAssertEqual(view.field.string, "summarize my notes from today", "edited, it is the person's own draft")
  }

  func testUpArrowRecallsNothingOverTypedWords() {
    let view = makeView()
    view.earlierRequests = { ["earlier"] }
    view.field.insertPlainText("new words")

    XCTAssertFalse(view.textView(view.field, doCommandBy: #selector(NSResponder.moveUp(_:))))
    XCTAssertEqual(view.field.string, "new words")
    view.field.selectAll(nil)
    XCTAssertFalse(view.field.showsSoftSelection, "the person's own selection keeps the system's colour")
  }

  func testASlashInAReplyStaysAReply() {
    let view = makeScreenSizedView()
    let id = UUID()
    view.setSessions([.row("claude", .claude)], activeSessionID: nil)
    view.enterAddressing(
      BolttyAISessionPreview(
        id: id,
        title: "fix login",
        agent: .claude,
        state: .blocked,
        body: "Found 3 issues"
      )
    )

    view.field.setDraft(PromptDraft("/tmp/build.log is the one"))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: view.field))

    XCTAssertEqual(view.mode, .prompt)
    XCTAssertFalse(view.fieldIsQuery)
    XCTAssertTrue(view.isAddressingForTesting)
    XCTAssertEqual(view.addressedSessionIDForTesting, id)
  }

  func testEnterOnTheCardSubmitsTheReply() {
    let view = makeScreenSizedView()
    var submitted: PromptDraft?
    view.onSubmit = { submitted = $0 }
    view.enterAddressing(
      BolttyAISessionPreview(
        id: UUID(),
        title: "fix login",
        agent: .claude,
        state: .blocked,
        body: "Found 3 issues"
      )
    )

    view.field.setDraft(PromptDraft("Fix only the first issue."))
    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.insertNewline(_:)))
    )
    XCTAssertEqual(submitted?.typedText, "Fix only the first issue.")
  }

  func testTabIsInertAndShiftTabWalksPermissionModesOnTheCard() {
    let view = makeScreenSizedView(targets: [.claude, .codex])
    var permissionSteps = 0
    view.onCyclePermissionMode = { permissionSteps += 1 }
    view.enterAddressing(
      BolttyAISessionPreview(
        id: UUID(),
        title: "fix login",
        agent: .claude,
        state: .blocked,
        body: "Found 3 issues"
      )
    )

    XCTAssertFalse(view.textView(view.field, doCommandBy: #selector(NSResponder.insertTab(_:))))
    XCTAssertTrue(view.textView(view.field, doCommandBy: #selector(NSResponder.insertBacktab(_:))))
    XCTAssertEqual(permissionSteps, 1)
    XCTAssertEqual(view.agentForNewPrompt, .claude, "the agent did not move")
    XCTAssertTrue(view.isAddressingForTesting)
  }

  func testTheShellMorphLandsWithItsContent() {
    let view = makeView()
    var frames: [CGRect] = []
    let motion = PaletteSurfaceMotion { frames.append($0) }
    let pill = CGRect(x: 200, y: 400, width: 520, height: 75)
    let chat = CGRect(x: 200, y: 150, width: 520, height: 475)
    motion.move(to: pill, in: view, animated: false)
    motion.move(to: chat, in: view, animated: true)
    func travelled() -> CGFloat {
      (frames.last!.height - pill.height) / (chat.height - pill.height)
    }

    for _ in 0..<12 { motion.advance(by: 1.0 / 120) }  // 0.1s
    XCTAssertLessThan(travelled(), 0.9, "a morph this size is followed, not cut to")
    for _ in 0..<18 { motion.advance(by: 1.0 / 120) }  // 0.25s
    XCTAssertGreaterThan(travelled(), 0.95, "the shell has landed by the time its content has")
    motion.settle()
  }

  func testEscapeReturnsToTheChosenRowThenToPrompt() {
    let view = makeView()
    let rows: [BolttyAISessionItem] = [.row("First"), .row("Second")]
    view.setSessions(rows, activeSessionID: nil)
    view.openSwitcher()
    view.enterAddressing(.init(id: rows[1].id, title: "Second", agent: .opencode,
                              state: .finished, body: "Saved reply"))
    _ = view.textView(view.field, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
    XCTAssertTrue(view.isResultsExpandedForTesting)
    XCTAssertEqual(view.selectedResultIndexForTesting, 1)
    XCTAssertFalse(view.isAddressingForTesting)
    _ = view.textView(view.field, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
    XCTAssertFalse(view.isResultsExpandedForTesting)
    XCTAssertEqual(view.mode, .prompt)
  }

  func testEscapeLeavesAddressingAtTheInitialPrompt() {
    let view = makeView()
    view.setSessions([.row("session")], activeSessionID: nil)
    var cancelled = false
    view.onCancel = { cancelled = true }

    view.enterAddressing(
      BolttyAISessionPreview(
        id: UUID(),
        title: "fix login",
        agent: .claude,
        state: .running,
        body: "working"
      )
    )
    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
    )
    XCTAssertFalse(view.isAddressingForTesting)
    XCTAssertFalse(view.isResultsExpandedForTesting)
    XCTAssertFalse(cancelled)
  }

  func testEscapeCollapsesSessionSwitcherBeforeDismissingPalette() {
    let view = makeView()
    view.setSessions([.row("session")], activeSessionID: nil)
    var cancelled = false
    view.onCancel = { cancelled = true }

    _ = view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    XCTAssertTrue(view.isResultsExpandedForTesting)

    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
    )
    XCTAssertFalse(view.isResultsExpandedForTesting)
    XCTAssertFalse(cancelled)

    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
    )
    XCTAssertTrue(cancelled)
  }

  func testATypedPromptIsFollowedByTheKeysThatActOnIt() {
    let view = makeView(targets: [.opencode, .claude])
    view.layoutSubtreeIfNeeded()
    XCTAssertEqual(view.trailingHintForTesting, [], "an empty field keeps its placeholder")

    view.field.insertPlainText("fix the tests")
    XCTAssertEqual(view.trailingHintForTesting, ["Ask OpenCode ↵"])
    XCTAssertNotNil(view.field.trailingHintFrame, "a short prompt leaves it room")

    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.insertBacktab(_:)))
    )
    XCTAssertEqual(view.trailingHintForTesting, ["Ask Claude ↵"])

    var leftOut = false
    for _ in 0..<200 where !leftOut {
      view.field.insertPlainText("w")
      leftOut = view.field.trailingHintFrame == nil
    }
    XCTAssertTrue(leftOut, "no room on the line: left out, not wrapped")
  }

  func testTheKeysWaitForTheTypingToRestAndLeaveAtTheNextKeystroke() {
    let view = hostOffscreen(makeScreenSizedView())
    view.setAgentChoices([.claude, .codex], planned: .claude)
    view.field.insertPlainText("fix")
    view.layoutSubtreeIfNeeded()
    XCTAssertFalse(view.field.isTrailingHintShown, "not while the sentence is being written")
    XCTAssertTrue(view.field.isTrailingHintPendingForTesting)
    XCTAssertEqual(view.field.trailingHintDelay, 1)

    view.field.restTrailingHintForTesting()
    XCTAssertTrue(view.field.isTrailingHintShown)

    view.field.insertPlainText(" the tests")
    XCTAssertFalse(view.field.isTrailingHintShown, "a keystroke takes them away at once")
    XCTAssertEqual(view.field.trailingHintViewForTesting.alphaValue, 0)
    XCTAssertTrue(view.field.isTrailingHintPendingForTesting, "and the rest starts over")
  }

  func testWithOneAgentTheHintNamesOnlyReturn() {
    let view = makeView(targets: [.codex])
    view.field.insertPlainText("hi")
    XCTAssertEqual(view.trailingHintForTesting, ["Ask Codex ↵"])
  }

  func testARunningChatSaysReturnQueuesAndCommandPeriodStops() {
    let view = makeView()
    let messages = [
      ConversationMessage(id: "u", role: .user, createdAt: Date(),
                          parts: [.text(TextPart(id: "ut", kind: .text, text: "Rename"))]),
      ConversationMessage(id: "a", role: .agent, createdAt: Date(),
                          parts: [.text(TextPart(id: "at", kind: .text, text: "On it.\n\n"))]),
    ]
    var running = BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .codex, state: .running, body: "", messages: messages)
    running.canStop = true
    view.enterAddressing(running)
    view.field.insertPlainText("and the docs")
    XCTAssertEqual(view.trailingHintForTesting, ["Queue ↵"], "one hint: Return's")

    view.updateAddressing(.init(
      id: running.id, title: "Chat", agent: .codex, state: .finished, body: "Done", messages: messages))
    XCTAssertEqual(view.trailingHintForTesting, [], "an idle chat's Send button says it already")
  }

  func testCommandReturnAddsToTheRunningTurnAndTheHintSaysSo() throws {
    let view = makeView()
    var steered: [String] = []
    view.onSubmitSteering = { steered.append($0.typedText) }
    let commandReturn = try XCTUnwrap(NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
      windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
      isARepeat: false, keyCode: 0x24  // kVK_Return
    ))
    view.enterAddressing(.init(id: UUID(), title: "Chat", agent: .codex, state: .finished, body: "done"))
    view.field.insertPlainText("and the docs")
    XCTAssertFalse(view.field.performKeyEquivalent(with: commandReturn), "nothing running: declined")

    var running = BolttyAISessionPreview(id: UUID(), title: "Chat", agent: .codex, state: .running, body: "")
    running.canStop = true
    running.canSteer = true
    view.enterAddressing(running)
    if view.field.draft.typedText.isEmpty { view.field.insertPlainText("and the docs") }
    XCTAssertEqual(view.trailingHintForTesting, ["Queue ↵"], "⌘↵ works unhinted")
    XCTAssertTrue(view.field.performKeyEquivalent(with: commandReturn))
    XCTAssertEqual(steered, ["and the docs"])

  }

  func testClosingTheSwitcherNeverResizesThePanelWhileTheCardIsStillVisible() {
    let view = makeView()
    view.setSessions([.row("one")], activeSessionID: nil)
    view.expandResultsForTesting()
    view.layoutSubtreeIfNeeded()
    let expandedHeight = view.fittingSize.height

    var shrankUnderAVisibleCard = false
    view.onContentSizeChange = { [weak view] in
      guard let view, view.isResultsCardVisibleForTesting else { return }
      view.layoutSubtreeIfNeeded()
      if view.fittingSize.height < expandedHeight - 0.5 {
        shrankUnderAVisibleCard = true
      }
    }

    _ = view.textView(view.field, doCommandBy: #selector(NSResponder.cancelOperation(_:)))

    let settled = expectation(description: "collapse settles")
    DispatchQueue.main.asyncAfter(
      deadline: .now() + Motion.standard + 0.2
    ) {
      settled.fulfill()
    }
    wait(for: [settled], timeout: 2)

    XCTAssertFalse(shrankUnderAVisibleCard)
    XCTAssertFalse(view.isResultsCardVisibleForTesting)
    view.layoutSubtreeIfNeeded()
    XCTAssertLessThan(view.fittingSize.height, expandedHeight)
  }

  func testExpandingPublishesTheTallerFittingSizeBeforeTheCardIsVisible() {
    let view = makeView()
    view.setSessions([.row("me@m1:~")], activeSessionID: nil)
    let collapsed = view.fittingSize.height
    var heightWhenNotified: CGFloat = 0
    var cardVisibleWhenNotified = false
    view.onContentSizeChange = { [weak view] in
      heightWhenNotified = view?.fittingSize.height ?? 0
      cardVisibleWhenNotified = view?.isResultsCardVisibleForTesting ?? false
    }

    view.expandResultsForTesting()

    XCTAssertGreaterThan(heightWhenNotified, collapsed + 40)
    XCTAssertFalse(
      cardVisibleWhenNotified,
      "growing the clip rect must happen before the card can paint into it"
    )
  }

  func testTheCloseControlLeavesTheChat() {
    let view = makeScreenSizedView()
    view.enterAddressing(.init(id: UUID(), title: "Chat", agent: .codex,
                               state: .finished, body: "Answer."))
    view.layoutSubtreeIfNeeded()
    XCTAssertTrue(view.previewCardForTesting.isCloseVisibleForTesting)

    view.previewCardForTesting.onClose?()

    XCTAssertNil(view.addressedPreviewForTesting)
  }

  func testStoppingDictationKeepsWhatWasAlreadyTyped() {
    let view = makeView()
    view.field.setDraft(PromptDraft("fix the "))

    view.setVoiceListening(true)
    view.applyVoiceTranscript("login bug")
    XCTAssertEqual(view.field.string, "fix the login bug")

    view.setVoiceListening(false)
    XCTAssertEqual(view.field.string, "fix the login bug")

    view.applyVoiceTranscript("login bug in auth")
    XCTAssertEqual(view.field.string, "fix the login bug in auth")
  }

  func testAnEmptyFinalTranscriptDoesNotClearTheTypedPrompt() {
    let view = makeView()
    view.field.setDraft(PromptDraft("ship it"))
    view.setVoiceListening(true)
    view.setVoiceListening(false)

    view.applyVoiceTranscript("")

    XCTAssertEqual(view.field.string, "ship it")
  }

  func testCancellingDictationKeepsWhatWasTypedBeforeIt() {
    let view = makeView()
    view.field.setDraft(PromptDraft("fix the "))

    view.setVoiceListening(true)
    view.applyVoiceTranscript("login bug in auth")
    XCTAssertEqual(view.field.string, "fix the login bug in auth")

    view.discardVoiceTranscript()

    XCTAssertEqual(view.field.string, "fix the ")
  }

  func testAnExistingDraftStillCollapsesToTheCapsule() {
    let view = hostOffscreen(makeView(targets: [.claude]))
    view.prepareForPresentation()
    view.field.setDraft(PromptDraft("already typed"))
    view.setVoiceListening(true)
    view.layoutSubtreeIfNeeded()

    XCTAssertTrue(view.isCompactListeningForTesting)
    XCTAssertTrue(view.voiceGlowForTesting.isListeningForTesting, "the light still lights")

    view.setVoiceListening(false)
    view.layoutSubtreeIfNeeded()
    XCTAssertFalse(view.isCompactListeningForTesting)
    XCTAssertEqual(view.field.string, "already typed")
  }

  private static let wrappedDraft =
    "Так у мене є програма орка слайсер і я хочу щоб ти зробив декілька профайлів для пла і для петг"

  private func makePanel(showing view: AgentPaletteView) -> KeyablePanel {
    let panel = KeyablePanel(
      contentRect: CGRect(x: 0, y: 0, width: 1440, height: 900),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.contentView = view
    panel.makeKeyAndOrderFront(nil)
    view.layoutForPresentation()
    XCTAssertTrue(view.focusField())
    return panel
  }

  private func assertCaretStandsInTheWords(
    _ view: AgentPaletteView, _ label: String, file: StaticString = #filePath, line: UInt = #line
  ) throws {
    let field = view.field
    let caret = field.caretViewForTesting
    let bar = try XCTUnwrap(field.caretBarRect, label, file: file, line: line)
    XCTAssertTrue(field.isCaretShown && !caret.isHidden, label, file: file, line: line)
    XCTAssertNotNil(caret.superview, label, file: file, line: line)
    let drawn = caret.convert(caret.bounds, to: view)
    let words = field.convert(bar, to: view)
    XCTAssertEqual(drawn.midX, words.midX, accuracy: 1, label, file: file, line: line)
    XCTAssertEqual(drawn.midY, words.midY, accuracy: 1, label, file: file, line: line)
  }

  private func settle(_ view: AgentPaletteView, _ seconds: TimeInterval = 0.8) {
    RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    view.window?.displayIfNeeded()
  }

  func testTheCaretStandsInTheWordsOnEveryWayThereIs() throws {
    let view = makeScreenSizedView()
    view.setWorkingDirectory(.forNewPrompt(
      path: "/Users/someone/Downloads"))
    let panel = makePanel(showing: view)
    defer { panel.orderOut(nil) }
    let field = view.field
    func check(_ label: String, atEnd: Bool = true) throws {
      try assertCaretStandsInTheWords(view, label + ", at once")
      settle(view, 0.6)
      try assertCaretStandsInTheWords(view, label)
      if atEnd { XCTAssertEqual(field.selectedRange().location, field.string.utf16.count, label) }
    }

    for word in Self.wrappedDraft.split(separator: " ") {
      field.insertText(String(word) + " ", replacementRange: field.selectedRange())
    }
    try check("typed past one line")

    field.insertPlainText(String(repeating: "ще декілька слів ", count: 40))
    try check("pasted past five lines")

    view.setChatDraft(PromptDraft(Self.wrappedDraft))
    try check("a draft put back")

    let card = PromptAttachment.file(URL(fileURLWithPath: "/tmp/notes.txt"))
    field.insertAttachments([card])
    try check("a card added")
    field.setSelectedRange(NSRange(location: 0, length: 0))
    let undo = try XCTUnwrap(field.undoManager)
    while undo.groupingLevel > 0 { undo.endUndoGrouping() }
    undo.beginUndoGrouping()
    XCTAssertTrue(field.removeLastAttachmentFromFieldStart())
    undo.endUndoGrouping()
    try check("Backspace took the card", atEnd: false)
    undo.undo()
    try check("undo brought it back", atEnd: false)
    XCTAssertEqual(field.attachments, [card])
    field.setSelectedRange(NSRange(location: 5, length: 0))
    _ = view.focusField()
    XCTAssertEqual(field.selectedRange().location, 5, "left where the person put it")
    try check("in the middle", atEnd: false)

    let held = view.currentDraft
    view.setChatDraft(PromptDraft())
    settle(view, 0.2)
    view.setChatDraft(held)
    try check("out for a region and back")
    view.setChatDraft(PromptDraft(Self.wrappedDraft))

    view.showError("Not ready")
    _ = view.focusField()
    try check("a refusal keeps the words")

    view.enterAddressing(.init(id: UUID(), title: "Chat", agent: .opencode, state: .finished, body: "Done"))
    try check("into a chat")
    view.setChatDraft(PromptDraft(Self.wrappedDraft + " " + Self.wrappedDraft))
    try check("a long reply")
    view.setVoiceListening(true)
    view.applyVoiceTranscript(" і ще трохи слів")
    view.setVoiceListening(false)
    try check("dictated in a chat")

    view.leaveAddressing(animated: true)
    try check("back on the first screen")

    view.setChatDraft(PromptDraft(Self.wrappedDraft))
    view.setVoiceListening(true)
    view.applyVoiceTranscript(" і ще трохи слів")
    settle(view, 0.3)
    view.setVoiceListening(false)
    try check("dictated on the first screen")

    view.openSwitcher()
    settle(view, 0.4)
    view.closeSwitcher()
    try check("back from the list")
  }

  func testUndoAfterADraftIsPutBackDoesNotReachTheWordsBeforeIt() {
    let view = makeScreenSizedView()
    let panel = makePanel(showing: view)
    defer { panel.orderOut(nil) }
    view.field.insertPlainText(String(repeating: "many words ", count: 20))
    view.setChatDraft(PromptDraft("short"))
    XCTAssertEqual(view.field.undoManager?.canUndo, false)
    view.field.insertPlainText(" typed again and again")
    view.setVoiceListening(true)
    view.applyVoiceTranscript(" spoken")
    XCTAssertEqual(view.field.undoManager?.canUndo, false)
  }

  func testTheSteadyStatePanelNeverNamesTheAgent() throws {
    let view = makeView()
    let id = UUID()
    let answered = ConversationMessage(
      id: "a", role: .agent, createdAt: Date(), completedAt: Date(),
      parts: [.text(TextPart(id: "at", kind: .text, text: "Готово."))]
    )
    let preview = BolttyAISessionPreview(
      id: id, title: "Optimize this video", agent: .opencode, state: .running,
      body: "Готово.", messages: [answered], canStop: true, stopIsAbrupt: true
    )
    view.enterAddressing(preview)
    view.layoutSubtreeIfNeeded()

    let forbidden = AgentId.adapterCases.flatMap { [$0.displayName, $0.shortDisplayName] }
    for text in [view.promptPlaceholderForTesting, view.stopTooltipForTesting ?? ""] {
      for name in forbidden {
        XCTAssertFalse(text.contains(name), "\"\(text)\" names \(name)")
      }
    }
    XCTAssertEqual(view.promptPlaceholderForTesting, AgentPaletteView.chatComposerPlaceholder)
    XCTAssertTrue(view.stopTooltipForTesting?.localizedCaseInsensitiveContains("this turn is lost") == true)
  }

  func testALeadingSlashIsJustText() {
    let view = makeView()
    view.setSessions([.row("research", .claude)], activeSessionID: nil)
    var submitted: PromptDraft?
    view.onSubmit = { submitted = $0 }
    view.field.setDraft(PromptDraft("/research the tests"))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: view.field))

    XCTAssertEqual(view.mode, .prompt)
    XCTAssertFalse(view.isResultsExpandedForTesting)
    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.insertNewline(_:))))
    XCTAssertEqual(submitted?.typedText, "/research the tests")
  }

  func testPlainTextStaysAPromptAndEnterLaunches() {
    let view = makeView()
    view.setSessions([.row("claude", .claude)], activeSessionID: nil)
    var submitted: PromptDraft?
    view.onSubmit = { submitted = $0 }

    view.field.setDraft(PromptDraft("fix the login bug"))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: view.field))
    XCTAssertEqual(view.mode, .prompt)

    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.insertNewline(_:)))
    )
    XCTAssertEqual(submitted?.typedText, "fix the login bug")
  }

  func testShiftEnterInsertsANewlineInsteadOfSubmitting() {
    let view = makeView()
    var submitted = false
    view.onSubmit = { _ in submitted = true }
    view.field.setDraft(PromptDraft("first line"))
    view.field.setSelectedRange(NSRange(location: view.field.string.utf16.count, length: 0))
    view.commandModifierFlagsForTesting = .shift

    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.insertNewline(_:)))
    )
    XCTAssertEqual(view.field.string, "first line\n")
    XCTAssertFalse(submitted)
  }

  func testOptionEnterInsertsANewlineInsteadOfSubmitting() {
    let view = makeView()
    var submitted = false
    view.onSubmit = { _ in submitted = true }
    view.field.setDraft(PromptDraft("first line"))
    view.field.setSelectedRange(NSRange(location: view.field.string.utf16.count, length: 0))
    view.commandModifierFlagsForTesting = .option

    XCTAssertTrue(
      view.textView(
        view.field,
        doCommandBy: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))
      )
    )
    XCTAssertEqual(view.field.string, "first line\n")
    XCTAssertFalse(submitted)
  }

  func testSlashInsideAPromptDoesNotTriggerSearch() {
    let view = makeView()
    view.field.setDraft(PromptDraft("look at /Users/me/project"))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: view.field))

    XCTAssertEqual(view.mode, .prompt)
  }

  func testBackspacingPastTheLastCharacterOfASearchLeavesIt() {
    let view = makeView()
    view.setSessions([.row("claude", .claude)], activeSessionID: nil)
    view.openSwitcher()
    view.field.setDraft(PromptDraft("h"))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: view.field))
    XCTAssertEqual(view.mode, .search)

    view.field.setDraft(PromptDraft())
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: view.field))
    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.deleteBackward(_:)))
    )

    XCTAssertEqual(view.mode, .prompt)
    XCTAssertFalse(view.isResultsExpandedForTesting)
  }

  func testDownArrowOpensTheSwitcherWithoutTypingAnything() {
    let view = makeView()
    view.setSessions([.row("claude", .claude)], activeSessionID: nil)

    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    )
    XCTAssertEqual(view.mode, .picking)
    XCTAssertFalse(view.fieldIsQuery)
    XCTAssertTrue(view.isResultsExpandedForTesting)
    XCTAssertEqual(view.field.string, "")
  }

  func testUpArrowFromTheTopRowReturnsToThePromptAndCanReopen() {
    let view = makeView()
    view.setSessions([.row("claude", .claude)], activeSessionID: nil)

    _ = view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    XCTAssertEqual(view.selectedResultIndexForTesting, 0)

    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.moveUp(_:)))
    )
    XCTAssertEqual(view.mode, .prompt)
    XCTAssertFalse(view.isResultsExpandedForTesting)

    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    )
    XCTAssertEqual(view.mode, .picking)
    XCTAssertTrue(view.isResultsExpandedForTesting)
  }

  func testTheNoAgentsCardOffersAWayIntoSettings() throws {
    let view = makeView(targets: [])
    var openedSettings = 0
    view.onOpenSettings = { openedSettings += 1 }
    view.setInstallHints(AgentId.discoverableCases)
    view.revealInstallHintsIfNeeded()
    view.layoutSubtreeIfNeeded()

    let card = try XCTUnwrap(
      view.resultsStackForTesting.arrangedSubviews
        .compactMap { $0 as? BolttyAINoAgentsView }
        .first,
      "the no-agents card is what the palette shows when nothing can be driven"
    )
    XCTAssertEqual(card.buttonTitleForTesting, "Open Settings")

    card.pressOpenSettingsForTesting()
    XCTAssertEqual(openedSettings, 1)
  }

  func testUpArrowOutOfSearchKeepsATypedQueryAsPromptText() {
    let view = makeView()
    view.setSessions([.row("claude", .claude)], activeSessionID: nil)

    view.openSwitcher()
    view.field.setDraft(PromptDraft("zsh"))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: view.field))
    XCTAssertEqual(view.mode, .search)

    _ = view.textView(view.field, doCommandBy: #selector(NSResponder.moveUp(_:)))

    XCTAssertEqual(view.mode, .prompt)
    XCTAssertEqual(view.field.string, "zsh")
  }

  func testTypingInThePickerKeepsAndNarrowsTheOpenList() {
    let view = makeView()
    let shell = BolttyAISessionItem.row("fix the login bug", .codex)
    let agent = BolttyAISessionItem.row("write release notes", .claude)
    view.setSessions([shell, agent], activeSessionID: nil)
    _ = view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))

    view.field.setDraft(PromptDraft("login"))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: view.field))

    XCTAssertEqual(view.mode, .search)
    XCTAssertTrue(view.fieldIsQuery)
    XCTAssertTrue(view.isResultsExpandedForTesting)
    XCTAssertEqual(view.resultItemsForTesting.map(\.id), [shell.id])
    XCTAssertEqual(view.field.string, "login")
  }

  func testEnterOnAnEmptySearchSendsTheQueryAsANewPrompt() {
    let view = makeView()
    view.setSessions([.row("write release notes", .claude)], activeSessionID: nil)
    var submitted: PromptDraft?
    view.onSubmit = { submitted = $0 }

    view.openSwitcher()
    view.field.setDraft(PromptDraft("fix login"))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: view.field))

    XCTAssertEqual(view.mode, .search)
    XCTAssertTrue(view.resultItemsForTesting.isEmpty)
    XCTAssertEqual(view.emptyResultsTitleForTesting, "Send as new prompt")
    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.insertNewline(_:)))
    )
    XCTAssertEqual(submitted?.typedText, "fix login")
  }

  func testEnterWithAnEmptyPickerStillLaunches() {
    let view = makeView()
    view.setSessions([], activeSessionID: nil)
    var submitted: PromptDraft?
    view.onSubmit = { submitted = $0 }

    _ = view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    view.field.setDraft(PromptDraft("fix the login bug"))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: view.field))

    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.insertNewline(_:)))
    )
    XCTAssertEqual(submitted?.typedText, "fix the login bug")
  }

  func testBackspacingAnEmptyPickerClosesTheSwitcher() {
    let view = makeView()
    view.setSessions([.row("claude", .claude)], activeSessionID: nil)
    _ = view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))

    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.deleteBackward(_:)))
    )
    XCTAssertEqual(view.mode, .prompt)
    XCTAssertFalse(view.isResultsExpandedForTesting)
  }

  func testTabWalksTheFolderThenTheMicrophoneThenTheText() {
    let view = makeView(targets: [.claude, .codex])
    view.setWorkingDirectory(.forNewPrompt(path: "/tmp/repo"))
    view.field.insertPlainText("hi")
    let tab = #selector(NSResponder.insertTab(_:))
    let folder = view.workingDirectoryChipForTesting
    let mic = view.micButtonForTesting

    XCTAssertFalse(folder.isKeyboardTarget)
    XCTAssertFalse(mic.isKeyboardTarget)
    XCTAssertFalse(view.field.suppressesCaret)

    XCTAssertTrue(view.textView(view.field, doCommandBy: tab))
    XCTAssertEqual(view.agentForNewPrompt, .claude, "Tab does not change the agent")
    XCTAssertTrue(folder.isKeyboardTarget)
    XCTAssertEqual(folder.contentTintColor, ComposerControlGroup.hoverInk)
    XCTAssertFalse(mic.isKeyboardTarget)
    XCTAssertTrue(view.field.suppressesCaret)
    XCTAssertEqual(view.field.string, "hi")

    XCTAssertTrue(view.textView(view.field, doCommandBy: tab))
    XCTAssertTrue(mic.isKeyboardTarget)
    XCTAssertFalse(folder.isKeyboardTarget)
    XCTAssertEqual(mic.contentTintColor, ComposerControlGroup.hoverInk)
    XCTAssertEqual(folder.contentTintColor, ComposerControlGroup.restingInk)
    XCTAssertEqual(view.field.string, "hi")

    XCTAssertTrue(view.textView(view.field, doCommandBy: tab))
    XCTAssertFalse(folder.isKeyboardTarget)
    XCTAssertFalse(mic.isKeyboardTarget)
    XCTAssertFalse(view.field.suppressesCaret)
    XCTAssertEqual(mic.contentTintColor, ComposerControlGroup.restingInk)
    XCTAssertEqual(view.field.string, "hi")
  }

  func testShiftTabChangesTheAgentAndLeavesTheIconWhereItIs() {
    let view = makeView(targets: [.claude, .codex, .grok])
    view.setWorkingDirectory(.forNewPrompt(path: "/tmp/repo"))
    view.field.insertPlainText("hi")
    XCTAssertTrue(view.textView(view.field, doCommandBy: #selector(NSResponder.insertTab(_:))))
    XCTAssertTrue(view.workingDirectoryChipForTesting.isKeyboardTarget)

    XCTAssertTrue(view.textView(view.field, doCommandBy: #selector(NSResponder.insertBacktab(_:))))
    XCTAssertEqual(view.agentForNewPrompt, .codex)
    XCTAssertTrue(view.workingDirectoryChipForTesting.isKeyboardTarget)
    XCTAssertTrue(view.field.suppressesCaret)
    XCTAssertEqual(view.field.string, "hi")
  }

  func testSpacePressesTheChosenIconAndALetterReturnsToTheText() {
    let view = makeView(targets: [.claude])
    view.setWorkingDirectory(.forNewPrompt(path: "/tmp/repo"))
    var menus = 0
    var dictated = 0
    view.onWorkingDirectoryMenu = { menus += 1 }
    view.onVoiceToggle = { dictated += 1 }
    let tab = #selector(NSResponder.insertTab(_:))

    XCTAssertTrue(view.textView(view.field, doCommandBy: tab))
    XCTAssertFalse(
      view.textView(view.field, shouldChangeTextIn: view.field.selectedRange(), replacementString: " ")
    )
    XCTAssertEqual(menus, 1)
    XCTAssertEqual(view.field.string, "")
    XCTAssertTrue(view.workingDirectoryChipForTesting.isKeyboardTarget)

    XCTAssertTrue(view.textView(view.field, doCommandBy: tab))
    XCTAssertTrue(view.micButtonForTesting.isKeyboardTarget)
    XCTAssertFalse(
      view.textView(view.field, shouldChangeTextIn: view.field.selectedRange(), replacementString: " ")
    )
    XCTAssertEqual(dictated, 1)
    XCTAssertEqual(view.field.string, "")

    view.field.insertPlainText("a")
    XCTAssertEqual(view.field.string, "a")
    XCTAssertFalse(view.micButtonForTesting.isKeyboardTarget)
    XCTAssertFalse(view.field.suppressesCaret)
  }

  func testReturnStillSendsWhileAnIconIsChosen() {
    let view = makeView(targets: [.claude])
    view.setWorkingDirectory(.forNewPrompt(path: "/tmp/repo"))
    var submitted: PromptDraft?
    view.onSubmit = { submitted = $0 }
    view.field.setDraft(PromptDraft("review this"))
    XCTAssertTrue(view.textView(view.field, doCommandBy: #selector(NSResponder.insertTab(_:))))
    XCTAssertTrue(view.workingDirectoryChipForTesting.isKeyboardTarget)

    XCTAssertTrue(view.textView(view.field, doCommandBy: #selector(NSTextView.insertNewline(_:))))
    XCTAssertEqual(submitted?.typedText, "review this")
  }

  func testOneAgentConsumesTabAndShiftTab() {
    let view = makeView(targets: [.claude])
    view.field.insertPlainText("hi")

    XCTAssertTrue(view.textView(view.field, doCommandBy: #selector(NSResponder.insertBacktab(_:))))
    XCTAssertEqual(view.agentForNewPrompt, .claude)
    XCTAssertEqual(view.field.string, "hi")

    XCTAssertTrue(view.textView(view.field, doCommandBy: #selector(NSResponder.insertTab(_:))))
    XCTAssertTrue(view.micButtonForTesting.isKeyboardTarget)
    XCTAssertEqual(view.agentForNewPrompt, .claude)
    XCTAssertEqual(view.field.string, "hi")
  }

  func testTabIsInertWhileSearching() {
    let view = makeView(targets: [.claude, .codex])
    view.setSessions([.row("claude", .claude)], activeSessionID: nil)
    view.openSwitcher()

    XCTAssertTrue(view.textView(view.field, doCommandBy: #selector(NSResponder.insertTab(_:))))
    XCTAssertTrue(view.textView(view.field, doCommandBy: #selector(NSResponder.insertBacktab(_:))))
    XCTAssertEqual(view.agentForNewPrompt, .claude)
    XCTAssertEqual(view.field.string, "")
  }

  func testResizingPastALimitGivesALittleAndResistsMore() {
    XCTAssertEqual(AgentPaletteView.resisting(500, 400, 800).value, 500)
    XCTAssertFalse(AgentPaletteView.resisting(500, 400, 800).isPast)
    let near = AgentPaletteView.resisting(820, 400, 800)
    let far = AgentPaletteView.resisting(1200, 400, 800)
    XCTAssertTrue(near.isPast)
    XCTAssertGreaterThan(near.value, 800)
    XCTAssertLessThan(far.value - 800, AgentPaletteMetrics.surfaceResizeGive)
    XCTAssertLessThan(far.value - near.value, 1200 - 820)
    XCTAssertLessThan(AgentPaletteView.resisting(300, 400, 800).value, 400)
  }

  func testThePlaceholderNamesTheAgentThatWouldAnswer() {
    XCTAssertEqual(AgentPaletteView.promptPlaceholder(chosen: .codex, planned: .claude), "Ask Codex CLI")
    XCTAssertEqual(
      AgentPaletteView.promptPlaceholder(chosen: nil, planned: .opencode), "Ask OpenCode")
    XCTAssertEqual(AgentPaletteView.promptPlaceholder(chosen: nil, planned: nil), "Describe a task or ask")
  }

  private func fileCard(_ name: String = "a.mov") -> PromptAttachment {
    PromptAttachment.file(URL(fileURLWithPath: "/tmp/\(name)"))
  }

  func testThePlaceholderStaysBesideACard() {
    let view = makeView()
    view.field.insertAttachments([fileCard()])
    view.layoutSubtreeIfNeeded()

    XCTAssertTrue(view.field.isEmptyPrompt)
    XCTAssertFalse(view.currentDraft.isEffectivelyEmpty)
  }

  func testBackspaceOnTheFirstScreenLeavesTheCards() {
    let view = makeView()
    let card = fileCard()
    view.field.insertAttachments([card])

    XCTAssertFalse(view.textView(view.field, doCommandBy: #selector(NSResponder.deleteBackward(_:))))
    XCTAssertEqual(view.currentDraft.attachments, [card])
  }

  private static func descendants(of view: NSView) -> [NSView] {
    view.subviews.flatMap { [$0] + descendants(of: $0) }
  }

  func testPickingAnAgentPutsItsFaceOnTheMark() {
    let view = makeView(targets: [])
    view.prepareForPresentation()
    view.layoutSubtreeIfNeeded()
    XCTAssertEqual(view.mascotLookForTesting, MascotLook.face(for: nil))

    view.setAgentChoices([.claude], planned: .claude)
    view.prepareForPresentation()
    view.layoutSubtreeIfNeeded()

    XCTAssertEqual(view.mascotPaletteIDForTesting, MascotPalette.face(for: .claude).id)
  }

  func testSearchModeKeepsAFaceInsteadOfAMagnifier() {
    let view = makeScreenSizedView()
    view.openSwitcher()
    view.field.setDraft(PromptDraft("q"))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: view.field))
    view.layoutSubtreeIfNeeded()

    XCTAssertEqual(view.mascotLookForTesting, MascotLook.face(for: view.agentForNewPrompt))
    XCTAssertEqual(view.mascotEmotionForTesting, .focused)
  }

  func testScanningWearsTheThinkingFace() {
    let view = makeView(targets: [])
    view.prepareForPresentation()
    view.setCatalogScanning(true)
    view.layoutSubtreeIfNeeded()

    XCTAssertEqual(view.mascotEmotionForTesting, .thinking)
    XCTAssertEqual(view.mascotLookForTesting, MascotLook.face(for: nil))

    view.setCatalogScanning(false)
    view.layoutSubtreeIfNeeded()
    XCTAssertEqual(
      view.mascotEmotionForTesting,
      .curious,
      "the scan ended with nothing to select, so the face goes back to waiting"
    )
  }

  @discardableResult
  private func hostOffscreen(_ view: AgentPaletteView) -> AgentPaletteView {
    let window = NSWindow(
      contentRect: view.frame,
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = view
    window.setFrame(
      NSRect(x: -20_000, y: -20_000, width: view.frame.width, height: view.frame.height),
      display: false
    )
    window.orderFrontRegardless()
    addTeardownBlock { MainActor.assumeIsolated { window.close() } }
    return view
  }

  private func settlePromptLayout(_ view: AgentPaletteView) {
    view.layoutSubtreeIfNeeded()
    RunLoop.current.run(
      until: Date().addingTimeInterval(0.05)
    )
    view.layoutSubtreeIfNeeded()
  }

  private var rowStamps: [UUID: Date] = [:]

  private func stamp(for id: UUID) -> Date {
    if let existing = rowStamps[id] { return existing }
    let stamp = Date().addingTimeInterval(-60 * TimeInterval(rowStamps.count + 1))
    rowStamps[id] = stamp
    return stamp
  }

  private func sessionRow(
    _ title: String,
    id: UUID,
    state: AgentReportedState?,
    agent: AgentId = .opencode
  ) -> BolttyAISessionItem {
    BolttyAISessionItem(
      id: id,
      title: title,
      subtitle: AgentId.opencode.displayName,
      agent: agent,
      isCurrent: false,
      updatedAt: stamp(for: id),
      state: state
    )
  }

  func testASessionChangingStateReusesTheRowItAlreadyHas() {
    let view = makeView()
    let first = UUID()
    let second = UUID()
    view.setSessions([
      sessionRow("fix login", id: first, state: nil),
      sessionRow("write docs", id: second, state: nil),
    ])
    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    )
    let before = view.resultRowViewsForTesting
    XCTAssertEqual(before.count, 2)

    view.setSessions([
      sessionRow("fix login", id: first, state: .running),
      sessionRow("write docs", id: second, state: nil),
    ])

    let after = view.resultRowViewsForTesting
    XCTAssertEqual(after.count, 2)
    XCTAssertTrue(after[0] === before[0], "the row for a conversation outlives its state")
    XCTAssertTrue(after[1] === before[1])
    XCTAssertEqual(after[0].item.state, .running, "and it draws the newer state")
    XCTAssertEqual(after[0].item.subtitle, AgentId.opencode.displayName)
  }

  func testAConversationLeavingReleasesItsRowAndArrivingBuildsOne() {
    let view = makeView()
    let stays = UUID()
    let leaves = UUID()
    view.setSessions([
      sessionRow("stays", id: stays, state: nil),
      sessionRow("leaves", id: leaves, state: nil),
    ])
    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    )
    let keptRow = view.resultRowViewsForTesting[0]

    let arrives = UUID()
    view.setSessions([
      sessionRow("stays", id: stays, state: nil),
      sessionRow("arrives", id: arrives, state: nil),
    ])

    let rows = view.resultRowViewsForTesting
    XCTAssertEqual(rows.count, 2)
    XCTAssertEqual(rows[0].item.id, arrives)
    XCTAssertTrue(rows[1] === keptRow)
    XCTAssertNotNil(rows[0].superview, "the arriving row is in the card, not just in the array")
  }

  func testAnOpenListHoldsItsOrderAndTheNextOpenTakesTheNewOne() {
    let view = makeView()
    let first = UUID()
    let second = UUID()
    view.setSessions([
      sessionRow("first", id: first, state: nil),
      sessionRow("second", id: second, state: nil),
    ])
    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    )
    let secondRow = view.resultRowViewsForTesting[1]

    view.setSessions([
      sessionRow("second", id: second, state: .running),
      sessionRow("first", id: first, state: nil),
    ])

    let rows = view.resultRowViewsForTesting
    XCTAssertEqual(rows.map(\.item.id), [first, second], "the row the pointer is on does not move")
    XCTAssertTrue(rows[1] === secondRow, "the same row, drawing its new state")
    XCTAssertEqual(rows[1].item.state, .running)

    var confirmed: UUID?
    view.onConfirmSession = { confirmed = $0 }
    rows[1].onActivate?()
    XCTAssertEqual(confirmed, second, "activation follows the conversation, not the slot")

    XCTAssertTrue(view.textView(view.field, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
    XCTAssertFalse(view.isResultsExpandedForTesting)
    view.setSessions([
      sessionRow("second", id: second, state: .running),
      sessionRow("first", id: first, state: nil),
    ])
    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    )
    XCTAssertEqual(view.resultRowViewsForTesting.map(\.item.id), [second, first], "reopened, the true order")
  }

  func testRowsDrawTheTitleAndTheLastMessage() {
    let view = makeView()
    let chat = Conversation(
      providerID: AgentId.claude.rawValue,
      title: "У да привіт",
      workingDirectory: "/tmp"
    )
    let transcripts = [
      chat.id: ConversationTranscript(
        messages: [
          ConversationMessage(
            id: "m1",
            role: .user,
            createdAt: Date(),
            parts: [.text(TextPart(id: "t1", kind: .text, text: "У да привіт"))]
          ),
          ConversationMessage(
            id: "m2",
            role: .agent,
            createdAt: Date(),
            parts: [.text(TextPart(id: "t2", kind: .text, text: "Привіт! Чим допомогти?"))]
          ),
        ],
        interactions: []
      )
    ]
    view.setSessions(
      BolttyAISessionList.items(conversations: [chat], transcripts: transcripts, selectedID: nil),
      activeSessionID: nil,
      transcripts: transcripts
    )
    view.openSwitcher()

    XCTAssertEqual(view.resultItemsForTesting.map(\.title), ["У да привіт"])
    XCTAssertEqual(view.resultItemsForTesting.map(\.subtitle), ["Привіт! Чим допомогти?"])
  }

  func testUseInFollowUpAttachesTheFileToTheDraft() {
    let view = makeView()
    let id = UUID()
    view.setSessions([.row("Chat", .opencode, id: id)], activeSessionID: id)
    view.enterAddressing(.init(id: id, title: "Chat", agent: .opencode,
                               state: .finished, body: "Done."))
    let url = URL(fileURLWithPath: "/tmp/out.mp4")
    view.previewCardForTesting.onUseFile?(url)

    let attached = view.currentDraft.attachments.map(\.payload)
    XCTAssertEqual(attached, [.file(url)])
    XCTAssertTrue(view.currentDraft.typedText.isEmpty, "no words added, only the card")
  }

  func testSearchFindsAnOlderMessageInTheTranscript() {    let view = makeView()
    func message(_ id: String, _ text: String) -> ConversationMessage {
      ConversationMessage(
        id: id,
        role: .agent,
        createdAt: Date(),
        parts: [.text(TextPart(id: "text-\(id)", kind: .text, text: text))]
      )
    }
    let billed = Conversation(providerID: AgentId.claude.rawValue, title: "fix login", workingDirectory: "/tmp")
    let other = Conversation(providerID: AgentId.claude.rawValue, title: "write docs", workingDirectory: "/tmp")
    let transcripts = [
      billed.id: ConversationTranscript(messages: [message("m1", "about invoices"), message("m2", "never mind")], interactions: []),
      other.id: ConversationTranscript(messages: [message("m3", "definitely unrelated")], interactions: []),
    ]
    view.setSessions(
      BolttyAISessionList.items(conversations: [billed, other], transcripts: transcripts, selectedID: nil),
      activeSessionID: nil,
      transcripts: transcripts
    )
    view.openSwitcher()
    view.openSwitcher()
    view.field.setDraft(PromptDraft("invoices"))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: view.field))

    XCTAssertEqual(view.mode, .search)
    XCTAssertEqual(view.resultItemsForTesting.map(\.id), [billed.id])
  }

  func testHoveringARowMakesItTheSelection() {
    let view = makeView()
    view.pointerLocationForTesting = NSPoint(x: 100, y: 100)
    view.setSessions([
      sessionRow("first", id: UUID(), state: nil),
      sessionRow("second", id: UUID(), state: nil),
    ])
    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    )
    XCTAssertEqual(view.selectedResultIndexForTesting, 0)

    view.pointerLocationForTesting = NSPoint(x: 140, y: 160)
    view.hoverRowForTesting(at: 1)
    XCTAssertEqual(view.selectedResultIndexForTesting, 1)
  }

  func testARowScrollingUnderAStationaryCursorDoesNotStealTheSelection() {
    let view = makeView()
    view.pointerLocationForTesting = NSPoint(x: 100, y: 100)
    view.setSessions([
      sessionRow("first", id: UUID(), state: nil),
      sessionRow("second", id: UUID(), state: nil),
      sessionRow("third", id: UUID(), state: nil),
    ])
    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    )
    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    )
    XCTAssertEqual(view.selectedResultIndexForTesting, 1)

    view.hoverRowForTesting(at: 2)
    XCTAssertEqual(
      view.selectedResultIndexForTesting, 1,
      "the keyboard keeps the selection until the pointer actually moves"
    )

    view.pointerLocationForTesting = NSPoint(x: 300, y: 400)
    view.hoverRowForTesting(at: 2)
    XCTAssertEqual(view.selectedResultIndexForTesting, 2)
  }

  func testARowScrolledOutFromUnderThePointerStopsBeingHovered() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
      styleMask: [.borderless], backing: .buffered, defer: true
    )
    let row = BolttyAISessionRowView(item: sessionRow("first", id: UUID(), state: nil))
    row.translatesAutoresizingMaskIntoConstraints = true
    row.frame = NSRect(x: 0, y: 100, width: 400, height: 60)
    window.contentView?.addSubview(row)

    row.setHoveredForTesting(true)
    row.syncHover(pointerInWindow: NSPoint(x: 50, y: 20))
    XCTAssertFalse(row.isHoveredForTesting, "the pointer is no longer over it")

    row.syncHover(pointerInWindow: NSPoint(x: 50, y: 130))
    XCTAssertTrue(row.isHoveredForTesting, "the list slid it under the pointer")

    row.syncHover(pointerInWindow: nil)
    XCTAssertFalse(row.isHoveredForTesting)

    row.setHoveredForTesting(true)
    row.isHidden = true
    XCTAssertFalse(row.isHoveredForTesting, "a tab hid it; it must not come back lit")
    row.syncHover(pointerInWindow: NSPoint(x: 50, y: 130))
    XCTAssertFalse(row.isHoveredForTesting, "a hidden row is under nothing")
  }

  func testProcessingRecordingCannotSendItsPartialTranscript() {
    let view = makeScreenSizedView()
    var submitted = 0
    view.onSubmit = { _ in submitted += 1 }
    view.enterAddressing(.init(id: UUID(), title: "Chat", agent: .codex, state: .finished, body: "done"))
    view.field.setDraft(PromptDraft("Partial transcription"))
    view.setVoiceListening(false, ending: .processing)
    view.layoutSubtreeIfNeeded()
    XCTAssertFalse(view.sendButtonForTesting.isEnabled)
    view.confirmCurrentDraft()
    XCTAssertEqual(submitted, 0)
    view.setVoiceGlowPhase(.completed)
    view.confirmCurrentDraft()
    XCTAssertEqual(submitted, 1)
  }

  func testSendButtonFollowsEnterAndAdvertisesQueueWhileBusy() {
    let view = makeScreenSizedView()
    var submitted: [String] = []
    view.onSubmit = { submitted.append($0.typedText) }
    view.enterAddressing(.init(id: UUID(), title: "Chat", agent: .codex, state: .running, body: "Working"))
    view.layoutSubtreeIfNeeded()
    XCTAssertFalse(view.sendButtonForTesting.isEnabled)
    view.field.setDraft(PromptDraft("Do this next"))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: view.field))
    view.layoutSubtreeIfNeeded()
    XCTAssertTrue(view.sendButtonForTesting.isEnabled)
    XCTAssertTrue(view.sendButtonForTesting.toolTip?.contains("Queue") == true)
    XCTAssertEqual(view.sendButtonForTesting.helpShortcut, "↵")
    view.sendButtonForTesting.performClick(nil)
    XCTAssertEqual(submitted, ["Do this next"])
  }

  func testContextAndCompactLiveInThePlanDisclosure() {
    let view = makeScreenSizedView()
    view.enterAddressing(.init(id: UUID(), title: "Chat", agent: .claude, state: nil, body: "done"))
    var compacted = 0
    view.onCompact = { compacted += 1 }
    let ring = view.planRingForTesting
    view.setContext(AgentContextUsage(usedTokens: 20_000, limitTokens: 200_000), canCompact: true)
    view.layoutSubtreeIfNeeded()
    XCTAssertTrue(ring.detailForTesting.contains("Chat context: 10% used"))
    XCTAssertFalse(ring.offersCompactForTesting)
    view.setContext(AgentContextUsage(usedTokens: 160_000, limitTokens: 200_000), canCompact: false)
    XCTAssertFalse(ring.offersCompactForTesting)
    view.setContext(AgentContextUsage(usedTokens: 160_000, limitTokens: 200_000), canCompact: true)
    XCTAssertTrue(ring.offersCompactForTesting)
    ring.compactForTesting()
    XCTAssertEqual(compacted, 1)
    view.setContext(nil, canCompact: false)
    XCTAssertTrue(ring.detailForTesting.contains("usage is not available"))
    XCTAssertFalse(ring.offersCompactForTesting)
  }

  func testACachelessChatIsOfferedCompactionSooner() {
    let view = makeScreenSizedView()
    view.enterAddressing(.init(id: UUID(), title: "Chat", agent: .claude, state: nil, body: "done"))
    let ring = view.planRingForTesting
    let half = AgentContextUsage(usedTokens: 100_000, limitTokens: 200_000)
    view.setContext(half, canCompact: true)
    XCTAssertFalse(ring.offersCompactForTesting, "50% with a warm cache: not yet")
    view.setContext(half, canCompact: true, cacheIsCold: true)
    XCTAssertTrue(ring.offersCompactForTesting)
    XCTAssertTrue(ring.detailForTesting.contains("cache has expired"))
    view.setContext(AgentContextUsage(usedTokens: 40_000, limitTokens: 200_000), canCompact: true, cacheIsCold: true)
    XCTAssertFalse(ring.offersCompactForTesting, "a small chat is cheap to send anyway")
  }

  func testTheContextPillIsNotOnTheFirstScreen() {
    let view = makeScreenSizedView()
    view.setWorkingDirectory(.forNewPrompt(path: "/Users/someone"))
    view.setContext(AgentContextUsage(usedTokens: 1, limitTokens: 2), canCompact: true)
    view.layoutSubtreeIfNeeded()
    XCTAssertTrue(view.planRingForTesting.detailForTesting.contains("after a chat starts"))
  }

  func testTheFolderIsAGlyphAtHomeAndNamesAnyOtherFolder() {
    let view = makeScreenSizedView()
    let target = ComposerControlGroup.target(chat: false)
    view.setWorkingDirectory(.forNewPrompt(
      path: WorkingDirectoryResolver.homeDirectoryPath))
    view.layoutSubtreeIfNeeded()
    let folder = view.workingDirectoryChipForTesting
    XCTAssertEqual(folder.frame.width, target, accuracy: 0.5)
    XCTAssertEqual(folder.frame.height, target, accuracy: 0.5)
    XCTAssertNil(folder.nameForTesting, "home wears no name")
    XCTAssertFalse(folder.showsPillForTesting)

    let path = "/Users/someone/Documents/Projects/boltty"
    view.setWorkingDirectory(.forNewPrompt(path: path))
    view.layoutSubtreeIfNeeded()
    XCTAssertEqual(folder.nameForTesting, "boltty")
    XCTAssertTrue(folder.nameFitsForTesting, "a short name is drawn whole, not \"bol…\"")
    XCTAssertTrue(folder.showsPillForTesting)
    XCTAssertEqual(folder.fillForTesting, AgentPaletteMetrics.folderChipFill)
    XCTAssertGreaterThan(folder.frame.width, target, "the pill is as wide as its name")
    XCTAssertEqual(folder.frame.height, AgentPaletteMetrics.folderChipHeight(chat: false), accuracy: 0.5)
    XCTAssertTrue(view.promptCapsuleFrameForTesting.contains(view.convert(folder.bounds, from: folder)))
    XCTAssertTrue(folder.toolTip?.contains(path) == true)
    XCTAssertTrue(folder.isEnabled)
    var menus = 0
    view.onWorkingDirectoryMenu = { menus += 1 }
    folder.performClick(nil)
    XCTAssertEqual(menus, 1, "a click opens the folder menu")

    view.setWorkingDirectory(.forNewPrompt(
      path: "/Users/someone/" + String(repeating: "a-rather-long-folder-name-", count: 6)))
    view.layoutSubtreeIfNeeded()
    XCTAssertLessThanOrEqual(
      folder.frame.width,
      AgentPaletteMetrics.folderChipMaxNameWidth + AgentPaletteMetrics.folderChipPadding(chat: false) * 2
        + folder.iconWidthForTesting + AgentPaletteMetrics.folderChipIconGap(chat: false) + 0.5)

    view.setWorkingDirectory(.init(path: path, isEditable: false))
    XCTAssertTrue(folder.isEnabled)
    XCTAssertEqual(folder.nameForTesting, "boltty")
    XCTAssertTrue(folder.toolTip?.contains("can't move to another folder") == true)
    XCTAssertTrue(folder.accessibilityPerformPress())
    XCTAssertEqual(menus, 2)

    view.setWorkingDirectory(WorkingDirectoryChip.forNewPrompt(path: path)
      .withBranch("main"))
    XCTAssertEqual(folder.nameForTesting, "boltty · main")
  }

  private func unreadRowItem(_ title: String, id: UUID, unread: Bool) -> BolttyAISessionItem {
    BolttyAISessionItem(
      id: id,
      title: title,
      subtitle: "a reply",
      agent: .claude,
      isCurrent: false,
      updatedAt: Date(),
      state: nil,
      hasUnread: unread
    )
  }

  private func laidOutRow(unread: Bool) -> BolttyAISessionRowView {
    let row = BolttyAISessionRowView(item: unreadRowItem("fix login", id: UUID(), unread: unread))
    row.frame = NSRect(x: 0, y: 0, width: 400, height: AgentPaletteMetrics.resultsRowHeight)
    row.layout()
    return row
  }

  private func semiboldTitle() -> NSFont {
    roundedAppFont(size: AgentPaletteMetrics.resultsTitleFontSize, weight: .semibold)
  }

  private func regularTitle() -> NSFont {
    roundedAppFont(size: AgentPaletteMetrics.resultsTitleFontSize, weight: .regular)
  }

  func testAReadRowHasNoDotAndARegularTitle() {
    let row = laidOutRow(unread: false)
    XCTAssertFalse(row.showsUnreadDotForTesting)
    XCTAssertTrue(row.titleFontForTesting.isEqual(regularTitle()))
  }

  func testApplyingAnUnreadItemLightsTheRowAndReadingPutsItAway() {
    let id = UUID()
    let row = BolttyAISessionRowView(item: unreadRowItem("fix login", id: id, unread: false))
    row.frame = NSRect(x: 0, y: 0, width: 400, height: AgentPaletteMetrics.resultsRowHeight)
    row.layout()
    XCTAssertFalse(row.showsUnreadDotForTesting)

    row.apply(item: unreadRowItem("fix login", id: id, unread: true))
    row.layout()
    XCTAssertTrue(row.showsUnreadDotForTesting)
    XCTAssertTrue(row.titleFontForTesting.isEqual(semiboldTitle()))

    row.apply(item: unreadRowItem("fix login", id: id, unread: false))
    XCTAssertFalse(row.showsUnreadDotForTesting)
    XCTAssertTrue(row.titleFontForTesting.isEqual(regularTitle()))
  }

  func testPromptChatAndReturnKeepOneFolderControlInsideTheField() {
    let view = makeScreenSizedView()
    view.setWorkingDirectory(.forNewPrompt(path: "/tmp/repo"))
    view.layoutSubtreeIfNeeded()
    let folder = view.workingDirectoryChipForTesting
    let parent = folder.superview
    view.enterAddressing(.init(id: UUID(), title: "Chat", agent: .opencode,
      state: .finished, body: "Done."))
    view.layoutSubtreeIfNeeded()
    XCTAssertTrue(folder.superview === parent)
    view.leaveAddressing(animated: false)
    view.layoutSubtreeIfNeeded()
    XCTAssertTrue(folder.superview === parent)
    XCTAssertTrue(view.promptCapsuleFrameForTesting.contains(view.convert(folder.bounds, from: folder)))
    XCTAssertTrue(view.shellUsesGlassForTesting)
  }

  func testAChatSaysItsModelInTheComposerAndItsChipAsksForTheMenu() {
    let view = makeScreenSizedView()
    view.setWorkingDirectory(.forNewPrompt(path: "/tmp/repo"))
    var menus = 0
    view.onModelMenu = { menus += 1 }
    view.enterAddressing(.init(id: UUID(), title: "Chat", agent: .claude,
      state: .finished, body: "Done.",
      modelChip: BolttyAIModelChip(name: "Opus", effort: "High", help: "Model")))
    view.layoutSubtreeIfNeeded()
    XCTAssertTrue(view.isModelChipVisibleForTesting)
    let button = view.modelChipButtonForTesting
    XCTAssertEqual(button.titleForTesting, "Opus · High")
    XCTAssertEqual(button.restingTint, ComposerControlGroup.restingInk)
    XCTAssertEqual(button.helpShortcut, "⇧⌘M")
    let field = view.promptCapsuleFrameForTesting
    let chip = view.convert(button.bounds, from: button)
    XCTAssertTrue(field.contains(chip))
    let folder = view.convert(view.workingDirectoryChipForTesting.bounds,
      from: view.workingDirectoryChipForTesting)
    XCTAssertGreaterThanOrEqual(chip.minX, folder.maxX - 0.5, "on the left, after the folder")
    XCTAssertEqual(folder.midY, chip.midY, accuracy: 0.5)

    view.pressModelChipForTesting()
    XCTAssertEqual(menus, 1)
  }

  func testNoModelChipWhereTheAgentOffersNone() {
    let view = makeScreenSizedView()
    view.enterAddressing(.init(id: UUID(), title: "Chat", agent: .opencode,
      state: .finished, body: "Done."))
    view.layoutSubtreeIfNeeded()
    XCTAssertFalse(view.isModelChipVisibleForTesting)
    view.leaveAddressing(animated: false)
    view.layoutSubtreeIfNeeded()
    XCTAssertFalse(view.isModelChipVisibleForTesting, "never on the first screen")
  }

  private func openHistory(_ view: AgentPaletteView) {
    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    )
  }

  private func tab(_ agent: AgentId?, in view: AgentPaletteView) throws -> AgentHistoryTabView {
    try XCTUnwrap(view.historyTabsForTesting.tabsForTesting.first { $0.agent == agent })
  }

  func testHistoryOpensUnderTheDayItHappenedOnWithTheTabsAboveIt() {
    let view = makeScreenSizedView()
    view.setSessions([
      .row("ship the linter", .claude, updatedAt: Date()),
      .row("last week's bug", .claude, updatedAt: Date().addingTimeInterval(-86400))
    ], activeSessionID: nil)

    openHistory(view)

    XCTAssertEqual(view.historyHeadingsForTesting, ["Today", "Yesterday"])
    XCTAssertFalse(view.historyTabsForTesting.isHidden)
    XCTAssertEqual(
      view.historyTabsForTesting.tabsForTesting.map(\.agent),
      [nil] + AgentHistory.tabOrder.map { Optional($0) },
      "the strip is Latest and the same four wherever the history came from"
    )
  }

  func testWithOneAgentListedTheStripIsThatAgentAloneAndOthersChatsAreGone() throws {
    let view = makeScreenSizedView()
    view.setSessions([
      .row("mine", .claude, updatedAt: Date()),
      .row("not listed", .codex, updatedAt: Date()),
    ], activeSessionID: nil)
    view.setListedAgents([.claude])

    openHistory(view)
    view.layoutSubtreeIfNeeded()

    let strip = view.historyTabsForTesting
    XCTAssertEqual(strip.tabsForTesting.map(\.agent), [.claude], "no All, no others")
    XCTAssertEqual(view.activeHistoryAgent, .claude)
    XCTAssertEqual(view.resultItemsForTesting.map(\.title), ["mine"])

    let only = try XCTUnwrap(strip.tabsForTesting.first)
    XCTAssertEqual(only.frame.midX, strip.bounds.midX, accuracy: 1, "alone it stands in the middle")
    XCTAssertLessThan(only.frame.width, strip.bounds.width / 2, "and at its own size")
  }

  func testASecondAgentSwitchedOnBringsAllAndItsChatsBack() {
    let view = makeScreenSizedView()
    view.setSessions([
      .row("mine", .claude, updatedAt: Date()),
      .row("other", .codex, updatedAt: Date()),
    ], activeSessionID: nil)
    view.setListedAgents([.claude])
    openHistory(view)

    view.setListedAgents([.claude, .codex])

    XCTAssertEqual(view.historyTabsForTesting.tabsForTesting.map(\.agent), [nil, .claude, .codex])
    view.historyTabsForTesting.onSelect?(nil)
    XCTAssertEqual(Set(view.resultItemsForTesting.map(\.title)), ["mine", "other"])
  }

  func testTheHistoryOpensOnLatest() {
    let view = makeScreenSizedView()
    view.setSessions([.row("codex work", .codex)], activeSessionID: nil)
    openHistory(view)
    XCTAssertNil(view.activeHistoryAgent)
    XCTAssertEqual(view.historyTabsForTesting.tabsForTesting.first?.title, "All")

    view.setSessions([.row("codex work", .codex), .row("claude work", .claude)], activeSessionID: nil)
    XCTAssertNil(view.activeHistoryAgent)
    XCTAssertEqual(view.resultItemsForTesting.count, 2, "Latest is every agent")
  }

  func testAChosenTabStaysChosen() throws {
    let view = makeScreenSizedView()
    view.setSessions([.row("claude work", .claude), .row("codex work", .codex)], activeSessionID: nil)
    openHistory(view)
    try tab(.codex, in: view).pressForTesting()

    view.setSessions([.row("claude work", .claude), .row("codex work", .codex),
                      .row("more claude", .claude)], activeSessionID: nil)
    XCTAssertEqual(view.activeHistoryAgent, .codex)
    view.closeSwitcher()
    openHistory(view)
    XCTAssertEqual(view.activeHistoryAgent, .codex)
  }

  func testLatestBringsEveryAgentBackAndTheLitTabIsNotAToggle() throws {
    let view = makeScreenSizedView()
    view.setSessions([
      .row("claude work", .claude),
      .row("codex work", .codex)
    ], activeSessionID: nil)
    openHistory(view)

    try tab(.codex, in: view).pressForTesting()
    XCTAssertEqual(view.activeHistoryAgent, .codex)
    XCTAssertEqual(view.resultItemsForTesting.map(\.title), ["codex work"])

    try tab(.codex, in: view).pressForTesting()
    XCTAssertEqual(view.activeHistoryAgent, .codex, "radio, not a toggle")

    try tab(nil, in: view).pressForTesting()
    XCTAssertNil(view.activeHistoryAgent)
    XCTAssertEqual(view.resultItemsForTesting.map(\.title), ["claude work", "codex work"])
  }

  func testAnEmptyTabIsClickableAndSaysThereIsNothingThere() throws {
    let view = makeScreenSizedView()
    view.setSessions([.row("claude work", .claude)], activeSessionID: nil)
    openHistory(view)

    try tab(.grok, in: view).pressForTesting()

    XCTAssertEqual(view.activeHistoryAgent, .grok)
    XCTAssertTrue(view.resultItemsForTesting.isEmpty)
    XCTAssertTrue(view.historyHeadingsForTesting.isEmpty)
    XCTAssertEqual(view.emptyResultsTitleForTesting, "No chats with Grok yet")
  }

  func testAnEmptyHistorySaysThereAreNoChats() {
    let view = makeScreenSizedView()
    view.setSessions([], activeSessionID: nil)
    openHistory(view)

    XCTAssertNil(view.activeHistoryAgent)
    XCTAssertEqual(view.emptyResultsTitleForTesting, "No chats yet")
  }

  func testSearchDropsTheHistoryChrome() {
    let view = makeScreenSizedView()
    view.setSessions([
      .row("fix login", .claude),
      .row("write docs", .codex)
    ], activeSessionID: nil)
    openHistory(view)
    XCTAssertFalse(view.historyHeadingsForTesting.isEmpty)

    view.field.setDraft(PromptDraft("login"))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: view.field))

    XCTAssertEqual(view.mode, .search)
    XCTAssertTrue(view.historyTabsForTesting.isHidden)
    XCTAssertTrue(view.historyHeadingsForTesting.isEmpty)
    XCTAssertEqual(view.resultItemsForTesting.map(\.title), ["fix login"])
  }

  func testTheChosenTabIsStillChosenWhenTheHistoryIsReopened() throws {
    let view = makeScreenSizedView()
    view.setSessions([
      .row("claude work", .claude),
      .row("codex work", .codex)
    ], activeSessionID: nil)
    openHistory(view)
    try tab(.codex, in: view).pressForTesting()

    view.closeSwitcher()
    openHistory(view)

    XCTAssertEqual(view.activeHistoryAgent, .codex)
    XCTAssertEqual(view.resultItemsForTesting.map(\.title), ["codex work"])
  }

  func testHeadingsAreNotStepsInTheKeyboardWalk() {
    let view = makeScreenSizedView()
    view.setSessions([
      .row("today", .claude, updatedAt: Date()),
      .row("yesterday", .claude, updatedAt: Date().addingTimeInterval(-86400))
    ], activeSessionID: nil)
    openHistory(view)

    XCTAssertEqual(view.historyHeadingsForTesting.count, 2)
    XCTAssertEqual(view.selectedResultIndexForTesting, 0)
    XCTAssertTrue(
      view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    )
    XCTAssertEqual(view.selectedResultIndexForTesting, 1)
    XCTAssertEqual(view.resultItemsForTesting[1].title, "yesterday")
  }
}

extension AgentPaletteViewTests {
  private func press(_ selector: Selector, in view: AgentPaletteView) -> Bool {
    view.textView(view.field, doCommandBy: selector)
  }

  func testArrowsWalkTheTabsAndStopAtTheEnds() {
    let view = makeScreenSizedView()
    view.setSessions([.row("claude work", .claude), .row("codex work", .codex)], activeSessionID: nil)
    openHistory(view)
    XCTAssertNil(view.activeHistoryAgent, "it opens on Latest")
    XCTAssertTrue(press(#selector(NSResponder.moveLeft(_:)), in: view))
    XCTAssertNil(view.activeHistoryAgent, "← stops there")

    var visited: [AgentId?] = []
    for _ in 0...AgentHistory.tabOrder.count {
      XCTAssertTrue(press(#selector(NSResponder.moveRight(_:)), in: view))
      visited.append(view.activeHistoryAgent)
    }
    XCTAssertEqual(
      visited,
      AgentHistory.tabOrder.map { Optional($0) } + [AgentHistory.tabOrder.last],
      "→ walks every tab in order and stops on the last"
    )

    for _ in 0...AgentHistory.tabOrder.count {
      XCTAssertTrue(press(#selector(NSResponder.moveLeft(_:)), in: view))
    }
    XCTAssertNil(view.activeHistoryAgent, "← ends on Latest")
  }

  func testAnArrowFiltersTheListLikeAClick() {
    let view = makeScreenSizedView()
    view.setSessions([.row("claude work", .claude), .row("codex work", .codex)], activeSessionID: nil)
    openHistory(view)

    let target = AgentHistory.adjacentTab(to: view.activeHistoryAgent, by: 1)
    _ = press(#selector(NSResponder.moveRight(_:)), in: view)

    XCTAssertEqual(view.activeHistoryAgent, target)
    XCTAssertTrue(view.resultItemsForTesting.allSatisfy { $0.agent == target })
  }

  func testArrowsMoveTheCaretInASearch() {
    let view = makeScreenSizedView()
    view.setSessions([.row("fix login", .claude)], activeSessionID: nil)
    openHistory(view)
    let before = view.activeHistoryAgent
    view.field.setDraft(PromptDraft("login"))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: view.field))

    XCTAssertFalse(press(#selector(NSResponder.moveRight(_:)), in: view))
    XCTAssertFalse(press(#selector(NSResponder.moveLeft(_:)), in: view))
    XCTAssertEqual(view.activeHistoryAgent, before, "the arrows moved the caret, not the tab")
  }

  func testArrowsAreTheFieldsWhileTheHistoryIsClosed() {
    let view = makeScreenSizedView()
    view.setSessions([.row("claude work", .claude)], activeSessionID: nil)
    XCTAssertFalse(press(#selector(NSResponder.moveRight(_:)), in: view))
  }

  func testOnlyTheChosenTabsFacesAreAlive() throws {
    let view = hostOffscreen(makeScreenSizedView())
    view.setSessions([.row("claude work", .claude), .row("codex work", .codex)], activeSessionID: nil)
    openHistory(view)
    let strip = view.historyTabsForTesting
    strip.layoutSubtreeIfNeeded()
    XCTAssertEqual(
      try tab(nil, in: view).liveFaceLooksForTesting,
      try tab(nil, in: view).faceAgents.map { MascotLook.face(for: $0) },
      "Latest, chosen, wears its faces alive"
    )
    XCTAssertTrue(try tab(.claude, in: view).liveFaceLooksForTesting.isEmpty)

    try tab(.claude, in: view).pressForTesting()
    strip.layoutSubtreeIfNeeded()
    XCTAssertEqual(try tab(.claude, in: view).liveFaceLooksForTesting, [MascotLook.face(for: .claude)])
    XCTAssertTrue(try tab(nil, in: view).liveFaceLooksForTesting.isEmpty, "Latest's go back to pictures")
    let alive = strip.tabsForTesting.map(\.liveFaceLooksForTesting.count).reduce(0, +)
    XCTAssertEqual(alive, 1)
  }

  func testOnlyAClickMakesTheChosenTabsFacesReact() throws {
    try XCTSkipIf(MotionPreferences.reduceMotion, "a poke is motion, and Reduce Motion is on")
    let view = hostOffscreen(makeScreenSizedView())
    view.setSessions([.row("claude work", .claude), .row("codex work", .codex)], activeSessionID: nil)
    openHistory(view)
    let latest = try tab(nil, in: view)
    XCTAssertFalse(latest.liveFaceReactionsForTesting.isEmpty, "precondition: Latest's faces are alive")
    XCTAssertTrue(latest.liveFaceReactionsForTesting.allSatisfy { $0 == nil }, "↓ is a keystroke")

    XCTAssertTrue(press(#selector(NSResponder.moveRight(_:)), in: view))
    let walked = try XCTUnwrap(view.historyTabsForTesting.tabsForTesting.first(where: \.isActive))
    XCTAssertNotNil(walked.agent, "precondition: → left Latest")
    XCTAssertEqual(walked.liveFaceReactionsForTesting, [nil], "→ brings the face alive without a reaction")

    let clicked = try tab(.codex, in: view)
    XCTAssertNotEqual(clicked.agent, walked.agent, "precondition: a different tab")
    clicked.pressForTesting()
    XCTAssertEqual(clicked.liveFaceReactionsForTesting.count, 1)
    XCTAssertNotNil(clicked.liveFaceReactionsForTesting.first ?? nil, "a click is answered")
  }

  func testAHistoryOfHundredsBuildsOnlyTheRowsNearTheCard() throws {
    let view = hostOffscreen(makeScreenSizedView())
    let chats = (0..<300).map { BolttyAISessionItem.row("chat \($0)", .claude) }
    view.setSessions(chats, activeSessionID: nil)
    openHistory(view)
    view.cancelAllAnimationsAndSettle()
    view.layoutSubtreeIfNeeded()
    let list = view.resultsStackForTesting
    let clip = try XCTUnwrap(list.superview as? NSClipView)
    func built() -> [BolttyAISessionRowView] {
      list.subviews.compactMap { $0 as? BolttyAISessionRowView }
    }
    func shown(_ chat: BolttyAISessionItem) throws -> BolttyAISessionRowView {
      let row = try XCTUnwrap(built().first { $0.item.id == chat.id }, "\(chat.title) was never built")
      XCTAssertFalse(row.isHidden)
      XCTAssertTrue(clip.bounds.contains(row.frame), "\(chat.title) is in the card")
      return row
    }

    XCTAssertEqual(view.resultItemsForTesting.count, 300)
    XCTAssertLessThan(built().count, 40, "only the rows within reach of the card")
    _ = try shown(chats[0])

    for _ in 0..<60 {
      _ = view.textView(view.field, doCommandBy: #selector(NSResponder.moveDown(_:)))
    }
    XCTAssertEqual(view.selectedResultIndexForTesting, 60)
    XCTAssertGreaterThan(try shown(chats[60]).highlightFillAlphaForTesting, 0.05, "and lit as chosen")

    clip.scroll(to: NSPoint(x: 0, y: list.frame.height - clip.bounds.height))
    _ = try shown(chats[299])
    XCTAssertLessThan(built().count, 120, "a scroll builds what it passes near, not the list")
  }

  func testReturningToATabReusesItsRows() throws {
    let view = makeScreenSizedView()
    view.setSessions([.row("claude work", .claude), .row("codex work", .codex)], activeSessionID: nil)
    openHistory(view)
    func rows() -> [BolttyAISessionRowView] {
      view.resultsStackForTesting.arrangedSubviews.compactMap { $0 as? BolttyAISessionRowView }
    }
    try tab(.claude, in: view).pressForTesting()
    let claudeRow = try XCTUnwrap(rows().first)

    try tab(.codex, in: view).pressForTesting()
    XCTAssertEqual(rows().map(\.item.title), ["codex work"])
    XCTAssertTrue(claudeRow.isHidden, "a filtered-out row is hidden in place, not torn out of the window")
    XCTAssertFalse(
      view.resultsStackForTesting.arrangedSubviews.contains(claudeRow),
      "and it is no longer part of the column"
    )

    try tab(.claude, in: view).pressForTesting()
    XCTAssertTrue(try XCTUnwrap(rows().first) === claudeRow)
  }
}

extension AgentPaletteViewTests {
  func testEveryTabWearsItsFacesAndLatestWearsEveryAgentThatCanTakeAPrompt() throws {
    let view = makeScreenSizedView(targets: AgentHistory.tabOrder)
    view.setSessions(
      [.row("a", .claude), .row("b", .codex), .row("c", .opencode), .row("d", .grok)],
      activeSessionID: nil
    )
    openHistory(view)
    let strip = view.historyTabsForTesting
    strip.layoutSubtreeIfNeeded()

    try tab(.claude, in: view).pressForTesting()
    strip.layoutSubtreeIfNeeded()

    let latest = try tab(nil, in: view)
    XCTAssertEqual(latest.faceAgents, AgentHistory.tabOrder, "all five, Antigravity too")
    XCTAssertEqual(latest.faceImagesForTesting.count, 5, "one face for each")
    XCTAssertTrue(latest.faceImagesForTesting.allSatisfy { $0 != nil })
    for agent in AgentHistory.tabOrder {
      let images = try tab(agent, in: view).faceImagesForTesting
      XCTAssertEqual(images.count, 1, "\(agent) wears one face")
      XCTAssertNotNil(images.first ?? nil, "\(agent) has a picture")
    }
  }

  func testLatestIsComposedOfTheAgentsThatAreOn() throws {
    let view = hostOffscreen(makeScreenSizedView(targets: [.claude, .opencode, .grok]))
    view.setSessions([.row("claude work", .claude)], activeSessionID: nil)
    openHistory(view)
    view.historyTabsForTesting.layoutSubtreeIfNeeded()

    let latest = try tab(nil, in: view)
    XCTAssertEqual(latest.faceAgents, [.claude, .opencode, .grok])
    XCTAssertEqual(latest.faceImagesForTesting.count, 3)

    view.setAgentChoices([.codex], planned: .codex)
    view.historyTabsForTesting.layoutSubtreeIfNeeded()
    XCTAssertEqual(try tab(nil, in: view).faceAgents, [.codex], "one agent on: one face")
    XCTAssertEqual(try tab(nil, in: view).faceImagesForTesting.count, 1)

    view.setAgentChoices([], planned: nil)
    XCTAssertEqual(
      try tab(nil, in: view).faceAgents, AgentHistoryTabView.fallbackFaceAgents,
      "none ready yet: all of them, as the strip's tabs are")
  }

  func testEveryAgentsMarkAboveThePromptIsItsOwn() {
    let view = makeView(targets: AgentId.adapterCases)
    view.prepareForPresentation()
    var looks: [MascotLook] = []
    for agent in AgentId.adapterCases {
      view.render(agent: agent, animated: false)
      let look = view.mascotLookForTesting
      XCTAssertEqual(look, MascotLook.face(for: agent), "\(agent)")
      XCTAssertEqual(view.field.caretPalette, MascotLook.face(for: agent).palette, "the caret's light is \(agent)'s")
      if let look { looks.append(look) }
    }
    XCTAssertEqual(Set(looks).count, AgentId.adapterCases.count, "two agents look alike")
  }

  func testWhereNoAgentSpeaksAnAgentsFaceStands() {
    XCTAssertEqual(
      BolttyAIEmptyResultsView(emptyHistoryFor: .grok).mascotLookForTesting, MascotLook.face(for: .grok))
    XCTAssertEqual(
      BolttyAIEmptyResultsView(query: "nothing", agent: .codex).mascotLookForTesting, MascotLook.face(for: .codex))
    XCTAssertEqual(BolttyAIEmptyResultsView(query: "").mascotLookForTesting, MascotLook.face(for: nil))
    XCTAssertEqual(
      BolttyAINoAgentsView().faceLooksForTesting, AgentHistory.tabOrder.map { MascotLook.face(for: $0) })
  }
}

extension AgentPaletteViewTests {
  func testALayoutMidTravelDoesNotRestartTheSpring() throws {
    let view = hostOffscreen(makeScreenSizedView())
    view.setSessions([.row("a", .claude), .row("b", .codex)], activeSessionID: nil)
    openHistory(view)
    let strip = view.historyTabsForTesting
    strip.layoutSubtreeIfNeeded()
    try tab(.claude, in: view).pressForTesting()
    strip.layoutSubtreeIfNeeded()
    for _ in 0..<60 { strip.advanceForTesting(by: 1.0 / 60) }
    XCTAssertFalse(strip.isTravellingForTesting)

    try tab(nil, in: view).pressForTesting()
    strip.layoutSubtreeIfNeeded()
    var ticks = 0
    while strip.isTravellingForTesting, ticks < 600 {
      strip.advanceForTesting(by: 1.0 / 60)
      strip.needsLayout = true
      strip.layoutSubtreeIfNeeded()
      ticks += 1
    }
    XCTAssertLessThan(ticks, 40, "it lands in well under a second at 60 Hz, layouts or not")
    XCTAssertEqual(strip.glassFrameForTesting, try tab(nil, in: view).frame)
  }
}

extension AgentPaletteViewTests {
  func testOnlyLatestsRowsWearTheirAgentsFace() throws {
    let view = makeScreenSizedView()
    view.setSessions([.row("claude work", .claude), .row("codex work", .codex)], activeSessionID: nil)
    openHistory(view)
    XCTAssertNil(view.activeHistoryAgent)
    let latest = view.resultRowViewsForTesting
    XCTAssertEqual(latest.count, 2)
    XCTAssertTrue(latest.allSatisfy { $0.faceImageForTesting != nil }, "Latest rows say whose they are")

    try tab(.codex, in: view).pressForTesting()
    let codex = view.resultRowViewsForTesting
    XCTAssertFalse(codex.isEmpty)
    XCTAssertTrue(codex.allSatisfy { $0.faceImageForTesting == nil }, "under an agent's tab the strip already says")

    try tab(nil, in: view).pressForTesting()
    XCTAssertTrue(view.resultRowViewsForTesting.allSatisfy { $0.faceImageForTesting != nil })
  }
}

extension AgentPaletteViewTests {
  func testRenderTheTrailingHint() throws {
    guard let dir = ProcessInfo.processInfo.environment["BOLTTY_CONTACT_SHEET"] else {
      throw XCTSkip("set BOLTTY_CONTACT_SHEET to render")
    }
    let view = hostOffscreen(makeScreenSizedView())
    view.appearance = NSAppearance(named: .darkAqua)
    view.window?.backgroundColor = NSColor(white: 0.08, alpha: 1)
    view.setAgentChoices([.claude, .codex], planned: .claude)
    view.field.insertPlainText("вфіві")
    view.field.restTrailingHintForTesting()
    view.cancelAllAnimationsAndSettle()
    view.layoutSubtreeIfNeeded()
    view.window?.displayIfNeeded()
    let card = view.unifiedSurfaceFrameForTesting.insetBy(dx: -24, dy: -24)
    let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: card))
    view.cacheDisplay(in: card, to: rep)
    try XCTUnwrap(rep.representation(using: .png, properties: [:]))
      .write(to: URL(fileURLWithPath: dir).appendingPathComponent("prompt-trailing-hint.png"))
  }
}

extension AgentPaletteViewTests {
  func testRenderTheHistory() throws {
    guard let dir = ProcessInfo.processInfo.environment["BOLTTY_CONTACT_SHEET"] else {
      throw XCTSkip("set BOLTTY_CONTACT_SHEET to render")
    }
    let view = hostOffscreen(makeScreenSizedView())
    view.appearance = NSAppearance(named: .darkAqua)
    view.window?.backgroundColor = NSColor(white: 0.08, alpha: 1)
    let reply = "I couldn't find anything specific for the great idea is a what we do before"
    func item(_ title: String, _ agent: AgentId, _ age: TimeInterval) -> BolttyAISessionItem {
      BolttyAISessionItem(
        id: UUID(), title: title, subtitle: reply, agent: agent, isCurrent: false,
        updatedAt: Date().addingTimeInterval(-age)
      )
    }
    view.setSessions([
      BolttyAISessionItem(
        id: UUID(), title: "Hello, what about pizza?", subtitle: "Working…", agent: .claude,
        isCurrent: false, updatedAt: Date().addingTimeInterval(-60), state: .running
      ),
      item("SSD and RAM status check", .codex, 120),
      item("Шо ти там?", .opencode, 180),
      item("Додати S06E02 на сервер у H265", .claude, 86_400 + 60),
      item("Удаление Herdr с компьютера", .grok, 86_400 + 120),
      item("Завис завантаження фільму на 70%", .codex, 30),
      item("Ship the linter", .claude, 3 * 86_400),
    ], activeSessionID: nil)
    openHistory(view)
    for agent in [AgentId?.none, .claude] {
      if view.historyTabsForTesting.activeAgent != agent {
        try tab(agent, in: view).pressForTesting()
      }
      let strip = view.historyTabsForTesting
      strip.layoutSubtreeIfNeeded()
      for _ in 0..<120 { strip.advanceForTesting(by: 1.0 / 60) }
      view.cancelAllAnimationsAndSettle()
      view.layoutSubtreeIfNeeded()
      view.window?.displayIfNeeded()
      let card = view.unifiedSurfaceFrameForTesting.insetBy(dx: -24, dy: -24)
      guard let rep = view.bitmapImageRepForCachingDisplay(in: card) else {
        return XCTFail("no bitmap")
      }
      view.cacheDisplay(in: card, to: rep)
      let name = agent.map { "history-\($0.rawValue).png" } ?? "history-latest.png"
      try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        .write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }
  }
}
