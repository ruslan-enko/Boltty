import AppKit

@MainActor
final class AppIconWearer: NSObject, ObservableObject {
  static let shared = AppIconWearer()

  @Published private(set) var dockPicture: NSImage?

  private static let settle: TimeInterval = 0.35
  private static let largestIcon = NSSize(width: 512, height: 512)

  private var observers: [NSObjectProtocol] = []
  private var observations: [NSKeyValueObservation] = []
  private var look = AppIconLook.light
  private var wanted: String?
  private var worn: String?
  private var picture: NSImage?
  private var pending: DispatchWorkItem?
  private var writesBundle = false
  private var bundleWoreAnother = false
  private let running = NSRunningApplication.current
  private let bundlePath = Bundle.main.bundlePath
  private var ownIconPath: String { bundlePath + "/Icon\r" }
  private let writer = DispatchQueue(label: "com.boltty.app-icon", qos: .utility)

  func start(writesBundle: Bool) {
    self.writesBundle = writesBundle
    bundleWoreAnother = FileManager.default.fileExists(atPath: ownIconPath)
    look = SystemIconStyle.look
    observations = [
      running.observe(\.activationPolicy) { _, _ in
        Task { @MainActor in AppIconWearer.shared.wearOnDock() }
      },
    ]
    observers = [
      NSWorkspace.shared.notificationCenter.addObserver(
        forName: SystemIconStyle.workspaceChanged, object: nil, queue: .main
      ) { _ in Task { @MainActor in AppIconWearer.shared.styleChanged() } },
      NotificationCenter.default.addObserver(
        forName: UserDefaults.didChangeNotification, object: nil, queue: .main
      ) { _ in Task { @MainActor in AppIconWearer.shared.choiceMayHaveChanged() } },
    ]
    for change in [SystemIconStyle.skyLightChanged, SystemIconStyle.macChanged] {
      DistributedNotificationCenter.default().addObserver(
        self, selector: #selector(macStyleChanged), name: change, object: nil,
        suspensionBehavior: .deliverImmediately)
    }
    wanted = key(for: AppIconChoice.chosen())
    wear()
  }

  @objc private nonisolated func macStyleChanged() {
    Task { @MainActor in AppIconWearer.shared.styleChanged() }
  }

  private func styleChanged() {
    let now = SystemIconStyle.look
    guard now != look else { return }
    look = now
    scheduleWear()
  }

  private func choiceMayHaveChanged() {
    let now = key(for: AppIconChoice.chosen())
    guard now != wanted else { return }
    wanted = now
    scheduleWear()
  }

  private func key(for choice: AppIconChoice) -> String {
    switch choice {
    case .standard: bundleWoreAnother ? "standard/\(look.rawValue)" : "standard"
    case let .agent(agent): AgentAppIcon.key(agent, look: look)
    }
  }

  private func scheduleWear() {
    pending?.cancel()
    let work = DispatchWorkItem { MainActor.assumeIsolated { AppIconWearer.shared.wear() } }
    pending = work
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.settle, execute: work)
  }

  private func wear() {
    let choice = AppIconChoice.chosen()
    let key = key(for: choice)
    wanted = key
    guard key != worn else { return }
    worn = key
    switch choice {
    case .standard:
      writeOntoBundle(nil) {
        let wearer = AppIconWearer.shared
        guard wearer.worn == key else { return }
        wearer.picture = wearer.bundleWoreAnother ? wearer.bundlePicture() : nil
        wearer.wearOnDock()
      }
    case let .agent(agent):
      picture = AgentAppIcon.image(agent, look: look)
      wearOnDock()
      writeOntoBundle(picture?.cgImage(forProposedRect: nil, context: nil, hints: nil)) {}
    }
  }

  func wearOnDock() {
    guard worn != nil else { return }
    NSApp.applicationIconImage = picture
    dockPicture = picture
  }

  private func bundlePicture() -> NSImage {
    let icon = NSWorkspace.shared.icon(forFile: bundlePath)
    icon.size = Self.largestIcon
    return icon
  }

  private func writeOntoBundle(_ image: CGImage?, then done: @escaping @MainActor @Sendable () -> Void) {
    #if DEBUG
    done()
    #else
    guard writesBundle else { return done() }
    if image != nil { bundleWoreAnother = true }
    let bundlePath = bundlePath
    let ownIconPath = ownIconPath
    let icon = image.map(SendableImage.init)
    writer.async {
      if icon != nil || FileManager.default.fileExists(atPath: ownIconPath) {
        let picture = icon.map { NSImage(cgImage: $0.image, size: NSSize(width: $0.image.width, height: $0.image.height)) }
        NSWorkspace.shared.setIcon(picture, forFile: bundlePath, options: [])
        NSWorkspace.shared.noteFileSystemChanged(bundlePath)
      }
      Task { @MainActor in done() }
    }
    #endif
  }
}

private struct SendableImage: @unchecked Sendable {
  let image: CGImage
}

@MainActor
enum SystemIconStyle {
  static let workspaceChanged = Notification.Name("NSWorkspaceIconAppearanceConfigurationDidChangeNotification")
  static let skyLightChanged = Notification.Name("kSLSCoordinatedIconAppearanceConfigurationChangeNotificationName")
  static let macChanged = Notification.Name("AppleInterfaceThemeChangedNotification")

  static var look: AppIconLook {
    switch appearanceTheme {
    case 1: .light
    case 2: .dark
    default: macIsDark ? .dark : .light
    }
  }

  /// The app's own appearance is Boltty's theme, not the Mac's.
  private static var macIsDark: Bool {
    UserDefaults.standard.string(forKey: "AppleInterfaceStyle")?.lowercased().hasPrefix("dark") == true
  }

  private static var appearanceTheme: Int? {
    typealias Getter = @convention(c) (AnyObject, Selector) -> Int
    let fetch = NSSelectorFromString("fetchCurrentIconAppearanceConfiguration")
    let theme = NSSelectorFromString("appearanceTheme")
    guard let type = NSClassFromString("SLSIconAppearanceConfiguration") as? NSObject.Type,
          type.responds(to: fetch),
          let configuration = type.perform(fetch)?.takeUnretainedValue() as? NSObject,
          configuration.responds(to: theme)
    else { return nil }
    return unsafeBitCast(configuration.method(for: theme), to: Getter.self)(configuration, theme)
  }
}
