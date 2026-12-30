import AppKit
import CoreImage
import QuartzCore

struct PaletteGlassGradientStop: Equatable {
  let color: NSColor
  let location: CGFloat

  init(color: NSColor, location: CGFloat) {
    self.color = color
    self.location = location
  }

  static func srgb(
    _ r: CGFloat,
    _ g: CGFloat,
    _ b: CGFloat,
    alpha: CGFloat,
    at location: CGFloat
  ) -> PaletteGlassGradientStop {
    PaletteGlassGradientStop(
      color: NSColor(srgbRed: r, green: g, blue: b, alpha: alpha),
      location: location
    )
  }
}

enum PaletteGlassRamp {
  static let resolution = 32

  static func resample(
    _ keyStops: [PaletteGlassGradientStop],
    count: Int = resolution
  ) -> [PaletteGlassGradientStop] {
    guard keyStops.count >= 2, count >= 2 else { return keyStops }
    let sorted = keyStops.sorted { $0.location < $1.location }

    let locations = sorted.map { $0.location }
    let srgb = sorted.map { $0.color.usingColorSpace(.sRGB) ?? $0.color }

    let alphas = srgb.map { $0.alphaComponent }
    let channels: [[CGFloat]] = [
      srgb.map { $0.redComponent * $0.alphaComponent },
      srgb.map { $0.greenComponent * $0.alphaComponent },
      srgb.map { $0.blueComponent * $0.alphaComponent },
    ]

    let alphaSpline = MonotoneSpline(x: locations, y: alphas)
    let channelSplines = channels.map { MonotoneSpline(x: locations, y: $0) }

    return (0..<count).map { index in
      let location = CGFloat(index) / CGFloat(count - 1)
      let alpha = min(max(alphaSpline.value(at: location), 0), 1)

      func unpremultiplied(_ spline: MonotoneSpline) -> CGFloat {
        guard alpha > 0 else { return 0 }
        return min(max(spline.value(at: location) / alpha, 0), 1)
      }

      return PaletteGlassGradientStop(
        color: NSColor(
          srgbRed: unpremultiplied(channelSplines[0]),
          green: unpremultiplied(channelSplines[1]),
          blue: unpremultiplied(channelSplines[2]),
          alpha: alpha
        ),
        location: location
      )
    }
  }

  struct MonotoneSpline {
    private let x: [CGFloat]
    private let y: [CGFloat]
    private let m: [CGFloat]

    init(x: [CGFloat], y: [CGFloat]) {
      self.x = x
      self.y = y

      let n = x.count
      guard n >= 2 else {
        self.m = Array(repeating: 0, count: n)
        return
      }

      var delta = [CGFloat](repeating: 0, count: n - 1)
      for i in 0..<(n - 1) {
        let h = x[i + 1] - x[i]
        delta[i] = h > 0 ? (y[i + 1] - y[i]) / h : 0
      }

      var tangents = [CGFloat](repeating: 0, count: n)
      tangents[0] = delta[0]
      tangents[n - 1] = delta[n - 2]
      for i in 1..<(n - 1) {
        tangents[i] = delta[i - 1] * delta[i] <= 0 ? 0 : (delta[i - 1] + delta[i]) / 2
      }

      for i in 0..<(n - 1) {
        if delta[i] == 0 {
          tangents[i] = 0
          tangents[i + 1] = 0
          continue
        }
        let alpha = tangents[i] / delta[i]
        let beta = tangents[i + 1] / delta[i]
        let magnitude = alpha * alpha + beta * beta
        if magnitude > 9 {
          let scale = 3 / magnitude.squareRoot()
          tangents[i] = scale * alpha * delta[i]
          tangents[i + 1] = scale * beta * delta[i]
        }
      }

      self.m = tangents
    }

