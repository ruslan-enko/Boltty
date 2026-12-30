import AppKit

/// A disc of the state's colour with what it means on it: a sign, or how many.
final class RingBadge: NSView {
  enum Sign: Equatable {
    case icon(BolttyIcon)
    case count(Int)
  }

  private static let iconShare: CGFloat = 0.66
  private static let countShare: CGFloat = 0.58
  private static let goneScale: CGFloat = 0.6
  private static let reach: CGFloat = 0.34

  private let picture = NSImageView()
  private var shown: (tone: RingTone, sign: Sign)?

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    picture.imageScaling = .scaleNone
    picture.setAccessibilityElement(false)
    addSubview(picture)
    setAccessibilityElement(false)
    alphaValue = 0
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func show(_ tone: RingTone?, _ next: Sign?, animated: Bool) {
    guard let tone, let next else {
      guard shown != nil else { return }
      shown = nil
      return appear(false, animated: animated)
    }
    guard shown?.tone != tone || shown?.sign != next else { return }
    let isNew = shown == nil
    if !isNew, animated { MotionPreferences.crossfade(self, over: Motion.standard) }
    shown = (tone, next)
    layer?.paint(RingInk.of(tone).fill)
    picture.contentTintColor = RingInk.of(tone).onFill
    draw(next)
    if isNew { appear(true, animated: animated) }
  }

  /// On a bare face, its middle on the diagonal and as far along it on every surface.
  static func frame(on face: CGRect, side: CGFloat) -> CGRect {
    let away = (face.width * reach).rounded()
    return CGRect(x: face.midX + away - side / 2, y: face.midY + away - side / 2, width: side, height: side)
  }

  /// The room round the sign in whole points: AppKit rounds a half away, and the sign then stands off the middle.
  private static func signSide(in side: CGFloat) -> CGFloat {
    side - 2 * (side * (1 - iconShare) / 2).rounded()
  }

  private func draw(_ sign: Sign) {
    guard bounds.width > 0 else { return }
    picture.image = switch sign {
    case let .icon(icon): Self.image(of: icon, side: Self.signSide(in: bounds.width))
    case let .count(count): Self.image(of: "\(min(count, 99))", side: bounds.width)
    }
  }

  static func image(of icon: BolttyIcon, side: CGFloat) -> NSImage? {
    icon.isSolid ? icon.image(size: side) : icon.heavyImage(size: side)
  }

  private static func image(of words: String, side: CGFloat) -> NSImage {
    let size = (side * countShare * (words.count > 1 ? 0.85 : 1)).rounded()
    let text = NSAttributedString(string: words, attributes: [
      .font: appFont(size: size, weight: .bold).withMonospacedDigits, .foregroundColor: NSColor.black,
    ])
    let font = appFont(size: size, weight: .bold)
    let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
      text.draw(with: NSRect(
        x: (rect.width - text.size().width) / 2, y: (rect.height - font.capHeight) / 2, width: rect.width, height: 0))
      return true
    }
    image.isTemplate = true
    return image
  }

  private func appear(_ isShown: Bool, animated: Bool) {
    guard let layer else { return }
    let from = (layer.presentation() ?? layer).opacity
    alphaValue = isShown ? 1 : 0
    guard animated else { return }
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = from
    fade.toValue = isShown ? 1 : 0
    fade.duration = Motion.scaled(Motion.standard)
    layer.add(fade, forKey: "opacity")
    guard !MotionPreferences.reduceMotion else { return }
    let small = Motion.centredScale(Self.goneScale, size: bounds.size)
    let grow = CASpringAnimation(perceptualDuration: 0.4, bounce: 0.2)
    grow.keyPath = "transform"
    grow.fromValue = NSValue(caTransform3D: isShown ? small : CATransform3DIdentity)
    grow.toValue = NSValue(caTransform3D: isShown ? CATransform3DIdentity : small)
    grow.duration = grow.settlingDuration
    layer.add(grow, forKey: "grow")
  }

  override func layout() {
    super.layout()
    layer?.applyPaletteCorner(radius: bounds.width / 2)
    guard picture.frame != bounds else { return }
    picture.frame = bounds
    if let shown { draw(shown.sign) }
  }
}

