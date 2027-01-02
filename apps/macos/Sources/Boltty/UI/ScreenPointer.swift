import AppKit

/// The pointer while ⌘ is held over the screen: an arrow in the agent's colours and, beside it, a capsule with its
/// face and what a click takes. The face is the panel's own: it comes from the prompt and goes back, or to the chat.
@MainActor
final class ScreenPointer {
  private enum Trip { case toPointer, home, toChat }

  let view = PassThroughView()
  var onFrame: ((CGRect?) -> Void)?
  var onFaceHome: (() -> Void)?
  var onFaceInChat: (() -> Void)?

  private let capsule = ScreenPointerCapsule()
  private let face = MascotNSView(conversationID: UUID(), look: MascotLook.face(for: nil))
  private var timer: Timer?
  private var trip: Trip?
  private var tripStart = Motion.now
  private var tripBegan = Motion.now
  private var tripFrom = CGRect.zero
  private var home: CGRect?
  private var chat: CGRect?
  private var pointer = CGPoint.zero
  private var offset: CGPoint?
  private var capsuleWidth: CGFloat?
  private var target: CGRect?
  private var shown: CGRect?
  private var lastTick = Motion.now
  private var cursorColours: [NSColor] = []
  private(set) var cursor: NSCursor?

  var isOut: Bool { trip == .toPointer }
  var isGoingToChat: Bool { trip == .toChat }

  init() {
    view.wantsLayer = true
    view.isHidden = true
    view.addSubview(capsule)
    view.addSubview(face)
  }

  func wear(_ look: MascotLook, identity: UUID?, colours: [NSColor]) {
    if let identity { face.reseed(conversationID: identity, look: look) } else { face.apply(look: look) }
    face.emotion = .curious
    face.reduceMotion = MotionPreferences.reduceMotion
    guard cursor == nil || colours != cursorColours else { return }
    cursorColours = colours
    cursor = Self.cursor(colours)
  }

  func comeOut(from home: CGRect?, at point: CGPoint) {
    self.home = home
    pointer = point
    let seed = CGRect(x: point.x + 20, y: point.y - 30, width: 4, height: 4)
    begin(.toPointer, from: trip == nil ? home ?? seed : face.frame)
    if offset == nil { shown = nil }
    face.alphaValue = 1
  }

  func move(to point: CGPoint, target: CGRect, name: String) {
    pointer = point
    self.target = target
    capsule.name = name
    face.lookAtWindowPoint = view.convert(point, to: nil)
    tick()
  }

  func goHome() {
    guard trip == .toPointer else { return }
    letGoOfFrame()
    begin(.home, from: face.frame)
  }

  func goToChat() {
    guard trip == .toPointer else { return }
    letGoOfFrame()
    chat = nil
    begin(.toChat, from: face.frame)
  }

  func chatFaceStands(at frame: CGRect) { chat = frame }

  func vanish() {
    guard trip != nil else { return }
    letGoOfFrame()
    arrive()
  }

  private func letGoOfFrame() {
    target = nil
    shown = nil
    onFrame?(nil)
  }

  private func begin(_ trip: Trip, from: CGRect) {
    self.trip = trip
    tripFrom = from
    tripStart = Motion.now
    tripBegan = tripStart
    lastTick = Motion.now
    view.isHidden = false
    guard timer == nil else { return tick() }
    let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
    tick()
  }

  private func arrive() {
    let trip = self.trip
    timer?.invalidate()
    timer = nil
    self.trip = nil
    offset = nil
    capsuleWidth = nil
    view.isHidden = true
    face.lookAtWindowPoint = nil
    if trip == .toChat { onFaceInChat?() }
    onFaceHome?()
  }

