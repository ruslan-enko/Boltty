import AppKit

final class PaletteActivityRowView: NSView {
  var onToggle: ((String) -> Void)?
  var onShowAll: ((AgentActivity, NSView, @escaping () -> Void) -> Void)?

  private(set) var activity: AgentActivity
  private(set) var isExpanded: Bool

  private let glyph = NSImageView()
  private let headline = NSTextField(labelWithString: "")
  private let counts = NSTextField(labelWithString: "")
  private let chevron = NSImageView()
  private let detail = NSTextField(wrappingLabelWithString: "")
  private let well = NSView()
  private let steps = NSStackView()
  private let button = PaletteDisclosureButton()
  private let allButton = GlassPillLabelButton(frame: .zero)
  private var rowHeight: NSLayoutConstraint!

  var headlineForTesting: String { headline.stringValue }
  var detailForTesting: String { detail.attributedStringValue.string }
  var isDetailVisibleForTesting: Bool { !detail.isHidden }
  var hasDisclosureForTesting: Bool { !chevron.isHidden }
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

    counts.translatesAutoresizingMaskIntoConstraints = false
    counts.setContentHuggingPriority(.required, for: .horizontal)
    counts.setContentCompressionResistancePriority(.required, for: .horizontal)

    chevron.translatesAutoresizingMaskIntoConstraints = false
    chevron.imageScaling = .scaleProportionallyDown
    chevron.setContentHuggingPriority(.required, for: .horizontal)

    detail.translatesAutoresizingMaskIntoConstraints = false
    detail.lineBreakMode = .byWordWrapping
    detail.isSelectable = true
    detail.allowsEditingTextAttributes = true
    well.translatesAutoresizingMaskIntoConstraints = false
    well.wantsLayer = true
    well.layer?.backgroundColor = AgentPaletteMetrics.previewActivityDetailWellFill.cgColor

    button.translatesAutoresizingMaskIntoConstraints = false
    button.isBordered = false
    button.title = ""
    button.target = self
    button.action = #selector(didPress)
    button.onHover = { [weak self] _ in self?.applyInk() }
    button.onPress = { [weak self] _ in self?.applyInk() }

    let head = NSStackView(views: [glyph, headline, counts, chevron])
    head.translatesAutoresizingMaskIntoConstraints = false
    head.orientation = .horizontal
    head.alignment = .centerY
    head.spacing = AgentPaletteMetrics.previewActivityRowSpacing * 2
    steps.translatesAutoresizingMaskIntoConstraints = false
    steps.orientation = .vertical
    steps.alignment = .leading
    steps.spacing = 0
    addSubview(head)
    addSubview(well)
    addSubview(detail)
    addSubview(steps)
    addSubview(button)
    allButton.translatesAutoresizingMaskIntoConstraints = false
    allButton.target = self
    allButton.action = #selector(didPressAll)
    allButton.titleFontSize = AgentPaletteMetrics.previewActivityDetailFontSize
    allButton.height = AgentPaletteMetrics.previewActivityRowHeight
    setAllButtonReading(false)
    allButton.isHidden = true
    addSubview(allButton)

