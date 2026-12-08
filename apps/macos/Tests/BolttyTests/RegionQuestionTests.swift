import XCTest
@testable import Boltty

final class RegionQuestionTests: XCTestCase {
  private let area = CGRect(x: 100, y: 100, width: 200, height: 120)

  private func drawn(takesTyping: Bool = false) -> RegionQuestion {
    var question = RegionQuestion(takesTyping: takesTyping)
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

  func testTheQuestionIsSpokenUnlessTypingIsAllowed() {
    var question = drawn()
    XCTAssertTrue(question.asksByVoice(inChat: false))
    XCTAssertFalse(question.takesEdit(saying: "where", draftIsEmpty: true))
    XCTAssertFalse(question.typeInstead(inChat: false))
    XCTAssertTrue(question.asksByVoice(inChat: false))
  }

  func testTheFirstKeyThatSaysSomethingTurnsTheOrbIntoTheField() {
    var question = drawn(takesTyping: true)
    XCTAssertFalse(question.takesEdit(saying: " ", draftIsEmpty: true), "a space says nothing")
    XCTAssertFalse(question.takesEdit(saying: nil, draftIsEmpty: true), "nor a Backspace over nothing")
    XCTAssertTrue(question.takesEdit(saying: "w", draftIsEmpty: true))
    XCTAssertTrue(question.isTyped)
    XCTAssertFalse(question.asksByVoice(inChat: false))
    XCTAssertTrue(question.takeTypingStart(), "the microphone stops once")
    XCTAssertFalse(question.takeTypingStart())
  }

  func testNothingIsTypedWhileTheQuestionIsOnItsWay() {
    var question = drawn(takesTyping: true)
    question.isAsking = true
    XCTAssertFalse(question.takesEdit(saying: "w", draftIsEmpty: true))
    XCTAssertEqual(question.hints(draftIsEmpty: true, isListening: true), [.asking])
  }

  func testAFailedMicrophoneLeavesTheFieldOnlyWhereTypingIsAllowed() {
    var spoken = drawn()
    XCTAssertFalse(spoken.typeInstead(inChat: false))
    var typed = drawn(takesTyping: true)
    XCTAssertTrue(typed.typeInstead(inChat: false))
    typed.isHandingOver = true
    typed.end()
    XCTAssertTrue(typed.takesTyping, "the setting outlives the question")
  }

  func testHintsSayWhatTheKeysDo() {
    let spoken = drawn()
    XCTAssertEqual(spoken.hints(draftIsEmpty: true, isListening: false), [.cancel])
    XCTAssertEqual(spoken.hints(draftIsEmpty: true, isListening: true), [.speakYourQuestion, .cancel])
    XCTAssertEqual(spoken.hints(draftIsEmpty: false, isListening: true), [.ask, .cancel])
    let typed = drawn(takesTyping: true)
    XCTAssertEqual(typed.hints(draftIsEmpty: true, isListening: true), [.speakOrTypeYourQuestion, .cancel])
    var deaf = typed
    deaf.hearsNothing = true
    XCTAssertEqual(deaf.hints(draftIsEmpty: true, isListening: true), [.typeYourQuestion, .cancel])
    deaf.takesTyping = false
    XCTAssertEqual(deaf.hints(draftIsEmpty: true, isListening: true), [.cancel], "only Cancel while no sound comes")
  }

  func testAQuestionHandedOverCannotBeCancelled() {
    var question = drawn()
    XCTAssertTrue(question.canCancel)
    question.isHandingOver = true
    XCTAssertFalse(question.canCancel)
    question.end()
    XCTAssertFalse(question.isActive)
    XCTAssertNil(question.region)
  }
}
