import XCTest
@testable import Boltty

final class CardAnsweringTests: XCTestCase {
  private func question(multiple: Bool = false, custom: Bool = false) -> AgentQuestion {
    AgentQuestion(
      kind: .question, requestID: "q", header: nil, prompt: "Which upscaler?",
      options: ["Upscayl", "Topaz", "Real-ESRGAN"].map { .init(label: $0, detail: nil) },
      allowsMultiple: multiple, allowsCustom: custom)
  }

  private let permission = AgentQuestion(
    kind: .permission, requestID: "p", header: nil, prompt: "Run this command?", detail: "ls",
    options: [
      .init(label: "Allow Once", detail: nil, value: PermissionDecision.once.rawValue),
      .init(label: "Deny", detail: nil, value: PermissionDecision.reject.rawValue),
    ], allowsMultiple: false, allowsCustom: false)

  private func plan(_ answers: [PlanAnswer]) -> AgentQuestion {
    AgentQuestion(
      kind: .plan, requestID: "pl", header: nil, prompt: "Plan",
      options: answers.map { .init(label: $0.rawValue, detail: nil, value: $0.rawValue) },
      allowsMultiple: false, allowsCustom: false)
  }

  func testMovingChoosesWhereOneAnswerIsAllowedAndStopsAtTheEnds() {
    var card = CardAnswering(question())
    XCTAssertTrue(card.walkOptions(by: 1))
    XCTAssertEqual(card.chosen, [1])
    _ = card.walkOptions(by: 99)
    XCTAssertEqual(card.focused, 2)
    XCTAssertEqual(card.confirm(), .answer(.choices(["Real-ESRGAN"])))
    _ = card.walkOptions(by: -99)
    XCTAssertEqual(card.focused, 0)
  }

  func testSeveralAnswersStartEmptyAndRefuseAnEmptyReturn() {
    var card = CardAnswering(question(multiple: true))
    _ = card.walkOptions(by: 1)
    XCTAssertTrue(card.chosen.isEmpty)
    guard case .refuse = card.confirm() else { return XCTFail("nothing was chosen") }
    XCTAssertTrue(card.toggle())
    XCTAssertEqual(card.press(0), .wait, "a press ticks, it does not send")
    XCTAssertEqual(card.confirm(), .answer(.choices(["Upscayl", "Topaz"])))
  }

  func testTypedWordsAnswerOnlyWhereTheQuestionTakesThem() {
    var open = CardAnswering(question(custom: true), typed: "  waifu2x \n")
    XCTAssertNil(open.litOption)
    XCTAssertEqual(open.confirm(), .answer(.choices(["waifu2x"])))
    var closed = CardAnswering(question(), typed: "waifu2x")
    XCTAssertEqual(closed.litOption, 0)
    guard case .refuse = closed.confirm() else { return XCTFail("words are not one of its options") }
  }

  func testFilesAnswerNothing() {
    var card = CardAnswering(question(custom: true), typed: "this one")
    guard case .refuse = card.confirm(hasAttachments: true) else { return XCTFail("a file is no answer") }
  }

  func testWordsOnAPermissionRefuseItAndKeepTheArrows() {
    var card = CardAnswering(permission, typed: "use rg")
    XCTAssertTrue(card.wordsRefuse)
    XCTAssertFalse(card.walkButtons(by: 1), "the arrows belong to the words")
    XCTAssertEqual(card.confirm(), .answer(.permission(.reject, words: "use rg")))
  }

  func testASentAnswerIsNotSentAgainUntilItIsSettled() {
    var card = CardAnswering(permission)
    XCTAssertEqual(card.confirm(), .answer(.permission(.once)))
    XCTAssertEqual(card.press(1), .wait)
    card.settle()
    XCTAssertEqual(card.press(1), .answer(.permission(.reject)))
  }

  func testReturnNeverWalksToAnAnswerThatQuitsThePlan() {
    var card = CardAnswering(plan([.approve, .requestChanges, .quit]))
    XCTAssertTrue(card.walkButtons(by: 1))
    XCTAssertTrue(card.walkButtons(by: 1))
    XCTAssertEqual(card.focused, 1)
    XCTAssertEqual(card.press(2), .answer(.plan(.quit)))
  }

  func testWordsGoWithThePlanAnswerThatTakesThemElseAsAMessage() {
    var asks = CardAnswering(plan([.approve, .requestChanges, .quit]), typed: "smaller steps")
    XCTAssertEqual(asks.press(1), .answer(.plan(.requestChanges, words: "smaller steps")))
    var ended = CardAnswering(plan([.proceed]), typed: "smaller steps")
    XCTAssertEqual(ended.confirm(), .message)
  }
}