    NSLayoutConstraint.activate([
      head.leadingAnchor.constraint(equalTo: leadingAnchor),
      head.trailingAnchor.constraint(equalTo: trailingAnchor),
      head.topAnchor.constraint(equalTo: topAnchor),
      head.heightAnchor.constraint(
        equalToConstant: AgentPaletteMetrics.previewActivityRowHeight),
      glyph.widthAnchor.constraint(
        equalToConstant: AgentPaletteMetrics.previewActivityGlyphSize),
      glyph.heightAnchor.constraint(
        equalToConstant: AgentPaletteMetrics.previewActivityGlyphSize),
      chevron.widthAnchor.constraint(
        equalToConstant: AgentPaletteMetrics.previewActivityGlyphSize),
      button.leadingAnchor.constraint(equalTo: leadingAnchor),
      button.trailingAnchor.constraint(equalTo: trailingAnchor),
      button.topAnchor.constraint(equalTo: topAnchor),
      button.heightAnchor.constraint(
        equalToConstant: AgentPaletteMetrics.previewActivityRowHeight),
      well.leadingAnchor.constraint(
        equalTo: leadingAnchor, constant: AgentPaletteMetrics.previewActivityDetailIndent),
      well.trailingAnchor.constraint(equalTo: trailingAnchor),
      well.topAnchor.constraint(
        equalTo: head.bottomAnchor,
        constant: AgentPaletteMetrics.previewActivityDetailTopMargin),
      well.bottomAnchor.constraint(
        equalTo: detail.bottomAnchor, constant: AgentPaletteMetrics.previewActivityDetailWellInset),
      detail.leadingAnchor.constraint(
        equalTo: well.leadingAnchor, constant: AgentPaletteMetrics.previewActivityDetailWellInset),
      detail.trailingAnchor.constraint(
        equalTo: well.trailingAnchor, constant: -AgentPaletteMetrics.previewActivityDetailWellInset),
      detail.topAnchor.constraint(
        equalTo: well.topAnchor, constant: AgentPaletteMetrics.previewActivityDetailWellInset),
      steps.leadingAnchor.constraint(
        equalTo: leadingAnchor, constant: AgentPaletteMetrics.previewActivityDetailIndent),
      steps.trailingAnchor.constraint(equalTo: trailingAnchor),
      steps.topAnchor.constraint(
        equalTo: head.bottomAnchor,
        constant: AgentPaletteMetrics.previewActivityDetailTopMargin),
      allButton.leadingAnchor.constraint(equalTo: well.leadingAnchor),
      allButton.topAnchor.constraint(equalTo: well.bottomAnchor),
      allButton.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewActivityRowHeight),
    ])

    rowHeight = heightAnchor.constraint(
      equalToConstant: AgentPaletteMetrics.previewActivityRowHeight)
    rowHeight.isActive = true

    setAccessibilityElement(true)
    setAccessibilityRole(.disclosureTriangle)
    apply(activity, isExpanded: isExpanded)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layout() {
    super.layout()
    well.layer?.applyPaletteCorner(radius: AgentPaletteMetrics.previewActivityDetailWellCornerRadius)
  }

  private func applyInk() {
    let lit = button.isHovered && !button.isPressed
    headline.textColor = activity.state == .failed
      ? Self.tint(for: .failed)
      : button.isPressed ? PaletteInk.tertiary : lit ? PaletteInk.primary : PaletteInk.secondary
    chevron.contentTintColor = lit ? PaletteInk.secondary : PaletteInk.tertiary
  }

  @objc private func didPress() {
    guard Self.opens(activity) else { return }
    onToggle?(activity.id)
  }

  @objc private func didPressAll() {
    guard allButton.isEnabled else { return }
    setAllButtonReading(true)
    onShowAll?(activity, well) { [weak self] in self?.setAllButtonReading(false) }
  }

  private func setAllButtonReading(_ reading: Bool) {
    allButton.isEnabled = !reading
    allButton.title = reading ? String(localized: "Reading Output…") : String(localized: "Show All Output")
  }

  static func isCut(_ activity: AgentActivity) -> Bool {
    guard !showsDiff(activity), activity.subagent == nil, !activity.isThought, let detail = activity.detail
    else { return false }
    if (activity.hiddenLines ?? 0) > 0 || detail.utf8.count >= AgentActivity.keptDetailCharacters { return true }
    return detail.split(separator: "\n", omittingEmptySubsequences: false).count
      > AgentPaletteMetrics.previewActivityDetailLineCap
  }

  static func opens(_ activity: AgentActivity) -> Bool {
    if let plan = activity.plan, !plan.isEmpty { return activity.state == .completed }
    if showsDiff(activity) || activity.input != nil { return true }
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
    let icon = isCompaction ? BolttyIcon.compact
      : value.isThought ? .brain : Self.icon(for: value.state)
    glyph.image = icon.image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewActivityGlyphPointSize),
      description: value.state.rawValue
    )
    glyph.contentTintColor = tint

    let said = value.saysOnlyItsName && !value.isThought
      ? AgentActivityGroup.sentence(for: value) : value.headline
    headline.stringValue = Self.failureReason(value).map { "\(said) · \($0)" } ?? said
    headline.toolTip = value.files.first ?? value.name

    let opens = Self.opens(value)
    chevron.isHidden = !opens
    button.isEnabled = opens
    chevron.image = BolttyIcon.disclosure(isOpen: expanded).image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewActivityChevronPointSize),
      description: expanded ? String(localized: "Hide output") : String(localized: "Show output")
    )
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
    let wasShut = well.isHidden
    detail.isHidden = value.plan != nil || !(opens && expanded)
    well.isHidden = detail.isHidden
    if wasShut, !well.isHidden {
      MotionPreferences.fadeIn(well, over: Motion.quick)
      MotionPreferences.fadeIn(detail, over: Motion.quick)
    }
    allButton.isHidden = detail.isHidden || !Self.isCut(value)
    detail.attributedStringValue = detail.isHidden ? NSAttributedString() : Self.wellText(for: value)
    setAccessibilityLabel(headline.stringValue)
    setAccessibilityValue(expanded ? String(localized: "expanded") : String(localized: "collapsed"))
    needsLayout = true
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
      add(detailText(detail, hiddenLines: activity.hiddenLines ?? 0, isProse: activity.isThought))
    }
    return text
  }

  private static func inputText(_ input: String, kind: AgentActivityGroup.Kind) -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byCharWrapping
    paragraph.paragraphSpacing = AgentPaletteMetrics.previewActivityInputSpacing
    let isCode = kind == .command || kind == .search
    let lineHeight = isCode
      ? AgentPaletteMetrics.previewActivityDetailLineHeight : AgentPaletteMetrics.previewActivityThoughtLineHeight
    paragraph.minimumLineHeight = lineHeight
    paragraph.maximumLineHeight = lineHeight
    let lines = input.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", omittingEmptySubsequences: false)
    var shown = lines.prefix(AgentPaletteMetrics.previewActivityInputLineCap).joined(separator: "\n")
    if lines.count > AgentPaletteMetrics.previewActivityInputLineCap { shown += " …" }
    return NSAttributedString(
      string: kind == .command ? "$ " + shown : shown,
      attributes: [
        .font: isCode
          ? NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.previewActivityDetailFontSize, weight: .medium)
          : roundedAppFont(size: AgentPaletteMetrics.previewActivityNameFontSize),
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
    paragraph.lineBreakMode = .byCharWrapping
    paragraph.minimumLineHeight = AgentPaletteMetrics.previewActivityDetailLineHeight
    paragraph.maximumLineHeight = AgentPaletteMetrics.previewActivityDetailLineHeight
    let font = NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.previewActivityDetailFontSize, weight: .regular)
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

  private static func detailText(_ raw: String, hiddenLines: Int = 0, isProse: Bool = false) -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byWordWrapping
    let lineHeight = isProse
      ? AgentPaletteMetrics.previewActivityThoughtLineHeight : AgentPaletteMetrics.previewActivityDetailLineHeight
    paragraph.minimumLineHeight = lineHeight
    paragraph.maximumLineHeight = lineHeight
    let text = NSMutableAttributedString(
      string: shown(raw, hiddenLines: hiddenLines),
      attributes: [
        .font: isProse
          ? roundedAppFont(size: AgentPaletteMetrics.previewActivityNameFontSize)
          : NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.previewActivityDetailFontSize, weight: .regular),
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

  private static func icon(for state: AgentActivity.State) -> BolttyIcon {
    switch state {
    case .pending: return .circleDotted
    case .running: return .circleDashed
    case .completed: return .checkCircle
    case .failed: return .warning
    case .interrupted: return .circle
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
    max(width - AgentPaletteMetrics.previewActivityDetailIndent
      - AgentPaletteMetrics.previewActivityDetailWellInset * 2, 1)
  }

  static func height(for activity: AgentActivity, width: CGFloat, isExpanded: Bool) -> CGFloat {
    let head = AgentPaletteMetrics.previewActivityRowHeight
    if showsSteps(activity, isExpanded: isExpanded) {
      return head + AgentPaletteMetrics.previewActivityDetailTopMargin * 2
        + CGFloat(activity.plan?.count ?? 0) * AgentPaletteMetrics.previewActivityRowHeight
    }
    guard isExpanded, opens(activity) else { return head }
    let measured = ceil(wellText(for: activity).boundingRect(
      with: NSSize(width: detailWidth(in: width), height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading]
    ).height)
    return head + AgentPaletteMetrics.previewActivityDetailTopMargin * 2
      + AgentPaletteMetrics.previewActivityDetailWellInset * 2 + measured
      + (isCut(activity) ? AgentPaletteMetrics.previewActivityRowHeight : 0)
  }
}

final class PaletteActivityGroupView: NSView {
  var onToggle: ((String) -> Void)?
  var onShowAll: ((AgentActivity, NSView, @escaping () -> Void) -> Void)?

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
    list.spacing = AgentPaletteMetrics.previewActivityRowSpacing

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
        equalTo: leadingAnchor, constant: AgentPaletteMetrics.previewWorkListInset),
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
        let row = PaletteActivityRowView(activity: activity, isExpanded: expanded.contains(activity.id))
        row.onToggle = { [weak self] id in self?.onToggle?(id) }
        row.onShowAll = { [weak self] in self?.onShowAll?($0, $1, $2) }
        list.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        return row
      }
    }
    for (row, activity) in zip(rows, value) {
      row.apply(activity, isExpanded: expanded.contains(activity.id))
    }
    let wasShut = list.isHidden
    list.isHidden = !isExpanded
    thread.isHidden = !isExpanded
    if wasShut, isExpanded {
      MotionPreferences.fadeIn(list, over: Motion.quick)
      MotionPreferences.fadeIn(thread, over: Motion.quick)
    }
    setAccessibilityLabel(headline.stringValue)
    setAccessibilityValue(isExpanded ? String(localized: "expanded") : String(localized: "collapsed"))
    needsLayout = true
  }

  func setWidth(_ width: CGFloat, height: CGFloat, expanded: Set<String>) {
    let inner = Self.listWidth(in: width)
    for row in rows {
      row.setWidth(inner, height: PaletteActivityRowView.height(
        for: row.activity, width: inner, isExpanded: expanded.contains(row.activity.id)))
    }
    guard abs(rowHeight.constant - height) > 0.5 else { return }
    rowHeight.constant = height
    needsLayout = true
  }

  private static func listWidth(in width: CGFloat) -> CGFloat {
    width - AgentPaletteMetrics.previewWorkListInset - AgentPaletteMetrics.previewWorkPillTrailingInset
  }

  private static func listTop(showsHead: Bool) -> CGFloat {
    showsHead ? AgentPaletteMetrics.previewWorkPillListTop : AgentPaletteMetrics.workingLineListTop
  }

  static func height(
    for activities: [AgentActivity], width: CGFloat, expanded: Set<String>, showsHead: Bool = true
  ) -> CGFloat {
    let head = AgentPaletteMetrics.previewWorkPillHeight
    guard !showsHead || expanded.contains(AgentActivityGroup.id(of: activities)) else { return head }
    let inner = listWidth(in: width)
    let rows = activities.reduce(CGFloat(0)) {
      $0 + PaletteActivityRowView.height(for: $1, width: inner, isExpanded: expanded.contains($1.id))
    }
    return listTop(showsHead: showsHead) + rows
      + CGFloat(max(activities.count - 1, 0)) * AgentPaletteMetrics.previewActivityRowSpacing
      + AgentPaletteMetrics.previewWorkPillListBottomInset
  }
}
