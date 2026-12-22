import AppKit

@MainActor
struct StepCardContent {
  enum Body {
    case diff(FileDiff, language: String)
    case text(NSAttributedString)
  }

  enum Outcome {
    case success, failure(String)
  }

  let label: String
  let namesFile: Bool
  let counts: NSAttributedString
  let body: Body
  let outcome: Outcome?

  private static var made: [String: (step: AgentActivity, content: StepCardContent?)] = [:]

  static func content(for step: AgentActivity) -> StepCardContent? {
    if let known = made[step.id], known.step == step { return known.content }
    if made.count > 400 { made.removeAll(keepingCapacity: true) }
    let content = make(for: step)
    made[step.id] = (step, content)
    return content
  }

  private static func make(for step: AgentActivity) -> StepCardContent? {
    guard step.plan == nil, !step.isThought else { return nil }
    let name = step.files.first.map { ($0 as NSString).lastPathComponent }
    if ChatDeck.showsDiff(step), let diff = step.diff {
      return StepCardContent(
        label: name ?? ChatDeck.words(of: step), namesFile: true,
        counts: PaletteChangeSummaryView.counts(added: diff.added, removed: diff.removed),
        body: .diff(diff, language: ((step.files.first ?? "") as NSString).pathExtension.lowercased()), outcome: nil)
    }
    let words = StepWords.text(for: step)
    guard words.length > 0 else { return nil }
    let kind = AgentActivityGroup.runsInShell(step) ? .command : AgentActivityGroup.kind(of: step)
    let label: String = switch kind {
    case .command: String(localized: "Shell")
    case .search: String(localized: "Search")
    case .agent: String(localized: "Agent")
    case .browse: step.input.map { ChatDeck.place(of: $0).split(separator: "/").first.map(String.init) ?? $0 } ?? String(localized: "Page")
    case .read, .edit: name ?? ChatDeck.words(of: step)
    case .other: step.name
    }
    return StepCardContent(
      label: label, namesFile: name != nil && (kind == .read || kind == .edit), counts: NSAttributedString(),
      body: .text(words), outcome: kind == .command ? outcome(of: step) : nil)
  }

  private static func outcome(of step: AgentActivity) -> Outcome? {
    if let exit = step.exitCode, exit != 0 { return .failure(String(localized: "Exit \(exit)")) }
    switch step.state {
    case .completed: return .success
    case .failed: return .failure(String(localized: "Failed"))
    case .interrupted: return .failure(String(localized: "Stopped"))
    case .pending, .running: return nil
    }
  }
}

@MainActor
enum StepWords {
  typealias M = AgentPaletteMetrics

  static func text(for step: AgentActivity) -> NSAttributedString {
    let text = NSMutableAttributedString()
    func add(_ piece: NSAttributedString) {
      guard piece.length > 0 else { return }
      if text.length > 0 { text.append(NSAttributedString(string: "\n", attributes: text.attributes(at: text.length - 1, effectiveRange: nil))) }
      text.append(piece)
    }
    let kind = AgentActivityGroup.runsInShell(step) ? .command : AgentActivityGroup.kind(of: step)
    let output = step.detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if let input = step.input, kind == .command || kind == .agent || isCut(input) {
      add(self.input(input, kind: kind))
    }
    if let run = step.subagent {
      add(self.run(run))
    } else if !output.isEmpty {
      add(self.output(
        step.detail ?? "", hiddenLines: step.hiddenBefore ?? step.hiddenLines ?? 0, showsEnd: step.showsItsEnd,
        isProse: false, isCut: isCut(step)))
    }
    return NSAttributedString(attributedString: text)
  }

  static func thought(_ step: AgentActivity) -> NSAttributedString {
    output(step.detail ?? "", hiddenLines: 0, isProse: true, isCut: false)
  }

  static func isCut(_ input: String) -> Bool {
    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.count > M.stepInputLength || trimmed.contains(where: \.isNewline)
  }

