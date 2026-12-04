import AppKit
import ImageIO
import Metal
import UniformTypeIdentifiers
import XCTest
@testable import Boltty

@MainActor
final class PaletteEffectsTests: XCTestCase {
  private let tile = CGSize(width: 36, height: 36)

  private func reveal(_ progress: CGFloat) -> PaletteRevealUniforms {
    PaletteEffects.revealUniforms(
      progress: progress, size: tile, imageAspect: 1, pixelSize: 0.5,
      cornerRadius: AgentPaletteMetrics.previewFileIconTileCornerRadius, cornerIsContinuous: true)
  }

  func testAnAppKitPictureLoads() throws {
    try XCTSkipIf(PaletteEffects.shared == nil, "no Metal device")
    let picture = NSImage(size: NSSize(width: 64, height: 26), flipped: false) { rect in
      NSColor.systemGreen.setFill()
      rect.fill()
      return true
    }
    let image = try XCTUnwrap(picture.cgImage(forProposedRect: nil, context: nil, hints: nil))
    XCTAssertNotNil(PaletteWhipView.make(image: image, from: .zero, to: .zero, duration: 1))
  }

  static func halves(width: Int, height: Int) -> CGImage? {
    guard let context = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
    context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
    return context.makeImage()
  }

  static func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> (r: Double, g: Double, b: Double, a: Double) {
    let context = CGContext(
      data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
    let data = context.data!.assumingMemoryBound(to: UInt8.self)
    return (Double(data[0]) / 255, Double(data[1]) / 255, Double(data[2]) / 255, Double(data[3]) / 255)
  }

}

@MainActor
final class PaletteEffectsContactSheet: XCTestCase {
  func testRenderTheEffects() throws {
    guard let dir = ProcessInfo.processInfo.environment["BOLTTY_CONTACT_SHEET"] else {
      throw XCTSkip("set BOLTTY_CONTACT_SHEET to render")
    }
    guard let effects = PaletteEffects.shared else { throw XCTSkip("no Metal device") }
    let directory = URL(fileURLWithPath: dir)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    let icon = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("AppIcon.icon/Assets/Icon.png")
    let source = try XCTUnwrap(
      NSImage(contentsOf: icon)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
    let picture = try XCTUnwrap(effects.texture(for: source))
    let tile = CGSize(width: 108, height: 108)
    let curve = TimingCurve(Motion.emphasizedCurve)
    let reveal = try [0, 0.05, 0.1, 0.2, 0.35, 0.6, 1].map { time -> CGImage in
      try XCTUnwrap(effects.image(of: PaletteEffects.revealUniforms(
        progress: curve.value(at: time), size: tile,
        imageAspect: CGFloat(source.width) / CGFloat(source.height), pixelSize: 0.5,
        cornerRadius: AgentPaletteMetrics.previewFileIconTileCornerRadius * 3,
        cornerIsContinuous: true), texture: picture))
    }
    try write(strip(reveal), to: directory.appendingPathComponent("effects-reveal.png"))

    let card = try XCTUnwrap(Self.card(showing: source))
    let cardTexture = try XCTUnwrap(effects.texture(for: card))
    let side = AgentPaletteMetrics.attachmentCardSide
    let from = CGRect(x: 40, y: 30, width: side, height: side)
    let to = CGRect(x: 240, y: 360, width: side, height: side)
    let whip = try XCTUnwrap(PaletteWhipView.make(image: card, from: from, to: to, duration: 0.45))
    let flight = try [0, 0.03, 0.06, 0.1, 0.15, 0.25, 0.35].map { time -> CGImage in
      let (frame, velocity) = whip.flight(at: time)
      return try XCTUnwrap(effects.image(of: PaletteEffects.whipUniforms(
        size: CGSize(width: 380, height: 500), frame: frame, velocity: velocity,
        pixelSize: 0.5, opacity: 1 - min(1, time / AgentPaletteMetrics.whipFadeOutAt)),
        texture: cardTexture))
    }
    try write(strip(flight), to: directory.appendingPathComponent("effects-whip.png"))

    for id in ["citrus", "ember", "slate"] {
      let palette = try XCTUnwrap(MascotPalette.palette(withID: id))
        .light(atLeast: AgentPaletteMetrics.screenSelectionLightness)
      for dark in [false, true] {
        let frames = try [0.0, 1.5, 3.0, 4.5].map { clock in
          try Self.selectionFrame(effects, palette: palette, clock: clock, dark: dark)
        }
        try write(strip(frames), to: directory.appendingPathComponent(
          "effects-selection-\(id)\(dark ? "-dark" : "").png"))
      }
    }

    print("BOLTTY_EFFECTS_SHEET \(directory.path)")
  }

  private static func selectionFrame(
    _ effects: PaletteEffects, palette: [NSColor], clock: Double, dark: Bool
  ) throws -> CGImage {
    let size = CGSize(width: 420, height: 300)
    let region = CGRect(x: 60, y: 60, width: 300, height: 180)
    let scale: CGFloat = 2
    let context = try XCTUnwrap(CGContext(
      data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
    context.scaleBy(x: scale, y: scale)
    context.setFillColor(dark
      ? CGColor(srgbRed: 0.09, green: 0.09, blue: 0.1, alpha: 1)
      : CGColor(srgbRed: 0.94, green: 0.94, blue: 0.95, alpha: 1))
    context.fill(CGRect(origin: .zero, size: size))
    context.setFillColor(dark
      ? CGColor(srgbRed: 0.55, green: 0.56, blue: 0.6, alpha: 1)
      : CGColor(srgbRed: 0.35, green: 0.36, blue: 0.4, alpha: 1))
    for row in 0..<12 {
      context.fill(CGRect(x: 30, y: 30 + CGFloat(row) * 20, width: CGFloat(140 + (row * 37) % 200), height: 6))
    }
    context.setFillColor(CGColor(srgbRed: 0.2, green: 0.45, blue: 0.85, alpha: 1))
    context.fill(CGRect(x: 250, y: 150, width: 130, height: 110))
    let dim = CGMutablePath()
    dim.addRect(CGRect(origin: .zero, size: size))
    dim.addPath(CGPath(
      roundedRect: region, cornerWidth: AgentPaletteMetrics.screenSelectionCornerRadius,
      cornerHeight: AgentPaletteMetrics.screenSelectionCornerRadius, transform: nil))
    context.addPath(dim)
    context.setFillColor(CGColor(gray: 0, alpha: AgentPaletteMetrics.screenSelectionDim))
    context.fillPath(using: .evenOdd)
    let glow = try XCTUnwrap(effects.image(of: PaletteEffects.selectionGlowUniforms(
      size: size, region: region, pixelSize: 1 / scale, clock: clock,
      colors: PaletteEffects.glowColors(palette)), scale: scale))
    context.draw(glow, in: CGRect(origin: .zero, size: size))
    return try XCTUnwrap(context.makeImage())
  }

  private static func card(showing picture: CGImage) -> CGImage? {
    let side = Int(AgentPaletteMetrics.attachmentCardSide * 2)
    let corner = AgentPaletteMetrics.attachmentCardCornerInChat * 2
    guard let context = CGContext(
      data: nil, width: side, height: side, bitsPerComponent: 8,
      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    let bounds = CGRect(x: 0, y: 0, width: side, height: side)
    context.addPath(CGPath(roundedRect: bounds, cornerWidth: corner, cornerHeight: corner, transform: nil))
    context.clip()
    context.interpolationQuality = .high
    context.draw(picture, in: bounds)
    return context.makeImage()
  }

  private func strip(_ frames: [CGImage]) -> CGImage {
    let gap = 12
    let width = frames.reduce(gap) { $0 + $1.width + gap }
    let height = (frames.map(\.height).max() ?? 1) + gap * 2
    let context = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
    context.setFillColor(CGColor(srgbRed: 0.06, green: 0.06, blue: 0.075, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    var x = gap
    for frame in frames {
      context.setStrokeColor(CGColor(gray: 1, alpha: 0.08))
      context.stroke(CGRect(x: x, y: gap, width: frame.width, height: frame.height))
      context.draw(frame, in: CGRect(x: x, y: gap, width: frame.width, height: frame.height))
      x += frame.width + gap
    }
    return context.makeImage()!
  }

  private func write(_ image: CGImage, to url: URL) throws {
    let destination = try XCTUnwrap(
      CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    XCTAssertTrue(CGImageDestinationFinalize(destination))
  }
}
