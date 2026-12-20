import AppKit
import ImageIO

final class PaletteActivityRowView: NSView {
  var onToggle: ((String) -> Void)?

  private(set) var activity: AgentActivity
  private(set) var isExpanded: Bool

  private let glyph = NSImageView()
  private let headline = NSTextField(labelWithString: "")
  private let counts = NSTextField(labelWithString: "")
  private let detail = NSTextField(wrappingLabelWithString: "")
  private let card = NSView()
  private let picture = PaletteStepPictureView()
  private let steps = NSStackView()
  private let button = PaletteDisclosureButton()
  private var rowHeight: NSLayoutConstraint!
  private var headHeight: NSLayoutConstraint!
  private var buttonHeight: NSLayoutConstraint!

  var headlineForTesting: String { headline.stringValue }
  var detailForTesting: String { detail.attributedStringValue.string }
  var isDetailVisibleForTesting: Bool { !detail.isHidden }
  var hasDisclosureForTesting: Bool { button.isEnabled }
  var stepTextsForTesting: [String] {
    steps.isHidden ? [] : steps.arrangedSubviews.compactMap {
      ($0.subviews.first { $0 is NSTextField } as? NSTextField)?.stringValue
    }
  }
  func pressForTesting() { didPress() }

  init(activity: AgentActivity, isExpanded: Bool) {
    self.activity = activity
    self.isExpanded = isExpanded
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false

    glyph.translatesAutoresizingMaskIntoConstraints = false
    glyph.imageScaling = .scaleProportionallyDown

    headline.translatesAutoresizingMaskIntoConstraints = false
    headline.font = roundedAppFont(size: AgentPaletteMetrics.previewActivityNameFontSize)
    headline.lineBreakMode = .byTruncatingTail
    headline.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    headline.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)

    counts.translatesAutoresizingMaskIntoConstraints = false
    counts.setContentHuggingPriority(.required, for: .horizontal)
    counts.setContentCompressionResistancePriority(.required, for: .horizontal)

    detail.translatesAutoresizingMaskIntoConstraints = false
    detail.lineBreakMode = .byWordWrapping
    detail.isSelectable = true
    detail.allowsEditingTextAttributes = true
    card.translatesAutoresizingMaskIntoConstraints = false
    card.wantsLayer = true
    card.layer?.backgroundColor = AgentPaletteMetrics.previewActivityBlockFill.cgColor

    button.translatesAutoresizingMaskIntoConstraints = false
    button.isBordered = false
    button.title = ""
    button.target = self
    button.action = #selector(didPress)
    button.onHover = { [weak self] _ in self?.applyInk() }
    button.onPress = { [weak self] _ in self?.applyInk() }

    let head = NSStackView(views: [glyph, headline, counts])
    head.translatesAutoresizingMaskIntoConstraints = false
    head.orientation = .horizontal
    head.alignment = .centerY
    head.spacing = AgentPaletteMetrics.previewActivityRowSpacing * 2
    steps.translatesAutoresizingMaskIntoConstraints = false
    steps.orientation = .vertical
    steps.alignment = .leading
    steps.spacing = 0
    addSubview(card)
    addSubview(head)
    addSubview(detail)
    addSubview(steps)
    addSubview(picture)
    addSubview(button)

