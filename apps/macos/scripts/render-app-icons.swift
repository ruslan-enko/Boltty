#!/usr/bin/env swift
// Renders Resources/AppIcons from AppIcon.icon and the faces' shapes, one colour for each
// gradient: an icon catalog and Settings' pictures. Run from apps/macos; `--sheet <png>` also draws them all.
import AppKit
import UniformTypeIdentifiers

setbuf(stdout, nil)

struct Failure: Error, CustomStringConvertible { let description: String }

let output = URL(fileURLWithPath: "Resources/AppIcons")
let standard = URL(fileURLWithPath: "AppIcon.icon")
let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: work) }

func groups(_ pattern: String, in text: String, options: NSRegularExpression.Options = []) throws -> [[String]] {
  let expression = try NSRegularExpression(pattern: pattern, options: options)
  return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
    (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
  }
}

struct Shape {
  let id: String
  let polygon: String
  let centre: CGPoint
  let scale: Double
  let roll: Double
}

let shapes = [
  Shape(id: "bloom", polygon: "Bloom", centre: CGPoint(x: 412, y: 644), scale: 33, roll: 16),
  Shape(id: "capsule", polygon: "Capsule", centre: CGPoint(x: 376, y: 640), scale: 37, roll: 30),
  Shape(id: "daisy", polygon: "Daisy", centre: CGPoint(x: 404, y: 640), scale: 34, roll: 20),
  Shape(id: "hex", polygon: "Hex", centre: CGPoint(x: 418, y: 624), scale: 32.5, roll: 26),
  Shape(id: "orb", polygon: "Orb", centre: CGPoint(x: 412, y: 640), scale: 33, roll: 26),
  Shape(id: "triangle", polygon: "Triangle", centre: CGPoint(x: 424, y: 610), scale: 40, roll: 22),
]

struct Colour {
  let l, c, h: Double
}

let colours = [
  "daybreak": Colour(l: 0.8, c: 0.115, h: 233),
  "citrus": Colour(l: 0.86, c: 0.2, h: 119),
  "candy": Colour(l: 0.77, c: 0.16, h: 350),
  "ember": Colour(l: 0.68, c: 0.21, h: 23),
  "lagoon": Colour(l: 0.71, c: 0.15, h: 256),
  "slate": Colour(l: 0.66, c: 0.19, h: 300),
  "mint": Colour(l: 0.77, c: 0.135, h: 184),
  "watermelon": Colour(l: 0.73, c: 0.18, h: 10),
]

