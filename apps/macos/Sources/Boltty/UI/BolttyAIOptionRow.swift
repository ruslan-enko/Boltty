import AppKit

final class BolttyAIOptionRow: NSView {
  var isFocused: Bool = false {
    didSet {
      guard isFocused != oldValue else { return }
      end.isLit = isFocused
      refreshFill()
    }
  }

  var isChosen: Bool = false {
    didSet {
      guard isChosen != oldValue else { return }
      end.isChosen = isChosen
      setAccessibilityValue(isChosen)
    }
  }

  var onClick: (() -> Void)?

  private var isHovered = false {
    didSet { if isHovered != oldValue { refreshFill(animated: true) } }
  }
  private var isPressed = false {
    didSet { if isPressed != oldValue { refreshFill(animated: false) } }
  }
  private var hoverArea: NSTrackingArea?

  var isHoveredForTesting: Bool {
    get { isHovered }
    set { isHovered = newValue }
  }
  var isPressedForTesting: Bool {
    get { isPressed }
    set { isPressed = newValue }
  }
  var fillForTesting: CGColor? { layer?.backgroundColor }
  var textScaleForTesting: CGFloat { layer?.transform.m11 ?? 1 }
  var wordsAreSelectableForTesting: Bool { text.isSelectable }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverArea { removeTrackingArea(hoverArea) }
    let area = NSTrackingArea(
      rect: .zero,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self
    )
    addTrackingArea(area)
    hoverArea = area
  }

  override func mouseEntered(with event: NSEvent) { isHovered = true }
  override func mouseExited(with event: NSEvent) { isHovered = false }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard !isHidden, frame.contains(point) else { return nil }
    return self
  }

  override func mouseDown(with event: NSEvent) { isPressed = true }

  override func mouseDragged(with event: NSEvent) {
    isPressed = bounds.contains(convert(event.locationInWindow, from: nil))
  }

  override func resetCursorRects() {
    if onClick != nil { addCursorRect(bounds, cursor: .pointingHand) }
  }

  override func mouseUp(with event: NSEvent) {
    isPressed = false
    guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
    onClick?()
  }

  let label: String
  let detail: String?
  let value: String

  private let text = NSTextField(wrappingLabelWithString: "")
  private let end: OptionEndView
  private let option: AgentQuestion.Option
  private let ink: SignalInk

  init(option: AgentQuestion.Option, multiple: Bool, number: Int? = nil, ink: SignalInk = SignalInk(.waiting)) {
    self.label = option.label
    self.detail = option.detail
    self.value = option.value
    self.option = option
    self.ink = ink
    end = OptionEndView(multiple: multiple, number: number, ink: ink)
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true

    text.translatesAutoresizingMaskIntoConstraints = false
    text.isSelectable = false
    text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    text.setAccessibilityRole(.staticText)
    end.translatesAutoresizingMaskIntoConstraints = false
    addSubview(text)
    addSubview(end)

    let vertical = AgentPaletteMetrics.previewOptionVerticalPadding
    NSLayoutConstraint.activate([
      text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: AgentPaletteMetrics.signalOptionInset),
      text.trailingAnchor.constraint(equalTo: end.leadingAnchor, constant: -AgentPaletteMetrics.signalGap),
      text.topAnchor.constraint(equalTo: topAnchor, constant: vertical),
      text.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -vertical),
      end.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -AgentPaletteMetrics.signalPadding),
      end.centerYAnchor.constraint(equalTo: centerYAnchor),
      end.widthAnchor.constraint(equalToConstant: OptionEndView.side),
      end.heightAnchor.constraint(equalToConstant: OptionEndView.side),
    ])

    setAccessibilityElement(true)
    setAccessibilityRole(multiple ? .checkBox : .radioButton)
    setAccessibilityLabel(option.detail.map { "\(option.label), \($0)" } ?? option.label)
    refreshFill()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layout() {
    super.layout()
    layer?.applyPaletteCorner(radius: AgentPaletteMetrics.signalOptionCorner)
    let width = Self.textWidth(in: bounds.width)
    guard width > 0, abs(text.preferredMaxLayoutWidth - width) > 0.5 else { return }
    text.preferredMaxLayoutWidth = width
    text.invalidateIntrinsicContentSize()
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    refreshFill()
  }

  override func accessibilityPerformPress() -> Bool {
    guard let onClick else { return false }
    onClick()
    return true
  }

  private var wasLit = false

  private func refreshFill(animated: Bool = false) {
    guard let layer else { return }
    let lit = isFocused || isPressed
    let previous = layer.presentation()?.backgroundColor ?? layer.backgroundColor
    if text.stringValue.isEmpty || lit != wasLit {
      text.attributedStringValue = Self.attributed(option, label: lit ? ink.buttonWords : SignalInk.words)
      wasLit = lit
    }
    layer.paint(lit ? ink.dim : isHovered ? SignalInk.button : SignalInk.option)
    let target = layer.backgroundColor
    guard animated, !MotionPreferences.reduceMotion else {
      layer.removeAnimation(forKey: "hover")
      return
    }
    let fade = CABasicAnimation(keyPath: "backgroundColor")
    fade.fromValue = previous
    fade.toValue = target
    fade.duration = AgentPaletteMetrics.hoverFadeDuration
    fade.timingFunction = Motion.standardCurve
    layer.add(fade, forKey: "hover")
  }

  static func height(for option: AgentQuestion.Option, width: CGFloat) -> CGFloat {
    let bounds = attributed(option, label: SignalInk.words).boundingRect(
      with: CGSize(width: max(textWidth(in: width), 1), height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading]
    )
    return ceil(bounds.height) + AgentPaletteMetrics.previewOptionVerticalPadding * 2
  }

  private static func textWidth(in width: CGFloat) -> CGFloat {
    width - AgentPaletteMetrics.signalOptionInset - AgentPaletteMetrics.signalGap - OptionEndView.side
      - AgentPaletteMetrics.signalPadding - 4
  }

  private static var labelLineHeight: CGFloat { AgentPaletteMetrics.signalTitleLine }

  private static func attributed(_ option: AgentQuestion.Option, label: NSColor) -> NSAttributedString {
    let labelParagraph = NSMutableParagraphStyle()
    labelParagraph.minimumLineHeight = labelLineHeight
    labelParagraph.maximumLineHeight = labelLineHeight
    labelParagraph.lineBreakMode = .byWordWrapping

    let string = NSMutableAttributedString(
      string: option.label,
      attributes: [
        .font: roundedAppFont(size: AgentPaletteMetrics.previewBodyFontSize, weight: .semibold),
        .foregroundColor: label,
        .paragraphStyle: labelParagraph,
      ]
    )
    if let detail = option.detail, !detail.isEmpty {
      let detailParagraph = NSMutableParagraphStyle()
      detailParagraph.lineBreakMode = .byWordWrapping
      detailParagraph.paragraphSpacingBefore = AgentPaletteMetrics.previewOptionDetailSpacing
      let attributes: [NSAttributedString.Key: Any] = [
        .font: roundedAppFont(size: AgentPaletteMetrics.typeMeta),
        .foregroundColor: SignalInk.detail,
        .paragraphStyle: detailParagraph,
      ]
      string.append(NSAttributedString(string: "\n", attributes: attributes))
      string.append(codeSpans(detail, attributes: attributes))
    }
    return string
  }

  static func codeSpans(
    _ text: String,
    attributes: [NSAttributedString.Key: Any]
  ) -> NSAttributedString {
    let pieces = text.components(separatedBy: "`")
    guard pieces.count > 2, pieces.count % 2 == 1 else {
      return NSAttributedString(string: text, attributes: attributes)
    }
    var code = attributes
    code[.font] = NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.typeMeta, weight: .regular)
    let out = NSMutableAttributedString()
    for (index, piece) in pieces.enumerated() {
      out.append(NSAttributedString(string: piece, attributes: index.isMultiple(of: 2) ? attributes : code))
    }
    return out
  }
}

