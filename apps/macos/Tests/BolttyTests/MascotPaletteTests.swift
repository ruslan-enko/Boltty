import AppKit
import XCTest
@testable import Boltty

final class MascotPaletteTests: XCTestCase {

  func testCatalogIDsAreUnique() {
    let ids = MascotPalette.catalog.map(\.id)
    XCTAssertEqual(Set(ids).count, ids.count, "two palettes share an id")
  }

  func testEveryRetiredGradientRemainsReadableButIsNotOffered() throws {
    let retired = [
      "electric", "dusk", "moss", "orchid", "sand", "abyss", "aurora", "sunset",
      "fjord", "cotton", "solar", "frost", "lime", "rose", "ultraviolet", "tide",
    ]
    let offered = Set(MascotPalette.catalog.map(\.id))
    for id in retired {
      let palette = try XCTUnwrap(MascotPalette.palette(withID: id), id)
      XCTAssertEqual(palette.id, id)
      XCTAssertEqual(palette.stops.count, Int(MASCOT_STOP_COUNT))
      XCTAssertFalse(offered.contains(id), "\(id) is retained for a stored choice")
    }
  }

  func testTheApprovedPresetsCoverEveryConversationColour() {
    let pool = Set(MascotPalette.catalog.map(\.id)).subtracting([MascotPalette.standard.id])
    XCTAssertEqual(pool.count, MascotPalette.catalog.count - 1)
    XCTAssertFalse(pool.isEmpty, "a chat with no colour to wear falls back to Boltty's own")
  }

  func testAConversationsColourIsStableAndDerivedFromItsID() {
    let id = UUID()
    XCTAssertEqual(MascotPalette.forConversation(id).id, MascotPalette.forConversation(id).id)
  }

  func testNoConversationEverWearsBolttysOwnFace() {
    for _ in 0..<2_000 {
      XCTAssertNotEqual(MascotPalette.forConversation(UUID()).id, MascotPalette.standard.id)
    }
  }

  func testColoursSpreadAcrossTheWholePool() {
    let drawn = Set((0..<5_000).map { _ in MascotPalette.forConversation(UUID()).id })
    XCTAssertEqual(
      drawn.count,
      MascotPalette.catalog.count - 1,
      "every palette but Boltty's own should come up in five thousand chats"
    )
  }

}


@MainActor
final class MascotMotionTests: XCTestCase {
  private func motion(_ emotion: MascotEmotion) -> MascotMotion {
    MascotMotion(random: MascotRandom(seed: 42), emotion: emotion)
  }

  private func run(_ motion: inout MascotMotion, seconds: Double, _ each: (MascotMotionPose) -> Void = { _ in }) {
    for _ in 0..<Int(seconds * 60) {
      motion.update(1.0 / 60.0)
      each(motion.pose)
    }
  }

  func testAPokeJumpsAndTurnsWhateverTheEmotion() {
    var face = motion(.concerned)
    face.poke(.spinHop)
    var highest = 0.0, turned = 0.0
    run(&face, seconds: 1.3) { pose in
      highest = max(highest, pose.rise)
      turned = max(turned, abs(pose.yaw))
    }
    XCTAssertGreaterThan(highest, 5)
    XCTAssertGreaterThan(turned, .pi)
  }

  func testEveryPokeIsADifferentReaction() {
    var face = motion(.listening)
    var seen: [MascotReaction] = []
    for _ in 0..<40 {
      face.poke()
      if let reaction = face.lastReaction { seen.append(reaction) }
      run(&face, seconds: 2)
    }
    XCTAssertEqual(seen.count, 40)
    for (a, b) in zip(seen, seen.dropFirst()) { XCTAssertNotEqual(a, b, "the same reaction twice running") }
    XCTAssertEqual(Set(seen.map { "\($0)" }).count, MascotReaction.allCases.count)
  }

  func testEveryReactionMovesAndComesBackToRest() {
    for reaction in MascotReaction.allCases {
      var face = motion(.listening)
      run(&face, seconds: 1)
      let before = face.pose
      face.poke(reaction)
      var moved = 0.0
      run(&face, seconds: 1.6) { pose in
        moved = max(
          moved, abs(pose.rise - before.rise), abs(pose.pitch - before.pitch),
          abs(pose.roll - before.roll), abs(pose.yaw - before.yaw), abs(pose.sy - before.sy) * 10
        )
      }
      XCTAssertGreaterThan(moved, 0.8, "\(reaction) is not seen")
      run(&face, seconds: 2)
      XCTAssertLessThan(abs(face.pose.pitch - before.pitch), 0.3, "\(reaction) ends tipped")
      XCTAssertLessThan(abs(face.pose.roll - before.roll), 0.3, "\(reaction) ends rolled")
    }
  }

  func testAStalledFrameCannotExplodeTheMotion() {
    var face = motion(.curious)
    face.update(300)
    XCTAssertTrue(face.pose.yaw.isFinite)
    XCTAssertLessThan(abs(face.pose.rise), 10)
  }

  @MainActor
  func testNoTwoPalettesShareAFace() {
    let gradients = MascotPalette.catalog.map { palette in
      (palette.id, palette.colors.map(MascotRenderer.oklab))
    }
    for (i, a) in gradients.enumerated() {
      for b in gradients[(i + 1)...] {
        let distances = zip(a.1, b.1).map { left, right in
          let delta = left - right
          return (delta.x * delta.x + delta.y * delta.y + delta.z * delta.z).squareRoot()
        }
        let difference = distances.reduce(0, +) / Float(distances.count)
        XCTAssertGreaterThanOrEqual(difference, 0.06, "\(a.0) and \(b.0) share a face")
      }
    }
  }
}

final class OKLCHTests: XCTestCase {
  func testOKLCHRoundTripsThroughSRGB() throws {
    let blue = NSColor(srgbRed: 0x43 / 255, green: 0x96 / 255, blue: 1, alpha: 1)
    let back = try XCTUnwrap(Oklab(blue).oklch.color.usingColorSpace(.sRGB))
    XCTAssertEqual(back.redComponent, 0x43 / 255, accuracy: 0.002)
    XCTAssertEqual(back.greenComponent, 0x96 / 255, accuracy: 0.002)
    XCTAssertEqual(back.blueComponent, 1, accuracy: 0.002)
  }

  func testOKLCHPastDisplayP3KeepsItsHue() throws {
    let wild = OKLCH(0.7, 0.4, 145)
    let fitted = Oklab(wild.color).oklch
    XCTAssertEqual(fitted.l, 0.7, accuracy: 0.01)
    XCTAssertEqual(fitted.h, 145, accuracy: 1.5)
    XCTAssertLessThan(fitted.c, 0.4)
  }
}
