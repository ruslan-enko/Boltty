import AppKit
import XCTest
import simd
@testable import Boltty

@MainActor
final class MascotRendererTests: XCTestCase {
  private func stillFace(
    _ palette: MascotPalette = .standard, size: CGFloat = 64, shape: MascotShape = .hex
  ) -> MascotNSView {
    let view = MascotNSView(
      conversationID: UUID(uuidString: "00000000-0000-0000-0000-000000000042")!,
      palette: palette,
      shape: shape
    )
    view.frame = CGRect(x: 0, y: 0, width: size, height: size)
    view.reduceMotion = true
    view.layoutSubtreeIfNeeded()
    return view
  }

  private func image(_ frame: MascotRenderer.Frame) throws -> Pixels {
    let renderer = try XCTUnwrap(MascotRenderer.shared)
    var boxed = frame
    boxed.overscan = 0
    return try Pixels(XCTUnwrap(renderer.image(of: MascotRenderer.uniforms(for: boxed), scale: 2)))
  }

  func testTheSurfaceNeverForcesAnOffscreenPass() {
    XCTAssertTrue(stillFace().canvasAvoidsOffscreenPassForTesting)
  }

  func testEveryShapeIsNamedOnceAndReachesTheShaderUnderItsOwnID() {
    XCTAssertEqual(MascotShape.allCases.count, 6)
    XCTAssertEqual(Set(MascotShape.allCases.map(\.rawValue)).count, 6)
    XCTAssertEqual(Set(MascotShape.allCases.map(\.displayName)).count, 6)
    let ids = MascotShape.allCases.map { $0.shaderID.rawValue }
    XCTAssertEqual(Set(ids).count, 6, "two outlines share a shader case")
    XCTAssertEqual(MascotShape.hex.shaderID.rawValue, MascotShapeHex.rawValue)
  }

  func testEveryBuildIsSane() {
    for shape in MascotShape.allCases {
      let b = shape.build
      XCTAssertGreaterThan(b.thickness, 3, "\(shape): a body this thin is a sticker")
      XCTAssertLessThan(b.thickness, 12, "\(shape): a body this thick is a ball")
      XCTAssertGreaterThan(b.profile, 0.25, "\(shape): a cushion this full is a slab")
      XCTAssertLessThanOrEqual(b.profile, 1, "\(shape): past 1 the seam is a blade")
      XCTAssertGreaterThan(b.top, 0, "\(shape)")
      XCTAssertLessThan(b.bottom, 0, "\(shape)")
      XCTAssertGreaterThan(b.eyeScale, 0.6, "\(shape)")
      XCTAssertLessThanOrEqual(b.eyeScale, 1.2, "\(shape)")
      XCTAssertGreaterThan(b.step, 0.4, "\(shape)")
      XCTAssertLessThanOrEqual(b.step, 1, "\(shape)")
    }
  }

  func testAnotherOutlineKeepsTheDriftTheMoodAndThePose() throws {
    let face = stillFace()
    let before = try XCTUnwrap(face.lastFrame)
    face.apply(look: MascotLook(shape: .triangle, palette: .standard))
    let after = try XCTUnwrap(face.lastFrame)
    XCTAssertEqual(after.shape, .triangle)
    XCTAssertEqual(after.pose, before.pose)
    XCTAssertEqual(after.phase, before.phase)
    XCTAssertEqual(after.palette, before.palette)
  }

  func testALiveFaceTakesTwoRaysAtEverySizeAndAPictureFour() throws {
    let large = try XCTUnwrap(stillFace(size: 60).lastFrame)
    let small = try XCTUnwrap(stillFace(size: 26).lastFrame)
    XCTAssertEqual(MascotRenderer.rays(for: large), 2)
    XCTAssertEqual(MascotRenderer.rays(for: small), 2)
    XCTAssertEqual(MascotRenderer.uniforms(for: small).finish.z, 2)
    XCTAssertEqual(MascotRenderer.uniforms(for: small, rays: 4).finish.z, 4, "a picture keeps four")
  }
}

private struct Pixels {
  let width: Int
  let height: Int
  private let bytes: [UInt8]

  init(_ image: CGImage) throws {
    let w = image.width
    let h = image.height
    var buffer = [UInt8](repeating: 0, count: w * h * 4)
    let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
      guard let context = CGContext(
        data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
        bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ) else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
      return true
    }
    guard drawn else { throw XCTSkip("no bitmap context") }
    width = w
    height = h
    bytes = buffer
  }

  func alpha(x: Int, y: Int) -> CGFloat {
    CGFloat(bytes[(y * width + x) * 4 + 3]) / 255
  }

  func color(x: Int, y: Int) -> SIMD3<Double> {
    let index = (y * width + x) * 4
    let a = max(Double(bytes[index + 3]) / 255, 1 / 255)
    return SIMD3(
      Double(bytes[index]) / 255 / a,
      Double(bytes[index + 1]) / 255 / a,
      Double(bytes[index + 2]) / 255 / a
    )
  }

  func blackCentroidX(rows: Range<Int>) -> CGFloat {
    var total: CGFloat = 0
    var count: CGFloat = 0
    for y in rows {
      for x in 0..<width where alpha(x: x, y: y) > 0.99 {
        let c = color(x: x, y: y)
        if max(c.x, c.y, c.z) < 0.1 {
          total += CGFloat(x)
          count += 1
        }
      }
    }
    return count > 0 ? total / count : 0
  }

  func blackPixelCount() -> Int {
    var count = 0
    for y in 0..<height {
      for x in 0..<width where alpha(x: x, y: y) > 0.99 {
        let c = color(x: x, y: y)
        if max(c.x, c.y, c.z) < 0.15 { count += 1 }
      }
    }
    return count
  }

  func blackPixelCount(nearX centreX: Int, y centreY: Int, radius: Int) -> Int {
    var count = 0
    for y in max(0, centreY - radius)...min(height - 1, centreY + radius) {
      for x in max(0, centreX - radius)...min(width - 1, centreX + radius)
        where alpha(x: x, y: y) > 0.99
      {
        let c = color(x: x, y: y)
        if max(c.x, c.y, c.z) < 0.15 { count += 1 }
      }
    }
    return count
  }

  func addedBlackSilhouettePixels(comparedTo body: Pixels) -> Int {
    precondition(width == body.width && height == body.height)
    var count = 0
    for y in 0..<height {
      for x in 0..<width where alpha(x: x, y: y) > 0.99 && body.alpha(x: x, y: y) < 0.01 {
        let c = color(x: x, y: y)
        if max(c.x, c.y, c.z) < 0.15 { count += 1 }
      }
    }
    return count
  }

  func maximumChannelDifference(from other: Pixels) -> Double {
    precondition(width == other.width && height == other.height)
    return zip(bytes, other.bytes)
      .map { abs(Double($0) - Double($1)) / 255 }.max() ?? 0
  }
}
