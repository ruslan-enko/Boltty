import AppKit

/// Private API: macOS 27 lists the menu bar's window as shown in full screen too, so only the space's type tells.
@MainActor
enum FullScreenSpace {
  private typealias Connection = @convention(c) () -> Int32
  private typealias CurrentSpace = @convention(c) (Int32, CFString) -> UInt64
  private typealias SpaceType = @convention(c) (Int32, UInt64) -> Int32
  private static let fullScreenType: Int32 = 4

  private static let read: ((CGDirectDisplayID) -> Int32?)? = {
    guard let handle = dlopen(nil, RTLD_NOW),
          let connection = dlsym(handle, "CGSMainConnectionID"),
          let current = dlsym(handle, "CGSManagedDisplayGetCurrentSpace"),
          let type = dlsym(handle, "CGSSpaceGetType") else { return nil }
    let id = unsafeBitCast(connection, to: Connection.self)()
    let currentSpace = unsafeBitCast(current, to: CurrentSpace.self)
    let spaceType = unsafeBitCast(type, to: SpaceType.self)
    return { display in
      guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
            let name = CFUUIDCreateString(nil, uuid) else { return nil }
      return spaceType(id, currentSpace(id, name))
    }
  }()

  static func isShown(on screen: NSScreen) -> Bool {
    let key = NSDeviceDescriptionKey("NSScreenNumber")
    guard let number = screen.deviceDescription[key] as? NSNumber else { return false }
    return read?(number.uint32Value) == fullScreenType
  }
}