    func value(at location: CGFloat) -> CGFloat {
      guard let first = x.first, let last = x.last, x.count >= 2 else {
        return y.first ?? 0
      }
      if location <= first { return y[0] }
      if location >= last { return y[y.count - 1] }

      var index = 0
      for i in 0..<(x.count - 1) where location >= x[i] && location <= x[i + 1] {
        index = i
        break
      }

      let h = x[index + 1] - x[index]
      guard h > 0 else { return y[index] }
      let t = (location - x[index]) / h
      let t2 = t * t
      let t3 = t2 * t

      let h00 = 2 * t3 - 3 * t2 + 1
      let h10 = t3 - 2 * t2 + t
      let h01 = -2 * t3 + 3 * t2
      let h11 = t3 - t2

      return h00 * y[index]
        + h10 * h * m[index]
        + h01 * y[index + 1]
        + h11 * h * m[index + 1]
    }
  }
}

struct PaletteGlassVerticalOverlay: Equatable {
  let stops: [PaletteGlassGradientStop]
  let reducedTransparencyStops: [PaletteGlassGradientStop]
  let topColor: NSColor?
  let bottomColor: NSColor?
  let bottomOpacity: CGFloat
  let baseFillColor: NSColor?
  let usesSoftLightBlend: Bool

  let glassTintAlpha: CGFloat?

  static let ground = (dark: OKLCH(0.17, 0.01, 75), light: OKLCH(0.985, 0, 0))
  /// With no glass to dim it, the ground is a step greyer, or white cards are not seen on it.
  private static let solidLight = OKLCH(0.955, 0, 0)

  static let bolttyAIPromptRamp = panelRamp(
    dark: [(0, 0.96), (0.4, 0.9), (0.7, 0.78), (1, 0.52)], light: [(0, 0.82), (0.4, 0.64), (0.7, 0.42), (1, 0.2)])

  static let bolttyAISolidRamp = panelRamp(dark: [(0, 1), (1, 0.97)], light: [(0, 1), (1, 1)], onLight: solidLight)

  var isPanelRamp: Bool { self == .bolttyAIPromptRamp || self == .bolttyAISolidRamp }

  static func groundColor(alpha: CGFloat) -> NSColor {
    .themed(light: ground.light.color(alpha: alpha), dark: ground.dark.color(alpha: alpha))
  }

  private typealias RampPoint = (at: CGFloat, alpha: CGFloat)

  private static func panelRamp(
    dark: [RampPoint], light: [RampPoint], onLight lightGround: OKLCH = ground.light
  ) -> PaletteGlassVerticalOverlay {
    func ramp(_ points: [RampPoint], _ ground: OKLCH) -> [PaletteGlassGradientStop] {
      PaletteGlassRamp.resample(points.map { PaletteGlassGradientStop(color: ground.color(alpha: $0.alpha), location: $0.at) })
    }
    func themed(dark: [RampPoint], light: [RampPoint], onLight: OKLCH) -> [PaletteGlassGradientStop] {
      zip(ramp(dark, ground.dark), ramp(light, onLight)).map { dark, light in
        PaletteGlassGradientStop(color: .themed(light: light.color, dark: dark.color), location: dark.location)
      }
    }
    let solid: [RampPoint] = [(0, 1), (1, 0.98)]
    return multiStop(
      themed(dark: dark, light: light, onLight: lightGround),
      reducedTransparencyStops: themed(dark: solid, light: solid, onLight: solidLight), glassTintAlpha: 0)
  }

  static func multiStop(
    _ stops: [PaletteGlassGradientStop],
    reducedTransparencyStops: [PaletteGlassGradientStop] = [],
    baseFillColor: NSColor? = nil,
    glassTintAlpha: CGFloat? = nil
  ) -> PaletteGlassVerticalOverlay {
    PaletteGlassVerticalOverlay(
      stops: stops,
      reducedTransparencyStops: reducedTransparencyStops,
      topColor: stops.first?.color,
      bottomColor: stops.last?.color,
      bottomOpacity: 1,
      baseFillColor: baseFillColor,
      usesSoftLightBlend: false,
      glassTintAlpha: glassTintAlpha
    )
  }

  func stops(reduceTransparency: Bool) -> [PaletteGlassGradientStop] {
    guard reduceTransparency, !reducedTransparencyStops.isEmpty else { return stops }
    return reducedTransparencyStops
  }

