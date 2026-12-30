import AppKit

/// What a card leads with: a solid sign, or how much of a wait is left, as a strip of ticks under its title.
enum SignalMark: Equatable {
  case sign(BolttyIcon)
  /// The chat's own face asks, the sign on it as a badge.
  case face(BolttyIcon)
  case wait(from: Date, until: Date)

  func left(now: Date) -> Double {
    guard case let .wait(from, until) = self else { return 0 }
    let whole = until.timeIntervalSince(from)
    return whole > 0 ? min(1, max(0, until.timeIntervalSince(now) / whole)) : 0
  }
}

/// A row of ticks, what is left in the card's hue. Towards either end they blur away, a step more each.
final class SignalStrip: NSView {
  private typealias M = AgentPaletteMetrics
  private static let softness = 9

  private var ink = SignalInk(.waiting)
  private var left = 0.0

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layerContentsRedrawPolicy = .duringViewResize
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  func show(_ left: Double, ink: SignalInk) {
    guard left != self.left || ink != self.ink else { return }
    (self.left, self.ink) = (left, ink)
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext, bounds.width > M.signalTickStep else { return }
    let count = Int((bounds.width + M.signalTickStep - M.signalTick) / M.signalTickStep)
    let wide = CGFloat(count - 1) * M.signalTickStep + M.signalTick, start = (bounds.width - wide) / 2
    let filled = Int((Double(count) * left).rounded(.up))
    for index in 0..<count {
      let near = min(index, count - 1 - index)
      let away = max(0, 1 - CGFloat(near) / CGFloat(M.signalTicksBlurred))
      let box = CGRect(
        x: start + CGFloat(index) * M.signalTickStep, y: M.signalTickBlur, width: M.signalTick,
        height: bounds.height - 2 * M.signalTickBlur)
      draw(box, index < filled ? ink.mark : PaletteInk.track, blur: away * away * M.signalTickBlur, strength: 1 - 0.8 * away, in: context)
    }
  }

  /// A tick out of focus: capsules one inside another, each adding a little, so its edge falls off evenly.
  private func draw(_ box: CGRect, _ colour: NSColor, blur: CGFloat, strength: CGFloat, in context: CGContext) {
    let steps = blur > 0.2 ? Self.softness : 1
    let share = 1 - pow(1 - min(0.995, strength), 1 / CGFloat(steps))
    context.setFillColor(colour.withAlphaComponent(steps == 1 ? strength : share).cgColor)
    for step in 0..<steps {
      let out = steps == 1 ? 0 : blur * (1 - 2 * CGFloat(step) / CGFloat(steps - 1))
      let shape = box.insetBy(dx: max(-out, 0.4 - box.width / 2), dy: -out * 0.6)
      let round = min(shape.width, shape.height) / 2
      context.addPath(CGPath(roundedRect: shape, cornerWidth: round, cornerHeight: round, transform: nil))
      context.fillPath()
    }
  }
}

/// A card of the open chat that says something happened, and what can be done about it. Its sign is in the hue of what
/// kind of thing it is.
final class SignalCardView: NSView {
  private typealias M = AgentPaletteMetrics

  struct Content: Equatable {
    var tone: RingTone
    var mark: SignalMark
    var title: String
    var detail: String?
    var code: String?
    var lines = M.signalTitleLines
    /// The answers across the foot, whatever room there is beside the words.
    var answersAtFoot = false
  }

  private enum Fit { case beside, equal, natural, stacked }

  /// What stands between the words and the buttons, and how high it is at a width.
  struct Body {
    let view: NSView
    /// Under the words, or across the card.
    var isWords = true
    let height: (CGFloat) -> CGFloat
  }

  private let sign = NSImageView()
  let faceSlot = FaceSlot()
  private let badge = RingBadge()
  private let strip = SignalStrip()
  private let number = NSTextField(labelWithString: "")
  let title = NSTextField(wrappingLabelWithString: "")
  private let detail = NSTextField(wrappingLabelWithString: "")
  private(set) var content: Content?
  private(set) var buttons: [GlassPillLabelButton] = []
  private(set) var extras: [GlassPillLabelButton] = []
  private var middle: Body?
  private var heightLimit: NSLayoutConstraint!
  private var clock: Timer?