  static func isCut(_ step: AgentActivity) -> Bool {
    guard !ChatDeck.showsDiff(step), step.subagent == nil, !step.isThought, let detail = step.detail else { return false }
    if (step.hiddenBefore ?? step.hiddenLines ?? 0) > 0 || detail.utf8.count >= AgentActivity.keptDetailCharacters { return true }
    return detail.split(separator: "\n", omittingEmptySubsequences: false).count > M.stepOutputLineCap
  }

  static func shown(_ detail: String, hiddenLines: Int = 0, showsEnd: Bool = false) -> String {
    let trimmed = TerminalText.clean(detail).trimmingCharacters(in: .whitespacesAndNewlines)
    let lines = trimmed.split(separator: "\n", omittingEmptySubsequences: false)
    let cap = M.stepOutputLineCap
    let more = max(0, lines.count - cap) + hiddenLines
    guard more > 0 else { return trimmed }
    if showsEnd { return "… " + String(localized: "\(more) earlier lines") + "\n" + lines.suffix(cap).joined(separator: "\n") }
    return lines.prefix(cap).joined(separator: "\n") + "\n… " + String(localized: "\(more) more lines")
  }

  private static func indent(of text: String, font: NSFont) -> CGFloat {
    ceil((text as NSString).size(withAttributes: [.font: font]).width)
  }

  private static func paragraph(lineHeight: CGFloat) -> NSMutableParagraphStyle {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byWordWrapping
    paragraph.minimumLineHeight = lineHeight
    paragraph.maximumLineHeight = lineHeight
    return paragraph
  }

  private static func input(_ input: String, kind: AgentActivity.Kind) -> NSAttributedString {
    let isProse = kind == .agent
    let font = isProse ? roundedAppFont(size: M.stepCardFontSize) : DiffPage.font
    let paragraph = paragraph(lineHeight: M.answerCodeBlockLineHeight)
    if kind == .command { paragraph.headIndent = indent(of: "$ ", font: font) }
    let lines = input.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", omittingEmptySubsequences: false)
    var shown = lines.prefix(M.stepInputLineCap).joined(separator: "\n")
    if lines.count > M.stepInputLineCap { shown += " …" }
    return NSAttributedString(string: kind == .command ? "$ " + shown : shown, attributes: [
      .font: font, .foregroundColor: PaletteInk.primary, .paragraphStyle: paragraph,
    ])
  }

  private static func run(_ run: SubagentRun) -> NSAttributedString {
    let paragraph = paragraph(lineHeight: M.answerCodeBlockLineHeight)
    let font = roundedAppFont(size: M.stepCardFontSize)
    var lines = run.steps.map { "· " + $0 }
    if let doing = run.doing, doing != run.steps.last { lines.append("· " + doing + "…") }
    let text = NSMutableAttributedString(string: lines.joined(separator: "\n"), attributes: [
      .font: font, .foregroundColor: PaletteInk.secondary, .paragraphStyle: paragraph,
    ])
    if let result = run.result?.trimmingCharacters(in: .whitespacesAndNewlines), !result.isEmpty {
      text.append(NSAttributedString(string: (lines.isEmpty ? "" : "\n") + shown(result), attributes: [
        .font: font, .foregroundColor: PaletteInk.primary, .paragraphStyle: paragraph,
      ]))
    }
    return text
  }

  private static func output(
    _ raw: String, hiddenLines: Int, showsEnd: Bool = false, isProse: Bool, isCut: Bool
  ) -> NSAttributedString {
    let font = isProse ? roundedAppFont(size: M.workLineFontSize) : DiffPage.font
    let paragraph = paragraph(lineHeight: isProse ? M.previewAnswerLineHeight : M.answerCodeBlockLineHeight)
    if !isProse { paragraph.headIndent = indent(of: "  ", font: font) }
    var words = isProse ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : shown(raw, hiddenLines: hiddenLines, showsEnd: showsEnd)
    if isCut, words == TerminalText.clean(raw).trimmingCharacters(in: .whitespacesAndNewlines) {
      words = showsEnd ? "…\n" + words : words + "\n…"
    }
    let text = NSMutableAttributedString(string: words, attributes: [
      .font: font, .foregroundColor: PaletteInk.secondary, .paragraphStyle: paragraph,
    ])
    if !isProse {
      for (range, ink) in CodeHighlighting.outputSpans(in: text.string as NSString) {
        text.addAttribute(.foregroundColor, value: ink.color, range: range)
      }
    }
    return NSAttributedString(attributedString: text)
  }
}

