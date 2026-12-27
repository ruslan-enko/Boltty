import XCTest
@testable import Boltty

@MainActor
final class StatusBarControllerTests: XCTestCase {
  func testTheSameSnapshotDoesNotRebuildTheMenu() {
    let controller = StatusBarController()
    controller.install()
    defer { controller.remove() }
    let running = StatusBarSnapshot(iconState: .attention, accessibilityLabel: "Boltty — unread chats")
    controller.apply(snapshot: running)
    let built = controller.menuItemsForTesting.first

    controller.apply(snapshot: running)
    XCTAssertTrue(controller.menuItemsForTesting.first === built, "an unchanged snapshot is a no-op")

    controller.apply(snapshot: .idle)
    XCTAssertFalse(controller.menuItemsForTesting.first === built, "a changed one redraws")
  }

  func testAnOpenMenuIsBuiltAnewOnlyOnceItCloses() async throws {
    let controller = StatusBarController()
    controller.install()
    defer { controller.remove() }
    controller.live = TrayMenuItems()
    let open = try XCTUnwrap(controller.menuItemsForTesting.first?.menu)

    controller.menuWillOpen(open)
    controller.apply(snapshot: StatusBarSnapshot(iconState: .attention, accessibilityLabel: "Boltty — unread chats"))
    XCTAssertTrue(controller.menuItemsForTesting.first?.menu === open, "the rows on screen go on being read again")

    controller.menuDidClose(open)
    XCTAssertTrue(controller.menuItemsForTesting.first?.menu === open, "a pressed row's action is still to come")
    for _ in 0..<100 where controller.menuItemsForTesting.first?.menu === open { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertFalse(controller.menuItemsForTesting.first?.menu === open)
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
    XCTAssertEqual(titles.firstIndex(of: "Settings…").map { $0 + 1 },
                   titles.firstIndex(of: "Download Boltty 0.2.0…"), "it stands right under Settings")
  }
}
