#!/usr/bin/env swift
// Renders Resources/AppIcons from AppIcon.icon with Xcode's ictool: Standard's looks for
// Settings, and the squircle agents' icons are drawn into. Run from apps/macos.
import AppKit
import UniformTypeIdentifiers

let canvas = 1024
let squircle = 824
let output = URL(fileURLWithPath: "Resources/AppIcons")
let ictool = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "")
let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: work) }

func render(_ document: URL, rendition: String) throws -> CGImage {
  let file = work.appendingPathComponent(UUID().uuidString + ".png")
  let process = Process()
  process.executableURL = ictool
  process.arguments = [
    document.path, "--export-image", "--output-file", file.path, "--platform", "macOS",
    "--rendition", rendition, "--width", "\(canvas)", "--height", "\(canvas)", "--scale", "1",
  ]
  process.standardOutput = FileHandle.nullDevice
  try process.run()
  process.waitUntilExit()
  guard process.terminationStatus == 0,
        let source = CGImageSourceCreateWithURL(file as CFURL, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
  else { fatalError("ictool could not render \(document.lastPathComponent) as \(rendition)") }
  return image
}

func write(_ image: CGImage, to name: String) {
  let url = output.appendingPathComponent("\(name).png")
  guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
  else { fatalError("cannot write \(url.path)") }
  CGImageDestinationAddImage(destination, image, nil)
  CGImageDestinationFinalize(destination)
}

func context(gray: Bool = false) -> CGContext {
  let space = gray ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.displayP3)!
  let alpha = gray ? CGImageAlphaInfo.none : .premultipliedLast
  return CGContext(
    data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: 0, space: space,
    bitmapInfo: alpha.rawValue)!
}

let inset = CGFloat(canvas - squircle) / 2
let placed = CGRect(x: inset, y: inset, width: CGFloat(squircle), height: CGFloat(squircle))
let standard = URL(fileURLWithPath: "AppIcon.icon")

for (look, rendition) in [("light", "Default"), ("dark", "Dark"), ("clear", "ClearLight")] {
  let icon = context()
  icon.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: CGColor(gray: 0, alpha: 0.32))
  icon.interpolationQuality = .high
  icon.draw(try render(standard, rendition: rendition), in: placed)
  write(icon.makeImage()!, to: "standard-\(look)")
}

let fill = work.appendingPathComponent("fill.icon")
try FileManager.default.createDirectory(at: fill, withIntermediateDirectories: true)
try Data("""
{
  "fill" : { "solid" : "srgb:1.00000,1.00000,1.00000,1.00000" },
  "groups" : [ ],
  "supported-platforms" : { "squares" : "shared" }
}
""".utf8).write(to: fill.appendingPathComponent("icon.json"))
let shape = try render(fill, rendition: "Default")
let alpha = CGContext(
  data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: canvas,
  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)!
alpha.interpolationQuality = .high
alpha.draw(shape, in: placed)
let mask = context(gray: true)
mask.draw(CGImage(
  width: canvas, height: canvas, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: canvas,
  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
  provider: CGDataProvider(data: Data(bytes: alpha.data!, count: canvas * canvas) as CFData)!,
  decode: nil, shouldInterpolate: false, intent: .defaultIntent)!,
  in: CGRect(x: 0, y: 0, width: canvas, height: canvas))
write(mask.makeImage()!, to: "squircle")

func samples(_ image: CGImage) -> [UInt8] {
  let bitmap = CGContext(
    data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: canvas * 4,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  bitmap.draw(image, in: CGRect(x: 0, y: 0, width: canvas, height: canvas))
  return Array(UnsafeBufferPointer(start: bitmap.data!.assumingMemoryBound(to: UInt8.self), count: canvas * canvas * 4))
}

let grey = work.appendingPathComponent("grey.icon")
try FileManager.default.createDirectory(at: grey, withIntermediateDirectories: true)
try Data("""
{
  "fill" : { "solid" : "srgb:0.50196,0.50196,0.50196,1.00000" },
  "groups" : [ ],
  "supported-platforms" : { "squares" : "shared" }
}
""".utf8).write(to: grey.appendingPathComponent("icon.json"))

// The edge light the system lays over a whole icon, as what it adds (red) and takes away (green)
// from a grey fill; Dark fills with its own gradient, so its plain value is fitted down the middle.
for (look, rendition) in [("light", "Default"), ("dark", "Dark")] {
  let pixels = samples(try render(grey, rendition: rendition))
  func value(_ x: Int, _ y: Int) -> Double {
    let index = (y * canvas + x) * 4
    let alpha = Double(pixels[index + 3])
    return alpha == 0 ? 0 : (Double(pixels[index]) + Double(pixels[index + 1]) + Double(pixels[index + 2])) / 3 / alpha * 255
  }
  let rows = Array(canvas / 5..<canvas * 4 / 5)
  let middle = rows.map { y in (-2...2).map { value(canvas / 2 + $0 * 40, y) }.reduce(0, +) / 5 }
  let meanRow = Double(rows.reduce(0, +)) / Double(rows.count)
  let meanValue = middle.reduce(0, +) / Double(middle.count)
  var covariance = 0.0
  var spread = 0.0
  for (row, shade) in zip(rows, middle) {
    let offset = Double(row) - meanRow
    covariance += offset * (shade - meanValue)
    spread += offset * offset
  }
  let slope = covariance / spread
  var edge = [UInt8](repeating: 0, count: canvas * canvas * 4)
  for y in 0..<canvas {
    let plain = meanValue + slope * (Double(y) - meanRow)
    for x in 0..<canvas {
      let index = (y * canvas + x) * 4
      edge[index + 3] = 255
      guard pixels[index + 3] != 0 else { continue }
      let change = value(x, y) - plain
      guard abs(change) > 1.5 else { continue }
      edge[index + (change > 0 ? 0 : 1)] = UInt8(min(255, abs(change).rounded()))
    }
  }
  let full = CGImage(
    width: canvas, height: canvas, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: canvas * 4,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
    provider: CGDataProvider(data: Data(edge) as CFData)!, decode: nil, shouldInterpolate: true,
    intent: .defaultIntent)!
  let placedEdge = CGContext(
    data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
  placedEdge.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
  placedEdge.fill(CGRect(x: 0, y: 0, width: canvas, height: canvas))
  placedEdge.interpolationQuality = .high
  placedEdge.draw(full, in: placed)
  write(placedEdge.makeImage()!, to: "edge-\(look)")
}