  init(bottomOpacity: CGFloat) {
    self.stops = []
    self.reducedTransparencyStops = []
    self.topColor = nil
    self.bottomColor = nil
    self.bottomOpacity = bottomOpacity
    self.baseFillColor = nil
    self.usesSoftLightBlend = false
    self.glassTintAlpha = nil
  }

  init(
    topColor: NSColor?,
    bottomColor: NSColor?,
    bottomOpacity: CGFloat = 1,
    baseFillColor: NSColor? = nil,
    usesSoftLightBlend: Bool = false,
    glassTintAlpha: CGFloat? = nil
  ) {
    self.stops = []
    self.reducedTransparencyStops = []
    self.topColor = topColor
    self.bottomColor = bottomColor
    self.bottomOpacity = bottomOpacity
    self.baseFillColor = baseFillColor
    self.usesSoftLightBlend = usesSoftLightBlend
    self.glassTintAlpha = glassTintAlpha
  }

  private init(
    stops: [PaletteGlassGradientStop],
    reducedTransparencyStops: [PaletteGlassGradientStop],
    topColor: NSColor?,
    bottomColor: NSColor?,
    bottomOpacity: CGFloat,
    baseFillColor: NSColor?,
    usesSoftLightBlend: Bool,
    glassTintAlpha: CGFloat?
  ) {
    self.stops = stops
    self.reducedTransparencyStops = reducedTransparencyStops
    self.topColor = topColor
    self.bottomColor = bottomColor
    self.bottomOpacity = bottomOpacity
    self.baseFillColor = baseFillColor
    self.usesSoftLightBlend = usesSoftLightBlend
    self.glassTintAlpha = glassTintAlpha
  }

}

private final class PaletteGlassOverlayView: NSView {
  override var allowsVibrancy: Bool { false }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

fileprivate final class PaletteGlassContentView: NSView {
  override var allowsVibrancy: Bool { false }
}

struct PaletteSurfaceStyle: Equatable {
  let wash: PaletteGlassVerticalOverlay?
  let drawsOuterShadow: Bool
  let edgeAlpha: CGFloat
  let glassTintAlpha: CGFloat?

  init(
    wash: PaletteGlassVerticalOverlay? = nil,
    drawsOuterShadow: Bool = true,
    edgeAlpha: CGFloat = PaletteGlassHost.edgeHighlightAlpha,
    glassTintAlpha: CGFloat? = nil
  ) {
    self.wash = wash
    self.drawsOuterShadow = drawsOuterShadow
    self.edgeAlpha = edgeAlpha
    self.glassTintAlpha = glassTintAlpha
  }

  static let bolttyAI = PaletteSurfaceStyle(
    drawsOuterShadow: false,
    edgeAlpha: 0,
    glassTintAlpha: 0
  )

  static let bolttyAIPrompt = panel(.bolttyAIPromptRamp)

  static func bolttyAIReading(_ backdrop: ChatBackdrop) -> PaletteSurfaceStyle {
    backdrop == .standard ? bolttyAIPrompt : panel(.bolttyAISolidRamp)
  }

  private static func panel(_ wash: PaletteGlassVerticalOverlay) -> PaletteSurfaceStyle {
    PaletteSurfaceStyle(
      wash: wash, drawsOuterShadow: false, edgeAlpha: 0, glassTintAlpha: 0)
  }

  static let bolttyAIControl = bolttyAI

  static let bolttyAIComposer = bolttyAI

  static let plain = PaletteSurfaceStyle()
}

final class PaletteGlassHost: NSView {
  var cornerRadius: CGFloat {
    didSet {
      applyCornerRadius()
      needsLayout = true
    }
  }

  private let effectiveCornerCurve: CALayerCornerCurve = .continuous

  var renderedCorner: PaletteCorner {
    PaletteCorner(radius: effectiveCornerRadius, curve: effectiveCornerCurve)
  }

  var effectIsInteractive: Bool {
    didSet { applyInteractionState() }
  }

  private(set) var hostedContentView: NSView = PaletteGlassContentView()
  private let hostsContentInGlass: Bool

