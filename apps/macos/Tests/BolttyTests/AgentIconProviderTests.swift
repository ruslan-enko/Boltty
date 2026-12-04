import AppKit
import XCTest
@testable import Boltty

@MainActor
final class AgentIconProviderTests: XCTestCase {
  func testImageIsTemplateForEveryAgent() {
    for agent in AgentId.allCases {
      let image = AgentIconProvider.image(for: agent)
      XCTAssertTrue(image.isTemplate, "isTemplate should be true for \(agent.rawValue)")
    }
  }

  func testEveryDiscoverableAgentShipsItsOwnArtwork() {
    for agent in AgentId.discoverableCases {
      XCTAssertNotNil(
        Bundle.main.url(
          forResource: agent.iconAssetName,
          withExtension: "svg",
          subdirectory: "AgentIcons"
        ),
        "missing AgentIcons/\(agent.iconAssetName).svg for \(agent.displayName)"
      )
    }
  }

  func testEveryIconShipsAsATemplateAtTheSizeAsked() throws {
    for icon in BolttyIcon.allCases {
      let image = try XCTUnwrap(icon.image(size: 17), "\(icon) did not ship")
      XCTAssertTrue(image.isTemplate, "\(icon)")
      XCTAssertEqual(image.size, NSSize(width: 17, height: 17), "\(icon)")
    }
  }
}
