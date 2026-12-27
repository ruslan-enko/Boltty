import XCTest
@testable import Boltty

final class AgentFailureReportTests: XCTestCase {
  private func preview(
    state: AgentReportedState?,
    notice: String? = nil,
    messages: [ConversationMessage] = [],
    question: AgentQuestion? = nil,
    retryPrompt: String? = nil,
    agent: AgentId = .opencode
  ) -> BolttyAISessionPreview {
    BolttyAISessionPreview(
      id: UUID(),
      title: "A chat",
      agent: agent,
      state: state,
      body: "",
      question: question,
      messages: messages,
      notice: notice,
      retryPrompt: retryPrompt
    )
  }

  private func failed(
    name: String,
    message: String,
    id: String = "m1"
  ) -> ConversationMessage {
    ConversationMessage(
      id: id,
      role: .agent,
      createdAt: Date(timeIntervalSince1970: 0),
      parts: [],
      failure: MessageFailure(name: name, message: message)
    )
  }

  private func agent(id: String) -> ConversationMessage {
    ConversationMessage(
      id: id,
      role: .agent,
      createdAt: Date(timeIntervalSince1970: 1),
      parts: []
    )
  }

  private func user(id: String) -> ConversationMessage {
    ConversationMessage(
      id: id,
      role: .user,
      createdAt: Date(timeIntervalSince1970: 1),
      parts: []
    )
  }

  func testAFinishedTurnWithNothingWrongHasNoCard() {
    XCTAssertNil(AgentFailureReport.make(from: preview(state: .finished)))
  }

  func testARunningTurnNeverDrawsTheCard() {
    XCTAssertNil(
      AgentFailureReport.make(
        from: preview(state: .running, notice: "Something did not take.")
      ),
      "a notice mid-turn belongs in the transient error line, not in a card saying the turn is over"
    )
  }

  func testAnOpenQuestionIsNotAFailure() {
    let question = AgentQuestion(
      kind: .question,
      requestID: "q1",
      header: "Pick",
      prompt: "Which?",
      options: [AgentQuestion.Option(label: "A", detail: nil, value: "A")],
      allowsMultiple: false,
      allowsCustom: false
    )
    XCTAssertNil(
      AgentFailureReport.make(from: preview(state: .blocked, question: question))
    )
  }

  func testTheSentenceIsBolttysAndTheCLIsWordsAreInTheDetails() throws {
    let report = try XCTUnwrap(
      AgentFailureReport.make(
        from: preview(
          state: .failed,
          notice: "Grok: unknown flag: --output-format"
        )
      )
    )
    XCTAssertEqual(report.words.title, AgentFailureReport.unfinished)
    XCTAssertFalse(
      report.words.spoken.contains("--output-format"),
      "the CLI's own line must never be the sentence"
    )
    XCTAssertEqual(report.details, "Grok: unknown flag: --output-format")
  }

  func testAFailedMessageIsEvidenceEvenWithoutANotice() throws {
    let report = try XCTUnwrap(
      AgentFailureReport.make(
        from: preview(state: .finished, messages: [failed(name: "ProviderError", message: "429")])
      )
    )
    XCTAssertEqual(report.details, "ProviderError: 429")
  }

  func testAnInterruptIsNotAFailure() {
    XCTAssertNil(
      AgentFailureReport.make(
        from: preview(
          state: .finished,
          messages: [failed(name: "MessageAbortedError", message: "aborted")]
        )
      )
    )
  }

  func testAnInterruptedOpenCode2TurnIsNotAFailure() {
    XCTAssertNil(
      AgentFailureReport.make(
        from: preview(
          state: .finished,
          messages: [failed(name: "aborted", message: "Step interrupted")]
        )
      )
    )
  }

  func testEveryPieceOfEvidenceIsKeptInOrder() throws {
    let report = try XCTUnwrap(
      AgentFailureReport.make(
        from: preview(
          state: .failed,
          notice: "Boltty could not reach OpenCode.",
          messages: [
            failed(name: "First", message: "one", id: "m1"),
            failed(name: "Second", message: "two", id: "m2"),
          ]
        )
      )
    )
    XCTAssertEqual(
      report.details,
      "Boltty could not reach OpenCode.\n\nFirst: one\n\nSecond: two"
    )
  }

