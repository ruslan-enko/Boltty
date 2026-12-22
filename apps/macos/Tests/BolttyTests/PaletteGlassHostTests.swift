import AppKit
import XCTest
@testable import Boltty

@MainActor
final class PaletteGlassHostTests: XCTestCase {

  func testCollinearControlPointsResampleToAStraightLine() throws {
    let ramp = PaletteGlassRamp.resample([
      .srgb(0, 0, 0, alpha: 1, at: 0),
      .srgb(0, 0, 0, alpha: 0.5, at: 0.5),
      .srgb(0, 0, 0, alpha: 0, at: 1),
    ])

    for stop in ramp {
      let alpha = stop.color.usingColorSpace(.sRGB)?.alphaComponent ?? 0
      XCTAssertEqual(
        alpha,
        1 - stop.location,
        accuracy: 0.01,
        "a ramp through collinear stops must not scallop between them"
      )
    }
  }

  func testOverlayStackNeverForcesAnOffscreenPass() {
    for style in [PaletteSurfaceStyle.bolttyAI, .bolttyAIPrompt] {
      let host = PaletteGlassHost(
        content: NSView(),
        cornerRadius: 49,
        style: style
      )
      host.frame = NSRect(x: 0, y: 0, width: 520, height: 98)
      host.apply(showsGlass: true)
      host.layoutSubtreeIfNeeded()

      XCTAssertTrue(host.overlayAvoidsOffscreenPassForTesting)
    }
  }

  func testASurfaceStyleCanBeSwappedOnALiveHost() {
    let host = PaletteGlassHost(
      content: NSView(), cornerRadius: 42.5, style: .bolttyAIPrompt
    )
    host.appearance = NSAppearance(named: .darkAqua)
    host.frame = NSRect(x: 0, y: 0, width: 540, height: 85)
    host.apply(showsGlass: true)
    host.layoutSubtreeIfNeeded()
    XCTAssertTrue(host.hasVerticalOverlayForTesting)

    host.apply(surfaceStyle: .bolttyAI)
    host.layoutSubtreeIfNeeded()
    XCTAssertEqual(host.surfaceStyleForTesting, .bolttyAI)
    XCTAssertFalse(host.hasVerticalOverlayForTesting, "the ramp goes with the first screen")
    XCTAssertTrue(host.verticalOverlayColorsForTesting.isEmpty)

    host.apply(surfaceStyle: .bolttyAIPrompt)
    host.layoutSubtreeIfNeeded()
    XCTAssertEqual(host.surfaceStyleForTesting, .bolttyAIPrompt)
    XCTAssertTrue(host.hasVerticalOverlayForTesting, "and comes back with it")
    XCTAssertEqual(host.verticalOverlayColorsForTesting.count, PaletteGlassRamp.resolution)
  }

  func testTheBackdropIsTheStoredOneAndARetiredOneReadsAsGlass() {
    let defaults = isolatedDefaults("backdrop")
    XCTAssertEqual(ChatBackdrop.chosen(defaults: defaults), .standard)
    for (stored, read) in [("dark", ChatBackdrop.dark), ("sky", .sky), ("black", .standard), ("matrix", .standard)] {
      defaults.set(stored, forKey: ChatBackdrop.storageKey)
      XCTAssertEqual(ChatBackdrop.chosen(defaults: defaults), read)
    }
  }
}
