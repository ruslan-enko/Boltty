import AppKit

final class PaletteWorkLine: NSView {
  typealias M = AgentPaletteMetrics

  struct Content: Equatable {
    var icon: BolttyIcon?
    var agent: AgentId?
    var iconInk: NSColor = PaletteInk.secondary
    var spins = false
    var wearsFace = false
    var name: String?
    var words: String
    var fact = NSAttributedString()
    var opens = true
    var isOpen = false
    var opensBelow = false
  }

  var onPress: (() -> Void)?
  private(set) var content = Content(words: "")
  private let glyph = NSImageView()
  private let spinner = DeckSpinnerView()
  private(set) lazy var faceSlot: FaceSlot = {
    let slot = FaceSlot()
    addSubview(slot, positioned: .below, relativeTo: button)
    return slot
  }()
  private let words = NSTextField(labelWithString: "")
  private let fact = NSTextField(labelWithString: "")
  private let chevron = PaletteChevronView()
  let button = PaletteDisclosureButton()

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    glyph.imageScaling = .scaleProportionallyDown
    words.font = appFont(size: M.workLineFontSize).withMonospacedDigits
    words.lineBreakMode = .byTruncatingTail
    for label in [words, fact] {
      label.isSelectable = false
      label.setAccessibilityElement(false)
    }
    glyph.setAccessibilityElement(false)
    button.target = self
    button.action = #selector(pressed)
    button.onHover = { [weak self] _ in self?.applyInk() }
    button.onPress = { [weak self] _ in self?.applyInk() }
    button.setAccessibilityRole(.disclosureTriangle)
    for view in [glyph, spinner, words, fact, chevron, button] as [NSView] { addSubview(view) }
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ value: Content) {
    guard value != content || button.accessibilityLabel() == nil else { return }
    let icon = value.icon
    if icon != content.icon || value.agent != content.agent || glyph.image == nil {
      glyph.image = value.agent.flatMap { ForkInMenu.face(of: $0, side: value.wearsFace ? M.workLineFaceSide : ForkInMenu.faceSide) } ?? icon?.image(size: M.workLineIconSide)
    }
    content = value
    glyph.isHidden = value.agent == nil && icon == nil || value.spins || value.wearsFace && value.agent == nil
    spinner.isHidden = !value.spins
    if value.name == nil { words.stringValue = value.words }
    fact.attributedStringValue = value.fact
    fact.isHidden = value.fact.length == 0
    chevron.rest = value.opensBelow ? -.pi / 2 : 0
    chevron.isOpen = value.isOpen
    button.isEnabled = value.opens
    let spoken = [value.name, value.words].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    let said = value.fact.length == 0 ? spoken : spoken + ", " + value.fact.string
    button.setAccessibilityLabel(said)
    button.setAccessibilityRole(value.opens ? .disclosureTriangle : .staticText)
    button.setAccessibilityValue(
      value.opens ? (value.isOpen ? String(localized: "expanded") : String(localized: "collapsed")) : nil)
    applyInk()
    needsLayout = true
  }

  private func applyInk() {
    let lit = button.isHovered && button.isEnabled && !button.isPressed
    let ink = button.isPressed ? PaletteInk.tertiary : lit ? PaletteInk.primary : PaletteInk.secondary
    if let name = content.name {
      words.attributedStringValue = Self.named(name, words: content.words, ink: ink)
    } else {
      words.textColor = ink
    }
    glyph.contentTintColor = lit && content.iconInk == PaletteInk.secondary ? PaletteInk.primary : content.iconInk
    chevron.ink = lit ? PaletteInk.primary : PaletteInk.tertiary
    chevron.isHidden = !content.opens
  }

  private static func named(_ name: String, words: String, ink: NSColor) -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingTail
    let line = NSMutableAttributedString(string: name, attributes: [
      .font: appFont(size: M.workLineFontSize, weight: .medium), .foregroundColor: PaletteInk.primary, .paragraphStyle: paragraph,
    ])
    line.append(NSAttributedString(string: words.isEmpty ? "" : "  " + words, attributes: [
      .font: appFont(size: M.workLineFontSize).withMonospacedDigits, .foregroundColor: ink, .paragraphStyle: paragraph,
    ]))
    return line
  }

  @objc private func pressed() { onPress?() }

  override func layout() {
    super.layout()
    let height = bounds.height
    let side = M.workLineIconSide
    var x = -M.labelBleed
    if content.wearsFace {
      let face = M.workLineFaceSide
      if content.agent != nil {
        glyph.frame = NSRect(
          x: -M.workLineFaceBleed, y: ((height - face) / 2).rounded(), width: face, height: face)
      }
      faceSlot.frame = NSRect(x: -M.workLineFaceBleed, y: ((height - face) / 2).rounded(), width: face, height: face)
      x = M.workLineFaceIndent - M.labelBleed
    } else if content.icon != nil || content.spins {
      let box = NSRect(x: 0, y: ((height - side) / 2).rounded(), width: side, height: side)
      glyph.frame = box
      spinner.frame = box
      x = M.workLineIndent - M.labelBleed
    }
    let chevronSide = M.workLineChevronSide
    let tail = content.opens ? chevronSide + M.workLineChevronGap : 0
    let factWidth = fact.isHidden ? 0 : PaletteChangeSummaryView.fullWidth(of: fact)
    let factRoom = fact.isHidden ? 0 : factWidth + M.workLineFactGap
    let lineHeight = ceil(words.intrinsicContentSize.height)
    let whole = PaletteChangeSummaryView.fullWidth(of: words)
    let wordsWidth = min(whole, max(0, bounds.width - x - factRoom - tail))
    button.toolTip = wordsWidth < whole && !content.words.isEmpty ? content.words : nil
    words.frame = NSRect(x: x, y: ((height - lineHeight) / 2).rounded(), width: wordsWidth, height: lineHeight)
    let baseline = words.frame.minY + words.firstBaselineOffsetFromTop
    var end = words.frame.maxX
    if !fact.isHidden {
      fact.frame = NSRect(
        x: end + M.workLineFactGap, y: baseline - fact.firstBaselineOffsetFromTop,
        width: factWidth, height: ceil(fact.intrinsicContentSize.height))
      end = fact.frame.maxX
    }
    let capsMiddle = baseline - (words.font?.capHeight ?? 0) / 2
    chevron.frame = NSRect(
      x: end + M.workLineChevronGap, y: (capsMiddle - chevronSide / 2).rounded(), width: chevronSide, height: chevronSide)
    button.frame = bounds
  }
}

