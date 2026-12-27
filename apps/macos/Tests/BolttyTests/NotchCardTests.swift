import XCTest
@testable import Boltty

@MainActor
final class NotchCardTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_000_000)

  private func chat(_ state: ConversationExecutionState, _ kind: PendingInteraction.Kind? = nil) -> NotchChat {
    let conversation = NotchDesk.chat(.claude, state)
    return NotchStatus.select(
      from: [conversation], preferredID: nil, waitingOn: kind.map { [conversation.id: $0] } ?? [:]).chats[0]
  }

  private func buttons(_ card: NotchCard) -> [NotchCard.Button] {
    if case let .aside(_, _, _, buttons) = card.shape { buttons } else { [] }
  }

  private func asks(_ question: AgentQuestion, _ kind: PendingInteraction.Kind = NotchDesk.permission) -> NotchCard {
    NotchCard.of(chat(.waiting, kind), NotchFacts(question: question), now: now)
  }

  func testAPermissionIsGivenOnTheCardOnlyWhenItsCommandIsReadWhole() {
    let short = NotchDesk.ask("rm -r build")
    XCTAssertEqual(buttons(asks(short)).map(\.action), [
      .answer(short, .permission(.reject)), .answer(short, .permission(.once)),
    ])
    let long = NotchDesk.ask(String(repeating: "find . -name build; ", count: 20))
    XCTAssertEqual(buttons(asks(long)).map(\.action), [.open])
    XCTAssertEqual(buttons(asks(NotchDesk.ask("ls\n\n\n\nrm -r ~"))).map(\.action), [.open], "its last line is out of sight")
  }

  func testAPermissionThatSaysNothingButItsToolSaysTheTool() {
    func ask(_ detail: String?) -> AgentQuestion {
      AgentQuestion(kind: .permission, requestID: "ask", header: nil, prompt: "Use this tool?", detail: detail,
                    options: [], allowsMultiple: false, allowsCustom: false)
    }
    XCTAssertEqual(NotchCard.subject(of: ask("mcp__mail__send")), "mcp__mail__send")
    XCTAssertEqual(NotchCard.subject(of: ask("bash\nls -la")), "ls -la")
    XCTAssertEqual(buttons(asks(ask(nil))).map(\.action), [.open], "nothing to read is nothing to allow")
  }

  func testAQuestionIsAnsweredOnTheCardOnlyWhenItsOptionsSayEverything() {
    let kind = PendingInteraction.Kind.question(QuestionPrompt(items: [], toolCallID: nil))
    let short = NotchDesk.question()
    XCTAssertEqual(buttons(asks(short, kind)).map(\.title), ["SQLite", "JSON files", "Reply…"])
    XCTAssertEqual(buttons(asks(short, kind)).last?.action, .open)
    XCTAssertEqual(buttons(asks(NotchDesk.question("Which?", ["a", "b", "c", "d"]), kind)).map(\.action), [.open])
    XCTAssertEqual(buttons(asks(NotchDesk.question(String(repeating: "Which way ", count: 30)), kind)).map(\.action), [.open])
    let explained = AgentQuestion(
      kind: .question, requestID: "question", header: nil, prompt: "Which?",
      options: [.init(label: "A", detail: "Slower, but safe"), .init(label: "B", detail: nil)],
      allowsMultiple: false, allowsCustom: false)
    XCTAssertEqual(buttons(asks(explained, kind)).map(\.action), [.open], "what an option means is read in the chat")
  }

  func testAUsedUpPlanGoesOnLaterOrInAnotherAgent() {
    let back = now.addingTimeInterval(3600)
    var failure = NotchFacts.Failure(resets: back, window: 5 * 3600, resumesAt: back, next: .codex)
    func actions(_ state: ConversationExecutionState) -> [NotchAction] {
      buttons(NotchCard.of(chat(state), NotchFacts(failure: failure), now: now)).map(\.action)
    }
    XCTAssertEqual(actions(.rateLimited), [.ask(.codex), .resume(back)])
    failure.resumes = true
    XCTAssertEqual(actions(.rateLimited), [.ask(.codex), .resume(nil)])
    failure = NotchFacts.Failure(retry: "Again")
    XCTAssertEqual(actions(.failed), [.retry("Again")])
    failure = NotchFacts.Failure()
    XCTAssertEqual(actions(.failed), [.open], "with nothing to press for it, the chat says the rest")
  }

  func testTheRingIsThePlansShareAndWithoutOneThereIsNone() {
    let working = chat(.working)
    XCTAssertEqual(NotchRing.of(working, NotchFacts(turn: NotchTurn(plan: .init(done: 2, count: 5)))).share, 0.4)
    XCTAssertNil(NotchRing.of(working, NotchFacts(turn: NotchTurn(made: 12))).share, "nothing measured, no ring")
    XCTAssertNil(NotchRing.of(chat(.waiting), NotchFacts(turn: NotchTurn(plan: .init(done: 2, count: 5)))).share)
    let half = NotchFacts.Failure(resets: now.addingTimeInterval(9000), window: 18_000)
    XCTAssertEqual(NotchRing.of(chat(.rateLimited), NotchFacts(failure: half), now: now).share, 0.5)
  }

  func testTheColourSaysTheStateAndNeverTheAgent() {
    let tones = [ConversationExecutionState.working, .waiting, .rateLimited, .failed, .interrupted, .idle]
      .map { NotchRing.of(chat($0), NotchFacts()).tone }
    XCTAssertEqual(tones, [.working, .waiting, .waiting, .failed, .idle, .done])
  }

  func testATurnsFootSaysItsStepsAndDoneWhatChanged() {
    func figure(_ state: ConversationExecutionState, _ turn: NotchTurn) -> RowFigure? {
      if case let .turn(_, figure) = NotchCard.of(chat(state), NotchFacts(turn: turn), now: now).shape { figure } else { nil }
    }
    XCTAssertNil(figure(.working, NotchTurn(made: 12)), "a count with no end says nothing")
    XCTAssertEqual(figure(.working, NotchTurn(made: 9, plan: .init(done: 3, count: 7)))?.spoken(), "3 of 7 steps")
    XCTAssertNil(figure(.working, NotchTurn()))
    XCTAssertEqual(figure(.idle, NotchTurn(made: 12, files: 5, added: 188, removed: 6))?.spoken(), "+188 5 files")
  }

  func testATurnIsCountedByWhatItsStepsDid() throws {
    func step(_ id: String, _ name: String, _ kind: AgentActivity.Kind, files: [String] = [], diff: FileDiff? = nil,
              state: AgentActivity.State = .completed) -> ConversationPart {
      .activity(AgentActivity(id: id, name: name, summary: name, state: state, files: files, diff: diff, kind: kind))
    }
    let diff = try XCTUnwrap(FileDiff.between("a\nb", "a\nc\nd"))
    let asked = ConversationMessage(id: "1", role: .user, createdAt: now)
    let work = ConversationMessage(id: "2", role: .agent, createdAt: now, parts: [
      step("a", "read", .read, files: ["/tmp/a.swift"]), step("b", "edit", .edit, files: ["/tmp/a.swift"], diff: diff),
      step("c", "edit", .edit, files: ["/tmp/a.swift"], diff: diff),
      step("d", "edit", .edit, files: ["/tmp/b.swift"], state: .failed), step("e", "bash", .command),
    ])
    let turn = NotchTurn.reading(ConversationTranscript(messages: [asked, work]), isOver: false)
    XCTAssertEqual(turn.made, 5)
    XCTAssertEqual(turn.files, 1, "a file edited twice is one, and an edit that failed changed none")
    XCTAssertEqual([turn.added, turn.removed], [diff.added * 2, diff.removed * 2])
  }
}