  func testARepeatedNameIsNotPrintedTwice() throws {
    let report = try XCTUnwrap(
      AgentFailureReport.make(
        from: preview(state: .failed, messages: [failed(name: "boom", message: "boom")])
      )
    )
    XCTAssertEqual(report.details, "boom")
  }

  func testAFailureWithNothingToShowStillOpensOntoAnExplanation() throws {
    let report = try XCTUnwrap(AgentFailureReport.make(from: preview(state: .failed)))
    XCTAssertFalse(report.details.isEmpty, "a disclosure onto nothing is worse than no disclosure")
  }

  func testRetryIsOfferedOnlyWhenThereIsAPromptToSendAgain() throws {
    let without = try XCTUnwrap(AgentFailureReport.make(from: preview(state: .failed)))
    XCTAssertFalse(without.canRetry)

    let with = try XCTUnwrap(
      AgentFailureReport.make(from: preview(state: .failed, retryPrompt: "Check my SSD"))
    )
    XCTAssertTrue(with.canRetry)
    XCTAssertEqual(with.retryPrompt, "Check my SSD")
  }

  func testAFailureFollowedByALaterReplyDrawsNoCard() {
    XCTAssertNil(
      AgentFailureReport.make(
        from: preview(
          state: .finished,
          messages: [
            failed(
              name: "provider.invalid-output",
              message: "The provider response ended unexpectedly.",
              id: "m1"
            ),
            agent(id: "m2"),
          ]
        )
      )
    )
  }

  func testAStopAfterAFailureDrawsNoCard() {
    XCTAssertNil(
      AgentFailureReport.make(
        from: preview(
          state: .finished,
          messages: [
            failed(name: "provider.invalid-output", message: "ended", id: "m1"),
            failed(name: "aborted", message: "Step interrupted", id: "m2"),
          ]
        )
      )
    )
  }

  func testATurnCutOffByAQuitSaysSoAndOffersToGoOn() throws {
    var cut = preview(state: .failed, messages: [user(id: "m1")])
    cut.cutOffByQuit = true
    let report = try XCTUnwrap(AgentFailureReport.make(from: cut))
    XCTAssertEqual(report.words.spoken, "Boltty quit while this turn ran")
    XCTAssertEqual(report.kind, .quit)
    XCTAssertEqual(report.details, "")
    XCTAssertEqual(report.retryPrompt, AgentFailureReport.continueRequest)
  }

  func testDetailsHoldOnlyTheLatestTurnsFailures() throws {
    let report = try XCTUnwrap(
      AgentFailureReport.make(
        from: preview(
          state: .failed,
          messages: [
            user(id: "u1"),
            failed(name: "old", message: "first turn", id: "m1"),
            user(id: "u2"),
            failed(name: "new", message: "second turn", id: "m2"),
          ]
        )
      )
    )
    XCTAssertEqual(report.details, "new: second turn")
  }

  func testANewerUserMessageAloneKeepsTheCard() throws {
    let report = try XCTUnwrap(
      AgentFailureReport.make(
        from: preview(
          state: .finished,
          messages: [
            failed(name: "provider.invalid-output", message: "ended", id: "m1"),
            user(id: "m2"),
          ]
        )
      )
    )
    XCTAssertEqual(report.details, "provider.invalid-output: ended")
  }

  func testAFailureOnTheLatestTurnStillDrawsTheCard() throws {
    let report = try XCTUnwrap(
      AgentFailureReport.make(
        from: preview(
          state: .finished,
          messages: [
            agent(id: "m1"),
            failed(name: "boom", message: "bang", id: "m2"),
          ]
        )
      )
    )
    XCTAssertEqual(report.details, "boom: bang")
  }