extension PaletteWorkLine: KeyStopping {
  var looksInside: Bool { false }

  var keyStops: [KeyStop] {
    guard button.isEnabled else { return [] }
    return [KeyStop(self, label: button.accessibilityLabel(), area: { [weak self] in
      guard let self else { return .zero }
      let start = self.glyph.isHidden && self.spinner.isHidden ? self.words.frame.minX + M.labelBleed : self.glyph.frame.minX
      let end = self.chevron.isHidden ? max(self.words.frame.maxX, self.fact.frame.maxX) : self.chevron.frame.maxX
      return NSRect(x: start, y: M.keyMarkOutset / 2, width: end - start, height: self.bounds.height - M.keyMarkOutset)
    }, press: { [weak self] in self?.pressed() })]
  }
}

final class PaletteChevronView: NSView {
  var isOpen = false {
    didSet { if isOpen != oldValue { turn() } }
  }
  var rest: CGFloat = 0 {
    didSet { if rest != oldValue { needsLayout = true } }
  }
  var ink: NSColor = PaletteInk.tertiary {
    didSet { if ink != oldValue { paint() } }
  }
  private let mark = CALayer()

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    mark.contentsGravity = .resizeAspect
    layer?.addSublayer(mark)
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    mark.bounds = CGRect(origin: .zero, size: bounds.size)
    mark.position = CGPoint(x: bounds.midX, y: bounds.midY)
    mark.setValue(angle, forKeyPath: Self.turning)
    CATransaction.commit()
    paint()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    paint()
  }

  private static let turning = "transform.rotation.z"

  private var angle: CGFloat { !isOpen ? rest : rest == 0 ? -.pi / 2 : -rest }

  private func paint() {
    let side = min(bounds.width, bounds.height)
    guard side > 0 else { return }
    let scale = window?.backingScaleFactor ?? 2
    effectiveAppearance.performAsCurrentDrawingAppearance {
      let image = BolttyIcon.chevronRight.image(size: side, colour: ink.usingColorSpace(.displayP3) ?? ink)
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      mark.contentsScale = scale
      mark.contents = image?.layerContents(forContentsScale: scale)
      CATransaction.commit()
    }
  }

  private func turn() {
    let from = (mark.presentation() ?? mark).value(forKeyPath: Self.turning)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    mark.setValue(angle, forKeyPath: Self.turning)
    CATransaction.commit()
    guard window?.isVisible == true, !MotionPreferences.reduceMotion else { return }
    let turn = CABasicAnimation(keyPath: Self.turning)
    turn.fromValue = from
    turn.toValue = angle
    turn.duration = Motion.standard
    turn.timingFunction = Motion.emphasizedCurve
    mark.add(turn, forKey: "turn")
  }
}
