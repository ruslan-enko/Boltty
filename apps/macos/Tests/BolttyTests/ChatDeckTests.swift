import XCTest
@testable import Boltty

final class ChatDeckTests: XCTestCase {

  private let steps = [
    PlanStep(text: "Read the rows", status: .completed),
    PlanStep(text: "Run the palette tests", status: .inProgress),
    PlanStep(text: "Edit the row view", status: .pending),
    PlanStep(text: "Run the tests again", status: .pending),
    PlanStep(text: "Update the snapshot tests", status: .pending),
    PlanStep(text: "Write a changelog line", status: .pending),
  ]

  func testThePlanListsWhatIsNotStartedThreeAtATime() {
    let plan = DeckPlan(steps: steps)
    XCTAssertEqual(plan.shown, ["Edit the row view", "Run the tests again", "Update the snapshot tests"])
    XCTAssertEqual(plan.hiddenCount, 1)
  }

  func testDroppingAStepSaysSoInOnePlainMessage() {
    var plan = DeckPlan(steps: steps)
    XCTAssertEqual(plan.drop("Update the snapshot tests"), "Skip the step 'Update the snapshot tests'.")
    XCTAssertTrue(plan.shown.contains("Update the snapshot tests"), "it stays, struck, for a beat")
    plan.forget("Update the snapshot tests")
    XCTAssertFalse(plan.order.contains("Update the snapshot tests"))
    XCTAssertNil(plan.drop("Update the snapshot tests"))
  }

  func testMovingAStepSaysWhereItGoes() {
    var plan = DeckPlan(steps: steps)
    XCTAssertEqual(
      plan.move("Run the tests again", before: "Edit the row view"),
      "Do 'Run the tests again' before 'Edit the row view'.")
    XCTAssertEqual(plan.order.prefix(2), ["Run the tests again", "Edit the row view"])
    XCTAssertEqual(
      plan.move("Run the tests again", after: "Write a changelog line"),
      "Do 'Run the tests again' after 'Write a changelog line'.")
    XCTAssertEqual(plan.order.last, "Run the tests again")
  }

  func testANoteSaysWhichStepItIsForAndWhetherItWent() {
    var plan = DeckPlan(steps: steps)
    XCTAssertEqual(
      plan.note("keep the 11 pt caption", on: "Edit the row view", delivered: true),
      "For the step 'Edit the row view': keep the 11 pt caption.")
    XCTAssertEqual(plan.notes["Edit the row view"], DeckPlan.Note(text: "keep the 11 pt caption", delivered: true))
    XCTAssertNil(plan.note("  ", on: "Edit the row view", delivered: false))
    XCTAssertNil(plan.note("words", on: "No such step", delivered: false))
  }

  func testTheAgentsNextPlanReplacesTheListAndKeepsNotesOnStepsStillThere() {
    var plan = DeckPlan(steps: steps)
    _ = plan.note("keep it short", on: "Run the tests again", delivered: false)
    _ = plan.move("Write a changelog line", before: "Edit the row view")
    var next = steps
    next[2].status = .completed
    let carried = plan.carriedOver(to: DeckPlan(steps: next))
    XCTAssertEqual(carried.shown.first, "Run the tests again", "the agent's own order comes back")
    XCTAssertEqual(carried.notes["Run the tests again"]?.text, "keep it short")
  }

  func testClaudeCodesTodoListIsAPlan() throws {
    let block = try XCTUnwrap(JSONObject(line: """
      {"type":"tool_use","id":"toolu_1","name":"TodoWrite","input":{"todos":[
        {"content":"Read the rows","status":"completed","activeForm":"Reading the rows"},
        {"content":"Run the tests","status":"in_progress","activeForm":"Running the tests"},
        {"content":"Write a changelog line","status":"pending","activeForm":"Writing it"}]}}
      """))
    guard case let .activity(row)? = ClaudeCodeFrames.toolUse(block, state: .running, at: Date(), planAsText: false)
    else { return XCTFail("an activity") }
    XCTAssertEqual(row.plan?.map(\.status), [.completed, .inProgress, .pending])
    XCTAssertEqual(DeckPlan(steps: row.plan ?? []).shown, ["Write a changelog line"])
  }
}