  private(set) var ink = SignalInk(.idle)
  var onResize: (() -> Void)?

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.paint(PaletteInk.card)
    sign.imageScaling = .scaleNone
    number.font = appFont(size: M.signalNumberFontSize, weight: .light)
    number.textColor = PaletteInk.solid
    sign.setAccessibilityElement(false)
    number.setAccessibilityElement(false)
    number.alignment = .right
    number.lineBreakMode = .byClipping
    for part in [sign, strip, number, faceSlot, badge] { addSubview(part) }
    faceSlot.onChange = { [weak self] in self?.showBadge($0) }
    for label in [title, detail] {
      label.isSelectable = false
      label.lineBreakMode = .byWordWrapping
      label.cell?.truncatesLastVisibleLine = true
      addSubview(label)
    }
    heightLimit = heightAnchor.constraint(equalToConstant: M.signalHead + 2 * M.signalPadding)
    heightLimit.priority = .init(999)
    heightLimit.isActive = true
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  /// The main button is last; the extras answer nothing, so they stand apart in the corner, as bare icons.
  func show(
    _ next: Content, buttons: [GlassPillLabelButton] = [], extras: [GlassPillLabelButton] = [], body: Body? = nil
  ) {
    if let content, content.tone != next.tone || content.mark != next.mark, window?.isVisible == true {
      MotionPreferences.crossfade(self, over: Motion.standard)
    }
    ink = SignalInk(next.tone)
    content = next
    title.attributedStringValue = Self.line(next.title, M.typeChat, .medium, PaletteInk.solid, M.signalTitleLine)
    title.maximumNumberOfLines = next.lines
    detail.attributedStringValue = detailText(next)
    detail.isHidden = (next.detail ?? "").isEmpty
    if case let .sign(icon) = next.mark {
      sign.image = icon.image(size: M.signalMark)
      sign.contentTintColor = ink.mark
    }
    showBadge(!faceSlot.subviews.isEmpty)
    sign.isHidden = isWait || isFace
    strip.isHidden = !isWait
    number.isHidden = !isWait
    if middle?.view !== body?.view {
      middle?.view.removeFromSuperview()
      if let body { addSubview(body.view) }
    }
    middle = body
    let (had, has) = (self.buttons + self.extras, buttons + extras)
    for button in had where !has.contains(where: { $0 === button }) { button.removeFromSuperview() }
    (self.buttons, self.extras) = (buttons, extras)
    for button in has {
      button.signal = ink
      if button.superview !== self { addSubview(button) }
    }
    extras.forEach { $0.isBare = true }
    setAccessibilityLabel([next.title, next.detail].compactMap { $0 }.joined(separator: ". "))
    tick()
    wind()
    fit(width: bounds.width)
    needsLayout = true
  }

  private var isWait: Bool {
    guard case .wait = content?.mark else { return false }
    return true
  }

  /// The sign comes once there is a face to wear it.
  private func showBadge(_ isWorn: Bool) {
    guard isWorn, let content, case let .face(icon) = content.mark else {
      return badge.show(nil, nil, animated: false)
    }
    badge.show(content.tone, .icon(icon), animated: window?.isVisible == true)
  }

  private var isFace: Bool {
    guard case .face = content?.mark else { return false }
    return true
  }

  /// Where the words begin, past the sign or the face.
  private var wordsLeading: CGFloat {
    isFace ? M.signalFaceInset + M.signalFace + M.signalFaceGap : M.signalInset + M.signalMark + M.signalGap
  }

  private static func line(
    _ words: String, _ size: CGFloat, _ weight: NSFont.Weight, _ colour: NSColor, _ height: CGFloat
  ) -> NSMutableAttributedString {
    let paragraph = NSMutableParagraphStyle()
    (paragraph.minimumLineHeight, paragraph.maximumLineHeight) = (height, height)
    paragraph.lineBreakMode = .byWordWrapping
    return NSMutableAttributedString(string: words, attributes: [
      .font: appFont(size: size, weight: weight), .foregroundColor: colour, .paragraphStyle: paragraph,
    ])
  }

  private func detailText(_ content: Content) -> NSAttributedString {
    let words = Self.line(content.detail ?? "", M.typeMeta, .regular, PaletteInk.secondary, M.signalDetailLine)
    if let code = content.code {
      let place = (words.string as NSString).range(of: code)
      if place.location != NSNotFound {
        words.addAttributes([
          .font: NSFont.monospacedSystemFont(ofSize: M.typeMeta, weight: .medium), .foregroundColor: PaletteInk.solid,
        ], range: place)
      }
    }
    return words
  }

  // MARK: The wait

  private func tick() {
    guard let content, case let .wait(_, until) = content.mark else { return }
    let now = Date()
    strip.show(content.mark.left(now: now), ink: ink)
    let words = LiveWords.whole(until.timeIntervalSince(now))
    guard number.stringValue != words else { return }
    number.stringValue = words
    needsLayout = true
  }

