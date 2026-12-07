import XCTest
@testable import Boltty

@MainActor
final class ScreenGrabTests: XCTestCase {
  private struct Refused: Error {}

  func testAFreezeThatFailsSaysSoAndEndLetsTheScreenGo() async {
    let grab = ScreenGrab(freeze: { _ in throw Refused() }, primaryHeight: { 900 })
    let failed = expectation(description: "failure")
    grab.begin(
      display: 1, screenHeight: 900, cancelsReading: true,
      onFrozen: { _, _ in XCTFail("nothing was frozen") },
      onFailure: { error in
        XCTAssertTrue(error is Refused)
        failed.fulfill()
      })
    XCTAssertTrue(grab.isActive)
    await fulfillment(of: [failed], timeout: 2)
    grab.end()
    XCTAssertFalse(grab.isActive)
  }

  func testAQuestionWithNothingFrozenHasNoSelection() async {
    let grab = ScreenGrab(freeze: { _ in throw Refused() }, primaryHeight: { 900 })
    let question = await grab.question(about: CGRect(x: 0, y: 0, width: 10, height: 10), waitingForWords: 0)
    XCTAssertNil(question)
  }

  func testTheSameRegionIsReadOnce() {
    let grab = ScreenGrab(freeze: { _ in throw Refused() }, primaryHeight: { 900 })
    let region = CGRect(x: 0, y: 0, width: 10, height: 10)
    let first = grab.read(region, readsLabels: true)
    XCTAssertTrue(grab.read(region, readsLabels: true) === first)
    XCTAssertTrue(grab.isCurrent(first))
    XCTAssertFalse(grab.isCurrent(grab.read(region.offsetBy(dx: 5, dy: 0), readsLabels: true)) && grab.isCurrent(first))
  }
}
