import XCTest
@testable import Boltty

final class KeyWalkTests: XCTestCase {
  private let content = CGRect(x: 0, y: 0, width: 500, height: 2000)

  private func place(_ x: CGFloat, _ y: CGFloat, leads: Bool = false) -> KeyWalk.Place {
    KeyWalk.Place(frame: CGRect(x: x, y: y, width: 40, height: 20), leads: leads)
  }

  private func page(_ y: CGFloat) -> CGRect { CGRect(x: 0, y: y, width: 500, height: 400) }

  func testWhatStandsSideBySideIsOneLineWhateverTheOrderItCameIn() {
    let walk = KeyWalk([place(200, 102), place(0, 300), place(0, 100), place(100, 98)])
    XCTAssertEqual(walk.lines, [[2, 3, 0], [1]])
  }

  func testItIsEnteredAtTheLastLineInSight() {
    let walk = KeyWalk([place(0, 100), place(0, 300), place(0, 900)])
    XCTAssertEqual(walk.entry(in: page(0)), 1)
    XCTAssertEqual(walk.entry(in: page(1200)), 2, "with none in sight, the nearest")
    XCTAssertNil(KeyWalk([]).entry(in: page(0)))
  }

  func testALineIsEnteredAtItsLead() {
    let walk = KeyWalk([place(0, 100), place(0, 200), place(100, 200, leads: true)])
    XCTAssertEqual(walk.step(.down, from: 0, visible: page(0), content: content, reach: 120), .to(2))
    XCTAssertEqual(walk.step(.left, from: 2, visible: page(0), content: content, reach: 120), .to(1))
    XCTAssertEqual(walk.step(.left, from: 1, visible: page(0), content: content, reach: 120), .stay)
  }

  func testALongAnswerIsReadThroughOnTheWayToTheNextLine() {
    let walk = KeyWalk([place(0, 100), place(0, 1200)])
    XCTAssertEqual(walk.step(.down, from: 0, visible: page(0), content: content, reach: 120), .scroll(120))
    XCTAssertEqual(walk.step(.down, from: 0, visible: page(700), content: content, reach: 120), .to(1))
    XCTAssertEqual(walk.step(.up, from: 1, visible: page(1000), content: content, reach: 120), .scroll(-120))
  }

  func testDownPastTheLastLineLeavesOnceTheEndIsInSight() {
    let walk = KeyWalk([place(0, 1750)])
    XCTAssertEqual(walk.step(.down, from: 0, visible: page(1500), content: content, reach: 120), .scroll(120))
    XCTAssertEqual(walk.step(.down, from: 0, visible: page(1600), content: content, reach: 120), .leave)
    let top = KeyWalk([place(0, 10)])
    XCTAssertEqual(top.step(.up, from: 0, visible: page(0), content: content, reach: 120), .stay)
  }

  func testWhatIsGoneGivesWayToTheNearest() {
    XCTAssertEqual(KeyWalk([place(0, 0), place(0, 50)]).nearest(to: CGPoint(x: 20, y: 70)), 1)
  }
}
