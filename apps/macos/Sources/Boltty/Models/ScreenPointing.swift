import CoreGraphics

/// What a click would take while ⌘ is held: the block under the pointer, and with each step the one round it,
/// its window and the whole screen. In the display's points, from its top left.
struct ScreenPointing: Sendable {
  enum Name: Equatable, Sendable {
    case block(ScreenBlocks.Kind)
    case window(String)
    case screen
  }

  struct Target: Equatable, Sendable {
    var frame: CGRect
    var name: Name
  }

  let size: CGSize
  var windows: [FrozenScreen.Window]
  var blocks: ScreenBlocks?
  private(set) var target: Target?
  private var at: CGPoint?
  private var isWidened = false

  /// `windows` are as macOS lists them, front first, in the coordinates of all displays.
  init(display: CGRect, windows: [FrozenScreen.Window], blocks: ScreenBlocks? = nil) {
    size = display.size
    self.blocks = blocks
    self.windows = windows.compactMap { window in
      guard window.layer == 0, window.app?.isEmpty == false, window.frame.intersects(display) else { return nil }
      var window = window
      window.frame = window.frame.intersection(display).offsetBy(dx: -display.minX, dy: -display.minY)
      return window
    }
  }

  func targets(at point: CGPoint) -> [Target] {
    let screen = Target(frame: CGRect(origin: .zero, size: size), name: .screen)
    guard let window = windows.first(where: { $0.frame.contains(point) }) else { return [screen] }
    var targets = blocks?.blocks(at: point, in: window.frame).map { Target(frame: $0.frame, name: .block($0.kind)) } ?? []
    while let last = targets.last, Self.isNearly(last.frame, window.frame) { targets.removeLast() }
    targets.append(Target(frame: window.frame, name: .window(window.app ?? "")))
    if window.frame != screen.frame { targets.append(screen) }
    return targets
  }

  /// A choice made wider stays while the pointer is inside it.
  mutating func point(at point: CGPoint) {
    at = point
    if isWidened, let target, target.frame.contains(point) { return }
    isWidened = false
    target = targets(at: point).first
  }

  mutating func show(_ blocks: ScreenBlocks) {
    self.blocks = blocks
    if let at { point(at: at) }
  }

  mutating func step(wider: Bool) {
    guard let at, let target else { return }
    let all = targets(at: at)
    let now = all.firstIndex { $0.frame == target.frame } ?? 0
    let next = min(all.count - 1, max(0, now + (wider ? 1 : -1)))
    self.target = all[next]
    isWidened = next > 0
  }

  private static func isNearly(_ inner: CGRect, _ outer: CGRect) -> Bool {
    inner.width * inner.height >= 0.92 * outer.width * outer.height
  }
}