  var isUsingGlassForTesting: Bool {
    effectView?.isHidden == false && colorLayerView.isHidden
  }

  var usesSystemGlass: Bool {
    !isHidden && effectView is NSGlassEffectView && effectView?.isHidden == false
  }



  var surfaceStyleForTesting: PaletteSurfaceStyle { style }

  var currentSurfaceStyle: PaletteSurfaceStyle { style }

  var hasVerticalOverlayForTesting: Bool {
    verticalOverlay != nil && !verticalOverlayView.isHidden
  }

  var verticalOverlayColorsForTesting: [CGColor] {
    verticalOverlayGradientLayer.colors as? [CGColor] ?? []
  }




  var overlayAvoidsOffscreenPassForTesting: Bool {
    guard let overlay = verticalOverlayView.layer else { return false }
    let layers = [overlay, verticalOverlayGradientLayer] + rimShadeLayers
    return layers.allSatisfy { $0.filters == nil && !$0.shouldRasterize }
  }








  private var style: PaletteSurfaceStyle
  private var drawsOuterShadow: Bool
  private var verticalOverlay: PaletteGlassVerticalOverlay?
  private var fadingOutOverlay: PaletteGlassVerticalOverlay?
  private var washFadeGeneration = 0
  private var glassEdges: [NSLayoutConstraint] = []
  private var effectView: NSView?
  private let colorLayerView = NSView(frame: .zero)
  private let verticalOverlayView = PaletteGlassOverlayView(frame: .zero)
  private let verticalOverlayGradientLayer = CAGradientLayer()
  private let rimShade = CALayer()
  private let rimShadeFade = CAGradientLayer()
  private let rimShadeLayers = PaletteGlassHost.rimShade.map { _ in CALayer() }
  static let rimShade: [(width: CGFloat, alpha: CGFloat)] = [(0.5, 0.25), (1, 0.23), (1.5, 0.07)]
  static let rimOpacity: Float = 0.7
  private let rimCover = CALayer()
  private let rimLight = CALayer()
  private let rimLightFade = CAGradientLayer()
  private let rimLightLayers = PaletteGlassHost.rimLight.map { _ in CALayer() }
  static let rimLight: [(width: CGFloat, dark: CGFloat, light: CGFloat)] = [(0.5, 0.18, 0.9), (1, 0.065, 0.4)]
  private var showsGlass = true
  var shadesRim = true {
    didSet { if shadesRim != oldValue { applyVerticalOverlayColors() } }
  }