  private func wind() {
    clock?.invalidate()
    clock = nil
    guard window != nil, isWait else { return }
    clock = .scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    tick()
    wind()
  }

  // MARK: Where everything stands

  private struct Plan {
    var fit = Fit.beside
    var wordsWidth: CGFloat = 0
    var titleHeight: CGFloat = 0
    var detailHeight: CGFloat = 0
    var bodyHeight: CGFloat = 0
    /// The detail at the end of the title's line, over a strip.
    var isOneLine = false
    var head: CGFloat = 0
    var height: CGFloat = 0
  }

  private static func height(of words: NSAttributedString, lines: Int, line: CGFloat, width: CGFloat) -> CGFloat {
    guard words.length > 0 else { return 0 }
    let high = words.boundingRect(
      with: NSSize(width: max(1, width - 4), height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading]).height
    let all = (high / line).rounded(.up) * line
    return lines > 0 ? min(CGFloat(lines) * line, all) : all
  }

  private static func width(of row: [GlassPillLabelButton]) -> CGFloat {
    guard !row.isEmpty else { return 0 }
    return row.reduce(0) { $0 + ceil($1.intrinsicContentSize.width) } + CGFloat(row.count - 1) * M.signalButtonGap
  }

  private static func wide(_ words: NSTextField) -> CGFloat {
    words.isHidden ? 0 : ceil(words.attributedStringValue.size().width) + 6
  }

  private func rowFit(_ inner: CGFloat) -> Fit {
    let widths = buttons.map { ceil($0.intrinsicContentSize.width) }
    let gaps = CGFloat(buttons.count - 1) * M.signalButtonGap
    return (widths.max() ?? 0) * CGFloat(buttons.count) + gaps <= inner ? .equal
      : widths.reduce(gaps, +) <= inner ? .natural : .stacked
  }

  private func foot(_ fit: Fit) -> CGFloat {
    switch fit {
    case .beside: 0
    case .equal, .natural: M.signalButtonHeight
    case .stacked: CGFloat(buttons.count) * (M.signalButtonHeight + M.signalButtonGap) - M.signalButtonGap
    }
  }

  private func plan(width: CGFloat) -> Plan {
    isWait ? waitPlan(width: width) : signPlan(width: width)
  }

  private func signPlan(width: CGFloat) -> Plan {
    var plan = Plan()
    let left = wordsLeading
    let room = width - left - cornerWidth
    let wants = max(Self.wide(title), Self.wide(detail))
    let all = Self.width(of: buttons) + M.signalGap
    if buttons.isEmpty {
      plan.wordsWidth = room
    } else if content?.answersAtFoot != true, buttons.count == 1 || wants + all <= room {
      plan.wordsWidth = room - all
    } else {
      plan.wordsWidth = room
      plan.fit = rowFit(width - 2 * M.signalButtonsInset)
    }
    plan.titleHeight = Self.height(
      of: title.attributedStringValue, lines: content?.lines ?? 0, line: M.signalTitleLine, width: plan.wordsWidth)
    plan.detailHeight = detail.isHidden ? 0 : Self.height(
      of: detail.attributedStringValue, lines: 4, line: M.signalDetailLine, width: plan.wordsWidth)
    plan.head = max(M.signalHead, plan.titleHeight + plan.detailHeight)
    plan.bodyHeight = middle.map { $0.height(bodyWidth(width, $0)) } ?? 0
    plan.height = M.signalPadding + plan.head
    if plan.bodyHeight > 0 { plan.height = bodyTop(plan) + plan.bodyHeight }
    plan.height += plan.fit == .beside
      ? middle?.isWords == true ? M.signalPadding + 2 : M.signalPadding
      : M.signalGap + foot(plan.fit) + M.signalButtonsInset
    return plan
  }

  /// The command or the CLI's words go on from the words over them; options stand clear of the sign too.
  private func bodyTop(_ plan: Plan) -> CGFloat {
    guard middle?.isWords == true else { return M.signalPadding + plan.head + M.signalGap }
    let words = plan.titleHeight + plan.detailHeight
    return M.signalPadding + max(0, ((M.signalHead - words) / 2).rounded()) + words + M.signalWordsGap
  }