final class ChatRingFaceView: NSView {
  struct Build: Equatable {
    var ring: CGFloat
    var line: CGFloat
    /// In a ring; with no ring but a badge; with neither.
    var face, bareFace, restingFace: CGFloat
    var badge: CGFloat
    /// A small ring has no room for the badge, and closes.
    var badgesRing = true

    static let row = Build(ring: 36, line: 3.6, face: 23, bareFace: 29, restingFace: 25, badge: 17, badgesRing: false)
    static let now = Build(ring: 56, line: 5, face: 34, bareFace: 47, restingFace: 47, badge: 23)

    /// Its middle stands on the ring's line, at the lower right.
    var badgeMiddle: CGFloat { ring / 2 + (badgesRing ? (ring - line) / 2 : (ring - badge) / 2 + 2) * 0.7071 }
    var badgeFrame: CGRect {
      let corner = AgentPaletteMetrics.onPixelGrid(badgeMiddle - badge / 2)
      return CGRect(x: corner, y: corner, width: badge, height: badge)
    }
    var size: CGSize {
      let side = max(ring, (badgeMiddle + badge / 2).rounded(.up))
      return CGSize(width: side, height: side)
    }
    var stage: CGFloat { max(face, bareFace, restingFace) }
  }

  private static let faintFace: CGFloat = 0.45
  private static let settleDuration = 0.3

  let build: Build
  private let ringView: RingView
  private let badge = RingBadge()
  private let stage = NSView()
  private let picture = NSImageView()
  private(set) var liveFace: MascotNSView?
  private var cluster: GroupFacesView?
  private var liveFaceToken = 0

  private(set) var agent: AgentId?
  private(set) var ring: ChatRing?
  private var isFaint = false
  private var mood = MascotEmotion.curious
  private let identity: UUID

  override var isFlipped: Bool { true }