/// What stands at an option's end: the key that picks it, or, where several may be chosen, its check.
private final class OptionEndView: NSView {
  static let side: CGFloat = 22
  private let multiple: Bool
  private let ink: SignalInk
  private let key: NSView?
  private let enter: NSView
  private let check = NSImageView()

  var isLit = false { didSet { if isLit != oldValue { sync() } } }
  var isChosen = false { didSet { if isChosen != oldValue { sync() } } }

  init(multiple: Bool, number: Int?, ink: SignalInk) {
    self.multiple = multiple
    self.ink = ink
    key = number.map { PaletteKeycapView(key: String($0), side: Self.side, ink: SignalInk.detail) }
    enter = PaletteKeycapView(key: "↵", side: Self.side, ink: ink.buttonWords)
    super.init(frame: .zero)
    wantsLayer = true
    check.image = BolttyIcon.solidCheck.image(size: 14)
    check.contentTintColor = RingInk.mark
    check.imageScaling = .scaleNone
    check.translatesAutoresizingMaskIntoConstraints = false
    for part in [key, enter, check].compactMap({ $0 }) {
      addSubview(part)
      NSLayoutConstraint.activate([
        part.centerXAnchor.constraint(equalTo: centerXAnchor), part.centerYAnchor.constraint(equalTo: centerYAnchor),
      ])
    }
    setAccessibilityElement(false)
    sync()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  private func sync() {
    check.isHidden = !multiple || !isChosen
    enter.isHidden = multiple || !isLit
    key?.isHidden = multiple ? isChosen : isLit
    layer?.paint(!multiple ? .clear : isChosen ? ink.mark : key == nil ? SignalInk.buttonHover : .clear)
  }

  override func layout() {
    super.layout()
    layer?.applyPaletteCorner(radius: bounds.height * AgentPaletteMetrics.keycapCornerRatio)
  }
}

final class BolttyAICommandWell: NSView {
  static let maximumLines = 4