  private func waitPlan(width: CGFloat) -> Plan {
    var plan = Plan()
    let inner = width - M.signalInset - (extras.isEmpty ? M.signalInset : cornerWidth)
    plan.isOneLine = Self.wide(title) + M.signalGap + Self.wide(detail) <= inner
    plan.wordsWidth = inner
    plan.titleHeight = Self.height(
      of: title.attributedStringValue, lines: 2, line: M.signalTitleLine, width: inner)
    plan.detailHeight = plan.isOneLine || detail.isHidden ? 0 : Self.height(
      of: detail.attributedStringValue, lines: 2, line: M.signalDetailLine, width: inner)
    plan.head = plan.titleHeight + plan.detailHeight
    plan.bodyHeight = middle.map { $0.height(bodyWidth(width, $0)) } ?? 0
    if plan.bodyHeight > 0 { plan.bodyHeight += M.signalWordsGap }
    let beside = Self.width(of: buttons) + M.signalGap + ceil(number.intrinsicContentSize.width)
    if !buttons.isEmpty, beside > width - 2 * M.signalInset { plan.fit = rowFit(width - 2 * M.signalButtonsInset) }
    plan.height = M.signalStripPadding + plan.head + plan.bodyHeight + M.signalGap - M.signalTickBlur + M.signalStripHeight
      + 2 * M.signalTickBlur + M.signalGap - M.signalTickBlur + M.signalButtonHeight
      + (plan.fit == .beside ? 0 : M.signalGap + foot(plan.fit)) + M.signalButtonsInset
    return plan
  }

  private func bodyWidth(_ width: CGFloat, _ body: Body) -> CGFloat {
    if isWait { return width - 2 * M.signalInset }
    return body.isWords ? width - M.signalInset - wordsLeading : width - 2 * M.signalPadding
  }

  func height(width: CGFloat) -> CGFloat { plan(width: width).height }

  func fit(width: CGFloat) {
    guard width > 0, content != nil else { return }
    let height = plan(width: width).height
    guard abs(heightLimit.constant - height) > 0.5 else { return }
    heightLimit.constant = height
    onResize?()
  }

  override func layout() {
    super.layout()
    layer?.applyPaletteCorner(radius: min(M.signalCorner, bounds.height / 2))
    guard bounds.width > 0, content != nil else { return }
    fit(width: bounds.width)
    let plan = plan(width: bounds.width)
    title.preferredMaxLayoutWidth = plan.wordsWidth
    detail.preferredMaxLayoutWidth = plan.wordsWidth
    if isWait { layoutWait(plan) } else { layoutSign(plan) }
  }

  private var cornerWidth: CGFloat {
    extras.isEmpty ? M.signalButtonsInset : M.signalAsideInset + CGFloat(extras.count) * M.signalButtonHeight + M.signalAsideGap
  }

  private func placeExtras(middle: CGFloat) {
    let side = M.signalButtonHeight
    for (index, button) in extras.reversed().enumerated() {
      button.frame = CGRect(
        x: bounds.width - M.signalAsideInset - CGFloat(index + 1) * side, y: middle - side / 2, width: side, height: side)
    }
  }

  private func place(_ row: [GlassPillLabelButton], endingAt end: CGFloat, middle: CGFloat) {
    var right = end
    for button in row.reversed() {
      let wide = ceil(button.intrinsicContentSize.width)
      right -= wide
      button.frame = CGRect(x: right, y: middle - M.signalButtonHeight / 2, width: wide, height: M.signalButtonHeight)
      right -= M.signalButtonGap
    }
  }

  private func layoutSign(_ plan: Plan) {
    let left = wordsLeading
    let words = plan.titleHeight + plan.detailHeight
    let line = M.signalPadding + M.signalHead / 2
    sign.frame = CGRect(x: M.signalInset, y: line - M.signalMark / 2, width: M.signalMark, height: M.signalMark)
    let face = CGRect(x: M.signalFaceInset, y: line - M.signalFace / 2, width: M.signalFace, height: M.signalFace)
    faceSlot.frame = face
    badge.frame = RingBadge.frame(on: face, side: M.signalFaceBadge)
    var top = M.signalPadding + max(0, ((M.signalHead - words) / 2).rounded())
    title.frame = CGRect(x: left - 2, y: top, width: plan.wordsWidth, height: plan.titleHeight)
    top += plan.titleHeight
    detail.frame = CGRect(x: left - 2, y: top, width: plan.wordsWidth, height: plan.detailHeight)
    placeExtras(middle: line)
    if plan.fit == .beside { place(buttons, endingAt: bounds.width - cornerWidth, middle: line) }
    top = M.signalPadding + plan.head
    if let middle, plan.bodyHeight > 0 {
      top = bodyTop(plan)
      middle.view.frame = CGRect(
        x: middle.isWords ? left : M.signalPadding, y: top, width: bodyWidth(bounds.width, middle), height: plan.bodyHeight)
      top += plan.bodyHeight
    }
    layoutFoot(plan.fit, top: top + M.signalGap)
  }