  func testAKnownCauseIsNamedInTheSentence() throws {
    let signedOut = try XCTUnwrap(AgentFailureReport.make(from: preview(
      state: .failed, messages: [failed(name: "auth", message: "Invalid API key · Please run /login")]
    )))
    XCTAssertEqual(signedOut.words.title, "OpenCode is signed out")
    XCTAssertEqual(AgentFailureReport.reason(in: ["API Error: 529 overloaded_error"]), .busy)
    XCTAssertEqual(AgentFailureReport.reason(in: ["fetch failed: ENOTFOUND api.anthropic.com"]), .offline)
    XCTAssertEqual(AgentFailureReport.reason(in: ["The agent stopped unexpectedly (status 1)."]), .stopped)
    XCTAssertNil(AgentFailureReport.reason(in: ["Grok: unknown flag: --output-format"]))
  }

  func testASpentLimitOffersTheNextAgentAndNoRetry() throws {
    var spent = preview(state: .failed, retryPrompt: "Fix it")
    spent.messages = [ConversationMessage(
      id: "m1", role: .agent, createdAt: Date(timeIntervalSince1970: 0), parts: [],
      failure: MessageFailure(
        name: "limit", message: "used up", rateLimit: RateLimitHit(resetsAt: Date().addingTimeInterval(3600))))]
    spent.nextAgent = .codex
    let report = try XCTUnwrap(AgentFailureReport.make(from: spent))
    XCTAssertEqual(report.handOver, .codex)
    XCTAssertEqual(report.kind, .limit)
    XCTAssertFalse(report.canRetry, "a retry before the reset fails again")

    spent.nextAgent = nil
    let alone = try XCTUnwrap(AgentFailureReport.make(from: spent))
    XCTAssertNil(alone.handOver)
    XCTAssertFalse(alone.canRetry)
    XCTAssertNotNil(alone.retryReturns, "Retry comes back at the reset")
  }

  func testASpentLimitOffersToGoOnAtTheReset() throws {
    let reset = Date().addingTimeInterval(3600)
    var spent = preview(state: .failed, retryPrompt: "Fix it")
    spent.messages = [ConversationMessage(
      id: "m1", role: .agent, createdAt: Date(timeIntervalSince1970: 0), parts: [],
      failure: MessageFailure(name: "limit", message: "used up", rateLimit: RateLimitHit(resetsAt: reset)))]
    spent.canResume = true
    let offered = try XCTUnwrap(AgentFailureReport.make(from: spent))
    XCTAssertEqual(offered.resumesAt, reset)
    XCTAssertFalse(offered.resumes)
    XCTAssertNil(offered.words.hint, "Continue at… already says when the limit is back")

    spent.resumesAt = reset
    let armed = try XCTUnwrap(AgentFailureReport.make(from: spent))
    XCTAssertTrue(armed.resumes)
    XCTAssertTrue(armed.words.title.contains("Goes on by itself"))

    spent.resumesAt = nil
    spent.canResume = false
    let still = try XCTUnwrap(AgentFailureReport.make(from: spent))
    XCTAssertNil(still.resumesAt, "Ask Boltty does not wait")
    XCTAssertTrue(still.words.hint?.hasPrefix("Back at ") == true)
  }

  func testAnyFailureOffersTheNextAgentBesideRetry() throws {
    var broke = preview(state: .failed, retryPrompt: "Fix it")
    broke.messages = [failed(name: "boom", message: "bang")]
    broke.nextAgent = .codex
    let report = try XCTUnwrap(AgentFailureReport.make(from: broke))
    XCTAssertEqual(report.handOver, .codex)
    XCTAssertTrue(report.canRetry, "another agent is a way out, not the only one")
    XCTAssertEqual(report.otherAgents, [])

    broke.forkAgents = [.codex, .grok]
    XCTAssertEqual(try XCTUnwrap(AgentFailureReport.make(from: broke)).otherAgents, [.grok])
  }

  func testASignedOutAgentOffersItsSignInCommandAndNoRetry() throws {
    var signedOut = preview(state: .failed, retryPrompt: "Fix it", agent: .claude)
    signedOut.messages = [failed(name: "auth", message: "Invalid API key · Please run /login")]
    let report = try XCTUnwrap(AgentFailureReport.make(from: signedOut))
    XCTAssertEqual(report.signInCommand, AgentId.claude.signInCommand)
    XCTAssertEqual(report.kind, .signIn)
    XCTAssertFalse(report.canRetry, "a retry before signing in fails again")
  }
}
