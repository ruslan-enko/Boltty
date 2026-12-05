import XCTest
@testable import Boltty

final class PendingCardsTests: XCTestCase {
  private func question(_ kind: AgentQuestion.Kind, options: [String]) -> AgentQuestion {
    AgentQuestion(
      kind: kind, requestID: "r", header: nil, prompt: "",
      options: options.map { AgentQuestion.Option(label: $0, detail: nil) },
      allowsMultiple: false, allowsCustom: false)
  }

  func testAChosenRowBecomesTheAnswerOfItsKind() {
    XCTAssertEqual(question(.question, options: ["A"]).answer(choosing: ["A"]), .choices(["A"]))
    XCTAssertEqual(question(.permission, options: ["once"]).answer(choosing: ["once"]), .permission(.once))
    XCTAssertEqual(question(.plan, options: ["approve"]).answer(choosing: ["approve"]), .plan(.approve))
    XCTAssertNil(question(.permission, options: ["maybe"]).answer(choosing: ["maybe"]))
  }

  func testWordsRefuseThePlanByItsOwnWordsAnswer() {
    let plan = question(.plan, options: ["approve", "requestChanges", "quit"])
    XCTAssertEqual(plan.refusing(with: "smaller steps"), .plan(.requestChanges, words: "smaller steps"))
    XCTAssertEqual(
      question(.permission, options: ["once"]).refusing(with: "use pnpm"),
      .permission(.reject, words: "use pnpm"))
  }
}
