import XCTest
@testable import Boltty

final class ScreenGateTests: XCTestCase {
  private let zone = CGRect(x: 100, y: 100, width: 400, height: 300)
  private let chrome = CGRect(x: 80, y: 360, width: 120, height: 80)

  private func policy(key: Bool = false) -> ScreenGatePolicy {
    ScreenGatePolicy(zone: zone, chrome: [chrome], bolttyIsKey: key)
  }

  func testEverythingPassesWhileSomethingOutsideTheAreaMustBeAnswered() {
    let aside = ScreenGatePolicy(zone: zone, chrome: [chrome], bolttyIsKey: false, standsAside: true)
    XCTAssertEqual(aside.decide(.pointer, at: CGPoint(x: 10, y: 10)), .pass(ignoresMouse: true))
    XCTAssertEqual(aside.decide(.key, at: nil), .pass(ignoresMouse: true))
  }

  func testAPointerOutsideTheAreaIsSwallowed() {
    let decision = policy().decide(.pointer, at: CGPoint(x: 10, y: 10))
    XCTAssertEqual(decision, .swallow)
  }

  func testAPointerInsideTheAreaPassesThrough() {
    let decision = policy().decide(.pointer, at: CGPoint(x: 200, y: 200))
    XCTAssertEqual(decision, .pass(ignoresMouse: true))
  }

  func testChromePassesEvenWhereItCoversTheArea() {
    let over = CGRect(x: 150, y: 150, width: 40, height: 40)
    let decision = ScreenGatePolicy(zone: zone, chrome: [over], bolttyIsKey: false)
      .decide(.pointer, at: CGPoint(x: 160, y: 160))
    XCTAssertEqual(decision, .pass(ignoresMouse: false))
  }

  func testTheBorderCountsAsInside() {
    let decision = policy().decide(.pointer, at: CGPoint(x: 100, y: 200))
    XCTAssertEqual(decision, .pass(ignoresMouse: true))
  }

  func testAKeyOutsideIsSwallowedUnlessBolttyIsKey() {
    XCTAssertEqual(policy().decide(.key, at: CGPoint(x: 10, y: 10)), .swallow)
    XCTAssertEqual(policy(key: true).decide(.key, at: CGPoint(x: 10, y: 10)), .pass(ignoresMouse: false))
  }

  func testAKeyInsideTheAreaPasses() {
    let decision = policy().decide(.key, at: CGPoint(x: 200, y: 200))
    XCTAssertEqual(decision, .pass(ignoresMouse: true))
  }

  func testMovesAndOtherEventsOutsidePass() {
    XCTAssertEqual(policy().decide(.move, at: CGPoint(x: 10, y: 10)), .pass(ignoresMouse: false))
    XCTAssertEqual(policy().decide(.other, at: nil), .pass(ignoresMouse: false))
  }

  func testADragThatStartsOnChromeKeepsChromeUntilTheMouseComesUp() {
    var drag = ScreenGateDrag()
    let down = drag.resolve(.pointer, phase: .down, .pass(ignoresMouse: false))
    let moved = drag.resolve(.pointer, phase: .drag, .swallow)
    let up = drag.resolve(.pointer, phase: .up, .swallow)
    XCTAssertEqual(down, .pass(ignoresMouse: false))
    XCTAssertEqual(moved, .pass(ignoresMouse: false))
    XCTAssertEqual(up, .pass(ignoresMouse: false))
    XCTAssertNil(drag.held)
  }

  func testADragThatStartsInTheAreaReleasesTheMouseUpThere() {
    var drag = ScreenGateDrag()
    let down = drag.resolve(.pointer, phase: .down, .pass(ignoresMouse: true))
    let moved = drag.resolve(.pointer, phase: .drag, .swallow)
    let up = drag.resolve(.pointer, phase: .up, .swallow)
    XCTAssertEqual(down, .pass(ignoresMouse: true))
    XCTAssertEqual(moved, .swallow)
    XCTAssertEqual(up, .pass(ignoresMouse: true))
  }

  func testAScrollIsNotPartOfADrag() {
    var drag = ScreenGateDrag()
    _ = drag.resolve(.pointer, phase: .down, .pass(ignoresMouse: false))
    let scroll = drag.resolve(.pointer, phase: .instant, .swallow)
    XCTAssertEqual(scroll, .swallow)
    XCTAssertNotNil(drag.held)
  }
}
