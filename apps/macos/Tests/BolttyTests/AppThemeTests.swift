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

  func testAPanelHiddenWhileTheThemeChangesComesBackInTheNewOne() throws {
    let defaults = isolatedDefaults()
    for shown in [true, false] {
      AppThemeWearer.shared.choose(.light, defaults: defaults)
      AppThemeWearer.shared.start(defaults: defaults)
      let host = PaletteGlassHost(content: NSView(), cornerRadius: 26, style: .bolttyAIPrompt)
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 540, height: 92), styleMask: .borderless, backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = NSView()
      window.contentView?.addSubview(host)
      host.frame = CGRect(x: 0, y: 0, width: 540, height: 92)
      window.orderFrontRegardless()
      window.contentView?.layoutSubtreeIfNeeded()
      if !shown { window.orderOut(nil) }
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      AppThemeWearer.shared.choose(.dark, defaults: defaults)
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      window.orderFrontRegardless()
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      let layer = try XCTUnwrap(window.contentView?.layer)
      XCTAssertEqual(stale(in: layer), [], "shown: \(shown)")
      window.close()
    }
  }

  func testAViewOutOfTheWindowWhileTheThemeChangesComesBackInTheNewOne() {
    let defaults = isolatedDefaults()
    AppThemeWearer.shared.choose(.light, defaults: defaults)
    AppThemeWearer.shared.start(defaults: defaults)
    let card = NSView(), well = NSView()
    card.wantsLayer = true
    well.wantsLayer = true
    card.addSubview(well)
    well.layer?.paint(ink)
    XCTAssertEqual(white(well.layer?.backgroundColor), 0)
    AppThemeWearer.shared.choose(.dark, defaults: defaults)
    XCTAssertEqual(white(well.layer?.backgroundColor), 1)
  }

  private func stale(in layer: CALayer) -> [String] {
    var found: [String] = []
    for place in CALayer.Paint.allCases {
      guard let kept = layer.value(forKey: "boltty.paint.\(place.rawValue)") as? NSColor else { continue }
      var wanted: CGColor?
      AppTheme.dark.appearance?.performAsCurrentDrawingAppearance { wanted = kept.cgColor }
      let drawn = layer.value(forKey: place.rawValue).map { $0 as! CGColor }
      if drawn != wanted { found.append("\(place.rawValue) \(String(describing: drawn))") }
    }
    return found + (layer.sublayers ?? []).flatMap(stale(in:))
  }

  private func white(_ color: CGColor?) -> CGFloat? {
    color.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB)?.redComponent
  }
}
