import XCTest
@testable import Boltty

final class ComposerFootTests: XCTestCase {
  private func chat(
    _ state: AgentReportedState? = .finished, canStop: Bool = false, canSteer: Bool = false,
    question: AgentQuestion? = nil
  ) -> BolttyAISessionPreview {
    var chat = BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .codex, state: state, body: "", question: question)
    chat.canStop = canStop
    chat.canSteer = canSteer
    return chat
  }

  private let permission = AgentQuestion(
    kind: .permission, requestID: "p", header: nil, prompt: "Run this command?", detail: "ls",
    options: [.init(label: "Allow Once", detail: nil, value: PermissionDecision.once.rawValue)],
    allowsMultiple: false, allowsCustom: false)

  private func foot(_ change: (inout ComposerFoot.Facts) -> Void) -> ComposerFoot {
    var facts = ComposerFoot.Facts()
    facts.surface.hasChat = true
    facts.chat = chat()
    change(&facts)
    return ComposerFoot(facts)
  }

  func testSendTurnsIntoStopOnlyOverAnEmptyDraft() {
    let running = chat(.running, canStop: true, canSteer: true)
    XCTAssertEqual(foot { $0.chat = running }.send?.stops, true)
    let typed = foot { $0.chat = running; $0.hasDraft = true }
    XCTAssertEqual(typed.send?.stops, false)
    XCTAssertTrue(typed.canStop, "⌘. still stops it")
    XCTAssertEqual(typed.send?.help, "Queue")
    XCTAssertEqual(typed.send?.rows.map(\.title), ["Send Now", "Stop"])
  }

  func testAStopAlreadyAskedForIsNotOfferedAgain() {
    let foot = foot { $0.chat = self.chat(.running, canStop: true); $0.stopIsPending = true }
    XCTAssertEqual(foot.send?.isEnabled, false)
    XCTAssertNil(foot.send?.shortcut)
  }

  func testACardLeavesSendToAnswerIt() {
    let foot = foot {
      $0.chat = self.chat(.blocked, canStop: true, question: self.permission)
      $0.answering = CardAnswering(self.permission)
    }
    XCTAssertEqual(foot.send?.stops, false)
    XCTAssertEqual(foot.send?.isEnabled, true)
    XCTAssertEqual(foot.send?.isProminent, false, "the card's lit answer is the default")
  }

  func testWordsOnAPermissionSayWhatReturnDoes() {
    let foot = foot {
      $0.chat = self.chat(.blocked, question: self.permission)
      $0.answering = CardAnswering(self.permission, typed: "use rg")
      $0.hasDraft = true
      $0.hasTyped = true
    }
    XCTAssertEqual(foot.send?.help, "Deny and Send")
    XCTAssertEqual(foot.hints.map(\.words), [permission.refusalWords])
  }

  func testATakeInAChatOnlySendsAndSaysItListens() {
    let foot = foot {
      $0.surface.isListening = true
      $0.chat = self.chat(.running, canStop: true)
    }
    XCTAssertEqual(foot.send?.stops, false)
    XCTAssertEqual(foot.send?.isEnabled, false, "nothing said yet")
    XCTAssertEqual(foot.placeholder, "Listening…")
  }

  func testTheChatBesideARegionHasOnlyWordsMicrophoneAndSend() {
    let foot = foot {
      $0.surface.hasRegionChat = true
      $0.chat?.modelChip = BolttyAIModelChip(name: "Opus", help: "")
      $0.takesFiles = true
      $0.hasFolder = true
      $0.hasBranch = true
      $0.ringHasReading = true
    }
    XCTAssertNotNil(foot.send)
    XCTAssertNil(foot.modelChip)
    XCTAssertFalse(foot.showsAttach || foot.showsFolder || foot.showsBranch || foot.showsRing)
  }

  func testTheFirstScreenHasNoSendAndHintsWhoAnswers() {
    let foot = foot {
      $0.surface.hasChat = false
      $0.chat = nil
      $0.hasTyped = true
      $0.newChatAgent = .codex
      $0.hasFolder = true
    }
    XCTAssertNil(foot.send)
    XCTAssertNil(foot.placeholder)
    XCTAssertTrue(foot.showsFolder)
    XCTAssertEqual(foot.hints, [PromptKeyHint(words: "Ask Codex", key: "↵")])
  }

  func testNothingIsHintedWhileAListIsOverTheWords() {
    let foot = foot {
      $0.chat = self.chat(.running)
      $0.hasTyped = true
      $0.listIsOverWords = true
    }
    XCTAssertTrue(foot.hints.isEmpty)
  }
}
