import XCTest
@testable import Boltty

@MainActor
final class AttentionTests: XCTestCase {
  private var chat = Conversation(title: "Task", workingDirectory: "/tmp", lastKnownState: .idle)
  private var transcript = ConversationTranscript()

  private func move(_ attention: Attention, to state: ConversationExecutionState, selected: UUID? = nil,
                    handsOver: Bool = false) -> Attention.Notice? {
    chat.lastKnownState = state
    return attention.notices(
      in: [chat], selected: selected, transcript: { _ in self.transcript },
      handsOver: { _, _ in handsOver }
    ).first
  }

  func testAFinishedTurnRingsMarksUnreadAndIsReadAloud() {
    let attention = Attention([chat])
    XCTAssertNil(move(attention, to: .working))
    let done = move(attention, to: .idle)
    XCTAssertEqual(done?.event, .finished)
    XCTAssertEqual(done?.status, "Done · OpenCode")
    XCTAssertEqual(done?.rings, true)
    XCTAssertEqual(done?.marksUnread, true)
    XCTAssertEqual(done?.readsAloud, true)
  }

  func testAStopThePersonAskedForSaysNothing() {
    let attention = Attention([chat])
    _ = move(attention, to: .working)
    attention.stopRequested(chat.id)
    XCTAssertNil(move(attention, to: .idle), "a Stop is the person's own doing")
    _ = move(attention, to: .working)
    XCTAssertEqual(move(attention, to: .idle)?.event, .finished, "the next turn is told again")
  }

  func testAStopAskedBeforeANewTurnDoesNotSilenceIt() {
    let attention = Attention([chat])
    attention.stopRequested(chat.id)
    _ = move(attention, to: .working)
    XCTAssertEqual(move(attention, to: .idle)?.event, .finished)
  }

  func testAFailureMarksUnreadAsWellAsRinging() {
    let attention = Attention([chat])
    _ = move(attention, to: .working)
    let failed = move(attention, to: .failed)
    XCTAssertEqual(failed?.event, .failed)
    XCTAssertEqual(failed?.marksUnread, true)
    XCTAssertEqual(failed?.readsAloud, false)
  }

  func testTheChatOnScreenIsReadAloudButNeitherRingsNorTurnsUnread() {
    let attention = Attention([chat])
    _ = move(attention, to: .working, selected: chat.id)
    let done = move(attention, to: .idle, selected: chat.id)
    XCTAssertEqual(done?.rings, false)
    XCTAssertEqual(done?.marksUnread, false)
    XCTAssertEqual(done?.readsAloud, true)
  }

  func testAHandOverSaysNothing() {
    let attention = Attention([chat])
    _ = move(attention, to: .working)
    XCTAssertNil(move(attention, to: .rateLimited, handsOver: true))
    attention.handedOver(chat.id)
    _ = move(attention, to: .working)
    XCTAssertEqual(move(attention, to: .idle)?.event, .finished, "the next agent's answer is told")
  }

  func testAskBolttyChatsSayNothing() {
    chat.isAskBoltty = true
    let attention = Attention([chat])
    _ = move(attention, to: .working)
    XCTAssertNil(move(attention, to: .idle))
  }

  func testWaitingNamesWhatItWaitsFor() {
    let attention = Attention([chat])
    _ = move(attention, to: .working)
    transcript.interactions = [PendingInteraction(
      id: "p1", conversationID: chat.id, remoteSessionID: "ses",
      kind: .permission(PermissionPrompt(action: "bash", resources: ["ls"], savePatterns: [], toolCallID: nil)))]
    let waiting = move(attention, to: .waiting)
    XCTAssertEqual(waiting?.event, .needsApproval)
    XCTAssertEqual(waiting?.status, "Needs your approval · OpenCode")
    XCTAssertEqual(waiting?.readsAloud, false)
  }

  func testNothingIsToldWithoutAChangeOrFromRest() {
    let attention = Attention([chat])
    XCTAssertNil(move(attention, to: .idle))
    XCTAssertNil(move(attention, to: .interrupted))
    XCTAssertNil(move(attention, to: .idle), "interrupted to idle is not a finished turn")
  }

  func testAChatFirstSeenIsOnlyRemembered() {
    let attention = Attention()
    chat.lastKnownState = .working
    XCTAssertNil(move(attention, to: .working))
    XCTAssertEqual(move(attention, to: .idle)?.event, .finished)
  }
}
