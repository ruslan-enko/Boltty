import XCTest
@testable import Boltty

final class AskBolttyStepsTests: XCTestCase {
  private let spot = AskBolttyPoint(x: 0.5, y: 0.5, label: nil)

  func testTheFirstStepWithWordsIsShownAtOnce() {
    var steps = AskBolttySteps()
    XCTAssertEqual(steps.add("Open File", target: spot), 0)
    XCTAssertTrue(steps.isGuiding)
    XCTAssertEqual(steps.show(0)?.words, "Open File")
    XCTAssertNil(steps.add("Choose Export", target: spot), "a later step waits for a click")
  }

  func testAStepWhoseWordsAreStillStreamingWaitsForThem() {
    var steps = AskBolttySteps()
    XCTAssertNil(steps.add("", target: spot))
    XCTAssertNil(steps.show(0))
    let filled = steps.fillLast("Open File")
    XCTAssertTrue(filled.took)
    XCTAssertEqual(filled.show, 0)
  }

  func testWordsAfterAFilledStepAreNotTaken() {
    var steps = AskBolttySteps()
    _ = steps.add("Open File", target: spot)
    XCTAssertFalse(steps.fillLast("More words").took)
  }

  func testAClickShowsTheNextStepAndEndsAfterTheLast() {
    var steps = AskBolttySteps()
    _ = steps.add("One", target: spot)
    _ = steps.show(0)
    _ = steps.add("Two", target: spot)
    XCTAssertEqual(steps.next(turnIsWorking: true), .show(1))
    XCTAssertEqual(steps.next(turnIsWorking: true), .ignore, "a second click before the step shows")
    _ = steps.show(1)
    XCTAssertEqual(steps.next(turnIsWorking: true), .wait, "more steps may still come")
    XCTAssertTrue(steps.turnEnded())
    XCTAssertFalse(steps.isGuiding)
  }

  func testAClickPastTheLastStepOfAFinishedTurnEndsTheGuide() {
    var steps = AskBolttySteps()
    _ = steps.add("One", target: spot)
    _ = steps.show(0)
    XCTAssertEqual(steps.next(turnIsWorking: false), .end)
  }

  func testATurnEndingBeforeTheLastStepKeepsGuiding() {
    var steps = AskBolttySteps()
    _ = steps.add("One", target: spot)
    _ = steps.show(0)
    _ = steps.add("Two", target: spot)
    XCTAssertFalse(steps.turnEnded())
    XCTAssertTrue(steps.isGuiding)
  }

  func testTheSpokenFeedGivesOnlyNewSentences() {
    var feed = AskBolttySpokenFeed()
    XCTAssertFalse(feed.hasBegun)
    let first = feed.take("It is in the File menu. Then")
    XCTAssertTrue(feed.hasBegun)
    let second = feed.take("It is in the File menu. Then choose Export.")
    let rest = feed.finish()
    XCTAssertEqual((first + second + rest).joined(separator: " "), "It is in the File menu. Then choose Export.")
  }
}