    let inset = AgentPaletteMetrics.previewActivityBlockInset
    headHeight = head.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewActivityRowHeight)
    buttonHeight = button.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewActivityRowHeight)
    NSLayoutConstraint.activate([
      card.leadingAnchor.constraint(equalTo: leadingAnchor),
      card.trailingAnchor.constraint(equalTo: trailingAnchor),
      card.topAnchor.constraint(equalTo: topAnchor),
      card.bottomAnchor.constraint(equalTo: bottomAnchor),
      head.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
      head.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
      head.topAnchor.constraint(equalTo: topAnchor),
      headHeight,
      glyph.widthAnchor.constraint(
        equalToConstant: AgentPaletteMetrics.previewActivityGlyphSize),
      glyph.heightAnchor.constraint(
        equalToConstant: AgentPaletteMetrics.previewActivityGlyphSize),
      button.leadingAnchor.constraint(equalTo: leadingAnchor),
      button.trailingAnchor.constraint(equalTo: trailingAnchor),
      button.topAnchor.constraint(equalTo: topAnchor),
      buttonHeight,
      detail.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
      detail.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
      detail.topAnchor.constraint(equalTo: head.bottomAnchor),
      steps.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
      steps.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
      steps.topAnchor.constraint(equalTo: head.bottomAnchor),
    ])

    rowHeight = heightAnchor.constraint(
      equalToConstant: AgentPaletteMetrics.previewActivityRowHeight)
    rowHeight.isActive = true

    setAccessibilityElement(true)
    apply(activity, isExpanded: isExpanded)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layout() {
    super.layout()
    card.layer?.applyPaletteCorner(radius: AgentPaletteMetrics.previewActivityBlockCornerRadius)
    if let url = picture.url {
      let size = Self.pictureSize(url, width: Self.detailWidth(in: bounds.width))
      picture.frame = NSRect(
        x: AgentPaletteMetrics.previewActivityBlockInset, y: AgentPaletteMetrics.previewActivityBlockInset,
        width: size.width, height: size.height)
    }
  }

  private func applyInk() {
    let lit = button.isHovered && !button.isPressed
    headline.textColor = activity.state == .failed
      ? Self.tint(for: .failed)
      : button.isPressed ? PaletteInk.tertiary : lit ? PaletteInk.primary : PaletteInk.secondary
    let isBlock = Self.isBlock(activity, isExpanded: isExpanded)
    card.isHidden = !isBlock && !(lit && button.isEnabled)
    card.layer?.backgroundColor = (lit
      ? AgentPaletteMetrics.previewActivityBlockHoverFill : AgentPaletteMetrics.previewActivityBlockFill).cgColor
  }

  @objc private func didPress() {
    guard Self.opens(activity) else { return }
    onToggle?(activity.id)
  }

  static func isCut(_ activity: AgentActivity) -> Bool {
    guard !showsDiff(activity), activity.subagent == nil, !activity.isThought, let detail = activity.detail
    else { return false }
    if (activity.hiddenLines ?? 0) > 0 || detail.utf8.count >= AgentActivity.keptDetailCharacters { return true }
    return detail.split(separator: "\n", omittingEmptySubsequences: false).count
      > AgentPaletteMetrics.previewActivityDetailLineCap
  }

  static func opensByItself(_ activity: AgentActivity) -> Bool {
    guard activity.plan == nil, opens(activity) else { return false }
    if picture(of: activity) != nil { return true }
    if activity.isThought || activity.state == .failed || showsDiff(activity) { return true }
    return AgentActivityGroup.kind(of: activity) == .command
  }

  static func isOpen(_ activity: AgentActivity, in toggled: Set<String>) -> Bool {
    opensByItself(activity) != toggled.contains(activity.id)
  }

  static func opens(_ activity: AgentActivity) -> Bool {
    if let plan = activity.plan, !plan.isEmpty { return activity.state == .completed }
    if showsDiff(activity) || activity.input != nil || picture(of: activity) != nil { return true }
    if let run = activity.subagent, !run.steps.isEmpty || run.result != nil { return true }
    return !(activity.detail ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  static func facts(_ activity: AgentActivity) -> NSAttributedString {
    let font = NSFont.monospacedDigitSystemFont(ofSize: AgentPaletteMetrics.previewActivityDetailFontSize, weight: .medium)
    var pieces: [NSAttributedString] = []
    if let exit = activity.exitCode, exit != 0 {
      pieces.append(NSAttributedString(
        string: String(localized: "Exit \(exit)"),
        attributes: [.font: font, .foregroundColor: AgentPaletteMetrics.previewDiffRemovedInk]))
    }
    if activity.state != .running, let start = activity.startedAt, let end = activity.endedAt {
      let seconds = end.timeIntervalSince(start)
      if seconds >= 1, seconds < 24 * 3600 {
        pieces.append(NSAttributedString(
          string: PaletteTurnHeader.duration(Int(seconds.rounded())),
          attributes: [.font: font, .foregroundColor: PaletteInk.secondary]))
      }
    }
    let words = NSMutableAttributedString()
    for piece in pieces {
      if words.length > 0 { words.append(NSAttributedString(string: "  ", attributes: [.font: font])) }
      words.append(piece)
    }
    return words
  }

  static func failureReason(_ activity: AgentActivity) -> String? {
    guard activity.state == .failed, activity.kind != .command, let detail = activity.detail else { return nil }
    let line = detail.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .first { !$0.isEmpty }
    return line.map { String($0.prefix(120)) }
  }

  static func showsDiff(_ activity: AgentActivity) -> Bool {
    guard let diff = activity.diff, !diff.lines.isEmpty, activity.plan == nil else { return false }
    return activity.state != .failed
  }

  static func diffCounts(_ diff: FileDiff) -> NSAttributedString {
    let font = NSFont.monospacedDigitSystemFont(ofSize: AgentPaletteMetrics.previewActivityDetailFontSize, weight: .medium)
    let words = NSMutableAttributedString()
    if diff.added > 0 {
      words.append(NSAttributedString(
        string: "+\(diff.added)", attributes: [.font: font, .foregroundColor: AgentPaletteMetrics.previewDiffAddedInk]))
    }
    if diff.removed > 0 {
      if words.length > 0 { words.append(NSAttributedString(string: " ", attributes: [.font: font])) }
      words.append(NSAttributedString(
        string: "\u{2212}\(diff.removed)",
        attributes: [.font: font, .foregroundColor: AgentPaletteMetrics.previewDiffRemovedInk]))
    }
    return words
  }

  static func showsSteps(_ activity: AgentActivity, isExpanded: Bool) -> Bool {
    guard let plan = activity.plan, !plan.isEmpty else { return false }
    return isExpanded || activity.state != .completed
  }

  func apply(_ value: AgentActivity, isExpanded expanded: Bool) {
    activity = value
    isExpanded = expanded

    let tint = Self.tint(for: value.state)
    let isCompaction = value.name == AgentCompaction.toolName
    let icon = isCompaction ? BolttyIcon.compact : Self.icon(for: value)
    glyph.image = icon.image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewActivityGlyphPointSize),
      description: value.state.rawValue
    )
    glyph.contentTintColor = tint

    let opens = Self.opens(value)
    let isBlock = Self.isBlock(value, isExpanded: expanded)
    headline.stringValue = Self.headline(for: value, isExpanded: expanded)
    headline.toolTip = value.files.first ?? value.name

    button.isEnabled = opens
    let head = isBlock ? AgentPaletteMetrics.previewActivityBlockHeadHeight : AgentPaletteMetrics.previewActivityRowHeight
    headHeight.constant = head
    buttonHeight.constant = head
    applyInk()

    let showsSteps = Self.showsSteps(value, isExpanded: expanded)
    steps.isHidden = !showsSteps
    steps.arrangedSubviews.forEach { $0.removeFromSuperview() }
    if showsSteps {
      for step in value.plan ?? [] { steps.addArrangedSubview(Self.stepRow(step)) }
    }
    if Self.showsDiff(value), let diff = value.diff {
      counts.attributedStringValue = Self.diffCounts(diff)
    } else {
      counts.attributedStringValue = Self.facts(value)
    }
    counts.isHidden = counts.attributedStringValue.length == 0
    let wasShut = detail.isHidden
    detail.isHidden = value.plan != nil || !(opens && expanded)
    if wasShut, !detail.isHidden {
      MotionPreferences.fadeIn(detail, over: Motion.quick)
    }
    detail.attributedStringValue = detail.isHidden ? NSAttributedString() : Self.wellText(for: value)
    picture.show(expanded ? Self.picture(of: value) : nil)
    setAccessibilityRole(opens ? .disclosureTriangle : .staticText)
    setAccessibilityLabel(headline.stringValue)
    setAccessibilityValue(opens ? (expanded ? String(localized: "expanded") : String(localized: "collapsed")) : nil)
    needsLayout = true
  }

  static func isBlock(_ activity: AgentActivity, isExpanded: Bool) -> Bool {
    if showsSteps(activity, isExpanded: isExpanded) { return true }
    return isExpanded && opens(activity)
  }

  static func headline(for activity: AgentActivity, isExpanded: Bool) -> String {
    let kind = AgentActivityGroup.kind(of: activity)
    let said: String
    if isExpanded, activity.input != nil, kind == .command, opens(activity) {
      said = activity.state == .running ? kind.progressive : kind.counted(1)
    } else {
      said = activity.saysOnlyItsName && !activity.isThought
        ? AgentActivityGroup.sentence(for: activity) : activity.headline
    }
    return failureReason(activity).map { "\(said) · \($0)" } ?? said
  }

  func setWidth(_ width: CGFloat, height: CGFloat) {
    detail.preferredMaxLayoutWidth = Self.detailWidth(in: width)
    guard abs(rowHeight.constant - height) > 0.5 else { return }
    rowHeight.constant = height
    needsLayout = true
  }

  static func shown(_ detail: String, hiddenLines: Int = 0) -> String {
    let trimmed = TerminalText.clean(detail).trimmingCharacters(in: .whitespacesAndNewlines)
    let lines = trimmed.split(separator: "\n", omittingEmptySubsequences: false)
    let cap = AgentPaletteMetrics.previewActivityDetailLineCap
    let more = max(0, lines.count - cap) + hiddenLines
    guard more > 0 else { return trimmed }
    let kept = lines.prefix(cap).joined(separator: "\n")
    return kept + "\n… " + String(localized: "\(more) more lines")
  }

  private static func wellText(for activity: AgentActivity) -> NSAttributedString {
    if showsDiff(activity), let diff = activity.diff { return diffText(diff) }
    let text = NSMutableAttributedString()
    func add(_ piece: NSAttributedString) {
      guard piece.length > 0 else { return }
      if text.length > 0 { text.append(NSAttributedString(string: "\n", attributes: piece.attributes(at: 0, effectiveRange: nil))) }
      text.append(piece)
    }
    if let input = activity.input { add(inputText(input, kind: AgentActivityGroup.kind(of: activity))) }
    if let run = activity.subagent {
      add(runText(run))
    } else if let detail = activity.detail, !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      add(detailText(
        detail, hiddenLines: activity.hiddenLines ?? 0, isProse: activity.isThought, isCut: isCut(activity)))
    }
    return text
  }

  private static func indent(of text: String, font: NSFont) -> CGFloat {
    ceil((text as NSString).size(withAttributes: [.font: font]).width)
  }

  private static func inputText(_ input: String, kind: AgentActivityGroup.Kind) -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byWordWrapping
    paragraph.paragraphSpacing = AgentPaletteMetrics.previewActivityInputSpacing
    let isCode = kind == .command || kind == .search
    let font = isCode
      ? NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.previewActivityDetailFontSize, weight: .medium)
      : roundedAppFont(size: AgentPaletteMetrics.previewActivityNameFontSize)
    let lineHeight = isCode
      ? AgentPaletteMetrics.previewActivityDetailLineHeight : AgentPaletteMetrics.previewActivityThoughtLineHeight
    paragraph.minimumLineHeight = lineHeight
    paragraph.maximumLineHeight = lineHeight
    if kind == .command { paragraph.headIndent = indent(of: "$ ", font: font) }
    let lines = input.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", omittingEmptySubsequences: false)
    var shown = lines.prefix(AgentPaletteMetrics.previewActivityInputLineCap).joined(separator: "\n")
    if lines.count > AgentPaletteMetrics.previewActivityInputLineCap { shown += " …" }
    return NSAttributedString(
      string: kind == .command ? "$ " + shown : shown,
      attributes: [
        .font: font,
        .foregroundColor: isCode ? PaletteInk.primary : PaletteInk.tertiary,
        .paragraphStyle: paragraph,
      ])
  }

  private static func runText(_ run: SubagentRun) -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byWordWrapping
    paragraph.minimumLineHeight = AgentPaletteMetrics.previewActivityThoughtLineHeight
    paragraph.maximumLineHeight = AgentPaletteMetrics.previewActivityThoughtLineHeight
    let font = roundedAppFont(size: AgentPaletteMetrics.previewActivityNameFontSize)
    let text = NSMutableAttributedString()
    var lines = run.steps.map { "· " + $0 }
    if let doing = run.doing, doing != run.steps.last { lines.append("· " + doing + "…") }
    text.append(NSAttributedString(
      string: lines.joined(separator: "\n"),
      attributes: [.font: font, .foregroundColor: PaletteInk.secondary, .paragraphStyle: paragraph]))
    if let result = run.result?.trimmingCharacters(in: .whitespacesAndNewlines), !result.isEmpty {
      let spaced = paragraph.mutableCopy() as! NSMutableParagraphStyle
      spaced.paragraphSpacingBefore = lines.isEmpty ? 0 : AgentPaletteMetrics.previewActivityInputSpacing
      text.append(NSAttributedString(
        string: (lines.isEmpty ? "" : "\n") + shown(result),
        attributes: [.font: font, .foregroundColor: PaletteInk.primary, .paragraphStyle: spaced]))
    }
    return text
  }

  static func diffText(_ diff: FileDiff) -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byWordWrapping
    paragraph.minimumLineHeight = AgentPaletteMetrics.previewActivityDetailLineHeight
    paragraph.maximumLineHeight = AgentPaletteMetrics.previewActivityDetailLineHeight
    let font = NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.previewActivityDetailFontSize, weight: .regular)
    paragraph.headIndent = indent(of: "  ", font: font)
    let lines = diff.lines.split(separator: "\n", omittingEmptySubsequences: false)
    let cap = AgentPaletteMetrics.previewActivityDiffLineCap
    let text = NSMutableAttributedString()
    for (index, line) in lines.prefix(cap).enumerated() {
      let ink: NSColor
      var shown = String(line)
      if line == FileDiff.hunkBreak {
        ink = PaletteInk.tertiary
        shown = "\u{22EF}"
      } else if line.hasPrefix("+") {
        ink = AgentPaletteMetrics.previewDiffAddedInk
      } else if line.hasPrefix("-") {
        ink = AgentPaletteMetrics.previewDiffRemovedInk
      } else {
        ink = PaletteInk.secondary
      }
      text.append(NSAttributedString(
        string: (index > 0 ? "\n" : "") + shown,
        attributes: [.font: font, .foregroundColor: ink, .paragraphStyle: paragraph]))
    }
    let more = max(0, lines.count - cap) + diff.hiddenLines
    if more > 0 {
      text.append(NSAttributedString(
        string: "\n… " + String(localized: "\(more) more lines"),
        attributes: [.font: font, .foregroundColor: PaletteInk.secondary, .paragraphStyle: paragraph]))
    }
    return text
  }

  private static func detailText(
    _ raw: String, hiddenLines: Int = 0, isProse: Bool = false, isCut: Bool = false
  ) -> NSAttributedString {
    let font = isProse
      ? roundedAppFont(size: AgentPaletteMetrics.previewActivityNameFontSize)
      : NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.previewActivityDetailFontSize, weight: .regular)
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byWordWrapping
    let lineHeight = isProse
      ? AgentPaletteMetrics.previewActivityThoughtLineHeight : AgentPaletteMetrics.previewActivityDetailLineHeight
    paragraph.minimumLineHeight = lineHeight
    paragraph.maximumLineHeight = lineHeight
    if !isProse { paragraph.headIndent = indent(of: "  ", font: font) }
    var words = shown(raw, hiddenLines: hiddenLines)
    if isCut, words == TerminalText.clean(raw).trimmingCharacters(in: .whitespacesAndNewlines) { words += "\n…" }
    let text = NSMutableAttributedString(
      string: words,
      attributes: [
        .font: font,
        .foregroundColor: PaletteInk.secondary,
        .paragraphStyle: paragraph,
      ]
    )
    guard !isProse else { return text }
    for (range, ink) in CodeHighlighting.outputSpans(in: text.string as NSString) {
      text.addAttribute(.foregroundColor, value: ink.color, range: range)
    }
    return text
  }

  static func icon(for activity: AgentActivity) -> BolttyIcon {
    switch activity.state {
    case .pending: return .circleDotted
    case .running: return .circleDashed
    case .failed: return .warning
    case .interrupted: return .circle
    case .completed: break
    }
    if activity.isThought { return .brain }
    switch AgentActivityGroup.kind(of: activity) {
    case .edit: return .pencil
    case .browse: return .link
    case .read: return .doc
    case .search: return .magnifier
    case .command: return .terminal
    case .agent: return .sparkles
    case .other: return .checkCircle
    }
  }

  private static func tint(for state: AgentActivity.State) -> NSColor {
    switch state {
    case .failed: return AgentPaletteMetrics.failureCardAccent
    case .completed: return PaletteInk.secondary
    case .pending, .running, .interrupted: return PaletteInk.tertiary
    }
  }

  private static func stepRow(_ step: PlanStep) -> NSView {
    let (icon, tint): (BolttyIcon, NSColor) = switch step.status {
    case .completed: (.checkCircle, PaletteInk.secondary)
    case .inProgress: (.circleDashed, PaletteInk.primary)
    case .pending: (.circle, PaletteInk.tertiary)
    }
    let glyph = NSImageView()
    glyph.translatesAutoresizingMaskIntoConstraints = false
    glyph.imageScaling = .scaleProportionallyDown
    glyph.image = icon.image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewActivityGlyphPointSize), description: step.status.rawValue)
    glyph.contentTintColor = tint
    let label = NSTextField(labelWithString: step.text)
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = roundedAppFont(size: AgentPaletteMetrics.previewActivityNameFontSize)
    label.textColor = tint
    label.lineBreakMode = .byTruncatingTail
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    label.toolTip = step.text
    let row = NSStackView(views: [glyph, label])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = AgentPaletteMetrics.previewActivityRowSpacing * 2
    row.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      row.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewActivityRowHeight),
      glyph.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewActivityGlyphSize),
      glyph.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewActivityGlyphSize),
    ])
    row.setAccessibilityElement(true)
    let status = switch step.status {
    case .pending: String(localized: "to do")
    case .inProgress: String(localized: "in progress")
    case .completed: String(localized: "done")
    }
    row.setAccessibilityLabel("\(step.text), \(status)")
    return row
  }

  private static func detailWidth(in width: CGFloat) -> CGFloat {
    max(width - AgentPaletteMetrics.previewActivityBlockInset * 2, 1)
  }

  static func height(for activity: AgentActivity, width: CGFloat, isExpanded: Bool) -> CGFloat {
    guard isBlock(activity, isExpanded: isExpanded) else { return AgentPaletteMetrics.previewActivityRowHeight }
    let head = AgentPaletteMetrics.previewActivityBlockHeadHeight
    let foot = AgentPaletteMetrics.previewActivityBlockInset
    if showsSteps(activity, isExpanded: isExpanded) {
      return head + CGFloat(activity.plan?.count ?? 0) * AgentPaletteMetrics.previewActivityRowHeight + foot
    }
    guard isExpanded, opens(activity) else { return head }
    let text = wellText(for: activity)
    let measured = text.length == 0 ? 0 : ceil(text.boundingRect(
      with: NSSize(width: detailWidth(in: width), height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading]
    ).height)
    guard let url = picture(of: activity) else { return head + measured + foot }
    let gap = measured > 0 ? AgentPaletteMetrics.previewActivityPictureGap : 0
    return head + measured + gap + pictureSize(url, width: detailWidth(in: width)).height + foot
  }

  private static var pixelSizes: [String: CGSize] = [:]

  static func picture(of activity: AgentActivity) -> URL? {
    guard activity.state == .completed else { return nil }
    switch AgentActivityGroup.kind(of: activity) {
    case .read, .browse, .other: break
    case .edit, .search, .command, .agent: return nil
    }
    for path in (activity.made ?? []) + activity.files {
      let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
      if PaletteLightboxView.isPicture(url), pixelSize(of: url) != nil { return url }
    }
    return nil
  }

  private static func pixelSize(of url: URL) -> CGSize? {
    if let known = pixelSizes[url.path] { return known.width > 0 ? known : nil }
    var size = CGSize.zero
    if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
       let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
       let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
       let height = properties[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, height > 0 {
      let turned = ((properties[kCGImagePropertyOrientation] as? Int) ?? 1) >= 5
      size = turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }
    pixelSizes[url.path] = size
    return size.width > 0 ? size : nil
  }

  static func pictureSize(_ url: URL, width: CGFloat) -> CGSize {
    guard let pixels = pixelSize(of: url) else { return .zero }
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    let natural = CGSize(width: pixels.width / scale, height: pixels.height / scale)
    let fit = min(1, width / natural.width, AgentPaletteMetrics.previewActivityPictureMaxHeight / natural.height)
    return CGSize(width: floor(natural.width * fit), height: floor(natural.height * fit))
  }
}