  init(build: Build, identity: UUID) {
    self.build = build
    self.identity = identity
    ringView = RingView(line: build.line, shape: build.badgesRing ? .open : .closed)
    super.init(frame: CGRect(origin: .zero, size: build.size))
    wantsLayer = true
    addSubview(ringView)
    stage.wantsLayer = true
    addSubview(stage)
    picture.imageScaling = .scaleProportionallyUpOrDown
    stage.addSubview(picture)
    picture.setAccessibilityElement(false)
    addSubview(badge)
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func show(
    _ next: ChatRing?, agent newAgent: AgentId?, group members: [GroupRoom.Member] = [], isFaint faint: Bool = false,
    animated: Bool = true
  ) {
    let moves = animated && window?.isVisible == true
    if members.count > 1 { return gather(members, ring: next, animated: moves) }
    let (was, wasMood) = (agent, mood)
    mood = faint ? .sleeping : next?.mood ?? .curious
    if newAgent != agent || mood != wasMood || picture.image == nil {
      agent = newAgent
      picture.image = Self.image(of: newAgent, mood: mood, side: build.stage)
      liveFace?.apply(look: MascotLook.face(for: newAgent))
    }
    ring = next
    draw(animated: moves)
    let sign = build.badgesRing || next?.drawn() == nil ? next?.badge : nil
    badge.show(sign == nil ? nil : next?.tone, sign.map { .icon($0) }, animated: moves)
    if faint != isFaint {
      isFaint = faint
      stage.alphaValue = faint ? Self.faintFace : 1
      if moves { MotionPreferences.crossfade(stage, over: Motion.standard) }
    }
    fitFace(animated: moves)
    syncLiveFace(from: was == newAgent && moves ? wasMood : mood)
  }

  func tick() {
    if ring?.beat != nil, cluster == nil { draw(animated: true) }
  }

  private func gather(_ members: [GroupRoom.Member], ring next: ChatRing?, animated: Bool) {
    ring = next
    let view = cluster ?? {
      let made = GroupFacesView()
      addSubview(made, positioned: .below, relativeTo: badge)
      cluster = made
      return made
    }()
    ringView.isHidden = true
    stage.isHidden = true
    view.show(members)
    badge.show(next?.badge == nil ? nil : next?.tone, next?.badge.map { .icon($0) }, animated: animated)
    needsLayout = true
  }

  private func draw(animated: Bool) {
    ringView.show(
      ring.flatMap { ring in ring.drawn().map {
        RingView.Look(tone: ring.tone, share: $0, parts: ring.parts, closes: build.badgesRing && ring.badge == nil)
      } },
      animated: animated)
  }

  private var faceSide: CGFloat {
    if ring?.drawn() != nil { return build.face }
    return ring?.badge == nil ? build.restingFace : build.bareFace
  }

  private func fitFace(animated: Bool) {
    guard let layer = stage.layer else { return }
    let scale = faceSide / build.stage
    guard animated else {
      layer.removeAnimation(forKey: "transform")
      layer.transform = Motion.centredScale(scale, size: CGSize(width: build.stage, height: build.stage))
      return
    }
    MotionPreferences.springScale(layer, to: scale)
  }

  override func layout() {
    super.layout()
    let box = CGRect(x: 0, y: 0, width: build.ring, height: build.ring)
    if ringView.frame != box { ringView.frame = box }
    cluster?.frame = box
    let inset = (build.ring - build.stage) / 2, face = box.insetBy(dx: inset, dy: inset)
    if stage.frame != face {
      stage.frame = face
      picture.frame = stage.bounds
      fitFace(animated: false)
    }
    badge.frame = build.badgeFrame
    if let liveFace, liveFace.frame != stage.bounds { liveFace.frame = stage.bounds }
  }

  /// Alive while it works, and for as long as one mood takes to become the next.
  private func syncLiveFace(from old: MascotEmotion) {
    guard let agent, !MotionPreferences.reduceMotion || liveFace != nil else { return }
    let works = mood == .thinking && !MotionPreferences.reduceMotion
    guard works || liveFace != nil || old != mood else { return }
    if liveFace?.emotion == mood { return }
    liveFaceToken += 1
    let token = liveFaceToken
    guard works || window != nil else { return dropLiveFace(token) }
    let view = liveFace ?? makeLiveFace(agent, as: works && old == mood ? .curious : old)
    view.emotion = mood
    if works {
      view.transition(toAwake: 1, over: 0)
    } else {
      view.transition(toAwake: 0, over: Self.settleDuration) { [weak self] in self?.dropLiveFace(token) }
      DispatchQueue.main.asyncAfter(
        deadline: .now() + Motion.scaled(Self.settleDuration * 2 + 0.2)
      ) { [weak self] in self?.dropLiveFace(token) }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + Motion.scaled(0.06)) { [weak self] in
      guard let self, self.liveFaceToken == token, self.liveFace != nil else { return }
      self.picture.isHidden = true
    }
  }

  private func makeLiveFace(_ agent: AgentId, as mood: MascotEmotion) -> MascotNSView {
    let view = MascotNSView(conversationID: identity, look: MascotLook.face(for: agent))
    view.setAccessibilityElement(false)
    view.restAsPicture(of: MascotSnapshotCache.identity)
    view.stand(as: mood)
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

  static func image(of agent: AgentId?, mood: MascotEmotion = .curious, side: CGFloat) -> NSImage? {
    guard let image = MascotSnapshotCache.image(
      MascotLook.face(for: agent), mood: mood, size: side, scale: AgentHistoryFaces.scale)
    else { return nil }
    return NSImage(cgImage: image, size: NSSize(width: side, height: side))
  }
}
