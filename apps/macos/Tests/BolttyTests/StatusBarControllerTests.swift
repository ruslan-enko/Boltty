import XCTest
@testable import Boltty

@MainActor
final class StatusBarControllerTests: XCTestCase {
  func testTheSameSnapshotDoesNotRebuildTheMenu() {
    let controller = StatusBarController()
    controller.install()
    defer { controller.remove() }
    let running = StatusBarSnapshot(iconState: .attention, accessibilityLabel: "Boltty — unread conversations")
    controller.apply(snapshot: running)
    let built = controller.menuItemsForTesting.first

    controller.apply(snapshot: running)
    XCTAssertTrue(controller.menuItemsForTesting.first === built, "an unchanged snapshot is a no-op")

    controller.apply(snapshot: .idle)
    XCTAssertFalse(controller.menuItemsForTesting.first === built, "a changed one redraws")
  }

  func testQuitCarriesNoKeyEquivalent() {
    let controller = StatusBarController()
    controller.install()
    defer { controller.remove() }

    controller.apply(snapshot: .idle)

    let quit = controller.menuItemsForTesting.first(where: { $0.title == "Quit Boltty" })
    XCTAssertNotNil(quit)
    XCTAssertEqual(quit?.keyEquivalent, "")
  }
  func testTheUpdaterRowFollowsTheOffer() {
    let controller = StatusBarController()
    controller.install()
    defer { controller.remove() }

    XCTAssertFalse(controller.menuTitlesForTesting.contains("Check for Updates…"), "not until wired")

    controller.updateOffer = .check(enabled: false)
    let check = controller.menuItemsForTesting.first(where: { $0.title == "Check for Updates…" })
    XCTAssertNotNil(check)
    XCTAssertEqual(check?.isEnabled, false, "not while a check is out")

    controller.updateOffer = .download(version: "0.2.0")
    XCTAssertFalse(controller.menuTitlesForTesting.contains("Check for Updates…"))
    let download = controller.menuItemsForTesting.first(where: { $0.title == "Download Boltty 0.2.0…" })
    XCTAssertEqual(download?.isEnabled, true)
    let titles = controller.menuTitlesForTesting
    XCTAssertEqual(titles.firstIndex(of: "Download Boltty 0.2.0…").map { $0 + 1 },
                   titles.firstIndex(of: "Settings…"), "it stands right above Settings")
  }
}
