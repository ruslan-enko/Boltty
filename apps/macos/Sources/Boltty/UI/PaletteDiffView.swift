import AppKit

@MainActor
struct DiffPage {
  struct Line {
    let mark: Character
    let number: Int?
    let range: NSRange
  }

  let text: NSAttributedString
  let lines: [Line]
  let gutter: CGFloat
  let hidden: Int
  let grows: Bool

  private struct Key: Hashable {
    let lines: String
    let language: String
    let showsAll: Bool
    let marks: Bool
  }

  private static var made: [Key: DiffPage] = [:]

  static let font = NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.answerCodeFontSize, weight: .regular)

  static func page(for diff: FileDiff, language: String, showsAll: Bool) -> DiffPage {
    let marks = NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor
    let key = Key(lines: diff.lines, language: language, showsAll: showsAll, marks: marks)
    if let known = made[key] { return known }
    if made.count > 200 { made.removeAll(keepingCapacity: true) }
    let page = DiffPage(diff, language: language, showsAll: showsAll, marks: marks)
    made[key] = page
    return page
  }

  private init(_ diff: FileDiff, language: String, showsAll: Bool, marks: Bool) {
    let all = diff.lines.split(separator: "\n", omittingEmptySubsequences: false)
    let cap = AgentPaletteMetrics.stepDiffLineCap
    grows = all.count > cap + 2
    let shown = grows && !showsAll ? all.prefix(cap) : all[...]
    hidden = all.count - shown.count

    var hunks = (diff.hunks ?? [])[...]
    var place = hunks.popFirst().map { (old: max(1, $0.old), new: $0.new) }
    var lines: [Line] = []
    let code = NSMutableString()
    for raw in shown {
      let isBreak = raw == FileDiff.hunkBreak
      let mark: Character = isBreak ? "@" : raw.first.map { "+- ".contains($0) ? $0 : " " } ?? " "
      var words = isBreak ? "" : String(raw.first.map { "+- ".contains($0) } == true ? raw.dropFirst() : raw)
      if words.isEmpty, lines.count == shown.count - 1 { words = "\u{200B}" }
      var number: Int?
      switch mark {
      case "@": place = hunks.popFirst().map { (old: max(1, $0.old), new: $0.new) }
      case "-": number = place?.old; place?.old += 1
      case "+": number = place?.new; place?.new += 1
      default: number = place?.new; place?.old += 1; place?.new += 1
      }
      let start = code.length
      code.append(words + (lines.count == shown.count - 1 ? "" : "\n"))
      lines.append(Line(mark: mark, number: marks ? nil : number, range: NSRange(location: start, length: code.length - start)))
    }
    self.lines = lines

    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byWordWrapping
    style.minimumLineHeight = AgentPaletteMetrics.answerCodeBlockLineHeight
    style.maximumLineHeight = AgentPaletteMetrics.answerCodeBlockLineHeight
    let digit = ("0" as NSString).size(withAttributes: [.font: Self.font]).width
    style.headIndent = ceil(digit * 2)
    let out = NSMutableAttributedString(string: code as String, attributes: [
      .font: Self.font, .foregroundColor: PaletteInk.primary, .paragraphStyle: style,
    ])
    func light(_ range: NSRange) {
      let words = code.substring(with: range)
      for (span, ink) in CodeHighlighting.spans(in: CodeBlock(language: language.isEmpty ? "plain" : language, text: words)) {
        out.addAttribute(.foregroundColor, value: ink.color, range: NSRange(location: range.location + span.location, length: span.length))
      }
    }
    if lines.contains(where: { $0.mark == "-" }) {
      for line in lines where line.mark != "@" { light(line.range) }
    } else {
      light(NSRange(location: 0, length: code.length))
    }
    text = NSAttributedString(attributedString: out)
    let widest = lines.compactMap(\.number).max().map { String($0).count } ?? 1
    gutter = AgentPaletteMetrics.stepDiffBarWidth + AgentPaletteMetrics.stepDiffNumberInset
      + ceil(digit * CGFloat(max(2, widest))) + AgentPaletteMetrics.stepDiffNumberGap
  }
}

final class PaletteDiffView: NSView {
  typealias M = AgentPaletteMetrics

  var onMore: (() -> Void)?
  private let marks = PaletteDiffMarksView()
  private let text = PaletteAnswerTextView()
  private let more = PaletteMoreLinesButton()
  private var page: DiffPage?

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    marks.text = text
    addSubview(marks)
    addSubview(text)
    addSubview(more)
    more.onPress = { [weak self] in self?.onMore?() }
    marks.clipsToBounds = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ diff: FileDiff, language: String, showsAll: Bool) {
    let next = DiffPage.page(for: diff, language: language, showsAll: showsAll)
    page = next
    text.attributedStringValue = next.text
    marks.lines = next.lines
    marks.gutter = next.gutter
    more.isHidden = !next.grows
    more.words = next.hidden > 0
      ? String(localized: "Show \(next.hidden) More Lines") : String(localized: "Show Less")
    more.indent = next.gutter
    needsLayout = true
  }

  override func layout() {
    super.layout()
    guard let page else { return }
    let width = Self.textWidth(of: page, in: bounds.width)
    text.place(at: NSPoint(x: page.gutter, y: M.stepDiffPadding), width: width)
    let height = text.frame.height + 2 * M.stepDiffPadding
    marks.frame = NSRect(x: 0, y: 0, width: bounds.width, height: height)
    marks.top = M.stepDiffPadding
    marks.needsDisplay = true
    more.frame = NSRect(x: 0, y: height, width: bounds.width, height: M.stepMoreHeight)
  }

  private static func textWidth(of page: DiffPage, in width: CGFloat) -> CGFloat {
    max(1, width - page.gutter - M.stepCardInset)
  }

  static func height(for diff: FileDiff, language: String, showsAll: Bool, width: CGFloat) -> CGFloat {
    let page = DiffPage.page(for: diff, language: language, showsAll: showsAll)
    return PaletteAnswerText.height(of: page.text, width: textWidth(of: page, in: width))
      + 2 * M.stepDiffPadding + (page.grows ? M.stepMoreHeight : 0)
  }
}

