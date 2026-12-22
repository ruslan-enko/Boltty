import AppKit
import XCTest
@testable import Boltty

@MainActor
final class AppThemeTests: XCTestCase {
  private let ink = NSColor.themed(light: .black, dark: .white)

  override func tearDown() async throws {
    NSApp.appearance = AppTheme.dark.appearance
    try await super.tearDown()
  }

  func testTheThemeIsTheMacsUntilOneIsChosen() {
    let defaults = isolatedDefaults()
    XCTAssertEqual(AppTheme.chosen(defaults: defaults), .auto)
    XCTAssertNil(AppTheme.auto.appearance)
    defaults.set("sepia", forKey: AppTheme.storageKey)
    XCTAssertEqual(AppTheme.chosen(defaults: defaults), .auto)
  }

  func testAChosenThemeIsWornAtOnceAndAfterARelaunch() {
    let defaults = isolatedDefaults()
    let wearer = AppThemeWearer.shared
    wearer.choose(.light, defaults: defaults)
    XCTAssertEqual(NSApp.effectiveAppearance.isDark, false)
    NSApp.appearance = AppTheme.dark.appearance
    wearer.start(defaults: defaults)
    XCTAssertEqual(NSApp.effectiveAppearance.isDark, false)
    wearer.choose(.auto, defaults: defaults)
    XCTAssertNil(NSApp.appearance)
  }

  func testPaintedLayersFollowTheThemeInAnOpenWindow() {
    let defaults = isolatedDefaults()
    AppThemeWearer.shared.choose(.dark, defaults: defaults)
    AppThemeWearer.shared.start(defaults: defaults)
    let window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 80, height: 80), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let follows = CALayer(), stays = NSView()
    let content = NSView()
    content.wantsLayer = true
    window.contentView = content
    content.layer?.addSublayer(follows)
    stays.wantsLayer = true
    stays.appearance = AppTheme.dark.appearance
    content.addSubview(stays)
    follows.paint(ink)
    stays.layer?.paint(ink, .borderColor)
    XCTAssertEqual(white(follows.backgroundColor), 1)
    AppThemeWearer.shared.choose(.light, defaults: defaults)
    XCTAssertEqual(white(follows.backgroundColor), 0)
    XCTAssertEqual(white(stays.layer?.borderColor), 1)
    window.close()
  }

  private func white(_ color: CGColor?) -> CGFloat? {
    color.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB)?.redComponent
  }
}