func readPalettes() throws -> [String] {
  let source = try String(contentsOfFile: "Sources/Boltty/Models/MascotPalette.swift", encoding: .utf8)
  guard let catalog = try groups(#"static let catalog: \[MascotPalette\] = \[(.*?)\n  \]"#, in: source, options: .dotMatchesLineSeparators).first?.first
  else { throw Failure(description: "no catalog in MascotPalette.swift") }
  let ids = try groups(#"MascotPalette\(id: "(\w+)""#, in: catalog).map { $0[0] }
  if let missing = ids.first(where: { colours[$0] == nil }) { throw Failure(description: "\(missing) has no icon colour") }
  return ids
}

func readPolygon(_ name: String) throws -> [CGPoint] {
  let source = try String(contentsOfFile: "Sources/Boltty/Chat/UI/MascotShaders.metal", encoding: .utf8)
  guard let body = try groups(#"constant float2 k\#(name)Polygon\[\d+\] = \{(.*?)\};"#, in: source, options: .dotMatchesLineSeparators).first?.first
  else { throw Failure(description: "no k\(name)Polygon in MascotShaders.metal") }
  return try groups(#"float2\(([-\d.]+), ([-\d.]+)\)"#, in: body).map { CGPoint(x: Double($0[0])!, y: Double($0[1])!) }
}

func displayP3(_ colour: Colour) -> [Double] {
  func linear(_ chroma: Double) -> [Double] {
    let a = chroma * cos(colour.h * .pi / 180), b = chroma * sin(colour.h * .pi / 180)
    let x = pow(colour.l + 0.3963377774 * a + 0.2158037573 * b, 3)
    let y = pow(colour.l - 0.1055613458 * a - 0.0638541728 * b, 3)
    let z = pow(colour.l - 0.0894841775 * a - 1.2914855480 * b, 3)
    let r = 4.0767416621 * x - 3.3077115913 * y + 0.2309699292 * z
    let g = -1.2684380046 * x + 2.6097574011 * y - 0.3413193965 * z
    let bl = -0.0041960863 * x - 0.7034186147 * y + 1.7076147010 * z
    return [0.8224621 * r + 0.1775380 * g, 0.0331941 * r + 0.9668058 * g, 0.0170827 * r + 0.0723974 * g + 0.9105199 * bl]
  }
  var chroma = colour.c
  while !linear(chroma).allSatisfy({ $0 >= -0.0001 && $0 <= 1.0001 }) { chroma -= 0.001 }
  return linear(chroma).map { value in
    let value = min(1, max(0, value))
    return value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
  }
}

func body(_ shape: Shape, polygon: [CGPoint]) -> String {
  let turn = shape.roll * .pi / 180
  func placed(_ x: Double, _ y: Double) -> CGPoint {
    let across = shape.scale * (x * cos(turn) + y * sin(turn))
    let down = shape.scale * (x * sin(turn) - y * cos(turn))
    return CGPoint(x: Double(shape.centre.x) + across, y: Double(shape.centre.y) + down)
  }
  func text(_ point: CGPoint) -> String { String(format: "%.1f %.1f", point.x, point.y) }

  let points = polygon.map { placed(Double($0.x), Double($0.y)) }
  var path = "M" + text(points[0])
  for index in points.indices {
    let before = points[(index + points.count - 1) % points.count], from = points[index]
    let to = points[(index + 1) % points.count], after = points[(index + 2) % points.count]
    let leaving = CGPoint(x: from.x + (to.x - before.x) / 6, y: from.y + (to.y - before.y) / 6)
    let arriving = CGPoint(x: to.x - (after.x - from.x) / 6, y: to.y - (after.y - from.y) / 6)
    path += "C" + [leaving, arriving, to].map(text).joined(separator: " ")
  }
  return #"<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024"><path d="\#(path)Z"/></svg>"#
}

func document(_ svg: String, colour: Colour, named name: String) throws -> URL {
  let folder = work.appendingPathComponent(name).appendingPathComponent("AppIcon.icon")
  let assets = folder.appendingPathComponent("Assets")
  try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
  try Data(svg.utf8).write(to: assets.appendingPathComponent("body.svg"))
  try FileManager.default.copyItem(at: standard.appendingPathComponent("Assets/face.png"), to: assets.appendingPathComponent("face.png"))
  let source = try Data(contentsOf: standard.appendingPathComponent("icon.json"))
  guard var icon = try JSONSerialization.jsonObject(with: source) as? [String: Any],
        var layerGroups = icon["groups"] as? [[String: Any]], var layers = layerGroups.first?["layers"] as? [[String: Any]],
        let place = layers.firstIndex(where: { $0["name"] as? String == "body" })
  else { throw Failure(description: "no body layer in AppIcon.icon") }
  let fill = displayP3(colour).map { String(format: "%.5f", $0) }.joined(separator: ",")
  layers[place] = ["name": "body", "image-name": "body.svg", "fill": ["solid": "display-p3:\(fill),1.00000"]]
  layerGroups[0]["layers"] = layers
  layerGroups[0]["translucency"] = ["enabled": false, "value": 0.2]
  icon["groups"] = layerGroups
  try JSONSerialization.data(withJSONObject: icon, options: .sortedKeys).write(to: folder.appendingPathComponent("icon.json"))
  return folder
}

@discardableResult
func run(_ tool: String, _ arguments: [String]) throws -> String {
  let process = Process()
  let said = Pipe()
  process.executableURL = URL(fileURLWithPath: tool)
  process.arguments = arguments
  process.standardOutput = said
  try process.run()
  let words = String(decoding: said.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
  process.waitUntilExit()
  guard process.terminationStatus == 0 else { throw Failure(description: "\(tool) failed: \(words)") }
  return words.trimmingCharacters(in: .whitespacesAndNewlines)
}

let developer = try run("/usr/bin/xcode-select", ["-p"])
// The ictool xcrun finds is another one, which exports nothing.
let ictool = developer + "/../Applications/Icon Composer.app/Contents/Executables/ictool"

func picture(_ document: URL, rendition: String, points: Int, scale: Int) throws -> CGImage {
  let file = work.appendingPathComponent("picture.png")
  try run(ictool, [
    document.path, "--export-image", "--output-file", file.path, "--platform", "macOS", "--rendition", rendition,
    "--width", "\(points)", "--height", "\(points)", "--scale", "\(scale)",
  ])
  guard let source = CGImageSourceCreateWithData(try Data(contentsOf: file) as CFData, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
  else { throw Failure(description: "ictool drew no \(rendition) picture of \(document.path)") }
  return image
}

func canvas(_ width: Int, _ height: Int) -> CGContext {
  CGContext(
    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func write(_ drawn: CGContext, to file: URL) throws {
  guard let image = drawn.makeImage(),
        let target = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
  else { throw Failure(description: "cannot write \(file.path)") }
  CGImageDestinationAddImage(target, image, nil)
  CGImageDestinationFinalize(target)
}

func catalog(_ document: URL) throws -> URL {
  let folder = document.deletingLastPathComponent().appendingPathComponent("compiled")
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  try run("/usr/bin/xcrun", [
    "actool", document.path, "--compile", folder.path, "--platform", "macosx", "--minimum-deployment-target", "26.0",
    "--app-icon", "AppIcon", "--output-partial-info-plist", folder.appendingPathComponent("partial.plist").path,
  ])
  return folder.appendingPathComponent("Assets.car")
}

// actool also renders the icon at every size for older systems, 2 MB of it. macOS 26 draws the
// layers, so only those stay (40 KB). CoreUI is what writes catalogs and has no public door.
enum CarStripper {
  private typealias Open = @convention(c) (AnyObject, Selector, NSString, Bool) -> Unmanaged<AnyObject>?
  private typealias KeyFormat = @convention(c) (AnyObject, Selector) -> UnsafePointer<UInt32>
  private typealias Visit = @convention(block) (UnsafeRawPointer, UnsafeRawPointer?, UInt, UInt) -> Void
  private typealias Enumerate = @convention(c) (AnyObject, Selector, Visit) -> Bool
  private typealias Remove = @convention(c) (AnyObject, Selector, UnsafeRawPointer, UInt) -> Void
  private typealias Write = @convention(c) (AnyObject, Selector, Bool) -> Bool

  private static let element: UInt16 = 1
  private static let part: UInt16 = 2
  private static let packedAsset: UInt16 = 9
  private static let renderedParts: Set<UInt16> = [218, 220]

  static func strip(_ file: URL) throws {
    dlopen("/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI", RTLD_NOW)
    let open = NSSelectorFromString("initWithPath:forWriting:")
    guard let type = NSClassFromString("CUIMutableCommonAssetStorage") as? NSObject.Type,
          let blank = type.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject,
          let store = unsafeBitCast(blank.method(for: open), to: Open.self)(blank, open, file.path as NSString, true)?
            .takeUnretainedValue() as? NSObject
    else { throw Failure(description: "CoreUI could not open \(file.path)") }

    let keyFormat = NSSelectorFromString("keyFormat")
    let format = unsafeBitCast(store.method(for: keyFormat), to: KeyFormat.self)(store, keyFormat)
    let attributes = (0..<Int(format[2])).map { UInt16(format[3 + $0]) }

    var keys: [[UInt16: UInt16]] = []
    let enumerate = NSSelectorFromString("enumerateKeysAndObjectsUsingBlock:")
    _ = unsafeBitCast(store.method(for: enumerate), to: Enumerate.self)(store, enumerate) { key, _, _, _ in
      let tokens = key.assumingMemoryBound(to: UInt16.self)
      var pairs: [UInt16: UInt16] = [:]
      var index = 0
      while tokens[index] != 0 { pairs[tokens[index]] = tokens[index + 1]; index += 2 }
      keys.append(pairs)
    }

    let remove = NSSelectorFromString("removeAssetForKey:withLength:")
    let rendered = keys.filter { renderedParts.contains($0[part] ?? 0) || $0[element] == packedAsset }
    guard !rendered.isEmpty, rendered.count < keys.count else { throw Failure(description: "\(rendered.count) of \(keys.count) renditions to strip") }
    for key in rendered {
      attributes.map { key[$0] ?? 0 }.withUnsafeBytes {
        unsafeBitCast(store.method(for: remove), to: Remove.self)(store, remove, $0.baseAddress!, UInt($0.count))
      }
    }
    let write = NSSelectorFromString("writeToDiskAndCompact:")
    guard unsafeBitCast(store.method(for: write), to: Write.self)(store, write, true)
    else { throw Failure(description: "CoreUI could not write \(file.path)") }
  }
}

let looks = [("light", "Default"), ("dark", "Dark")]
let palettes = try readPalettes()
var documents: [(name: String, url: URL)] = [("standard", standard.absoluteURL)]
for shape in shapes {
  let polygon = try readPolygon(shape.polygon)
  for palette in palettes {
    let name = "\(shape.id)-\(palette)"
    documents.append((name, try document(body(shape, polygon: polygon), colour: colours[palette]!, named: name)))
  }
}

try? FileManager.default.removeItem(at: output)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for (name, url) in documents {
  for (look, rendition) in looks {
    let drawn = canvas(80, 80)
    drawn.draw(try picture(url, rendition: rendition, points: 40, scale: 2), in: CGRect(x: 0, y: 0, width: 80, height: 80))
    try write(drawn, to: output.appendingPathComponent("\(name)-\(look).png"))
  }
  guard name != "standard" else { continue }
  let car = try catalog(url)
  try CarStripper.strip(car)
  try FileManager.default.copyItem(at: car, to: output.appendingPathComponent("\(name).car"))
  print(name)
}

if let flag = CommandLine.arguments.firstIndex(of: "--sheet"), CommandLine.arguments.count > flag + 1 {
  let side = 200, gap = 12, columns = palettes.count
  let drawn = documents.dropFirst()
  let rows = (drawn.count + columns - 1) / columns
  let size = (width: columns * (side + gap) + gap, height: rows * (side + gap) + gap)
  let sheet = canvas(size.width, size.height)
  sheet.setFillColor(CGColor(gray: 0.62, alpha: 1))
  sheet.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height))
  for (index, item) in drawn.enumerated() {
    sheet.draw(try picture(item.url, rendition: "Default", points: side, scale: 1), in: CGRect(
      x: gap + (index % columns) * (side + gap), y: size.height - (index / columns + 1) * (side + gap), width: side, height: side))
  }
  try write(sheet, to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
}
