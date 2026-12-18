import AppKit
import XCTest
@testable import Boltty

final class AskBolttyPointTests: XCTestCase {
  func testATagIsReadInTheThousandsAcrossThePicture() {
    let point = AskBolttyPoint.parse(#"<point x="420" y="310" label="Share"/>"#)
    XCTAssertEqual(point, AskBolttyPoint(x: 0.42, y: 0.31, label: "Share"))
  }

  func testUnquotedValuesSingleQuotesAndFractionsAreReadToo() {
    XCTAssertEqual(AskBolttyPoint.parse("<point x=250 y=750/>"), AskBolttyPoint(x: 0.25, y: 0.75, label: nil))
    XCTAssertEqual(AskBolttyPoint.parse("<point x='100' y='900' label='Mail'>"),
                   AskBolttyPoint(x: 0.1, y: 0.9, label: "Mail"))
    XCTAssertEqual(AskBolttyPoint.parse(#"<point x="0.5" y="0.25"/>"#), AskBolttyPoint(x: 0.5, y: 0.25, label: nil))
  }

  func testATagThatDoesNotSayWhereIsNoPointAndOneOffThePictureIsKeptOnIt() {
    XCTAssertNil(AskBolttyPoint.parse(#"<point label="Share"/>"#))
    XCTAssertNil(AskBolttyPoint.parse(#"<point x="here" y="1"/>"#))
    XCTAssertEqual(AskBolttyPoint.parse(#"<point x="1400" y="-20"/>"#)?.x, 1)
    XCTAssertEqual(AskBolttyPoint.parse(#"<point x="1400" y="-20"/>"#)?.y, 0)
  }

  func testEveryTagIsFoundInOrderAndOnlyThoseThatSayWhere() {
    let answer = #"<point x="100" y="100"/>Open File. <point label="nowhere"/>Then <point x="900" y="50"/>Export."#
    XCTAssertEqual(AskBolttyPoint.all(in: answer).map(\.x), [0.1, 0.9])
  }

  func testAPointLandsOnTheScreenThePictureWasTakenOf() {
    let frame = CGRect(x: 200, y: 100, width: 1000, height: 500)
    XCTAssertEqual(AskBolttyPoint(x: 0, y: 0).location(in: frame), CGPoint(x: 200, y: 600))
    XCTAssertEqual(AskBolttyPoint(x: 0.5, y: 0.5).location(in: frame), CGPoint(x: 700, y: 350))
    XCTAssertEqual(AskBolttyPoint(x: 1, y: 1).location(in: frame), CGPoint(x: 1200, y: 100))
  }

  func testTheCardShowsTheAnswerWithoutItsTags() {
    XCTAssertEqual(
      AskBolttyPoint.stripped(#"<point x="10" y="20" label="Share"/>Click Share. <point x="1" y="2"/>Then Mail."#),
      "Click Share. Then Mail.")
    let message = ConversationMessage(
      id: "a", role: .agent, createdAt: Date(),
      parts: [.text(TextPart(id: "t", kind: .text, text: #"Click <point x="10" y="20"/>Share."#))])
    XCTAssertEqual(message.copyableText, "Click Share.")
  }

  func testAPieceGivesBackItsWordsAndTheTagsItCarried() {
    let piece = AskBolttyPoint.marker(0) + "Click Share in the top right."
    XCTAssertEqual(AskBolttyPoint.split(piece).text, "Click Share in the top right.")
    XCTAssertEqual(AskBolttyPoint.split(piece).points, [0])
    XCTAssertEqual(AskBolttyPoint.split(AskBolttyPoint.marker(3)).text, "")
    XCTAssertEqual(AskBolttyPoint.split(AskBolttyPoint.marker(3)).points, [3])
    XCTAssertEqual(AskBolttyPoint.split("No tags.").points, [])
  }

  func testSpeakableTextKeepsAMarkerWhereEachTagStoodAndSaysNoneOfIt() {
    let answer = #"<point x="900" y="40" label="Share"/>Click Share. <point x="500" y="500"/>Then pick Mail."#
    XCTAssertEqual(SpokenText.speakable(answer), "Click Share. Then pick Mail.")
    let kept = SpokenText.speakable(answer, keepingPoints: true)
    var chunker = SentenceChunker()
    let pieces = (chunker.append(kept + "\n") + chunker.finish()).map(AskBolttyPoint.split)
    XCTAssertEqual(pieces.map(\.text), ["Click Share.", "Then pick Mail."])
    XCTAssertEqual(pieces.map(\.points), [[0], [1]], "each sentence carries the tag before it")
  }

  func testATagStillArrivingIsNotSaid() {
    XCTAssertEqual(SpokenText.speakable(#"Click Share. <point x="9"#), "Click Share.")
    XCTAssertEqual(SpokenText.speakable("Click Share. <poi"), "Click Share.")
    XCTAssertEqual(SpokenText.speakable("Click Share. <"), "Click Share.")
    XCTAssertEqual(SpokenText.speakable("If a < b"), "If a < b", "a less-than is not a tag")
  }

}

@MainActor
final class AskBolttyStepHintsTests: XCTestCase {
  func testStepsSayWhichOneAndThatAClickGoesOn() {
    XCTAssertEqual(AskBolttyController.stepHints(guiding: false, number: 2), [])
    let hints = AskBolttyController.stepHints(guiding: true, number: 2)
    XCTAssertEqual(hints.map(\.words), ["Step 2", "Click to go on", "Stop"])
    XCTAssertEqual(hints.last?.key, "esc")
  }
}