final class PaletteStepPictureView: NSView {
  private(set) var url: URL?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.contentsGravity = .resizeAspectFill
    layer?.backgroundColor = AgentPaletteMetrics.answerInlineCodeFill.cgColor
    isHidden = true
    setAccessibilityElement(true)
    setAccessibilityRole(.image)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ value: URL?) {
    isHidden = value == nil
    guard value != url else { return }
    url = value
    layer?.contents = nil
    guard let value else { return }
    setAccessibilityLabel(value.lastPathComponent)
    toolTip = nil
    FileThumbnails.shared.thumbnail(of: value, side: AgentPaletteMetrics.previewActivityPictureMaxHeight * 2) {
      [weak self] image in
      guard let self, self.url == value else { return }
      self.layer?.contents = image
      MotionPreferences.fadeIn(self, over: Motion.quick)
    }
  }

  override func layout() {
    super.layout()
    layer?.applyPaletteCorner(radius: AgentPaletteMetrics.previewActivityPictureCornerRadius)
  }

  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

  override func mouseUp(with event: NSEvent) {
    guard let url, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
    FileQuickLookStore.shared.show(url: url, from: self)
  }

  override func accessibilityPerformPress() -> Bool {
    guard let url else { return false }
    FileQuickLookStore.shared.show(url: url, from: self)
    return true
  }
}

