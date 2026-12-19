import AppKit
import Carbon
import CoreGraphics

final class ModifierHotkeyMonitor: @unchecked Sendable {
  static let maximumHold: TimeInterval = 1.0

  private static let relevant: CGEventFlags = [
    .maskCommand, .maskAlternate, .maskControl, .maskShift,
  ]

  private let onToggle: @Sendable () -> Void
  private var tap: CFMachPort?
  private var source: CFRunLoopSource?
  private var target: CGEventFlags = []
  private var armedAt: TimeInterval?
  private var lastHeld: CGEventFlags = []
  private var spoiled = false
  var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

  func listenForTesting(_ binding: HotkeyBinding) {
    target = Self.flags(fromCarbon: binding.carbonModifiers)
    forgetTheKeyboard()
  }

  init(onToggle: @escaping @Sendable () -> Void) {
    self.onToggle = onToggle
  }

  deinit { stop() }

  static var hasAccess: Bool { CGPreflightListenEventAccess() }

  static var availability: HotkeyAvailability {
    hasAccess ? .free : .needsInputMonitoring
  }

  private static let askedKey = "boltty.inputMonitoring.asked"

  static func requestAccess() {
    let defaults = UserDefaults.standard
    let askedBefore = defaults.bool(forKey: askedKey)
    defaults.set(true, forKey: askedKey)
    guard !CGRequestListenEventAccess(), askedBefore,
          let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
    else { return }
    NSWorkspace.shared.open(pane)
  }

  func start(_ binding: HotkeyBinding) -> HotkeyAvailability {
    stop()
    guard binding.isModifierOnly else { return .failed(status: -1) }
    guard Self.hasAccess else { return .needsInputMonitoring }
    target = Self.flags(fromCarbon: binding.carbonModifiers)

    let mask: CGEventMask = [
      CGEventType.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown,
    ].reduce(0) { $0 | (1 << $1.rawValue) }
    let callback: CGEventTapCallBack = { _, type, event, userInfo in
      if let userInfo {
        Unmanaged<ModifierHotkeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
          .handle(type, event)
      }
      return Unmanaged.passUnretained(event)
    }
    guard let tap = CGEvent.tapCreate(
      tap: .cgSessionEventTap,
      place: .tailAppendEventTap,
      options: .listenOnly,
      eventsOfInterest: mask,
      callback: callback,
      userInfo: Unmanaged.passUnretained(self).toOpaque()
    ) else { return .needsInputMonitoring }

    let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    self.tap = tap
    self.source = source
    return .free
  }

  func stop() {
    forgetTheKeyboard()
    if let tap {
      CGEvent.tapEnable(tap: tap, enable: false)
      CFMachPortInvalidate(tap)
    }
    if let source {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
    }
    tap = nil
    source = nil
  }

  var isRunning: Bool { tap != nil }

  func handle(_ type: CGEventType, _ event: CGEvent) {
    switch type {
    case .flagsChanged:
      let now = now()
      let held = event.flags.intersection(Self.relevant)
      lastHeld = held
      if held.isEmpty {
        if let armedAt, now - armedAt <= Self.maximumHold {
          DispatchQueue.main.async(execute: onToggle)
        }
        armedAt = nil
        spoiled = false
      } else if spoiled {
      } else if let armedAt, now - armedAt > Self.maximumHold {
        spoil()
      } else if held == target {
        armedAt = now
      } else if !target.contains(held) {
        spoil()
      }
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
      forgetTheKeyboard()
      lastHeld = CGEventSource.flagsState(.combinedSessionState).intersection(Self.relevant)
      if !lastHeld.isEmpty { spoil() }
      if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    default:
      if !lastHeld.isEmpty || !event.flags.intersection(Self.relevant).isEmpty {
        spoil()
      }
    }
  }

  private func spoil() {
    armedAt = nil
    spoiled = true
  }

  private func forgetTheKeyboard() {
    armedAt = nil
    lastHeld = []
    spoiled = false
  }

  static func flags(fromCarbon modifiers: UInt32) -> CGEventFlags {
    var flags: CGEventFlags = []
    if modifiers & UInt32(cmdKey) != 0 { flags.insert(.maskCommand) }
    if modifiers & UInt32(optionKey) != 0 { flags.insert(.maskAlternate) }
    if modifiers & UInt32(controlKey) != 0 { flags.insert(.maskControl) }
    if modifiers & UInt32(shiftKey) != 0 { flags.insert(.maskShift) }
    return flags
  }
}