  private func layoutWait(_ plan: Plan) {
    let left = M.signalInset, right = bounds.width - M.signalInset
    var top = M.signalStripPadding
    placeExtras(middle: top + M.signalTitleLine / 2)
    title.frame = CGRect(x: left - 2, y: top, width: plan.wordsWidth, height: plan.titleHeight)
    if plan.isOneLine {
      let wide = Self.wide(detail)
      detail.frame = CGRect(x: left + plan.wordsWidth - wide + 4, y: top + 1, width: wide, height: M.signalDetailLine)
    } else {
      detail.frame = CGRect(x: left - 2, y: top + plan.titleHeight, width: plan.wordsWidth, height: plan.detailHeight)
    }
    if let middle, plan.bodyHeight > 0 {
      middle.view.frame = CGRect(
        x: left, y: top + plan.head + M.signalWordsGap, width: bodyWidth(bounds.width, middle),
        height: plan.bodyHeight - M.signalWordsGap)
    }
    top += plan.head + plan.bodyHeight + M.signalGap - M.signalTickBlur
    strip.frame = CGRect(
      x: M.signalStripBleed, y: top, width: bounds.width - 2 * M.signalStripBleed,
      height: M.signalStripHeight + 2 * M.signalTickBlur)
    top = strip.frame.maxY - M.signalTickBlur + M.signalGap
    let line = top + M.signalButtonHeight / 2
    if plan.fit == .beside { place(buttons, endingAt: M.signalButtonsInset + Self.width(of: buttons), middle: line) }
    let size = number.intrinsicContentSize, font = appFont(size: M.signalNumberFontSize, weight: .light)
    let baseline = line + font.capHeight / 2
    number.frame = CGRect(
      x: right - ceil(size.width) - 2, y: (baseline - number.firstBaselineOffsetFromTop).rounded(), width: ceil(size.width),
      height: ceil(size.height))
    layoutFoot(plan.fit, top: top + M.signalButtonHeight + M.signalGap)
  }

  private func layoutFoot(_ fit: Fit, top: CGFloat) {
    let inset = M.signalButtonsInset, inner = bounds.width - 2 * inset, high = M.signalButtonHeight, gap = M.signalButtonGap
    switch fit {
    case .beside: break
    case .equal, .natural:
      var widths = buttons.map { ceil($0.intrinsicContentSize.width) }
      let room = inner - CGFloat(buttons.count - 1) * gap
      let spare = (room - widths.reduce(0, +)) / CGFloat(buttons.count)
      widths = widths.map { fit == .equal ? room / CGFloat(buttons.count) : $0 + spare }
      var x = inset
      for (button, wide) in zip(buttons, widths) {
        button.frame = CGRect(x: x, y: top, width: wide, height: high)
        x += wide + gap
      }
    case .stacked:
      for (index, button) in buttons.reversed().enumerated() {
        button.frame = CGRect(x: inset, y: top + CGFloat(index) * (high + gap), width: inner, height: high)
      }
    }
  }
}

/// The CLI's own words, under the card's.
final class SignalWords: NSView {
  private typealias M = AgentPaletteMetrics
  private let text = NSTextField(wrappingLabelWithString: "")

  override var isFlipped: Bool { true }

  init() {
    super.init(frame: .zero)
    text.isSelectable = false
    text.lineBreakMode = .byTruncatingTail
    text.cell?.truncatesLastVisibleLine = true
    text.maximumNumberOfLines = M.failureDetailsLines
    text.font = appFont(size: M.typeMeta)
    text.textColor = PaletteInk.solid
    addSubview(text)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  var words: String { text.stringValue }

  func show(_ words: String) {
    text.stringValue = words
    text.toolTip = words
  }

  func height(width: CGFloat) -> CGFloat {
    let line = M.labelHeight(text.font ?? appFont(size: M.typeMeta))
    let high = (text.stringValue as NSString).boundingRect(
      with: NSSize(width: max(1, width), height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: text.font as Any]).height
    return min(ceil(high), line * CGFloat(M.failureDetailsLines))
  }

  override func layout() {
    super.layout()
    text.preferredMaxLayoutWidth = bounds.width + 4
    text.frame = bounds.insetBy(dx: -2, dy: 0)
  }
}