final class PaletteStepCardView: NSView {
  typealias M = AgentPaletteMetrics

  var onMore: (() -> Void)?
  var onAsk: ((String) -> Void)?
  private var step: AgentActivity?
  private var content: StepCardContent?
  private var showsAll = false
  private let label = NSTextField(labelWithString: "")
  private let counts = NSTextField(labelWithString: "")
  private let askButton = PaletteIconButton()
  private let copyButton = PaletteIconButton()
  private let well = NSView()
  private let diff = PaletteDiffView()
  private let text = PaletteAnswerTextView()
  private let outcome = NSTextField(labelWithString: "")
  private let outcomeMark = NSImageView()
  private lazy var copying = CopyConfirmation { [weak self] copied in
    guard let self else { return }
    Self.glyph(copied ? .check : .copy, on: self.copyButton, label: Self.copyLabel, springs: copied)
  }

  private static let askLabel = String(localized: "Ask About This Step")
  private static let copyLabel = String(localized: "Copy")

  var textForTesting: String { text.isHidden ? "" : text.string }

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.backgroundColor = M.transcriptCardFill.cgColor
    layer?.masksToBounds = true
    well.wantsLayer = true
    well.layer?.backgroundColor = M.stepCardWellFill.cgColor
    for field in [label, counts, outcome] { field.isSelectable = false }
    label.lineBreakMode = .byTruncatingMiddle
    outcome.font = roundedAppFont(size: M.stepCardFontSize)
    outcomeMark.setAccessibilityElement(false)
    for (button, action) in [(askButton, #selector(ask)), (copyButton, #selector(copyStep))] {
      button.isBordered = false
      button.title = ""
      button.imagePosition = .imageOnly
      button.restingTint = ComposerControlGroup.restingInk
      button.hoverTint = .white
      button.hoverBackground = .clear
      button.target = self
      button.action = action
    }
    Self.glyph(.ask, on: askButton, label: Self.askLabel, springs: false)
    Self.glyph(.copy, on: copyButton, label: Self.copyLabel, springs: false)
    for view in [well, diff, text, label, counts, askButton, copyButton, outcome, outcomeMark] as [NSView] { addSubview(view) }
    diff.onMore = { [weak self] in self?.onMore?() }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private static func glyph(_ icon: BolttyIcon, on button: PaletteIconButton, label: String, springs: Bool) {
    MotionPreferences.crossfade(button)
    let image = icon.image(size: M.iconSide(M.stepCardGlyph), description: label)
    if springs { button.springImage(image) } else { button.image = image }
    button.toolTip = label
    button.setAccessibilityLabel(label)
  }

  func show(_ value: AgentActivity, showsAll all: Bool) {
    guard value != step || all != showsAll, let made = StepCardContent.content(for: value) else { return }
    step = value
    showsAll = all
    content = made
    label.font = roundedAppFont(size: M.stepCardFontSize, weight: .medium)
    label.textColor = made.namesFile ? PaletteInk.primary : PaletteInk.secondary
    label.stringValue = made.label
    counts.attributedStringValue = made.counts
    counts.isHidden = made.counts.length == 0
    askButton.isHidden = onAsk == nil
    copyButton.isHidden = ChatDeck.copyText(of: value) == nil
    switch made.body {
    case let .diff(lines, language):
      text.isHidden = true
      text.attributedStringValue = NSAttributedString()
      diff.isHidden = false
      diff.show(lines, language: language, showsAll: all)
    case let .text(words):
      diff.isHidden = true
      text.isHidden = false
      text.attributedStringValue = words
    }
    outcome.isHidden = made.outcome == nil
    outcomeMark.isHidden = outcome.isHidden
    switch made.outcome {
    case .success:
      showOutcome(String(localized: "Success"), icon: .check, ink: PaletteInk.secondary)
    case let .failure(words):
      showOutcome(words, icon: .xmark, ink: M.previewDiffRemovedInk)
    case nil: break
    }
    needsLayout = true
  }

  private func showOutcome(_ words: String, icon: BolttyIcon, ink: NSColor) {
    outcome.stringValue = words
    outcome.textColor = ink
    outcomeMark.image = icon.image(size: M.stepOutcomeGlyph)
    outcomeMark.contentTintColor = ink
  }

  @objc private func ask() {
    guard let step else { return }
    onAsk?(ChatDeck.quote(of: step))
  }

  @objc private func copyStep() {
    guard let words = step.flatMap(ChatDeck.copyText(of:)) else { return }
    copying.copy(words)
  }

  override func layout() {
    super.layout()
    layer?.applyPaletteCorner(radius: M.transcriptBlockCorner)
    guard let content else { return }
    let width = bounds.width
    let head = M.stepCardHeadHeight
    let side = M.stepCardButtonSide
    var right = width - M.stepCardButtonInset
    for button in [copyButton, askButton] where !button.isHidden {
      right -= side
      button.frame = NSRect(x: right, y: (head - side) / 2, width: side, height: side)
    }
    let countsWidth = counts.isHidden ? 0 : PaletteChangeSummaryView.fullWidth(of: counts)
    let lineHeight = ceil(label.intrinsicContentSize.height)
    let room = right - M.stepCardInset - (countsWidth > 0 ? countsWidth + M.workLineFactGap : 0) - M.workLineFactGap
    label.frame = NSRect(
      x: M.stepCardInset - M.labelBleed, y: ((head - lineHeight) / 2).rounded(),
      width: min(PaletteChangeSummaryView.fullWidth(of: label), max(0, room)), height: lineHeight)
    counts.frame = NSRect(
      x: label.frame.maxX + M.workLineFactGap,
      y: label.frame.minY + label.firstBaselineOffsetFromTop - counts.firstBaselineOffsetFromTop,
      width: countsWidth, height: ceil(counts.intrinsicContentSize.height))
    well.frame = NSRect(x: 0, y: head, width: width, height: max(0, bounds.height - head))
    switch content.body {
    case .diff:
      diff.frame = well.frame
    case .text:
      text.place(at: NSPoint(x: M.stepCardInset, y: head + M.stepCardTextInset), width: Self.textWidth(in: width))
    }
    guard !outcome.isHidden else { return }
    let size = NSSize(width: PaletteChangeSummaryView.fullWidth(of: outcome), height: ceil(outcome.intrinsicContentSize.height))
    outcome.frame = NSRect(
      x: width - M.stepCardInset - size.width + M.labelBleed, y: bounds.height - M.stepCardTextInset - size.height + 2,
      width: size.width, height: size.height)
    let mark = M.stepOutcomeGlyph
    let caps = outcome.frame.minY + outcome.firstBaselineOffsetFromTop - (outcome.font?.capHeight ?? 0) / 2
    outcomeMark.frame = NSRect(
      x: outcome.frame.minX - M.stepOutcomeGap - mark, y: (caps - mark / 2).rounded(), width: mark, height: mark)
  }

  private static func textWidth(in width: CGFloat) -> CGFloat { max(1, width - 2 * M.stepCardInset) }

  static func height(for step: AgentActivity, showsAll: Bool, width: CGFloat) -> CGFloat {
    guard let content = StepCardContent.content(for: step) else { return 0 }
    switch content.body {
    case let .diff(diff, language):
      return M.stepCardHeadHeight + PaletteDiffView.height(for: diff, language: language, showsAll: showsAll, width: width)
    case let .text(words):
      return M.stepCardHeadHeight + 2 * M.stepCardTextInset + PaletteAnswerText.height(of: words, width: textWidth(in: width))
        + (content.outcome == nil ? 0 : M.stepOutcomeHeight)
    }
  }
}