  private let label = NSTextField(labelWithString: "")
  private let text = NSTextField(wrappingLabelWithString: "")
  private let more = BolttyAIWellLink(labelWithString: "")
  private let column = NSStackView()
  private var tool: String?
  private var command = ""
  private(set) var isExpanded = false
  private var measuredWidth: CGFloat = 0

  var stringForTesting: String {
    ([tool].compactMap { $0 } + [text.stringValue]).joined(separator: "\n")
  }
  var moreTitleForTesting: String? { more.isHidden ? nil : more.stringValue }
  func toggleForTesting() { toggle() }
  var showsEverything: Bool { more.isHidden || isExpanded }

  var onResize: (() -> Void)?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false

    label.font = Self.labelFont
    label.textColor = SignalInk.detail
    label.lineBreakMode = .byTruncatingTail
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    text.isSelectable = true
    text.cell?.truncatesLastVisibleLine = true
    text.allowsEditingTextAttributes = true
    text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    more.font = Self.labelFont
    (more.litInk, more.restingInk) = (SignalInk.words, SignalInk.detail)
    more.setAccessibilityRole(.button)
    more.onClick = { [weak self] in self?.toggle() }
    more.isHidden = true

    column.orientation = .vertical
    column.alignment = .leading
    column.spacing = 0
    column.translatesAutoresizingMaskIntoConstraints = false
    column.setViews([label, text, more], in: .leading)
    column.setCustomSpacing(AgentPaletteMetrics.serviceWellLabelGap, after: label)
    column.setCustomSpacing(AgentPaletteMetrics.serviceWellLinkGap, after: text)
    addSubview(column)

