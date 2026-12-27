import XCTest
@testable import Boltty

final class ScreenWindowsTests: XCTestCase {
  func testOnlyTheWindowsAPersonWouldNameAreOfferedFrontFirst() {
    let display = CGRect(x: 0, y: 0, width: 1000, height: 800)
    func window(_ app: String?, _ frame: CGRect, layer: Int = 0) -> FrozenScreen.Window {
      FrozenScreen.Window(frame: frame, app: app, title: nil, layer: layer)
    }
    let offered = FrozenScreen.Window.askable([
      window("Menu", CGRect(x: 0, y: 0, width: 1000, height: 30), layer: 24),
      window("Safari", CGRect(x: 800, y: 100, width: 600, height: 500)),
      window("Helper", CGRect(x: 10, y: 10, width: 40, height: 40)),
      window(nil, CGRect(x: 0, y: 0, width: 500, height: 500)),
      window("Notes", CGRect(x: 1200, y: 0, width: 500, height: 500)),
      window("Xcode", CGRect(x: 0, y: 40, width: 700, height: 700)),
    ], on: display)
    XCTAssertEqual(offered.map(\.app), ["Safari", "Xcode"])
    XCTAssertEqual(offered.first?.frame, CGRect(x: 800, y: 100, width: 200, height: 500), "cut to this display")
  }
}
