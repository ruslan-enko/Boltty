import AppKit

@MainActor
final class AppIconWearer: NSObject, ObservableObject {
  static let shared = AppIconWearer()

  @Published private(set) var dockPicture: NSImage?
  @Published private(set) var bannersAreBehind = false

  private static let settle: TimeInterval = 0.35
  private static let styleChanges = [
    "kSLSCoordinatedIconAppearanceConfigurationChangeNotificationName",
    "NSWorkspaceIconAppearanceConfigurationDidChangeNotification",
    "AppleInterfaceThemeChangedNotification",
  ].map { Notification.Name($0) }

  private var observers: [NSObjectProtocol] = []
  private var observation: NSKeyValueObservation?
  private var wanted = AppIconArt.standard
  private var pending: DispatchWorkItem?
  private var writesBundle = false
  private let running = NSRunningApplication.current
  private let writer = DispatchQueue(label: "com.boltty.app-icon", qos: .userInitiated)

  func start(writesBundle: Bool) {
    #if !DEBUG
    self.writesBundle = writesBundle
    #endif
    observation = running.observe(\.activationPolicy) { _, _ in
      Task { @MainActor in AppIconWearer.shared.wearOnDock() }
    }
    observers = [
      NotificationCenter.default.addObserver(
        forName: UserDefaults.didChangeNotification, object: nil, queue: .main
      ) { _ in Task { @MainActor in AppIconWearer.shared.choiceMayHaveChanged() } },
    ]
    for change in Self.styleChanges {
      NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(styleChanged), name: change, object: nil)
      DistributedNotificationCenter.default().addObserver(
        self, selector: #selector(styleChanged), name: change, object: nil, suspensionBehavior: .deliverImmediately)
    }
    wanted = AppIconChoice.wornArt()
    if self.writesBundle {
      let icon = BundleIcon(bundle: Bundle.main.bundleURL)
      writer.async { icon.dropFinderIcon() }
    }
    wear()
  }

  @objc private nonisolated func styleChanged() {
    Task { @MainActor in
      guard AppIconWearer.shared.dockPicture != nil else { return }
      AppIconWearer.shared.scheduleWear()
    }
  }

  private func choiceMayHaveChanged() {
    let now = AppIconChoice.wornArt()
    guard now != wanted else { return }
    wanted = now
    scheduleWear()
  }

  private func scheduleWear() {
    pending?.cancel()
    let work = DispatchWorkItem { MainActor.assumeIsolated { AppIconWearer.shared.wear() } }
    pending = work
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.settle, execute: work)
  }

  private func wear() {
    let art = wanted
    let writes = writesBundle
    let isDrawn = dockPicture != nil
    let icon = BundleIcon(bundle: Bundle.main.bundleURL)
    writer.async {
      let isWorn = icon.wears(art)
      let picture = isWorn && !isDrawn ? nil : icon.picture(of: art).map(SendablePicture.init)
      Task { @MainActor in AppIconWearer.shared.drawn(picture?.image, of: art) }
      guard writes else { return }
      let banner = Self.banner(bundle: isWorn ? art : nil)
      if !isWorn, (try? icon.wear(art)) == nil { return }
      Task { @MainActor in AppIconWearer.shared.worn(art, banner: banner) }
    }
  }

  private func drawn(_ picture: CGImage?, of art: AppIconArt) {
    guard art == wanted, let picture else { return }
    dockPicture = NSImage(cgImage: picture, size: NSSize(width: 512, height: 512))
    wearOnDock()
  }

  /// Untouched, the Dock draws the icon it read from the bundle, glass and every style; a picture
  /// handed over is flat, and there is no way back to its own until the next launch.
  private func wearOnDock() {
    guard let dockPicture else { return }
    NSApp.applicationIconImage = dockPicture
  }

  private func worn(_ art: AppIconArt, banner: BannerIcon?) {
    guard art == wanted else { return }
    bannersAreBehind = banner.map { $0.art != art } ?? false
  }

  private nonisolated static func banner(bundle: AppIconArt?) -> BannerIcon? {
    guard let since = notificationCenterStart() else { return nil }
    let defaults = UserDefaults.standard
    let stored = defaults.data(forKey: BannerIcon.storageKey).flatMap { try? JSONDecoder().decode(BannerIcon.self, from: $0) }
    let shown = BannerIcon.shown(stored, bundle: bundle, since: since)
    if shown != stored { defaults.set(try? JSONEncoder().encode(shown), forKey: BannerIcon.storageKey) }
    return shown
  }

  private nonisolated static func notificationCenterStart() -> TimeInterval? {
    guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first
    else { return nil }
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(running.processIdentifier, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
    return TimeInterval(info.pbi_start_tvsec)
  }
}

private struct SendablePicture: @unchecked Sendable {
  let image: CGImage
}