final class ScreenEventTap: @unchecked Sendable {
  static let shared = ScreenEventTap()

  var setIgnoresMouse: (@Sendable (Bool) -> Void)?
  var chromeFrames: (@Sendable () -> [CGRect])?
  var bolttyIsKey: (@Sendable () -> Bool)?
  var standsAside: (@Sendable () -> Bool)?

  private let lock = NSLock()
  private var holding = false
  private var zone: CGRect = .null
  private var drag = ScreenGateDrag()
  private var tap: CFMachPort?
  private var source: CFRunLoopSource?
  private var local: Any?
  private var mouseIgnored = false
  private var restore: DispatchWorkItem?
  private var askedListen = false

  private init() {}

  var isRunning: Bool { lock.withLock { tap != nil } }

  func hold(zone: CGRect) {
    lock.withLock {
      holding = true
      self.zone = zone
    }
    guard !Self.hostingTests else { return }
    installIfNeeded()
  }

  func update(zone: CGRect) {
    lock.withLock {
      guard holding else { return }
      self.zone = zone
    }
  }

  func stop() {
    lock.withLock {
      holding = false
      zone = .null
      drag = ScreenGateDrag()
    }
    restore?.cancel()
    restore = nil
    if let tap {
      CGEvent.tapEnable(tap: tap, enable: false)
      CFMachPortInvalidate(tap)
    }
    if let source {
      let loop = CFRunLoopGetMain()
      CFRunLoopRemoveSource(loop, source, .commonModes)
      CFRunLoopRemoveSource(loop, source, Self.trackingMode)
    }
    if let local { NSEvent.removeMonitor(local) }
    tap = nil
    source = nil
    local = nil
    apply(ignores: false)
  }

  private func installIfNeeded() {
    guard tap == nil, local == nil else { return }
    if let port = makeTap(includingKeys: true) ?? makeTap(includingKeys: false) {
      let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
      let loop = CFRunLoopGetMain()
      CFRunLoopAddSource(loop, source, .commonModes)
      CFRunLoopAddSource(loop, source, Self.trackingMode)
      CGEvent.tapEnable(tap: port, enable: true)
      tap = port
      self.source = source
      return
    }
    installLocalFallback()
    askToListen()
  }

  private func makeTap(includingKeys: Bool) -> CFMachPort? {
    let callback: CGEventTapCallBack = { _, type, event, _ in
      ScreenEventTap.shared.receive(type, event)
    }
    return CGEvent.tapCreate(
      tap: .cghidEventTap,
      place: .headInsertEventTap,
      options: .defaultTap,
      eventsOfInterest: Self.mask(includingKeys: includingKeys),
      callback: callback,
      userInfo: nil)
  }

  private func installLocalFallback() {
    guard local == nil else { return }
    local = NSEvent.addLocalMonitorForEvents(matching: Self.localMask) { [weak self] event in
      nonisolated(unsafe) let event = event
      let swallow = MainActor.assumeIsolated { () -> Bool in
        guard let self else { return false }
        let kind = Self.kind(of: event)
        let phase = Self.phase(of: event)
        let screen: CGPoint
        if kind != .key, let window = event.window {
          screen = window.convertPoint(toScreen: event.locationInWindow)
        } else {
          screen = NSEvent.mouseLocation
        }
        return self.decide(kind, phase: phase, at: screen) == .swallow
      }
      return swallow ? nil : event
    }
  }