    NSLayoutConstraint.activate([
      column.leadingAnchor.constraint(equalTo: leadingAnchor),
      column.trailingAnchor.constraint(equalTo: trailingAnchor),
      column.topAnchor.constraint(equalTo: topAnchor),
      column.bottomAnchor.constraint(equalTo: bottomAnchor),
      text.widthAnchor.constraint(equalTo: column.widthAnchor),
      label.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor),
    ])
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ words: String) {
    let parts = Self.parts(of: words)
    tool = parts.tool
    command = parts.command
    isExpanded = false
    refresh()
  }

  static func parts(of words: String) -> (tool: String?, command: String) {
    let lines = words.components(separatedBy: "\n")
    guard lines.count > 1 else { return (nil, words) }
    return (lines[0], lines.dropFirst().joined(separator: "\n"))
  }

  override func layout() {
    super.layout()
    let width = bounds.width
    guard width > 0, abs(measuredWidth - width) > 0.5 else { return }
    measuredWidth = width
    text.preferredMaxLayoutWidth = width
    refresh()
    text.invalidateIntrinsicContentSize()
    onResize?()
  }

  private func toggle() {
    isExpanded.toggle()
    refresh()
    onResize?()
  }

  private func refresh() {
    let lines = Self.lineCount(command, width: measuredWidth)
    let truncates = Self.truncates(lines)
    label.stringValue = tool ?? ""
    label.isHidden = tool == nil
    text.attributedStringValue = Self.styled(command)
    text.maximumNumberOfLines = truncates && !isExpanded ? Self.maximumLines : 0
    more.isHidden = !truncates
    more.stringValue = isExpanded ? String(localized: "Show Less") : String(localized: "Show \(lines - Self.maximumLines) More Lines")
    more.setAccessibilityLabel(more.stringValue)
    needsLayout = true
  }

  private static func truncates(_ lines: Int) -> Bool { lines > maximumLines + 1 }

  private static func lineCount(_ command: String, width: CGFloat) -> Int {
    guard width > 0 else { return command.components(separatedBy: "\n").count }
    let height = codeHeight(command, width: width)
    return max(Int((height / AgentPaletteMetrics.serviceWellCodeLineHeight).rounded()), 1)
  }

  private static func codeHeight(_ command: String, width: CGFloat) -> CGFloat {
    ceil(styled(command).boundingRect(
      with: CGSize(width: width, height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading]
    ).height)
  }

  private static var labelFont: NSFont {
    roundedAppFont(size: AgentPaletteMetrics.serviceWellLabelFontSize, weight: .medium)
  }

  private static var codeFont: NSFont {
    NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.answerCodeFontSize, weight: .regular)
  }

  private static func styled(_ command: String) -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.minimumLineHeight = AgentPaletteMetrics.serviceWellCodeLineHeight
    paragraph.maximumLineHeight = AgentPaletteMetrics.serviceWellCodeLineHeight
    paragraph.lineBreakMode = .byWordWrapping
    paragraph.headIndent = ceil(("  " as NSString).size(withAttributes: [.font: codeFont]).width)
    return NSAttributedString(
      string: command,
      attributes: [.font: codeFont, .foregroundColor: SignalInk.words, .paragraphStyle: paragraph])
  }

  static func height(for words: String, width: CGFloat, expanded: Bool = false) -> CGFloat {
    let parts = parts(of: words)
    let codeWidth = max(width, 1)
    let truncates = truncates(lineCount(parts.command, width: codeWidth))
    let code = truncates && !expanded
      ? CGFloat(maximumLines) * AgentPaletteMetrics.serviceWellCodeLineHeight
      : codeHeight(parts.command, width: codeWidth)
    let line = AgentPaletteMetrics.labelHeight(labelFont)
    return code
      + (parts.tool == nil ? 0 : line + AgentPaletteMetrics.serviceWellLabelGap)
      + (truncates ? AgentPaletteMetrics.serviceWellLinkGap + line : 0)
  }
}

final class BolttyAIWellLink: NSTextField {
  var onClick: (() -> Void)?
  private var hoverArea: NSTrackingArea?
  private var isHovered = false {
    didSet {
      guard isHovered != oldValue else { return }
      textColor = isHovered ? litInk : restingInk
    }
  }
  var litInk = NSColor.white
  var restingInk = NSColor.white { didSet { textColor = restingInk } }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverArea { removeTrackingArea(hoverArea) }
    let area = NSTrackingArea(
      rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
    addTrackingArea(area)
    hoverArea = area
  }

