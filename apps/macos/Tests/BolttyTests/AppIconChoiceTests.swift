import XCTest
@testable import Boltty

final class AppIconChoiceTests: XCTestCase {
  func testEveryChoiceSurvivesBeingStored() {
    let choices = [AppIconChoice.standard] + AgentHistory.tabOrder.map(AppIconChoice.agent)
    for choice in choices {
      XCTAssertEqual(AppIconChoice(stored: choice.stored), choice)
    }
  }

  func testAnythingElseIsStandard() {
    for stored in [nil, "", "standard", "daybreak", "agents", AgentId.pi.rawValue, AgentId.custom.rawValue] {
      XCTAssertEqual(AppIconChoice(stored: stored), .standard, "\(stored ?? "nil")")
    }
  }

  func testOnlyAgentsSwitchedOnAndHereAreOffered() {
    let on: Set = [AgentId.claude.rawValue, AgentId.codex.rawValue, AgentId.grok.rawValue]
    let here: Set = [AgentId.claude.rawValue, AgentId.opencode.rawValue]
    XCTAssertEqual(
      AppIconChoice.offered(enabled: on, installed: here, chosen: .standard), [.standard, .agent(.claude)])
    XCTAssertEqual(
      AppIconChoice.offered(enabled: on, installed: nil, chosen: .standard),
      [.standard, .agent(.claude), .agent(.codex), .agent(.grok)])
    XCTAssertEqual(
      AppIconChoice.offered(enabled: on, installed: here, chosen: .agent(.grok)),
      [.standard, .agent(.claude), .agent(.grok)], "the one worn stays in sight")
    XCTAssertEqual(AppIconChoice.offered(enabled: [], installed: here, chosen: .standard), [.standard])
  }

  func testAnAgentSwitchedOffGivesWayAndComesBack() {
    let defaults = isolatedDefaults()
    XCTAssertEqual(AppIconChoice.wornArt(defaults: defaults), .standard)
    defaults.set(AgentId.codex.rawValue, forKey: AppIconChoice.storageKey)
    let worn = AppIconChoice.wornArt(defaults: defaults)
    XCTAssertEqual(worn.name, "bloom-slate")

    var settings = AppSettings.load(defaults: defaults)
    settings.setProvider(AgentId.codex.rawValue, enabled: false)
    settings.save(defaults: defaults)
    XCTAssertEqual(AppIconChoice.wornArt(defaults: defaults), .standard)

    settings.setProvider(AgentId.codex.rawValue, enabled: true)
    settings.save(defaults: defaults)
    XCTAssertEqual(AppIconChoice.wornArt(defaults: defaults), worn)
  }

  func testTheIconFollowsItsAgentsFace() throws {
    let defaults = isolatedDefaults()
    defaults.set(AgentId.claude.rawValue, forKey: AppIconChoice.storageKey)
    var roster = MascotRoster()
    let citrus = try XCTUnwrap(MascotPalette.palette(withID: "citrus"))
    XCTAssertTrue(roster.choose(MascotLook(shape: .hex, palette: citrus), for: .claude))
    defaults.set(try JSONEncoder().encode(roster.selections), forKey: MascotRoster.storageKey)
    XCTAssertEqual(AppIconChoice.wornArt(defaults: defaults).name, "hex-citrus")
  }

  func testEveryFaceHasItsIcon() {
    for shape in MascotShape.allCases {
      for palette in MascotPalette.catalog {
        let art = AppIconArt(MascotLook(shape: shape, palette: palette))
        XCTAssertNotNil(art.catalog, art.name)
        for look in AppIconLook.allCases { XCTAssertNotNil(art.picture(look), "\(art.name) \(look)") }
      }
    }
    for look in AppIconLook.allCases { XCTAssertNotNil(AppIconArt.standard.picture(look)) }
  }

  func testARetiredGradientTakesTheNearestIcon() throws {
    let moss = try XCTUnwrap(MascotPalette.palette(withID: "moss"))
    XCTAssertFalse(MascotPalette.catalog.contains(moss))
    XCTAssertNotNil(AppIconArt(MascotLook(shape: .orb, palette: moss)).catalog)
  }

  func testTheBundleTakesAnIconAndGetsItsOwnBackWhole() throws {
    let bundle = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).app")
    defer { try? FileManager.default.removeItem(at: bundle) }
    let resources = bundle.appendingPathComponent("Contents/Resources")
    try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
    let catalog = resources.appendingPathComponent("Assets.car")
    let own = Data("Boltty's own".utf8)
    try own.write(to: catalog)
    let icon = BundleIcon(bundle: bundle)
    let faces = [MascotShape.daisy, .orb].map { AppIconArt(MascotLook(shape: $0, palette: .standard)) }

    XCTAssertTrue(icon.wears(.standard))
    for face in faces {
      XCTAssertFalse(icon.wears(face))
      try icon.wear(face)
      XCTAssertTrue(icon.wears(face))
      XCTAssertFalse(icon.wears(.standard))
      XCTAssertEqual(try Data(contentsOf: catalog), try Data(contentsOf: XCTUnwrap(face.catalog)))
    }
    try icon.wear(.standard)
    XCTAssertTrue(icon.wears(.standard))
    XCTAssertEqual(try Data(contentsOf: catalog), own)
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: resources.path), ["Assets.car"])
  }

  func testBannersKeepTheIconNotificationCenterStartedWith() {
    let ember = AppIconArt(MascotLook(shape: .daisy, palette: .standard))
    let first = BannerIcon.shown(nil, bundle: ember, since: 1)
    XCTAssertEqual(first, BannerIcon(art: .standard, since: 1))
    XCTAssertEqual(BannerIcon.shown(first, bundle: ember, since: 1), first)
    XCTAssertEqual(BannerIcon.shown(first, bundle: ember, since: 2), BannerIcon(art: ember, since: 2))
    XCTAssertEqual(BannerIcon.shown(first, bundle: nil, since: 2), BannerIcon(art: .standard, since: 2))
  }
}
