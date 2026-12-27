import AppKit

final class ChatRingFaceView: NSView {
  struct Build: Equatable {
    var ring: CGFloat
    var line: CGFloat
    var face: CGFloat
    var restingFace: CGFloat
    var hasLabel = false

    static let row = Build(ring: 36, line: 3.4, face: 22, restingFace: 25)
    static let now = Build(ring: 56, line: 5, face: 35, restingFace: 35, hasLabel: true)
    static let card = Build(ring: 70, line: 6, face: 44, restingFace: 44, hasLabel: true)

    var size: CGSize { CGSize(width: hasLabel ? 70 : ring, height: ring + (hasLabel ? 6 : 0)) }
  }

  let build: Build
  private let ringView: RingView
  private let label = NSTextField(labelWithString: "")
  private let stage = NSView()
  private let picture = NSImageView()
  private(set) var liveFace: MascotNSView?
  private var liveFaceToken = 0
  private static let settleDuration = 0.3

  private(set) var agent: AgentId?
  private(set) var ring: ChatRing?
  private let identity: UUID

  override var isFlipped: Bool { true }

  init(build: Build, identity: UUID) {
    self.build = build
    self.identity = identity
    ringView = RingView(line: build.line)
    super.init(frame: CGRect(origin: .zero, size: build.size))
    wantsLayer = true
    addSubview(ringView)
    stage.wantsLayer = true
    addSubview(stage)
    picture.imageScaling = .scaleProportionallyUpOrDown
    stage.addSubview(picture)
    label.font = roundedAppFont(size: AgentPaletteMetrics.typeFootnote, weight: .semibold).withMonospacedDigits
    label.alignment = .center
    label.isHidden = !build.hasLabel
    label.setAccessibilityElement(false)
    picture.setAccessibilityElement(false)
    addSubview(label)
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func show(_ next: ChatRing?, agent newAgent: AgentId, animated: Bool = true) {
    let moves = animated && window?.isVisible == true
    if newAgent != agent {
      agent = newAgent
      picture.image = Self.image(of: newAgent, side: build.restingFace)
      liveFace?.apply(look: MascotLook.face(for: newAgent))
    }
    let old = ring
    ring = next
    ringView.show(next.map {
      RingView.Look(fill: $0.share.map { .share($0) } ?? .beads, ink: RingInk.of($0.tone).arc)
    }, animated: moves)
    fitFace(animated: moves)
    syncWords(changed: old?.tone != next?.tone, animated: moves)
    syncLiveFace()
  }

  func tick() {
    if ring?.ticks == true { syncWords(changed: false, animated: false) }
  }

  private func syncWords(changed: Bool, animated: Bool) {
    guard build.hasLabel else { return }
    let words = ring?.words() ?? ""
    guard changed || label.stringValue != words else { return }
    if changed, animated { MotionPreferences.crossfade(label, over: Motion.standard) }
    label.stringValue = words
    label.textColor = ring.map { RingInk.of($0.tone).words } ?? PaletteInk.secondary
    needsLayout = true
  }

  private func fitFace(animated: Bool) {
    guard build.face != build.restingFace, let layer = stage.layer else { return }
    let scale = ring == nil ? 1 : build.face / build.restingFace
    guard animated else {
      layer.removeAnimation(forKey: "transform")
      layer.transform = Motion.centredScale(scale, size: CGSize(width: build.restingFace, height: build.restingFace))
      return
    }
    MotionPreferences.springScale(layer, to: scale)
  }

  override func layout() {
    super.layout()
    let ringFrame = CGRect(x: (bounds.width - build.ring) / 2, y: 0, width: build.ring, height: build.ring)
    if ringView.frame != ringFrame { ringView.frame = ringFrame }
    let side = build.restingFace
    let faceFrame = CGRect(x: ringFrame.midX - side / 2, y: ringFrame.midY - side / 2, width: side, height: side)
    if stage.frame != faceFrame {
      stage.frame = faceFrame
      picture.frame = stage.bounds
      fitFace(animated: false)
    }
    if let liveFace, liveFace.frame != stage.bounds { liveFace.frame = stage.bounds }
    guard build.hasLabel else { return }
    label.centre(at: CGPoint(x: bounds.midX, y: ringFrame.midY + build.ring * 0.47))
  }

  private func syncLiveFace() {
    guard let agent else { return }
    var works = false
    if case .working = ring?.tone { works = true }
    let live = works && !MotionPreferences.reduceMotion
    guard live || liveFace != nil else { return }
    if live, liveFace?.emotion == .thinking { return }
    liveFaceToken += 1
    let token = liveFaceToken
    if live {
      let view = liveFace ?? makeLiveFace(agent)
      view.emotion = .thinking
      view.transition(toAwake: 1, over: window == nil ? 0 : Self.settleDuration)
      DispatchQueue.main.asyncAfter(deadline: .now() + Motion.scaled(0.06)) { [weak self] in
        guard let self, self.liveFaceToken == token else { return }
        self.picture.isHidden = true
      }
    } else if window != nil, let view = liveFace {
      view.emotion = .curious
      view.transition(toAwake: 0, over: Self.settleDuration) { [weak self] in self?.dropLiveFace(token) }
      DispatchQueue.main.asyncAfter(
        deadline: .now() + Motion.scaled(Self.settleDuration * 2 + 0.2)
      ) { [weak self] in self?.dropLiveFace(token) }
    } else {
      dropLiveFace(token)
    }
  }

  private func makeLiveFace(_ agent: AgentId) -> MascotNSView {
    let view = MascotNSView(conversationID: identity, look: MascotLook.face(for: agent))
    view.setAccessibilityElement(false)
    view.restAsPicture(of: MascotSnapshotCache.identity)
    view.frame = stage.bounds
    stage.addSubview(view, positioned: .above, relativeTo: picture)
    liveFace = view
    return view
  }

  private func dropLiveFace(_ token: Int) {
    guard token == liveFaceToken, let view = liveFace else { return }
    picture.isHidden = false
    view.leaveClock()
    view.removeFromSuperview()
    liveFace = nil
  }

  static func image(of agent: AgentId, side: CGFloat) -> NSImage? {
    guard let image = MascotSnapshotCache.image(MascotLook.face(for: agent), size: side, scale: AgentHistoryFaces.scale)
    else { return nil }
    return NSImage(cgImage: image, size: NSSize(width: side, height: side))
  }
}

extension NSTextField {
  /// The words' own middle there, with room round them so none is cut.
  func centre(at point: CGPoint) {
    let size = attributedStringValue.size()
    let width = ceil(max(size.width, intrinsicContentSize.width)) + 6
    let height = ceil(intrinsicContentSize.height)
    alignment = .center
    frame = CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)
  }
}