private final class PaletteDiffMarksView: NSView {
  typealias M = AgentPaletteMetrics

  weak var text: PaletteAnswerTextView?
  var lines: [DiffPage.Line] = [] { didSet { needsDisplay = true } }
  var gutter: CGFloat = 0
  var top: CGFloat = 0

  override var isFlipped: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    guard let layout = text?.layoutManager, let container = text?.textContainer else { return }
    layout.ensureLayout(for: container)
    let style = NSMutableParagraphStyle()
    style.alignment = .right
    style.minimumLineHeight = M.answerCodeBlockLineHeight
    style.maximumLineHeight = M.answerCodeBlockLineHeight
    var bands: [(mark: Character, rect: NSRect)] = []
    var numbers: [(said: String, ink: NSColor, rect: NSRect)] = []
    for (index, line) in lines.enumerated() {
      let glyphs = layout.glyphRange(forCharacterRange: line.range, actualCharacterRange: nil)
      guard glyphs.length > 0 else { continue }
      let first = layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
      let last = layout.lineFragmentRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
      var row = NSRect(x: 0, y: first.minY + top, width: bounds.width, height: last.maxY - first.minY)
      if index == 0 { row = NSRect(x: 0, y: 0, width: row.width, height: row.maxY) }
      if index == lines.count - 1 { row.size.height = bounds.height - row.minY }
      if let band = bands.last, band.mark == line.mark {
        bands[bands.count - 1].rect = band.rect.union(row)
      } else {
        bands.append((line.mark, row))
      }
      let said = line.mark == "@" ? "\u{22EF}" : line.number.map(String.init) ?? (line.mark == " " ? "" : line.mark == "-" ? "\u{2212}" : "+")
      let x = M.stepDiffBarWidth
      numbers.append((said, Self.ink(of: line.mark), NSRect(
        x: x, y: first.minY + top, width: gutter - x - M.stepDiffNumberGap, height: M.answerCodeBlockLineHeight)))
    }
    for band in bands where (band.mark == "+" || band.mark == "-") && band.rect.intersects(dirtyRect) {
      let rect = backingAlignedRect(band.rect, options: .alignAllEdgesNearest)
      Self.ink(of: band.mark).withAlphaComponent(M.stepDiffTint).setFill()
      rect.fill(using: .sourceOver)
      Self.ink(of: band.mark).setFill()
      NSRect(x: 0, y: rect.minY, width: M.stepDiffBarWidth, height: rect.height).fill()
    }
    for number in numbers where number.rect.intersects(dirtyRect) {
      (number.said as NSString).draw(
        in: number.rect, withAttributes: [.font: DiffPage.font, .foregroundColor: number.ink, .paragraphStyle: style])
    }
  }

  private static func ink(of mark: Character) -> NSColor {
    switch mark {
    case "+": M.previewDiffAddedInk
    case "-": M.previewDiffRemovedInk
    default: PaletteInk.tertiary
    }
  }
}

final class PaletteMoreLinesButton: NSView {
  var onPress: (() -> Void)?
  var words = "" {
    didSet {
      label.stringValue = words
      button.setAccessibilityLabel(words)
      needsLayout = true
    }
  }
  var indent: CGFloat = 0 {
    didSet { if indent != oldValue { needsLayout = true } }
  }
  private let label = NSTextField(labelWithString: "")
  private let button = PaletteDisclosureButton()

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    label.font = roundedAppFont(size: AgentPaletteMetrics.stepCardFontSize, weight: .medium)
    label.isSelectable = false
    label.setAccessibilityElement(false)
    button.target = self
    button.action = #selector(pressed)
    button.onHover = { [weak self] _ in self?.applyInk() }
    button.onPress = { [weak self] _ in self?.applyInk() }
    addSubview(label)
    addSubview(button)
    applyInk()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private func applyInk() {
    label.textColor = button.isPressed ? PaletteInk.tertiary : button.isHovered ? PaletteInk.primary : PaletteInk.secondary
  }

  @objc private func pressed() { onPress?() }

  override func layout() {
    super.layout()
    let height = ceil(label.intrinsicContentSize.height)
    label.frame = NSRect(
      x: indent - AgentPaletteMetrics.labelBleed, y: ((bounds.height - height) / 2).rounded(),
      width: max(0, bounds.width - indent * 2), height: height)
    button.frame = bounds
  }
}
