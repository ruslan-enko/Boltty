import AppKit

@MainActor
enum AgentAppIcon {
  static let fullPixels = 1024
  static let tilePixels = 128
  static let squircleShare: CGFloat = 824.0 / 1024
  private static let faceShare: CGFloat = 1.5
  private static let faceOffset = CGPoint(x: -0.1, y: -0.14)
  private static let camera = 28.0
  private static let pose: MascotMotionPose = {
    var pose = MascotMotionPose()
    pose.roll = 0.45
    pose.yaw = 0.06
    pose.pitch = 0.15
    pose.gazeX = 1.5
    pose.gazeY = 1.4
    pose.eyes = [MascotEyeShape(happy: 1), MascotEyeShape(happy: 1)]
    return pose
  }()
  private static let faceRoom: CGFloat = 0.3
  private static var tiles: [String: NSImage] = [:]
  private static let squircle = AppIconChoice.resource("squircle")
    .flatMap(NSImage.init(contentsOf:))?.cgImage(forProposedRect: nil, context: nil, hints: nil)

  static func key(_ agent: AgentId, look: AppIconLook) -> String {
    "\(agent.rawValue)=\(MascotLook.face(for: agent).id)/\(look.rawValue)"
  }

  static func image(_ agent: AgentId, look: AppIconLook, pixels: Int = fullPixels) -> NSImage? {
    let key = "\(key(agent, look: look))@\(pixels)"
    if pixels <= tilePixels, let image = tiles[key] { return image }
    guard let picture = draw(MascotLook.face(for: agent), dark: look == .dark, pixels: pixels) else { return nil }
    let image = NSImage(cgImage: picture, size: NSSize(width: pixels, height: pixels))
    if pixels <= tilePixels { tiles[key] = image }
    return image
  }

  private static func ground(_ palette: MascotPalette, dark: Bool) -> [NSColor] {
    let top = palette.stops.first?.h ?? 0
    let foot = palette.stops.last?.h ?? top
    return dark
      ? [OKLCH(0.27, 0.035, top).color, OKLCH(0.19, 0.03, foot).color]
      : [OKLCH(1, 0, 0).color, OKLCH(0.93, 0, 0).color]
  }

  private static func draw(_ look: MascotLook, dark: Bool, pixels: Int) -> CGImage? {
    guard let squircle,
      let space = CGColorSpace(name: CGColorSpace.displayP3),
      let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    let side = CGFloat(pixels)
    let unit = side / CGFloat(fullPixels)
    let whole = CGRect(x: 0, y: 0, width: side, height: side)
    let edgeSide = side * squircleShare
    let edge = whole.insetBy(dx: (side - edgeSide) / 2, dy: (side - edgeSide) / 2)
    let ground = ground(look.palette, dark: dark)

    context.setShadow(
      offset: CGSize(width: 0, height: -10 * unit), blur: 28 * unit, color: CGColor(gray: 0, alpha: 0.32))
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    context.clip(to: whole, mask: squircle)
    let sweep = OklabGradient.colors(ground).map(\.cgColor) as CFArray
    if let gradient = CGGradient(colorsSpace: space, colors: sweep, locations: nil) {
      context.drawLinearGradient(
        gradient, start: CGPoint(x: whole.midX, y: edge.maxY), end: CGPoint(x: whole.midX, y: edge.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    let reach = (edgeSide * faceShare).rounded()
    if let face = face(look, side: reach).flatMap(trimmed) {
      let room = reach * (1 + 2 * faceRoom)
      let origin = CGPoint(
        x: (side - room) / 2 + faceOffset.x * edgeSide, y: (side - room) / 2 + faceOffset.y * edgeSide)
      context.draw(face, in: CGRect(origin: origin, size: CGSize(width: room, height: room)))
    }
    context.endTransparencyLayer()
    return context.makeImage()
  }

  private static func face(_ look: MascotLook, side: CGFloat) -> CGImage? {
    let view = MascotNSView(conversationID: MascotSnapshotCache.identity, look: look)
    view.frame = CGRect(x: 0, y: 0, width: side, height: side)
    view.reduceMotion = true
    view.layoutSubtreeIfNeeded()
    return view.snapshot(pose, camera: camera, overscan: faceRoom, scale: 1)
  }

  private static let kept: [UInt16] = (0...255).map { alpha in
    let a = Double(alpha) / 255
    let t = min(max((a - 0.35) / 0.5, 0), 1)
    let smooth = t * t * (3 - 2 * t)
    return alpha == 0 ? 0 : UInt16((smooth / a * 256).rounded())
  }

  private static func trimmed(_ face: CGImage) -> CGImage? {
    let width = face.width, height = face.height
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let data = context.data
    else { return nil }
    context.draw(face, in: CGRect(x: 0, y: 0, width: width, height: height))
    let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
    kept.withUnsafeBufferPointer { kept in
      for index in stride(from: 0, to: width * height * 4, by: 4) {
        let alpha = pixels[index + 3]
        guard alpha != 0, alpha != 255 else { continue }
        let scale = UInt32(kept[Int(alpha)])
        for channel in 0..<4 {
          pixels[index + channel] = UInt8(min(255, (UInt32(pixels[index + channel]) * scale) >> 8))
        }
      }
    }
    return context.makeImage()
  }

  #if DEBUG
  static func dump(to folder: URL) {
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for agent in AgentHistory.tabOrder {
      for look in AppIconChoice.agent(agent).looks {
        guard let image = image(agent, look: look),
              let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:])
        else { continue }
        try? png.write(to: folder.appendingPathComponent("\(agent.rawValue)-\(look.rawValue).png"))
      }
    }
  }
  #endif
}
