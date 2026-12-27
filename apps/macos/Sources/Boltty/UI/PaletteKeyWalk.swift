import AppKit

@MainActor
struct KeyStop {
  let view: NSView
  var area: (() -> NSRect)?
  var place: ((NSView) -> CGRect)?
  var label: String
  var leads = false
  var press: () -> Void
  var menu: (() -> NSMenu?)?
  var light: ((Bool) -> Void)?

  var bounds: NSRect { area?() ?? view.bounds }

  init(
    _ view: NSView, label: String? = nil, leads: Bool = false, area: (() -> NSRect)? = nil,
    menu: (() -> NSMenu?)? = nil, light: ((Bool) -> Void)? = nil, press: (() -> Void)? = nil
  ) {
    self.view = view
    self.area = area
    self.label = label ?? view.accessibilityLabel() ?? ""
    self.leads = leads
    self.menu = menu
    self.light = light
    self.press = press ?? { [weak view] in _ = view?.accessibilityPerformPress() }
  }

  init(button: NSButton, light: ((Bool) -> Void)? = nil) {
    let word = button as? GlassPillLabelButton
    let title = word?.title ?? ""
    self.init(
      button, label: button.accessibilityLabel().flatMap { $0.isEmpty ? nil : $0 } ?? title,
      leads: word?.isPrimary == true, light: light
    ) { [weak button] in
      guard let button, button.isEnabled else { return }
      button.sendAction(button.action, to: button.target)
    }
  }
}

@MainActor
protocol KeyStopping: NSView {
  var keyStops: [KeyStop] { get }
  var looksInside: Bool { get }
}

extension KeyStopping {
  var looksInside: Bool { true }
}

@MainActor
final class PaletteKeyWalk {
  private(set) var stop: KeyStop?
  private let mark = PaletteKeyMark()
  private var lastPlace: CGPoint?

  static func stops(in root: NSView) -> [KeyStop] {
    var found: [KeyStop] = []
    func look(_ view: NSView) {
      guard !view.isHidden, view.alphaValue > 0 else { return }
      if let own = view as? KeyStopping {
        found += own.keyStops
        guard own.looksInside else { return }
      }
      if let button = view as? NSButton {
        if button.isEnabled, button.action != nil { found.append(KeyStop(button: button)) }
        return
      }
      view.subviews.forEach(look)
    }
    look(root)
    return found
  }

  static func frame(of stop: KeyStop, in page: NSView) -> CGRect {
    stop.place?(page) ?? page.convert(stop.bounds, from: stop.view)
  }

  static func walk(_ stops: [KeyStop], in page: NSView) -> KeyWalk {
    KeyWalk(stops.map { KeyWalk.Place(frame: frame(of: $0, in: page), leads: $0.leads) })
  }

  func index(in stops: [KeyStop], page: NSView) -> Int? {
    guard let stop else { return nil }
    if let same = stops.firstIndex(where: { $0.view === stop.view && $0.bounds == stop.bounds }) { return same }
    return lastPlace.flatMap { Self.walk(stops, in: page).nearest(to: $0) }
  }

  func light(_ next: KeyStop?, page: NSView?) {
    if let stop, stop.view !== next?.view || stop.light != nil { put(stop, lit: false) }
    stop = next
    lastPlace = nil
    guard let next else { return mark.remove() }
    if let page {
      let frame = Self.frame(of: next, in: page)
      lastPlace = CGPoint(x: frame.midX, y: frame.midY)
    }
    put(next, lit: true)
  }

  private func put(_ stop: KeyStop, lit: Bool) {
    stop.light?(lit)
    if let button = stop.view as? PaletteIconButton, !(button is GlassPillLabelButton), !button.isBordered, stop.area == nil {
      button.isKeyboardTarget = lit
      if lit { mark.remove() }
    } else if lit {
      mark.stand(under: stop)
    }
  }

  func settle() {
    guard let stop, mark.superview != nil else { return }
    mark.stand(under: stop)
  }
}

@MainActor
final class PaletteKeyMark: NSView {
  private var moved: NSObjectProtocol?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.paint(PaletteInk.selectedFill)
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func stand(under stop: KeyStop) {
    follow(stop)
    place(under: stop)
  }

  private func follow(_ stop: KeyStop) {
    moved.map(NotificationCenter.default.removeObserver)
    stop.view.postsFrameChangedNotifications = true
    moved = NotificationCenter.default.addObserver(
      forName: NSView.frameDidChangeNotification, object: stop.view, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.place(under: stop) }
    }
  }

  private func place(under stop: KeyStop) {
    guard let host = stop.view.superview else { return remove() }
    let outset = AgentPaletteMetrics.keyMarkOutset
    let rect = host.convert(stop.bounds, from: stop.view).insetBy(dx: -outset, dy: -outset)
    if superview !== host || host.subviews.firstIndex(of: self) ?? .max > host.subviews.firstIndex(of: stop.view) ?? 0 {
      host.addSubview(self, positioned: .below, relativeTo: stop.view)
    }
    frame = rect
    let inner = stop.area == nil ? stop.view.layer?.cornerRadius ?? 0 : 0
    layer?.applyPaletteCorner(radius: min(
      rect.height / 2, max(AgentPaletteMetrics.keyMarkCorner, inner > 0 ? inner + outset : 0)))
  }

  func remove() {
    moved.map(NotificationCenter.default.removeObserver)
    moved = nil
    removeFromSuperview()
  }
}
