import AppKit

/// The catalog in the app's own bundle, which macOS reads for Finder, Spotlight, the Dock at
/// launch and banners alike; `NSWorkspace.setIcon` reaches only Finder.
struct BundleIcon: Sendable {
  let bundle: URL

  private var resources: URL { bundle.appendingPathComponent("Contents/Resources") }
  private var catalog: URL { resources.appendingPathComponent("Assets.car") }
  private var own: URL { resources.appendingPathComponent("Assets.own.car") }
  private var finderIcon: String { bundle.path + "/Icon\r" }

  private var ownIsAside: Bool { FileManager.default.fileExists(atPath: own.path) }

  func wears(_ art: AppIconArt) -> Bool {
    guard let wanted = art.catalog else { return !ownIsAside }
    return FileManager.default.contentsEqual(atPath: catalog.path, andPath: wanted.path)
  }

  func wear(_ art: AppIconArt) throws {
    if let wanted = art.catalog {
      let picture = try Data(contentsOf: wanted)
      if !ownIsAside { try FileManager.default.copyItem(at: catalog, to: own) }
      try picture.write(to: catalog, options: .atomic)
    } else if ownIsAside {
      guard rename(own.path, catalog.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
    announce()
  }

  func dropFinderIcon() {
    guard FileManager.default.fileExists(atPath: finderIcon) else { return }
    NSWorkspace.shared.setIcon(nil, forFile: bundle.path, options: [])
    announce()
  }

  private func announce() {
    try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: bundle.path)
    LSRegisterURL(bundle as CFURL, true)
    NSWorkspace.shared.noteFileSystemChanged(bundle.path)
    if let id = Bundle(url: bundle)?.bundleIdentifier { SystemIconCache.redraw(bundleID: id) }
  }

  /// Out of a bundle made for it, since the running app's own is answered from what was read at launch.
  func picture(of art: AppIconArt) -> CGImage? {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent("boltty-icon-\(UUID().uuidString)")
    let contents = folder.appendingPathComponent("Icon.app/Contents")
    defer { try? files.removeItem(at: folder) }
    do {
      for name in ["Resources", "MacOS"] {
        try files.createDirectory(at: contents.appendingPathComponent(name), withIntermediateDirectories: true)
      }
      try files.copyItem(
        at: art.catalog ?? (ownIsAside ? own : catalog), to: contents.appendingPathComponent("Resources/Assets.car"))
      // Without something to run, macOS draws the icon crossed out.
      let runs = contents.appendingPathComponent("MacOS/Icon")
      try Data("#!/bin/sh\n".utf8).write(to: runs)
      try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runs.path)
      try PropertyListSerialization.data(
        fromPropertyList: [
          "CFBundleExecutable": "Icon", "CFBundleIconName": "AppIcon", "CFBundlePackageType": "APPL",
          "CFBundleIdentifier": "com.boltty.icon.\(folder.lastPathComponent)",
        ], format: .xml, options: 0
      ).write(to: contents.appendingPathComponent("Info.plist"))
    } catch { return nil }
    let icon = NSWorkspace.shared.icon(forFile: folder.appendingPathComponent("Icon.app").path)
    var place = CGRect(x: 0, y: 0, width: 512, height: 512)
    icon.size = place.size
    return icon.cgImage(forProposedRect: &place, context: nil, hints: nil)
  }
}

/// macOS keeps the pictures it drew for a bundle id and never looks at the bundle again, not
/// after a new registration nor a new version. Drawn anew here, each picture replaces the kept one.
enum SystemIconCache {
  private typealias MakeDescriptor = @convention(c) (AnyObject, Selector, CGSize, Double) -> Unmanaged<AnyObject>?
  private typealias SetTheme = @convention(c) (AnyObject, Selector, Int) -> Void

  private enum Theme: Int, CaseIterable {
    case light = 1, dark = 2, clearLight = 4, clearDark = 5, tintedLight = 7, tintedDark = 8
  }

  private static let sides: [CGFloat] = [16, 32, 64, 128, 256]

  static func redraw(bundleID: String) {
    for name in ["IconServices", "_IconServices_SwiftUI"] {
      dlopen("/System/Library/PrivateFrameworks/\(name).framework/\(name)", RTLD_NOW)
    }
    let draw = NSSelectorFromString("generateImageWithDescriptor:")
    guard let icon = make("ISBundleIdentifierIcon", "initWithBundleIdentifier:", with: bundleID as NSString),
          icon.responds(to: draw)
    else { return }
    for style in [nil] + Theme.allCases.compactMap(style) {
      for side in sides {
        for scale in [1.0, 2.0] {
          autoreleasepool {
            guard let picture = descriptor(side: side, scale: scale, style: style) else { return }
            _ = icon.perform(draw, with: picture)
          }
        }
      }
    }
  }

  private static func make(_ name: String, _ initializer: String, with value: NSObject) -> NSObject? {
    let start = NSSelectorFromString(initializer)
    guard let blank = blank(name), blank.responds(to: start) else { return nil }
    return blank.perform(start, with: value)?.takeRetainedValue() as? NSObject
  }

  private static func blank(_ name: String) -> NSObject? {
    (NSClassFromString(name) as? NSObject.Type)?
      .perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject
  }

  private static func descriptor(side: CGFloat, scale: Double, style: NSObject?) -> NSObject? {
    let start = NSSelectorFromString("initWithSize:scale:")
    let dress = NSSelectorFromString("applyIconAppearanceConfiguration:")
    guard let blank = blank("ISImageDescriptor"), blank.responds(to: start),
          let descriptor = unsafeBitCast(blank.method(for: start), to: MakeDescriptor.self)(
            blank, start, CGSize(width: side, height: side), scale)?.takeRetainedValue() as? NSObject
    else { return nil }
    if let style {
      guard descriptor.responds(to: dress) else { return nil }
      _ = descriptor.perform(dress, with: style)
    }
    return descriptor
  }

  private static func style(_ theme: Theme) -> NSObject? {
    let fetch = NSSelectorFromString("fetchCurrentIconAppearanceConfiguration")
    let set = NSSelectorFromString("setIconAppearanceTheme:")
    guard let type = NSClassFromString("SLSIconAppearanceConfiguration") as? NSObject.Type, type.responds(to: fetch),
          let style = (type.perform(fetch)?.takeUnretainedValue() as? NSObject)?.copy() as? NSObject,
          style.responds(to: set)
    else { return nil }
    unsafeBitCast(style.method(for: set), to: SetTheme.self)(style, set, theme.rawValue)
    return style
  }
}
