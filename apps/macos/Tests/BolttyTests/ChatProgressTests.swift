@testable import Boltty
import XCTest

final class ChatProgressTests: XCTestCase {
  private let start = Date(timeIntervalSince1970: 1_000)

  private func chat(_ state: ConversationExecutionState, unread: Bool = false) -> Conversation {
    var chat = Conversation(providerID: AgentId.claude.rawValue, title: "t", workingDirectory: "/tmp")
    chat.lastKnownState = state
    chat.hasUnread = unread
    return chat
  }

  private func turn(
    _ parts: [ConversationPart], ended: Date? = nil, failure: MessageFailure? = nil
  ) -> ConversationTranscript {
    ConversationTranscript(messages: [
      ConversationMessage(id: "u", role: .user, createdAt: start, parts: [.text(TextPart(id: "q", kind: .text, text: "go"))]),
      ConversationMessage(
        id: "a", role: .agent, createdAt: start, completedAt: ended, parts: parts, failure: failure),
    ])
  }

  private func plan(_ statuses: [PlanStep.Status]) -> ConversationPart {
    .activity(AgentPlan.activity(id: UUID().uuidString, steps: statuses.map { PlanStep(text: "s", status: $0) }))
  }

  private func ring(_ chat: Conversation, _ transcript: ConversationTranscript) -> ChatRing? {
    BolttyAISessionList.items(
      conversations: [chat], transcripts: [chat.id: transcript], selectedID: nil
    ).first.flatMap { ChatRing.of($0) }
  }

  func testTheFaceSaysWhatItsRingSays() {
    func mood(_ state: ConversationExecutionState, _ failure: MessageFailure? = nil) -> MascotEmotion? {
      let isOver = state != .working && state != .waiting
      return ring(chat(state, unread: isOver), turn([], ended: isOver ? start : nil, failure: failure))?.mood
    }
    XCTAssertEqual(mood(.working), .thinking)
    XCTAssertEqual(mood(.waiting), .concerned)
    XCTAssertEqual(mood(.idle), .happy, "done and not yet read")
    XCTAssertEqual(mood(.failed, MessageFailure(name: "ProviderError", message: "HTTP 529")), .sad)
    XCTAssertEqual(
      mood(.rateLimited, MessageFailure(
        name: "Limit", message: "used up", rateLimit: RateLimitHit(resetsAt: Date().addingTimeInterval(3_600)))),
      .sleeping, "a spent plan is waited out, not worried about")
  }

  func testAPlansShareIsTheStepsDoneInItsLatestList() {
    let transcript = turn([plan([.inProgress, .pending]), plan([.completed, .completed, .inProgress, .pending])])
    let ring = ring(chat(.working), transcript)
    XCTAssertEqual(ring?.share, .part(0.5))
    XCTAssertEqual(ring?.words(), "2 of 4")
    XCTAssertEqual(ring?.tone, .working)
  }

  func testWorkWithNoPlanClaimsNoShareAndSaysItsTime() {
    let ring = ring(chat(.working), turn([]))
    XCTAssertNotNil(ring)
    XCTAssertNil(ring?.drawn(), "with nothing measured there is no ring to draw")
    XCTAssertEqual(ring?.words(now: start.addingTimeInterval(41)), "0:41")
  }

  func testAPlanOfAnEarlierTurnIsNotThisTurns() {
    var transcript = turn([plan([.completed, .completed])], ended: start)
    transcript.messages.append(ConversationMessage(id: "u2", role: .user, createdAt: start, parts: []))
    XCTAssertNil(ring(chat(.working), transcript)?.share)
  }

  func testAFailedTurnStopsWhereItsPlanStoodUntilItIsRead() {
    let busy = MessageFailure(name: "api", message: "Overloaded")
    let transcript = turn([plan([.completed, .completed, .completed, .pending])], ended: start, failure: busy)
    let shown = ring(chat(.failed, unread: true), transcript)
    XCTAssertEqual(shown?.tone, .failed)
    XCTAssertEqual(shown?.share, .part(0.75))
    XCTAssertEqual(ChatProgress.of(chat(.failed, unread: true), transcript).why, .busy)
    XCTAssertNil(ring(chat(.failed), transcript))
  }

  func testASpentLimitWaitsAndSaysHowLong() {
    let hit = RateLimitHit(resetsAt: Date().addingTimeInterval(49 * 60 - 5))
    let transcript = turn([], ended: start, failure: MessageFailure(name: "limit", message: "", rateLimit: hit))
    let shown = ring(chat(.rateLimited, unread: true), transcript)
    XCTAssertEqual(shown?.tone, .waiting)
    XCTAssertEqual(shown?.words(), "49m")
    XCTAssertEqual(shown?.beat, 20, "a countdown goes on by itself")
  }

  func testACountdownRunsOutOverItsPeriod() {
    let share = ChatRing.Share.left(from: start, to: start.addingTimeInterval(100))
    let ring = ChatRing(tone: .idle, share: share, icon: .clock, figure: RowFigure(.left(until: start), .words("")))
    XCTAssertEqual([0, 75, 500].map { ring.drawn(now: start.addingTimeInterval($0)) }, [1, 0.25, 0])
  }

  func testAFinishedTurnSaysWhatItChanged() {
    let edit = AgentActivity(
      id: "e", name: "Edit", state: .completed, files: ["/tmp/a.swift"],
      diff: FileDiff(lines: "+a", added: 3, removed: 1), kind: .edit)
    let command = AgentActivity(id: "c", name: "Bash", state: .completed, kind: .command)
    let progress = ChatProgress.of(
      chat(.idle, unread: true), turn([.activity(edit), .activity(command)], ended: start.addingTimeInterval(68)))
    XCTAssertEqual([progress.added, progress.removed, progress.files], [3, 1, 1])
  }

  func testAQuietChatHasNoRing() {
    XCTAssertNil(ring(chat(.idle), turn([], ended: start)))
    XCTAssertEqual(ring(chat(.idle, unread: true), turn([], ended: start))?.tone, .done)
    XCTAssertEqual(ring(chat(.waiting), turn([]))?.tone, .waiting)
  }
}
