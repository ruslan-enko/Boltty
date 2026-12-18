import XCTest
@testable import Boltty

final class RegionQuestionTests: XCTestCase {
  private let area = CGRect(x: 100, y: 100, width: 200, height: 120)

  private func drawn() -> RegionQuestion {
    var question = RegionQuestion()
    question.beginDrawing()
    question.draw(area)
    _ = question.finishDrawing(minimumSide: 20, inChat: false)
    return question
  }

  func testARegionTooSmallIsNoQuestion() {
    var question = RegionQuestion()
    question.beginDrawing()
    question.draw(CGRect(x: 0, y: 0, width: 8, height: 200))
    XCTAssertEqual(question.finishDrawing(minimumSide: 20, inChat: false), .tooSmall)
    XCTAssertNil(question.frame)
  }

  func testTheFirstRegionIsReadyAndALaterOneRedrawn() {
    var question = RegionQuestion()
    question.beginDrawing()
    question.draw(area)
    XCTAssertEqual(question.finishDrawing(minimumSide: 20, inChat: false), .ready)
    XCTAssertEqual(question.frame, area)
    question.beginDrawing()
    question.draw(area.offsetBy(dx: 40, dy: 0))
    XCTAssertEqual(question.finishDrawing(minimumSide: 20, inChat: false), .redrawn)
  }

  func testOverAChatARegionIsACard() {
    var question = RegionQuestion()
    question.beginDrawing()
    question.draw(area)
    XCTAssertEqual(question.finishDrawing(minimumSide: 20, inChat: true), .card(area))
    XCTAssertFalse(question.asks(inChat: true))
  }

  func testARegionIsMovedOnlyOnceDrawn() {
    var question = RegionQuestion()
    question.beginDrawing()
    question.move(area)
    XCTAssertNil(question.region)
    question = drawn()
    question.move(area.offsetBy(dx: 10, dy: 10))
    XCTAssertEqual(question.frame, area.offsetBy(dx: 10, dy: 10))
  }

  func testAnEndedQuestionHoldsNoRegion() {
    var question = drawn()
    XCTAssertTrue(question.canCancel)
    question.end()
    XCTAssertFalse(question.isActive)
    XCTAssertNil(question.region)
  }
}
