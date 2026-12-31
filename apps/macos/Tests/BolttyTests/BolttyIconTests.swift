import AppKit
import XCTest
@testable import Boltty

@MainActor
final class BolttyIconTests: XCTestCase {
  func testEveryIconShipsAsATemplateAtTheSizeAsked() throws {
    for icon in BolttyIcon.allCases {
      let image = try XCTUnwrap(icon.image(size: 17), "\(icon) did not ship")
      XCTAssertTrue(image.isTemplate, "\(icon)")
      XCTAssertEqual(image.size, NSSize(width: 17, height: 17), "\(icon)")
    }
  }
}