  override func mouseEntered(with event: NSEvent) { isHovered = true }
  override func mouseExited(with event: NSEvent) { isHovered = false }
  override func mouseDown(with event: NSEvent) {}

  override func resetCursorRects() {
    if onClick != nil { addCursorRect(bounds, cursor: .pointingHand) }
  }

  override func mouseUp(with event: NSEvent) {
    guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
    onClick?()
  }

  override func accessibilityPerformPress() -> Bool {
    guard let onClick else { return false }
    onClick()
    return true
  }
}

/// A card's answers as buttons: the first is the one Return presses and stands last in the row, bright.
@MainActor
final class CardAnswerButtons: NSObject {
  var onClick: ((Int) -> Void)?

  var focusedIndex = 0 { didSet { if focusedIndex != oldValue { refresh() } } }
  var returnPressesAnAnswer = true { didSet { if returnPressesAnAnswer != oldValue { refresh() } } }
  var sentIndex: Int? { didSet { if sentIndex != oldValue { refresh() } } }

  private let options: [AgentQuestion.Option]
  private let answers: [GlassPillLabelButton]
  private let copyText: String?
  let copyButton: GlassPillLabelButton?
  private lazy var copying = CopyConfirmation { [weak self] copied in
    guard let button = self?.copyButton else { return }
    MotionPreferences.crossfade(button)
    button.leadingIcon = copied ? .check : .copy
  }

  /// As they stand in the row.
  var row: [GlassPillLabelButton] { answers.reversed() }

  var buttonTitlesForTesting: [String] { row.map(\.title) }
  var returnTitleForTesting: String? { returnPressesAnAnswer ? options[focusedIndex].label : nil }
  var defaultTitleForTesting: String? { answers.first(where: \.isPrimary)?.title }
  func buttonForTesting(_ label: String) -> NSButton? { answers.first { $0.title == label } }
  func pressForTesting(_ index: Int) { onClick?(index) }

  init(options: [AgentQuestion.Option], copyText: String? = nil) {
    self.options = options
    self.copyText = copyText
    answers = options.map { _ in GlassPillLabelButton(frame: .zero) }
    copyButton = copyText == nil ? nil : GlassPillLabelButton(frame: .zero)
    super.init()
    for (index, (option, button)) in zip(options, answers).enumerated() {
      button.title = option.label
      button.tag = index
      button.target = self
      button.action = #selector(pressed(_:))
      button.setAccessibilityLabel(option.detail.map { "\(option.label), \($0)" } ?? option.label)
      if let detail = option.detail, !detail.isEmpty {
        button.toolTip = String(localized: "\(option.label) applies \(detail).")
      }
    }
    copyButton?.leadingIcon = .copy
    copyButton?.target = self
    copyButton?.action = #selector(copyPressed)
    copyButton?.toolTip = String(localized: "Copy as Markdown")
    copyButton?.setAccessibilityLabel(String(localized: "Copy the plan"))
    refresh()
  }

  static let copiedTitle = String(localized: "Copied")

  @objc private func pressed(_ sender: NSButton) { onClick?(sender.tag) }

  @objc private func copyPressed() {
    guard let copyText else { return }
    copying.copy(copyText)
  }

  private func refresh() {
    for (index, button) in answers.enumerated() {
      button.isEnabled = sentIndex == nil
      button.isPrimary = sentIndex.map { $0 == index } ?? (returnPressesAnAnswer && index == focusedIndex)
    }
  }
}

extension BolttyAIOptionRow: KeyStopping {
  var keyStops: [KeyStop] { onClick == nil ? [] : [KeyStop(self)] }
}

extension BolttyAIWellLink: KeyStopping {
  var keyStops: [KeyStop] { onClick == nil ? [] : [KeyStop(self, label: stringValue)] }
}