final class PaletteActivityGroupView: NSView {
  var onToggle: ((String) -> Void)?

  private(set) var activities: [AgentActivity]
  private(set) var isExpanded = false
  private(set) var rows: [PaletteActivityRowView] = []

  private let chevron = NSImageView()
  private let warning = NSImageView()
  private let headline = NSTextField(labelWithString: "")
  private let button = PaletteDisclosureButton()
  private let list = NSStackView()
  private let thread = NSView()
  private var rowHeight: NSLayoutConstraint!
  private var headlineLeading: NSLayoutConstraint!
  private var listTop: NSLayoutConstraint!
  private let showsHead: Bool

  var groupID: String { AgentActivityGroup.id(of: activities) }
  var headlineForTesting: String { headline.stringValue }
  var isOpenForTesting: Bool { !list.isHidden }
  func pressForTesting() { didPress() }

  init(activities: [AgentActivity], expanded: Set<String>, showsHead: Bool = true) {
    self.activities = activities
    self.showsHead = showsHead
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false

    thread.translatesAutoresizingMaskIntoConstraints = false
    thread.wantsLayer = true
    thread.layer?.backgroundColor = AgentPaletteMetrics.previewWorkThreadFill.cgColor

    headline.translatesAutoresizingMaskIntoConstraints = false
    let font = roundedAppFont(size: AgentPaletteMetrics.previewActivityNameFontSize)
    headline.font = font
    headline.lineBreakMode = .byTruncatingTail
    headline.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    for glyph in [chevron, warning] {
      glyph.translatesAutoresizingMaskIntoConstraints = false
      glyph.imageScaling = .scaleProportionallyDown
    }
    warning.image = BolttyIcon.warning.image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewActivityGlyphPointSize), description: String(localized: "Something failed"))
    warning.contentTintColor = AgentPaletteMetrics.failureCardAccent

    button.translatesAutoresizingMaskIntoConstraints = false
    button.isBordered = false
    button.title = ""
    button.target = self
    button.action = #selector(didPress)
    button.onHover = { [weak self] _ in self?.applyInk() }
    button.onPress = { [weak self] _ in self?.applyInk() }

    list.translatesAutoresizingMaskIntoConstraints = false
    list.orientation = .vertical
    list.alignment = .leading
    list.spacing = AgentPaletteMetrics.previewActivityBlockSpacing

    for view in [thread, chevron, warning, headline, list, button] as [NSView] { addSubview(view) }
    let middle = AgentPaletteMetrics.previewWorkPillHeight / 2
    headlineLeading = headline.leadingAnchor.constraint(
      equalTo: leadingAnchor, constant: AgentPaletteMetrics.previewWorkPillTextInset)
    NSLayoutConstraint.activate([
      chevron.leadingAnchor.constraint(
        equalTo: headline.trailingAnchor, constant: AgentPaletteMetrics.previewWorkPillChevronGap),
      chevron.trailingAnchor.constraint(
        lessThanOrEqualTo: trailingAnchor, constant: -AgentPaletteMetrics.previewWorkPillTrailingInset),
      chevron.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewWorkPillChevronWidth),
      chevron.centerYAnchor.constraint(equalTo: topAnchor, constant: middle),
      warning.leadingAnchor.constraint(
        equalTo: leadingAnchor, constant: AgentPaletteMetrics.previewWorkPillTextInset),
      warning.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewActivityGlyphSize),
      warning.centerYAnchor.constraint(equalTo: chevron.centerYAnchor),
      headlineLeading,
      headline.firstBaselineAnchor.constraint(
        equalTo: topAnchor, constant: middle + font.capHeight / 2),
      button.leadingAnchor.constraint(equalTo: leadingAnchor),
      button.trailingAnchor.constraint(equalTo: chevron.trailingAnchor),
      button.topAnchor.constraint(equalTo: topAnchor),
      button.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewWorkPillHeight),
      thread.leadingAnchor.constraint(
        equalTo: leadingAnchor, constant: AgentPaletteMetrics.previewWorkThreadX),
      thread.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewWorkThreadWidth),
      thread.topAnchor.constraint(equalTo: list.topAnchor),
      thread.bottomAnchor.constraint(equalTo: bottomAnchor),
      list.leadingAnchor.constraint(
        equalTo: leadingAnchor, constant: Self.listInset(showsHead: showsHead)),
      list.trailingAnchor.constraint(
        equalTo: trailingAnchor, constant: -AgentPaletteMetrics.previewWorkPillTrailingInset),
    ])
    listTop = list.topAnchor.constraint(equalTo: topAnchor, constant: Self.listTop(showsHead: showsHead))
    listTop.isActive = true
    for head in [chevron, warning, headline, button] as [NSView] { head.isHidden = !showsHead }
    if !showsHead { setAccessibilityElement(false) }
    rowHeight = heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewWorkPillHeight)
    rowHeight.isActive = true
    if showsHead {
      setAccessibilityElement(true)
      setAccessibilityRole(.disclosureTriangle)
    }
    apply(activities, expanded: expanded)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func didPress() { onToggle?(groupID) }

  private func applyInk() {
    let lit = button.isHovered && !button.isPressed
    headline.textColor = button.isPressed ? PaletteInk.tertiary : lit ? PaletteInk.primary : PaletteInk.secondary
    chevron.contentTintColor = lit ? PaletteInk.secondary : PaletteInk.tertiary
  }

  func apply(_ value: [AgentActivity], expanded: Set<String>) {
    activities = value
    isExpanded = !showsHead || expanded.contains(groupID)

    let failed = value.contains { $0.state == .failed }
    warning.isHidden = !failed || !showsHead
    headlineLeading.constant = AgentPaletteMetrics.previewWorkPillTextInset
      + (failed ? AgentPaletteMetrics.previewActivityGlyphSize + AgentPaletteMetrics.previewActivityRowSpacing * 3 : 0)
    headline.stringValue = AgentActivityGroup.summary(of: value)
    headline.toolTip = value.filter { !$0.isThought }.map(\.headline).joined(separator: "\n")
    chevron.image = (isExpanded ? BolttyIcon.chevronUp : .chevronDown).image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewWorkPillChevronPointSize),
      description: isExpanded ? String(localized: "Hide steps") : String(localized: "Show steps")
    )
    applyInk()

    if rows.map(\.activity.id) != value.map(\.id) {
      rows.forEach { $0.removeFromSuperview() }
      rows = value.map { activity in
        let row = PaletteActivityRowView(
          activity: activity, isExpanded: PaletteActivityRowView.isOpen(activity, in: expanded))
        row.onToggle = { [weak self] id in self?.onToggle?(id) }
        list.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        return row
      }
    }
    for (row, activity) in zip(rows, value) {
      row.apply(activity, isExpanded: PaletteActivityRowView.isOpen(activity, in: expanded))
    }
    let wasShut = list.isHidden
    list.isHidden = !isExpanded
    thread.isHidden = !isExpanded || !showsHead
    if wasShut, isExpanded {
      MotionPreferences.fadeIn(list, over: Motion.quick)
      if showsHead { MotionPreferences.fadeIn(thread, over: Motion.quick) }
    }
    setAccessibilityLabel(headline.stringValue)
    setAccessibilityValue(isExpanded ? String(localized: "expanded") : String(localized: "collapsed"))
    needsLayout = true
  }

  func setWidth(_ width: CGFloat, height: CGFloat, expanded: Set<String>) {
    let inner = Self.listWidth(in: width, showsHead: showsHead)
    for row in rows {
      row.setWidth(inner, height: PaletteActivityRowView.height(
        for: row.activity, width: inner, isExpanded: PaletteActivityRowView.isOpen(row.activity, in: expanded)))
    }
    guard abs(rowHeight.constant - height) > 0.5 else { return }
    rowHeight.constant = height
    needsLayout = true
  }

  private static func listInset(showsHead: Bool) -> CGFloat {
    showsHead ? AgentPaletteMetrics.previewWorkListInset : 0
  }

  private static func listWidth(in width: CGFloat, showsHead: Bool) -> CGFloat {
    width - listInset(showsHead: showsHead) - AgentPaletteMetrics.previewWorkPillTrailingInset
  }

  private static func listTop(showsHead: Bool) -> CGFloat {
    showsHead ? AgentPaletteMetrics.previewWorkPillListTop : AgentPaletteMetrics.workingLineListTop
  }

  static func height(
    for activities: [AgentActivity], width: CGFloat, expanded: Set<String>, showsHead: Bool = true
  ) -> CGFloat {
    let head = AgentPaletteMetrics.previewWorkPillHeight
    guard !showsHead || expanded.contains(AgentActivityGroup.id(of: activities)) else { return head }
    let inner = listWidth(in: width, showsHead: showsHead)
    let rows = activities.reduce(CGFloat(0)) {
      $0 + PaletteActivityRowView.height(
        for: $1, width: inner, isExpanded: PaletteActivityRowView.isOpen($1, in: expanded))
    }
    return listTop(showsHead: showsHead) + rows
      + CGFloat(max(activities.count - 1, 0)) * AgentPaletteMetrics.previewActivityBlockSpacing
      + AgentPaletteMetrics.previewWorkPillListBottomInset
  }
}