  init(
    content: NSView,
    cornerRadius: CGFloat,
    style: PaletteSurfaceStyle = .plain,
    hostsContentInGlass: Bool = false
  ) {
    self.cornerRadius = cornerRadius
    self.hostsContentInGlass = hostsContentInGlass
    self.effectIsInteractive = false
    self.style = style
    self.drawsOuterShadow = style.drawsOuterShadow
    self.verticalOverlay = hostsContentInGlass ? nil : style.wash
    super.init(frame: .zero)

    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.masksToBounds = false
    setupEffect(with: content)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layout() {
    super.layout()
    ensureStackingOrder()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    applyCornerRadius()
    layoutVerticalOverlayGradient()
    CATransaction.commit()
    applyOuterShadow()
    applyEdge()
  }

  /// The overlay view clips to the corner; its layers only fill it. The rim
  /// shades keep the corner because a border follows it.
  private func layoutVerticalOverlayGradient() {
    let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    let bounds = verticalOverlayView.bounds
    for layer in [verticalOverlayGradientLayer, rimCover, rimShade, rimLight] + rimShadeLayers + rimLightLayers {
      layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
      layer.frame = bounds
      layer.contentsScale = scale
    }
    rimShadeFade.frame = CGRect(x: 0, y: 0, width: bounds.width, height: effectiveCornerRadius)
    rimLightFade.frame = bounds
    if bounds.height > 0 {
      let fade = Double(min(effectiveCornerRadius * 1.1, bounds.height / 2) / bounds.height)
      rimLightFade.locations = [0, NSNumber(value: fade * 0.25), NSNumber(value: fade), NSNumber(value: 1 - fade), NSNumber(value: 1 - fade * 0.25), 1]
    }
    applyVerticalOverlayColors()
  }

  private func applyContinuousCorner(
    to layer: CALayer?,
    radius: CGFloat,
    masksToBounds: Bool = false
  ) {
    guard let layer else { return }
    layer.cornerRadius = radius
    layer.cornerCurve = effectiveCornerCurve
    layer.masksToBounds = masksToBounds
  }

  private func ensureStackingOrder() {
    if let effectView, effectView.superview === self {
      addSubview(effectView, positioned: .below, relativeTo: verticalOverlayView)
    }
    if verticalOverlayView.superview === self {
      addSubview(verticalOverlayView, positioned: .above, relativeTo: effectView)
    }
    if !hostsContentInGlass, hostedContentView.superview === self {
      addSubview(hostedContentView, positioned: .above, relativeTo: verticalOverlayView)
    }
    colorLayerView.layer?.zPosition = 0
    effectView?.layer?.zPosition = 1
    verticalOverlayView.layer?.zPosition = 2
    hostedContentView.layer?.zPosition = 10
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    applyAppearance()
    needsLayout = true
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    applyAppearance()
    needsLayout = true
  }

  static let reducedTransparencyFill = NSColor.themed(light: .white, dark: .black)

  func apply(showsGlass: Bool) {
    self.showsGlass = showsGlass
    renderBackgroundStyle()
  }

  private func setupEffect(with content: NSView) {
    hostedContentView.translatesAutoresizingMaskIntoConstraints = false
    content.translatesAutoresizingMaskIntoConstraints = false
    hostedContentView.addSubview(content)
    NSLayoutConstraint.activate([
      content.leadingAnchor.constraint(equalTo: hostedContentView.leadingAnchor),
      content.trailingAnchor.constraint(equalTo: hostedContentView.trailingAnchor),
      content.topAnchor.constraint(equalTo: hostedContentView.topAnchor),
      content.bottomAnchor.constraint(equalTo: hostedContentView.bottomAnchor)
    ])

    let glass = NSGlassEffectView()
    glass.style = .regular
    glass.cornerRadius = cornerRadius
    glass.translatesAutoresizingMaskIntoConstraints = false
    if hostsContentInGlass {
      glass.contentView = hostedContentView
    } else {
      let glassSpacer = NSView(frame: .zero)
      glassSpacer.translatesAutoresizingMaskIntoConstraints = false
      glass.contentView = glassSpacer
    }
    effectView = glass

    colorLayerView.wantsLayer = true
    colorLayerView.translatesAutoresizingMaskIntoConstraints = false
    colorLayerView.isHidden = true
    addSubview(colorLayerView)
    pinEdges(of: colorLayerView, to: self)

    if let effectView {
      addSubview(effectView)
      glassEdges = pinEdges(of: effectView, to: self)
    }

    verticalOverlayView.wantsLayer = true
    verticalOverlayView.translatesAutoresizingMaskIntoConstraints = false
    applyContinuousCorner(to: verticalOverlayView.layer, radius: cornerRadius, masksToBounds: true)
    verticalOverlayView.layer?.backgroundColor = NSColor.clear.cgColor

    configureGradientAxis(verticalOverlayGradientLayer)

    applyVerticalOverlayColors()
    verticalOverlayView.layer?.addSublayer(verticalOverlayGradientLayer)
    rimCover.borderWidth = Self.lightGlassInset
    rimCover.paint(.themed(light: PaletteGlassVerticalOverlay.ground.light.color(alpha: 1), dark: .clear), .borderColor)
    verticalOverlayView.layer?.addSublayer(rimCover)
    for (layer, shade) in zip(rimShadeLayers, Self.rimShade) {
      layer.borderWidth = shade.width
      layer.paint(PaletteGlassVerticalOverlay.groundColor(alpha: shade.alpha), .borderColor)
      rimShade.addSublayer(layer)
    }
    configureGradientAxis(rimShadeFade)
    rimShadeFade.colors = [0, 0.45, 1].map { NSColor.black.withAlphaComponent($0).cgColor }
    rimShadeFade.locations = [0, 0.72, 1]
    rimShade.mask = rimShadeFade
    verticalOverlayView.layer?.addSublayer(rimShade)
    for (layer, light) in zip(rimLightLayers, Self.rimLight) {
      layer.borderWidth = light.width
      layer.paint(
        .themed(light: NSColor.white.withAlphaComponent(light.light), dark: NSColor.white.withAlphaComponent(light.dark)),
        .borderColor)
      rimLight.addSublayer(layer)
    }
    configureGradientAxis(rimLightFade)
    rimLightFade.colors = [1, 0.8, 0, 0, 0.8, 1].map { NSColor.black.withAlphaComponent($0).cgColor }
    rimLight.mask = rimLightFade
    verticalOverlayView.layer?.addSublayer(rimLight)
    addSubview(verticalOverlayView)
    pinEdges(of: verticalOverlayView, to: self)

    hostedContentView.wantsLayer = true
    hostedContentView.layer?.backgroundColor = NSColor.clear.cgColor
    if hostedContentView.superview == nil {
      addSubview(hostedContentView)
      pinEdges(of: hostedContentView, to: self)
    }

    ensureStackingOrder()

    applyCornerRadius()
    applyAppearance()
    applyInteractionState()
    renderBackgroundStyle()
  }

  private func configureGradientAxis(_ layer: CAGradientLayer) {
    layer.isGeometryFlipped = false
    layer.startPoint = CGPoint(x: 0.5, y: 1)
    layer.endPoint = CGPoint(x: 0.5, y: 0)
  }

  @discardableResult
  private func pinEdges(of child: NSView, to parent: NSView) -> [NSLayoutConstraint] {
    let edges = [
      child.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
      child.topAnchor.constraint(equalTo: parent.topAnchor),
      parent.trailingAnchor.constraint(equalTo: child.trailingAnchor),
      parent.bottomAnchor.constraint(equalTo: child.bottomAnchor),
    ]
    NSLayoutConstraint.activate(edges)
    return edges
  }

  // On light the system's glass draws a dark hairline along its edge: it goes under `rimCover`.
  private static let lightGlassInset: CGFloat = 1

  private var glassInset: CGFloat {
    verticalOverlay?.isPanelRamp == true && !effectiveAppearance.isDark ? Self.lightGlassInset : 0
  }

  private func syncGlassInset() {
    let inset = glassInset
    for edge in glassEdges where edge.constant != inset { edge.constant = inset }
  }

  private func renderBackgroundStyle() {
    let showGlass = showsGlass
    let solidColor = Self.reducedTransparencyFill

    effectView?.isHidden = !showGlass
    verticalOverlayView.isHidden = !showGlass || (verticalOverlay ?? fadingOutOverlay) == nil

    if showGlass {
      colorLayerView.isHidden = true
      colorLayerView.layer?.backgroundColor = .clear
    } else {
      colorLayerView.isHidden = false
      colorLayerView.layer?.paint(solidColor)
      colorLayerView.alphaValue = 1
    }

    applyEdge()
    applyVerticalOverlayColors()
    applyCornerRadius()
  }

  private var effectiveCornerRadius: CGFloat {
    guard !bounds.isEmpty else { return cornerRadius }
    return min(cornerRadius, min(bounds.width, bounds.height) / 2)
  }

  private func applyCornerRadius() {
    let radius = effectiveCornerRadius
    let glassRadius = max(0, radius - glassInset)
    (effectView as? NSGlassEffectView)?.cornerRadius = glassRadius
    if let effectView {
      effectView.wantsLayer = true
      applyContinuousCorner(to: effectView.layer, radius: glassRadius, masksToBounds: false)
    }
    applyContinuousCorner(to: colorLayerView.layer, radius: radius, masksToBounds: true)
    applyContinuousCorner(to: verticalOverlayView.layer, radius: radius, masksToBounds: true)
    for rim in [rimCover] + rimShadeLayers + rimLightLayers { applyContinuousCorner(to: rim, radius: radius) }
    applyContinuousCorner(to: layer, radius: radius, masksToBounds: false)
  }

  static let defaultGlassTintAlpha: CGFloat = 0.52

  var effectiveGlassTintAlpha: CGFloat {
    verticalOverlay?.glassTintAlpha ?? style.glassTintAlpha ?? Self.defaultGlassTintAlpha
  }

  static var prefersReducedTransparency: Bool {
    MotionPreferences.reduceTransparency || MotionPreferences.increaseContrast
  }

  func apply(surfaceStyle: PaletteSurfaceStyle) {
    guard surfaceStyle != style else { return }
    let previousWash = verticalOverlay
    style = surfaceStyle
    drawsOuterShadow = surfaceStyle.drawsOuterShadow
    verticalOverlay = surfaceStyle.wash
    prepareWashFade(from: previousWash, to: surfaceStyle.wash)
    renderBackgroundStyle()
    applyAppearance()
    applyCornerRadius()
    needsLayout = true
    runWashFade(to: surfaceStyle.wash)
  }

  static let washFadeDuration: TimeInterval = 0.32

  private func prepareWashFade(
    from old: PaletteGlassVerticalOverlay?, to new: PaletteGlassVerticalOverlay?
  ) {
    washFadeGeneration += 1
    guard window != nil, !MotionPreferences.reduceMotion, old != new else {
      fadingOutOverlay = nil
      verticalOverlayView.layer?.removeAnimation(forKey: "washFade")
      verticalOverlayView.layer?.opacity = 1
      return
    }
    fadingOutOverlay = (new == nil) ? old : nil
  }

  private func runWashFade(to new: PaletteGlassVerticalOverlay?) {
    guard let layer = verticalOverlayView.layer, window != nil, !MotionPreferences.reduceMotion else {
      return
    }
    let start = layer.presentation()?.opacity ?? layer.opacity
    let target: Float = new == nil ? 0 : 1
    guard fadingOutOverlay != nil || new != nil, start != target else { return }

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.opacity = target
    CATransaction.commit()

    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = new == nil ? max(start, 0.001) : (start >= 1 ? 0 : start)
    fade.toValue = target
    fade.duration = Self.washFadeDuration
    fade.timingFunction = Motion.standardCurve
    layer.add(fade, forKey: "washFade")

    guard new == nil else { return }
    let generation = washFadeGeneration
    DispatchQueue.main.asyncAfter(
      deadline: .now() + Motion.scaled(Self.washFadeDuration) + 0.05
    ) { [weak self] in
      guard let self, self.washFadeGeneration == generation, self.verticalOverlay == nil
      else { return }
      self.fadingOutOverlay = nil
      self.verticalOverlayView.layer?.opacity = 1
      self.renderBackgroundStyle()
      self.applyVerticalOverlayColors()
    }
  }

  private func applyAppearance() {
    for layer in [rimCover] + rimShadeLayers + rimLightLayers { layer.repaint() }
    colorLayerView.layer?.repaint()
    applyVerticalOverlayColors()
    syncGlassInset()
    if let glass = effectView as? NSGlassEffectView {
      let tint = effectiveGlassTintAlpha
      glass.tintColor = tint > 0
        ? .themed(light: NSColor.white.withAlphaComponent(tint), dark: NSColor.black.withAlphaComponent(tint)) : nil
    }
  }

  private func applyVerticalOverlayColors() {
    effectiveAppearance.performAsCurrentDrawingAppearance { resolveVerticalOverlayColors() }
  }

  private func resolveVerticalOverlayColors() {
    guard let verticalOverlay = verticalOverlay ?? fadingOutOverlay else {
      verticalOverlayGradientLayer.colors = nil
      verticalOverlayGradientLayer.compositingFilter = nil
      verticalOverlayGradientLayer.locations = [0, 1]
      verticalOverlayView.layer?.backgroundColor = NSColor.clear.cgColor
      return
    }

    rimShade.isHidden = !shadesRim || !verticalOverlay.isPanelRamp
    rimShade.opacity = Self.rimOpacity
    rimCover.isHidden = !verticalOverlay.isPanelRamp
    rimLight.isHidden = rimShade.isHidden
    rimLight.opacity = Self.rimOpacity

    if let base = verticalOverlay.baseFillColor {
      verticalOverlayView.layer?.backgroundColor =
        base.usingColorSpace(.sRGB)?.cgColor ?? base.cgColor
    } else {
      verticalOverlayView.layer?.backgroundColor = NSColor.clear.cgColor
    }

    let washStops = verticalOverlay.stops(reduceTransparency: Self.prefersReducedTransparency)
    if !washStops.isEmpty {
      verticalOverlayGradientLayer.compositingFilter = nil
      applyStops(washStops, to: verticalOverlayGradientLayer)
    } else {
      verticalOverlayGradientLayer.compositingFilter =
        verticalOverlay.usesSoftLightBlend ? "softLightBlendMode" : nil
      verticalOverlayGradientLayer.locations = [0, 1]
      if let top = verticalOverlay.topColor, let bottom = verticalOverlay.bottomColor {
        verticalOverlayGradientLayer.colors = [
          top.usingColorSpace(.sRGB)?.cgColor ?? top.cgColor,
          bottom.usingColorSpace(.sRGB)?.cgColor ?? bottom.cgColor,
        ]
      } else {
        verticalOverlayGradientLayer.colors = [
          NSColor.black.withAlphaComponent(0).cgColor,
          NSColor.black.withAlphaComponent(verticalOverlay.bottomOpacity).cgColor,
        ]
      }
    }
  }

  private func applyStops(_ stops: [PaletteGlassGradientStop], to layer: CAGradientLayer) {
    let colors = stops.map { stop in
      stop.color.usingColorSpace(.sRGB)?.cgColor ?? stop.color.cgColor
    }
    if let old = layer.colors as? [CGColor], old.count == colors.count, old != colors,
       window != nil, !MotionPreferences.reduceMotion {
      let blend = CABasicAnimation(keyPath: "colors")
      blend.fromValue = layer.presentation()?.colors ?? old
      blend.toValue = colors
      blend.duration = Self.washFadeDuration
      blend.timingFunction = Motion.standardCurve
      layer.add(blend, forKey: "washBlend")
    }
    layer.colors = colors
    layer.locations = stops.map { NSNumber(value: Double($0.location)) }
  }

  private func applyInteractionState() {
    if #available(macOS 27.0, *), let glass = effectView as? NSGlassEffectView {
      glass.effectIsInteractive = effectIsInteractive
    }
  }