  private func tick() {
    guard let trip else { return }
    typealias M = AgentPaletteMetrics
    let now = Motion.now, still = MotionPreferences.reduceMotion
    let near = still ? 1 : CGFloat(1 - exp(-max(0, now - lastTick) / M.pointerGlide))
    lastTick = now
    let progress = still ? 1 : min(1, max(0, (now - tripStart) / M.pointerFaceTrip))
    let eased = CGFloat(1 - pow(1 - progress, 3))

    let wide = capsule.fittingWidth
    capsuleWidth = capsuleWidth.map { $0 + (wide - $0) * near } ?? wide
    let size = CGSize(width: (capsuleWidth ?? wide).rounded(), height: M.pointerCapsuleHeight)
    let wanted = CGPoint(
      x: pointer.x + M.pointerCapsuleOffset.width + size.width > view.bounds.maxX
        ? -M.pointerCapsuleOffset.width - size.width : M.pointerCapsuleOffset.width,
      y: pointer.y - M.pointerCapsuleOffset.height - size.height < view.bounds.minY
        ? M.pointerCapsuleOffset.height : -M.pointerCapsuleOffset.height - size.height)
    let stands = offset.map { CGPoint(x: $0.x + (wanted.x - $0.x) * near, y: $0.y + (wanted.y - $0.y) * near) } ?? wanted
    offset = stands
    capsule.frame = view.backingAlignedRect(
      CGRect(x: pointer.x + stands.x, y: pointer.y + stands.y, width: size.width, height: size.height),
      options: .alignAllEdgesNearest)
    capsule.alphaValue = trip == .toPointer ? max(0, min(1, (eased - 0.6) / 0.4)) : max(0, 1 - CGFloat(progress) * 4)

    let inset = (M.pointerCapsuleHeight - M.pointerFaceSize) / 2
    let slot = CGRect(
      x: capsule.frame.minX + inset, y: capsule.frame.minY + inset, width: M.pointerFaceSize, height: M.pointerFaceSize)
    let end: CGRect = switch trip {
    case .toPointer: slot
    case .home: home ?? CGRect(x: slot.midX, y: slot.midY, width: 1, height: 1)
    case .toChat: chat ?? tripFrom
    }
    face.frame = CGRect(
      x: tripFrom.minX + (end.minX - tripFrom.minX) * eased, y: tripFrom.minY + (end.minY - tripFrom.minY) * eased,
      width: tripFrom.width + (end.width - tripFrom.width) * eased,
      height: tripFrom.height + (end.height - tripFrom.height) * eased)
    if trip == .toChat, chat == nil { tripStart = now }

    if trip == .toPointer, let target {
      if let old = shown, near < 1, abs(old.minX - target.minX) + abs(old.minY - target.minY)
        + abs(old.width - target.width) + abs(old.height - target.height) > 1 {
        shown = CGRect(
          x: old.minX + (target.minX - old.minX) * near, y: old.minY + (target.minY - old.minY) * near,
          width: old.width + (target.width - old.width) * near, height: old.height + (target.height - old.height) * near)
      } else {
        shown = target
      }
      onFrame?(shown)
    }
    if trip != .toPointer, progress >= 1 || now - tripBegan > M.pointerFaceLongest { arrive() }
  }

  static func cursor(_ colours: [NSColor]) -> NSCursor {
    let side = AskBolttyPointerMark.side, room: CGFloat = 5
    let image = NSImage(size: NSSize(width: side + room * 2, height: side + room * 2), flipped: false) { _ in
      guard let context = NSGraphicsContext.current?.cgContext else { return false }
      let outline = AskBolttyPointerMark.outline(side: side)
      let edge = outline.copy(
        strokingWithWidth: AskBolttyPointerMark.edgeWidth, lineCap: .round, lineJoin: .round, miterLimit: 1)
      context.translateBy(x: room, y: room)
      context.saveGState()
      context.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: NSColor.black.withAlphaComponent(0.35).cgColor)
      context.setFillColor(.white)
      context.addPath(edge)
      context.fillPath()
      context.restoreGState()
      context.addPath(outline)
      context.clip()
      let shades = OklabGradient.cgColors(colours.count > 1 ? colours : [colours.first ?? .white, colours.first ?? .white])
      if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.displayP3), colors: shades as CFArray, locations: nil) {
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: side), end: CGPoint(x: side, y: 0), options: [])
      }
      return true
    }
    return NSCursor(image: image, hotSpot: NSPoint(x: room, y: room))
  }
}

private final class ScreenPointerCapsule: NSView {
  private let label = NSTextField(labelWithString: "")

  var name: String {
    get { label.stringValue }
    set { if label.stringValue != newValue { label.stringValue = newValue } }
  }

  var fittingWidth: CGFloat {
    typealias M = AgentPaletteMetrics
    return min(M.pointerCapsuleWidest, M.pointerCapsuleHeight + ceil(label.intrinsicContentSize.width) + M.pointerCapsuleTrailing)
  }

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    PaletteHelpBackdrop.install(in: self).castShadow()
    label.font = appFont(size: AgentPaletteMetrics.typeMeta)
    label.textColor = PaletteInk.primary
    label.lineBreakMode = .byTruncatingTail
    label.isSelectable = false
    addSubview(label)
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    typealias M = AgentPaletteMetrics
    let height = ceil(label.intrinsicContentSize.height)
    label.frame = CGRect(
      x: M.pointerCapsuleHeight, y: ((bounds.height - height) / 2).rounded(),
      width: max(0, bounds.width - M.pointerCapsuleHeight - M.pointerCapsuleTrailing + 4), height: height)
  }
}

extension ScreenPointing.Name {
  var words: String {
    switch self {
    case .window(let app): app
    case .screen: String(localized: "Whole Screen")
    case .block(.text): String(localized: "Text")
    case .block(.picture): String(localized: "Image")
    case .block(.row): String(localized: "pointing.row", defaultValue: "Row", comment: "Beside the pointer: a row of a table or a list")
    case .block(.list): String(localized: "pointing.list", defaultValue: "List", comment: "Beside the pointer: a list of rows on the screen")
    case .block(.table): String(localized: "pointing.table", defaultValue: "Table", comment: "Beside the pointer: a table on the screen")
    case .block(.area): String(localized: "pointing.area", defaultValue: "Area", comment: "Beside the pointer: a part of a window")
    }
  }
}