  private func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
      return Unmanaged.passUnretained(event)
    }
    let kind = Self.kind(of: type)
    let phase = Self.phase(of: type)
    let point = kind == .key ? NSEvent.mouseLocation
      : CGPoint(x: event.location.x, y: CGDisplayBounds(CGMainDisplayID()).height - event.location.y)
    return decide(kind, phase: phase, at: point) == .swallow ? nil : Unmanaged.passUnretained(event)
  }

  private func decide(_ kind: ScreenEventKind, phase: ScreenPointerPhase, at point: CGPoint) -> ScreenGateDecision {
    let zone = lock.withLock { self.zone }
    let chrome = chromeFrames?() ?? []
    let key = bolttyIsKey?() ?? false
    let aside = standsAside?() ?? false
    let decision = ScreenGatePolicy(zone: zone, chrome: chrome, bolttyIsKey: key, standsAside: aside)
      .decide(kind, at: point)
    let resolved = lock.withLock { drag.resolve(kind, phase: phase, decision) }
    guard case let .pass(ignores) = resolved else { return .swallow }
    if kind != .other { apply(ignores: ignores) }
    if ignores {
      let cursor = NSEvent.mouseLocation
      if zone.insetBy(dx: -1, dy: -1).contains(cursor) {
        restore?.cancel()
        restore = nil
      } else {
        scheduleRestore()
      }
    }
    return resolved
  }

  private func apply(ignores: Bool) {
    guard ignores != mouseIgnored else { return }
    mouseIgnored = ignores
    setIgnoresMouse?(ignores)
  }

  private func noteCursor() {
    let cursor = NSEvent.mouseLocation
    let hole = lock.withLock { zone.insetBy(dx: -1, dy: -1) }
    if hole.contains(cursor) {
      restore?.cancel()
      restore = nil
    } else {
      scheduleRestore()
    }
  }

  private func scheduleRestore() {
    restore?.cancel()
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated { self?.redecideFromCursor() }
    }
    restore = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
  }

  private func redecideFromCursor() {
    restore = nil
    guard lock.withLock({ holding }) else {
      apply(ignores: false)
      return
    }
    let cursor = NSEvent.mouseLocation
    let zone = lock.withLock { self.zone }
    let chrome = chromeFrames?() ?? []
    let key = bolttyIsKey?() ?? false
    let aside = standsAside?() ?? false
    let decision = ScreenGatePolicy(zone: zone, chrome: chrome, bolttyIsKey: key, standsAside: aside)
      .decide(.move, at: cursor)
    if case let .pass(ignores) = decision { apply(ignores: ignores) }
  }

  private func askToListen() {
    guard !askedListen, !Self.hostingTests else { return }
    askedListen = true
    let key = "boltty.inputMonitoring.asked"
    let defaults = UserDefaults.standard
    guard !defaults.bool(forKey: key) else { return }
    defaults.set(true, forKey: key)
    _ = CGRequestListenEventAccess()
  }

  private static var hostingTests: Bool {
    ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
  }

  private static let gestureTypes: Set<UInt32> = [18, 19, 20, 29, 30, 31, 32]
  private static let trackingMode = CFRunLoopMode(rawValue: RunLoop.Mode.eventTracking.rawValue as CFString)

  private static func mask(includingKeys: Bool) -> CGEventMask {
    var types: [CGEventType] = [
      .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
      .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
      .mouseMoved, .scrollWheel, .flagsChanged,
    ]
    if includingKeys { types += [.keyDown, .keyUp] }
    var mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
    for raw in gestureTypes { mask |= 1 << raw }
    return mask
  }

  private static let localMask: NSEvent.EventTypeMask = [
    .leftMouseDown, .leftMouseUp, .leftMouseDragged,
    .rightMouseDown, .rightMouseUp, .rightMouseDragged,
    .otherMouseDown, .otherMouseUp, .otherMouseDragged,
    .scrollWheel, .magnify, .swipe, .rotate, .gesture, .beginGesture, .endGesture, .smartMagnify,
    .keyDown, .keyUp, .flagsChanged, .mouseMoved,
  ]

  private static func kind(of type: CGEventType) -> ScreenEventKind {
    switch type {
    case .mouseMoved: return .move
    case .keyDown, .keyUp: return .key
    case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
         .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
         .scrollWheel:
      return .pointer
    case .flagsChanged: return .other
    default:
      return gestureTypes.contains(type.rawValue) ? .pointer : .other
    }
  }

  private static func phase(of type: CGEventType) -> ScreenPointerPhase {
    switch type {
    case .leftMouseDown, .rightMouseDown, .otherMouseDown: return .down
    case .leftMouseUp, .rightMouseUp, .otherMouseUp: return .up
    case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: return .drag
    default: return .instant
    }
  }

  private static func kind(of event: NSEvent) -> ScreenEventKind {
    switch event.type {
    case .mouseMoved: return .move
    case .keyDown, .keyUp: return .key
    case .flagsChanged: return .other
    case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
         .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
         .scrollWheel, .magnify, .swipe, .rotate, .gesture, .beginGesture, .endGesture, .smartMagnify:
      return .pointer
    default: return .other
    }
  }

  private static func phase(of event: NSEvent) -> ScreenPointerPhase {
    switch event.type {
    case .leftMouseDown, .rightMouseDown, .otherMouseDown: return .down
    case .leftMouseUp, .rightMouseUp, .otherMouseUp: return .up
    case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: return .drag
    default: return .instant
    }
  }
}