  private func applyOuterShadow() {
    guard let layer else { return }

    guard drawsOuterShadow, !bounds.isEmpty else {
      layer.shadowOpacity = 0
      layer.shadowPath = nil
      return
    }

    layer.paint(Self.floatingShadowInk, .shadowColor)
    layer.shadowOpacity = 1
    layer.shadowRadius = Self.floatingShadowRadius
    layer.shadowOffset = Self.floatingShadowOffset
    layer.shadowPath = renderedCorner.path(in: bounds)
  }

  static let shadowInk = NSColor.themed(light: NSColor.black.withAlphaComponent(0.55), dark: .black)

  static let floatingShadowInk = NSColor.themed(
    light: NSColor.black.withAlphaComponent(0.08), dark: NSColor.black.withAlphaComponent(0.22))
  static let floatingShadowRadius: CGFloat = 1.5
  static let floatingShadowOffset = CGSize(width: 0, height: -1)

  static let ambientShadowInk = NSColor.themed(
    light: NSColor.black.withAlphaComponent(0.3), dark: NSColor.black.withAlphaComponent(0.62))
  static let ambientShadowRadius: CGFloat = 13
  static let ambientShadowOffset = CGSize(width: 0, height: -16)
  static let ambientShadowInset: CGFloat = 12

  nonisolated static let edgeHighlightAlpha: CGFloat = 0.20

  private func applyEdge() {
    guard let layer else { return }
    let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    layer.borderWidth = style.edgeAlpha > 0 ? 1 / max(scale, 1) : 0
    layer.borderColor = NSColor.white.withAlphaComponent(style.edgeAlpha).cgColor
  }
}
