import AppKit

enum PaletteAnswerText {
  @MainActor static func attributed(_ message: ConversationMessage, color: NSColor) -> NSAttributedString {
    attributed(blocks: message.paletteBlocks, color: color)
  }

  @MainActor static func attributed(
    blocks: [PaletteMessageBlock], color: NSColor
  ) -> NSAttributedString {
    let key = SetKey(blocks: blocks, color: color)
    if let cached = setCache[key] { return cached }
    let set = setUncached(blocks: blocks, color: color)
    if setCache.count >= setCacheLimit { setCache.removeAll(keepingCapacity: true) }
    setCache[key] = set
    return set
  }

  private struct SetKey: Hashable {
    let text: [String]
    let color: NSColor
    init(blocks: [PaletteMessageBlock], color: NSColor) {
      text = blocks.compactMap { block in
        switch block {
        case let .prose(markdown): "p" + markdown
        case let .attachment(attachment): "a" + attachment.displayName
        case let .failure(message): "f" + message
        case .reasoning, .activity: nil
        }
      }
      self.color = color
    }
  }

  private static let setCacheLimit = 512
  @MainActor private static var setCache: [SetKey: NSAttributedString] = [:]

  private static func setUncached(
    blocks: [PaletteMessageBlock], color: NSColor
  ) -> NSAttributedString {
    let out = NSMutableAttributedString()
    for block in blocks {
      switch block {
      case let .prose(markdown):
        append(markdown: markdown, color: color, to: out)
      case let .attachment(attachment):
        append(plain: attachment.displayName, color: color, to: out)
      case let .failure(message):
        append(plain: message, color: color, to: out)
      case .reasoning, .activity:
        continue
      }
    }
    while out.string.hasSuffix("\n") { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
    return NSAttributedString(attributedString: out)
  }

  static func attributed(markdown: String, color: NSColor) -> NSAttributedString {
    let out = NSMutableAttributedString()
    append(markdown: markdown, color: color, to: out)
    return out
  }

  private static func append(plain text: String, color: NSColor, to out: NSMutableAttributedString) {
    separate(out)
    out.append(NSAttributedString(
      string: text,
      attributes: bodyAttributes(color: color, style: paragraphStyle())
    ))
  }

  @MainActor static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
    guard !(text is NSMutableAttributedString) else { return measure(text, width: width) }
    let id = ObjectIdentifier(text)
    if let hit = heightCache[id], hit.text === text, hit.width == width { return hit.height }
    let height = measure(text, width: width)
    if heightCache.count >= setCacheLimit * 2 { heightCache.removeAll(keepingCapacity: true) }
    heightCache[id] = (text, width, height)
    return height
  }

  @MainActor private static var heightCache:
    [ObjectIdentifier: (text: NSAttributedString, width: CGFloat, height: CGFloat)] = [:]

  private static func measure(_ text: NSAttributedString, width: CGFloat) -> CGFloat {
    ceil(text.boundingRect(
      with: NSSize(width: max(width, 1), height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading]
    ).height)
  }

  private static func append(markdown: String, color: NSColor, to out: NSMutableAttributedString) {
    guard let parsed = parse(markdown) else {
      append(plain: markdown, color: color, to: out)
      return
    }
    let all = blocks(of: parsed)
    var index = 0
    while index < all.count {
      guard case let .tableCell(identity, _, _, columns, _) = kind(of: all[index]) else {
        separate(out)
        let next = index + 1 < all.count ? kind(of: all[index + 1]) : nil
        out.append(set(all[index], color: color, before: next))
        index += 1
        continue
      }
      var cells: [AttributedSubstring] = []
      while index < all.count,
            case let .tableCell(next, _, _, _, _) = kind(of: all[index]), next == identity {
        cells.append(all[index])
        index += 1
      }
      separate(out)
      out.append(table(cells, columns: columns, color: color))
      if index < all.count { out.append(gap(AgentPaletteMetrics.answerParagraphSpacing - AgentPaletteMetrics.answerTableCellVerticalPadding)) }
    }
  }

  private static func gap(_ height: CGFloat) -> NSAttributedString {
    let style = NSMutableParagraphStyle()
    style.minimumLineHeight = height
    style.maximumLineHeight = height
    return NSAttributedString(string: "\n", attributes: [.paragraphStyle: style, .font: roundedAppFont(size: 1)])
  }

  private static func kind(of block: AttributedSubstring) -> Kind {
    Kind(components: block.runs.first?.presentationIntent?.components ?? [])
  }

  private static func separate(_ out: NSMutableAttributedString) {
    guard out.length > 0 else { return }
    guard !out.string.hasSuffix("\n") else { return }
    let style = out.attribute(.paragraphStyle, at: out.length - 1, effectiveRange: nil)
    out.append(NSAttributedString(string: "\n", attributes: style.map { [.paragraphStyle: $0] } ?? [:]))
  }

  private static func parse(_ markdown: String) -> AttributedString? {
    try? AttributedString(
      markdown: keepingLineBreaks(markdown),
      options: .init(
        allowsExtendedAttributes: true,
        interpretedSyntax: .full,
        failurePolicy: .returnPartiallyParsedIfPossible
      )
    )
  }

  static func keepingLineBreaks(_ markdown: String) -> String {
    let lines = markdown.components(separatedBy: "\n")
    var out: [String] = []
    var inFence = false
    for (index, line) in lines.enumerated() {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      let isFence = trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")
      if isFence { inFence.toggle() }
      let next = index + 1 < lines.count ? lines[index + 1].trimmingCharacters(in: .whitespaces) : ""
      let joinsNext = !inFence && !isFence && !trimmed.isEmpty
        && !trimmed.hasPrefix("#") && !trimmed.hasPrefix("|")
        && continuesParagraph(next)
        && !trimmed.hasSuffix("\\") && !line.hasSuffix("  ")
      out.append(joinsNext ? line + "\\" : line)
    }
    return out.joined(separator: "\n")
  }

  /// A line that opens no block of its own; a break before anything else would
  /// stand as a literal backslash.
  private static func continuesParagraph(_ line: String) -> Bool {
    guard !line.isEmpty else { return false }
    for opener in ["#", ">", "|", "```", "~~~", "- ", "* ", "+ "] where line.hasPrefix(opener) {
      return false
    }
    if line.allSatisfy({ $0 == "-" || $0 == "=" || $0 == "*" || $0 == "_" || $0 == " " }) { return false }
    let digits = line.prefix { $0.isNumber }
    if !digits.isEmpty, digits.count <= 9 {
      let rest = line.dropFirst(digits.count)
      if rest.hasPrefix(". ") || rest.hasPrefix(") ") { return false }
    }
    return true
  }

  private static func blocks(of parsed: AttributedString) -> [AttributedSubstring] {
    var result: [AttributedSubstring] = []
    var currentIdentity: Int?
    var start: AttributedString.Index?
    var end: AttributedString.Index?

    for run in parsed.runs {
      let identity = run.presentationIntent?.components.first?.identity
      if identity != currentIdentity || start == nil {
        if let start, let end { result.append(parsed[start..<end]) }
        start = run.range.lowerBound
        currentIdentity = identity
      }
      end = run.range.upperBound
    }
    if let start, let end { result.append(parsed[start..<end]) }
    return result
  }

  private static func table(
    _ cells: [AttributedSubstring],
    columns: Int,
    color: NSColor
  ) -> NSAttributedString {
    let table = NSTextTable()
    table.numberOfColumns = max(1, columns)
    table.layoutAlgorithm = .automaticLayoutAlgorithm
    table.collapsesBorders = true
    table.hidesEmptyCells = false

    let rows = cells.compactMap { cell -> Int? in
      guard case let .tableCell(_, row, _, _, _) = kind(of: cell) else { return nil }
      return row
    }
    let lastRow = rows.max() ?? 0
    let out = NSMutableAttributedString()
    for cell in cells {
      guard case let .tableCell(_, row, column, _, isHeader) = kind(of: cell) else { continue }
      let style = cellStyle(
        table, row: row, column: column, isLastRow: row == lastRow,
        isLastColumn: column == table.numberOfColumns - 1)
      let text = String(cell.characters).trimmingCharacters(in: .whitespacesAndNewlines)
      var attributes = bodyAttributes(color: color, style: style)
      attributes[.font] = font(
        size: AgentPaletteMetrics.answerTableFontSize,
        weight: isHeader ? .semibold : .regular,
        italic: false,
        mono: false
      )
      out.append(NSAttributedString(string: text + "\n", attributes: attributes))
    }
    return out
  }

  private static func cellStyle(
    _ table: NSTextTable,
    row: Int,
    column: Int,
    isLastRow: Bool,
    isLastColumn: Bool
  ) -> NSParagraphStyle {
    let block = PaletteEdgeTableBlock(
      table: table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1
    )
    let vertical = AgentPaletteMetrics.answerTableCellVerticalPadding
    block.setWidth(vertical, type: .absoluteValueType, for: .padding, edge: .minY)
    block.setWidth(vertical, type: .absoluteValueType, for: .padding, edge: .maxY)
    block.setWidth(0, type: .absoluteValueType, for: .padding, edge: .minX)
    block.setWidth(
      isLastColumn ? 0 : AgentPaletteMetrics.answerTableCellTrailingPadding,
      type: .absoluteValueType, for: .padding, edge: .maxX)
    if !isLastRow {
      block.setWidth(
        AgentPaletteMetrics.answerTableRuleWidth, type: .absoluteValueType, for: .border, edge: .maxY)
      block.setBorderColor(AgentPaletteMetrics.answerTableRule, for: .maxY)
    }
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byWordWrapping
    style.minimumLineHeight = AgentPaletteMetrics.answerTableLineHeight
    style.maximumLineHeight = AgentPaletteMetrics.answerTableLineHeight
    if isLastRow { style.paragraphSpacing = AgentPaletteMetrics.answerParagraphSpacing }
    style.textBlocks = [block]
    return style
  }

  private static func set(
    _ block: AttributedSubstring, color: NSColor, before next: Kind?
  ) -> NSAttributedString {
    let components = block.runs.first?.presentationIntent?.components ?? []
    let kind = Kind(components: components)
    let out = NSMutableAttributedString()
    let style = kind.paragraphStyle(before: next)

    if let marker = kind.marker {
      var attributes = bodyAttributes(color: color, style: style)
      if case .listItem(.some, _) = kind {
        attributes[.font] = roundedAppFont(size: AgentPaletteMetrics.previewBodyFontSize, weight: .semibold)
      }
      out.append(NSAttributedString(string: marker, attributes: attributes))
    }

    if kind == .rule {
      return NSAttributedString(string: "\u{200B}", attributes: bodyAttributes(color: color, style: style))
    }

    for run in block.runs {
      var text = String(block[run.range].characters)
      guard !text.isEmpty else { continue }
      let isInlineCode = kind != .code && (run.inlinePresentationIntent ?? []).contains(.code)
      if kind == .code {
        text = text.replacingOccurrences(of: "\n", with: "\u{2028}")
      }
      if let link = run.link, Self.isBare(text, link: link), let short = GitHubLink.short(link) {
        text = short
      }
      let start = out.length
      out.append(NSAttributedString(
        string: text,
        attributes: attributes(for: run, kind: kind, color: color, style: style)
      ))
      if isInlineCode {
        out.addAttribute(.paletteInlineCode, value: 0, range: NSRange(location: start, length: out.length - start))
      }
    }
    if kind != .code { roomAroundInlineCode(in: out) }

    while kind == .code, out.string.hasSuffix("\u{2028}") {
      out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1))
    }

    let trimmed = out.string.trimmingCharacters(in: .newlines)
    if trimmed.isEmpty && kind.marker == nil { return NSAttributedString() }
    return out
  }

  private static func roomAroundInlineCode(in out: NSMutableAttributedString) {
    let text = out.string as NSString
    let inset = AgentPaletteMetrics.answerInlineCodeInset
    func room(beside character: unichar?, closing: Bool) -> CGFloat {
      guard let character, let scalar = Unicode.Scalar(character) else { return inset }
      if CharacterSet.whitespacesAndNewlines.contains(scalar) { return inset }
      let hugging = closing ? ".,;:!?)]}»”’…" : "([{«“‘"
      return hugging.unicodeScalars.contains(scalar) ? inset + 1 : inset * 2
    }
    var spans: [NSRange] = []
    out.enumerateAttribute(.paletteInlineCode, in: NSRange(location: 0, length: out.length)) { value, range, _ in
      if value != nil { spans.append(range) }
    }
    for span in spans {
      if span.location > 0, !CharacterSet.newlines.contains(Unicode.Scalar(text.character(at: span.location - 1)) ?? " ") {
        let before = text.character(at: span.location - 1)
        out.addAttribute(.kern, value: room(beside: before, closing: false),
                         range: NSRange(location: span.location - 1, length: 1))
      }
      let end = NSMaxRange(span)
      let trailing = room(beside: end < text.length ? text.character(at: end) : nil, closing: true)
      out.addAttribute(.kern, value: trailing, range: NSRange(location: end - 1, length: 1))
      out.addAttribute(.paletteInlineCode, value: trailing, range: span)
    }
  }

  private static func attributes(
    for run: AttributedString.Runs.Run,
    kind: Kind,
    color: NSColor,
    style: NSParagraphStyle
  ) -> [NSAttributedString.Key: Any] {
    let inline = run.inlinePresentationIntent ?? []
    let inlineCode = kind != .code && inline.contains(.code)
    let isCode = inline.contains(.code) || kind == .code
    let bold = inline.contains(.stronglyEmphasized) || kind.isHeading
    let italic = inline.contains(.emphasized)
    let struck = inline.contains(.strikethrough)

    var attributes: [NSAttributedString.Key: Any] = [
      .font: font(size: isCode ? AgentPaletteMetrics.answerCodeFontSize : kind.fontSize,
                  weight: bold ? .semibold : .regular,
                  italic: italic && kind == .code,
                  mono: isCode && !inlineCode),
      .foregroundColor: kind.ink(color),
      .paragraphStyle: style,
    ]
    if italic, kind != .code {
      // SF Pro Rounded has no italic: asked for one, it hands back the upright face.
      attributes[.obliqueness] = AgentPaletteMetrics.answerObliqueness
    }
    if struck {
      attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
    }
    if let link = run.link {
      attributes[.link] = link
      attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue
      attributes[.underlineColor] = PaletteInk.tertiary
    }
    return attributes
  }

  private static func isBare(_ text: String, link: URL) -> Bool {
    let words = text.trimmingCharacters(in: .whitespaces)
    let whole = link.absoluteString
    return words == whole || "https://" + words == whole || "http://" + words == whole
  }

  private static func font(
    size: CGFloat,
    weight: NSFont.Weight,
    italic: Bool,
    mono: Bool
  ) -> NSFont {
    let base = mono
      ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
      : roundedAppFont(size: size, weight: weight)
    guard italic else { return base }
    let descriptor = base.fontDescriptor.withSymbolicTraits(.italic)
    return NSFont(descriptor: descriptor, size: size) ?? base
  }

  private static func bodyAttributes(
    color: NSColor,
    style: NSParagraphStyle
  ) -> [NSAttributedString.Key: Any] {
    [
      .font: roundedAppFont(size: AgentPaletteMetrics.previewBodyFontSize),
      .foregroundColor: color,
      .paragraphStyle: style,
    ]
  }

  private static func paragraphStyle() -> NSParagraphStyle {
    Kind.paragraph.paragraphStyle
  }

  enum Kind: Equatable {
    case paragraph
    case heading(level: Int)
    case listItem(ordinal: Int?, depth: Int)
    case code
    case quote
    case tableCell(table: Int, row: Int, column: Int, columns: Int, isHeader: Bool)
    case rule

    init(components: [PresentationIntent.IntentType]) {
      var ordinal: Int?
      var listDepth = 0
      var isList = false
      var isOrdered = false
      var kind: Kind = .paragraph

      var tableIdentity: Int?
      var tableColumns = 0
      var cellColumn: Int?
      var cellRow = 0
      var isHeaderRow = false

      for component in components {
        switch component.kind {
        case let .header(level):
          kind = .heading(level: level)
        case .codeBlock:
          kind = .code
        case .blockQuote:
          kind = .quote
        case .thematicBreak:
          kind = .rule
        case let .listItem(ordinal: value):
          if !isList { ordinal = value }
          isList = true
        case .unorderedList:
          if listDepth == 0 { isOrdered = false }
          listDepth += 1
        case .orderedList:
          if listDepth == 0 { isOrdered = true }
          listDepth += 1
        case let .table(columns):
          tableIdentity = component.identity
          tableColumns = columns.count
        case let .tableCell(columnIndex):
          cellColumn = columnIndex
        case let .tableRow(rowIndex):
          cellRow = rowIndex
        case .tableHeaderRow:
          isHeaderRow = true
          cellRow = 0
        default:
          continue
        }
      }

      if let tableIdentity, let cellColumn {
        self = .tableCell(
          table: tableIdentity,
          row: cellRow,
          column: cellColumn,
          columns: tableColumns,
          isHeader: isHeaderRow
        )
        return
      }
      if !isOrdered { ordinal = nil }
      if isList {
        self = .listItem(ordinal: ordinal, depth: max(0, listDepth - 1))
      } else {
        self = kind
      }
    }

    var isHeading: Bool {
      if case .heading = self { return true }
      return false
    }

    var fontSize: CGFloat {
      switch self {
      case .heading(1): AgentPaletteMetrics.answerHeading1FontSize
      case .heading(2): AgentPaletteMetrics.answerHeading2FontSize
      case .heading(3): AgentPaletteMetrics.answerHeading3FontSize
      case .code: AgentPaletteMetrics.answerCodeFontSize
      case .heading, .paragraph, .listItem, .quote, .tableCell, .rule:
        AgentPaletteMetrics.previewBodyFontSize
      }
    }

    var lineHeight: CGFloat {
      switch self {
      case .heading(1): AgentPaletteMetrics.answerHeading1LineHeight
      case .heading(2), .heading(3): AgentPaletteMetrics.answerHeading2LineHeight
      case .rule: 1
      default: AgentPaletteMetrics.previewAnswerLineHeight
      }
    }

    func ink(_ color: NSColor) -> NSColor {
      switch self {
      case .rule: PaletteInk.secondary
      case .paragraph, .heading, .listItem, .code, .tableCell, .quote: color
      }
    }

    var marker: String? {
      guard case let .listItem(ordinal, depth) = self else { return nil }
      guard let ordinal else { return ["•", "◦", "▪"][min(depth, 2)] + "\t" }
      return "\t\(ordinal).\t"
    }

    var isListItem: Bool {
      if case .listItem = self { return true }
      return false
    }

    func paragraphStyle(before next: Kind?) -> NSParagraphStyle {
      let style = paragraphStyle
      guard let next else { return style }
      let spacing: CGFloat
      switch (self, next.isListItem) {
      case (.paragraph, true), (.listItem, true): spacing = AgentPaletteMetrics.answerListItemSpacing
      case (.listItem, false): spacing = AgentPaletteMetrics.answerParagraphSpacing
      default: return style
      }
      guard let mutable = style.mutableCopy() as? NSMutableParagraphStyle else { return style }
      mutable.paragraphSpacing = spacing
      return mutable
    }

    var paragraphStyle: NSParagraphStyle {
      let style = NSMutableParagraphStyle()
      style.lineBreakMode = .byWordWrapping
      style.minimumLineHeight = lineHeight
      style.maximumLineHeight = lineHeight

      switch self {
      case let .heading(level):
        style.paragraphSpacing = switch level {
        case 1: AgentPaletteMetrics.answerHeading1SpacingAfter
        case 2, 3: AgentPaletteMetrics.answerHeading2SpacingAfter
        default: 0
        }
      case .rule:
        let block = PaletteEdgeTextBlock()
        block.setValue(100, type: .percentageValueType, for: .width)
        block.setWidth(1, type: .absoluteValueType, for: .border, edge: .minY)
        block.setBorderColor(AgentPaletteMetrics.answerQuoteBar, for: .minY)
        block.setWidth(
          AgentPaletteMetrics.answerRuleSpacing - AgentPaletteMetrics.answerParagraphSpacing,
          type: .absoluteValueType, for: .margin, edge: .minY)
        style.textBlocks = [block]
        style.paragraphSpacing = AgentPaletteMetrics.answerRuleSpacingAfter
      case .tableCell:
        style.paragraphSpacing = 0
      case let .listItem(ordinal, depth):
        let step = CGFloat(depth) * AgentPaletteMetrics.answerListNestIndent
        let marker = AgentPaletteMetrics.answerListMarkerIndent + step
        let head = AgentPaletteMetrics.answerListHeadIndent + step
        style.headIndent = head
        if ordinal == nil {
          style.firstLineHeadIndent = marker
          style.tabStops = [NSTextTab(textAlignment: .left, location: head)]
        } else {
          style.firstLineHeadIndent = step
          style.tabStops = [
            NSTextTab(textAlignment: .right, location: head - AgentPaletteMetrics.answerListNumberGap),
            NSTextTab(textAlignment: .left, location: head),
          ]
        }
        style.defaultTabInterval = head
        style.paragraphSpacing = AgentPaletteMetrics.answerListItemSpacing
      case .quote:
        let block = PaletteEdgeTextBlock()
        block.setValue(100, type: .percentageValueType, for: .width)
        let bar = AgentPaletteMetrics.answerQuoteBarWidth
        block.setWidth(bar, type: .absoluteValueType, for: .border, edge: .minX)
        block.setBorderColor(AgentPaletteMetrics.answerQuoteBar, for: .minX)
        block.setWidth(
          AgentPaletteMetrics.answerQuoteIndent - bar, type: .absoluteValueType, for: .padding, edge: .minX)
        block.setWidth(
          AgentPaletteMetrics.answerQuoteVerticalPadding, type: .absoluteValueType, for: .padding, edge: .minY)
        block.setWidth(
          AgentPaletteMetrics.answerQuoteVerticalPadding, type: .absoluteValueType, for: .padding, edge: .maxY)
        style.textBlocks = [block]
        style.paragraphSpacing = AgentPaletteMetrics.answerParagraphSpacing
      case .code:
        style.lineBreakMode = .byCharWrapping
        style.paragraphSpacing = AgentPaletteMetrics.answerParagraphSpacing
      case .paragraph:
        style.paragraphSpacing = AgentPaletteMetrics.answerParagraphSpacing
      }
      return style
    }
  }
}

extension NSAttributedString.Key {
  static let paletteInlineCode = NSAttributedString.Key("boltty.answer.inlineCode")
}

final class PaletteBubbleField: NSTextField {
  var extraMenuItems: (() -> [NSMenuItem])?

  override func menu(for event: NSEvent) -> NSMenu? {
    let menu = super.menu(for: event) ?? NSMenu()
    let extra = extraMenuItems?() ?? []
    guard !extra.isEmpty else { return menu }
    if menu.numberOfItems > 0 { menu.addItem(.separator()) }
    extra.forEach(menu.addItem)
    return menu
  }
}

@MainActor
protocol AnswerSelectionHost: AnyObject {
  func answerSelectionEnded(in text: PaletteAnswerTextView)
}

final class PaletteAnswerTextView: NSTextView {
  private var heightConstraint: NSLayoutConstraint!

  override func mouseDown(with event: NSEvent) {
    super.mouseDown(with: event)
    var view = superview
    while let current = view, !(current is AnswerSelectionHost) { view = current.superview }
    (view as? AnswerSelectionHost)?.answerSelectionEnded(in: self)
  }

  // NSTextView sets the I-beam on every move inside its frame, even under a view that covers it.
  override func mouseMoved(with event: NSEvent) {
    if isCovered(at: event) { return NSCursor.arrow.set() }
    super.mouseMoved(with: event)
  }

  override func cursorUpdate(with event: NSEvent) {
    if isCovered(at: event) { return NSCursor.arrow.set() }
    super.cursorUpdate(with: event)
  }

  private func isCovered(at event: NSEvent) -> Bool {
    guard let content = window?.contentView, event.window === window else { return false }
    let hit = content.hitTest(content.convert(event.locationInWindow, from: nil))
    return hit.map { !$0.isDescendant(of: self) } ?? false
  }

  init() {
    let storage = NSTextStorage()
    let layout = PaletteAnswerLayoutManager()
    storage.addLayoutManager(layout)
    layout.allowsNonContiguousLayout = false
    let container = NSTextContainer(size: NSSize(width: 1, height: CGFloat.greatestFiniteMagnitude))
    container.lineFragmentPadding = 0
    container.widthTracksTextView = true
    layout.addTextContainer(container)
    super.init(frame: .zero, textContainer: container)
    translatesAutoresizingMaskIntoConstraints = false
    isEditable = false
    isSelectable = true
    isRichText = true
    drawsBackground = false
    textContainerInset = .zero
    isVerticallyResizable = false
    isHorizontallyResizable = false
    linkTextAttributes = [.cursor: NSCursor.pointingHand]
    heightConstraint = heightAnchor.constraint(equalToConstant: 0)
    heightConstraint.isActive = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
    super.init(frame: frameRect, textContainer: container)
  }

  var attributedStringValue: NSAttributedString {
    get { textStorage.map { NSAttributedString(attributedString: $0) } ?? NSAttributedString() }
    set {
      shown = newValue is NSMutableAttributedString
        ? NSAttributedString(attributedString: newValue) : newValue
      guard let textStorage, !textStorage.isEqual(to: newValue) else { return }
      textStorage.setAttributedString(newValue)
      arrival.refresh()
      needsDisplay = true
    }
  }
  private var shown: NSAttributedString?
  private(set) lazy var arrival = WordArrival(text: self)

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil { arrival.stop() } else { arrival.resume() }
  }

  private var isResizing = false

  override func setFrameSize(_ newSize: NSSize) {
    isResizing = true
    defer { isResizing = false }
    super.setFrameSize(newSize)
  }

  override func scrollToVisible(_ rect: NSRect) -> Bool {
    isResizing ? false : super.scrollToVisible(rect)
  }

  var stringValue: String { string }

  override func clicked(onLink link: Any, at charIndex: Int) {
    guard let file = Self.file(ofLink: link) else {
      guard Self.opensOnClick(link) else { return }
      return super.clicked(onLink: link, at: charIndex)
    }
    var isFolder: ObjCBool = false
    if FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder), isFolder.boolValue {
      NSWorkspace.shared.activateFileViewerSelecting([file])
    } else {
      FileQuickLookStore.shared.show(url: file, from: self, grows: false)
    }
  }

  // An agent's link must not mount a share or drive another app from one click.
  static let schemesOpenedOnClick: Set<String> = ["http", "https", "mailto"]

  static func opensOnClick(_ link: Any) -> Bool {
    guard let url = link as? URL ?? (link as? String).flatMap(URL.init(string:)),
          let scheme = url.scheme?.lowercased() else { return false }
    return schemesOpenedOnClick.contains(scheme)
  }

  static func file(ofLink link: Any) -> URL? {
    guard let url = link as? URL ?? (link as? String).flatMap(URL.init(string:)),
          url.isFileURL || (url.scheme == nil && url.path.hasPrefix("/")) else { return nil }
    let path = url.path
    if !FileManager.default.fileExists(atPath: path),
       let line = path.range(of: #"(:\d+)+$"#, options: .regularExpression) {
      return URL(fileURLWithPath: String(path[..<line.lowerBound]))
    }
    return URL(fileURLWithPath: path)
  }

  private func file(at point: NSPoint) -> URL? {
    guard let layoutManager, let textContainer, let textStorage, textStorage.length > 0 else { return nil }
    let inside = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
    var fraction: CGFloat = 0
    let glyph = layoutManager.glyphIndex(for: inside, in: textContainer, fractionOfDistanceThroughGlyph: &fraction)
    guard layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
      .contains(inside) else { return nil }
    let index = layoutManager.characterIndexForGlyph(at: glyph)
    guard index < textStorage.length, let link = textStorage.attribute(.link, at: index, effectiveRange: nil)
    else { return nil }
    return Self.file(ofLink: link)
  }

  var extraMenuItems: (() -> [NSMenuItem])?

  override func menu(for event: NSEvent) -> NSMenu? {
    if let file = file(at: convert(event.locationInWindow, from: nil)) {
      return FileActions.menu(for: file) { [weak self] in
        FileQuickLookStore.shared.show(url: file, from: self, grows: false)
      }
    }
    let menu = super.menu(for: event) ?? NSMenu()
    let extra = extraMenuItems?() ?? []
    guard !extra.isEmpty else { return menu }
    if menu.numberOfItems > 0 { menu.addItem(.separator()) }
    extra.forEach(menu.addItem)
    return menu
  }

  func place(at origin: NSPoint, width: CGFloat) {
    heightConstraint.isActive = false
    translatesAutoresizingMaskIntoConstraints = true
    frame = NSRect(
      origin: origin,
      size: NSSize(width: width, height: PaletteAnswerText.height(of: shown ?? attributedStringValue, width: width)))
  }

  func fit(width: CGFloat) {
    let height = PaletteAnswerText.height(of: shown ?? attributedStringValue, width: width)
    if abs(heightConstraint.constant - height) > 0.5 { heightConstraint.constant = height }
  }
}

final class PaletteEdgeTextBlock: NSTextBlock {
  override func drawBackground(
    withFrame frameRect: NSRect, in controlView: NSView?,
    characterRange charRange: NSRange, layoutManager: NSLayoutManager
  ) {
    PaletteEdgeTextBlock.fillBorders(of: self, in: frameRect)
  }

  static func fillBorders(of block: NSTextBlock, in frame: NSRect) {
    if let ground = block.backgroundColor {
      ground.setFill()
      frame.fill()
    }
    let box = NSRect(
      x: frame.minX + block.width(for: .margin, edge: .minX),
      y: frame.minY + block.width(for: .margin, edge: .minY),
      width: frame.width - block.width(for: .margin, edge: .minX) - block.width(for: .margin, edge: .maxX),
      height: frame.height - block.width(for: .margin, edge: .minY) - block.width(for: .margin, edge: .maxY))
    for edge in [NSRectEdge.minX, .minY, .maxX, .maxY] {
      let width = block.width(for: .border, edge: edge)
      guard width > 0, let color = block.borderColor(for: edge) else { continue }
      let strip: NSRect = switch edge {
      case .minX: NSRect(x: box.minX, y: box.minY, width: width, height: box.height)
      case .maxX: NSRect(x: box.maxX - width, y: box.minY, width: width, height: box.height)
      case .minY: NSRect(x: box.minX, y: box.minY, width: box.width, height: width)
      default: NSRect(x: box.minX, y: box.maxY - width, width: box.width, height: width)
      }
      color.setFill()
      strip.fill(using: .sourceOver)
    }
  }
}

final class PaletteEdgeTableBlock: NSTextTableBlock {
  override func drawBackground(
    withFrame frameRect: NSRect, in controlView: NSView?,
    characterRange charRange: NSRange, layoutManager: NSLayoutManager
  ) {
    PaletteEdgeTextBlock.fillBorders(of: self, in: frameRect)
  }
}

final class PaletteAnswerLayoutManager: NSLayoutManager {
  override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
    super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
    guard let storage = textStorage, let container = textContainers.first else { return }
    let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
    let inset = AgentPaletteMetrics.answerInlineCodeInset
    storage.enumerateAttribute(.paletteInlineCode, in: characters) { value, range, _ in
      guard let room = value as? CGFloat, let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
      else { return }
      let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, lineGlyphs, _ in
        let piece = NSIntersectionRange(lineGlyphs, glyphs)
        guard piece.length > 0 else { return }
        let box = self.boundingRect(forGlyphRange: piece, in: container)
        let baseline = fragment.minY + self.location(forGlyphAt: piece.location).y
        let trailing = NSMaxRange(piece) == NSMaxRange(glyphs) ? room : 0
        let well = NSRect(
          x: box.minX - inset + origin.x,
          y: baseline - font.ascender - 1 + origin.y,
          width: box.width - trailing + inset * 2,
          height: font.ascender - font.descender + 2)
        AgentPaletteMetrics.answerInlineCodeFill.setFill()
        let radius = AgentPaletteMetrics.answerInlineCodeCornerRadius
        NSBezierPath(roundedRect: well, xRadius: radius, yRadius: radius).fill()
      }
    }
  }
}

extension PaletteAnswerTextView: KeyStopping {
  var keyStops: [KeyStop] {
    guard let textStorage else { return [] }
    var stops: [KeyStop] = []
    textStorage.enumerateAttribute(.link, in: NSRange(location: 0, length: textStorage.length)) { link, range, _ in
      guard let link, Self.file(ofLink: link) != nil || Self.opensOnClick(link) else { return }
      stops.append(KeyStop(
        self, label: (textStorage.string as NSString).substring(with: range),
        area: { [weak self] in self?.firstLine(of: range) ?? .zero },
        menu: { [weak self] in self?.linkMenu(link) },
        press: { [weak self] in self?.clicked(onLink: link, at: range.location) }))
    }
    return stops
  }

  private func linkMenu(_ link: Any) -> NSMenu? {
    if let file = Self.file(ofLink: link) {
      return FileActions.menu(for: file) { [weak self] in FileQuickLookStore.shared.show(url: file, from: self, grows: false) }
    }
    guard let address = (link as? URL)?.absoluteString ?? link as? String else { return nil }
    let menu = NSMenu()
    menu.addItem(WorkingDirectoryMenuItem(title: PaletteChatMessageView.copyLinkTitle) {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(address, forType: .string)
    })
    return menu
  }

  private func firstLine(of range: NSRange) -> NSRect? {
    guard let layoutManager, let textContainer else { return nil }
    let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
    var line: NSRect?
    layoutManager.enumerateEnclosingRects(
      forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: textContainer
    ) { rect, stop in
      line = rect
      stop.pointee = true
    }
    guard let line else { return nil }
    let height = min(line.height, AgentPaletteMetrics.answerLinkMarkHeight)
    return NSRect(
      x: line.minX + textContainerOrigin.x, y: line.midY - height / 2 + textContainerOrigin.y,
      width: line.width, height: height)
  }
}

final class PaletteCodeBlockView: NSView {
  let text = PaletteAnswerTextView()
  private let copyButton = PaletteIconButton()
  private let languageLabel = NSTextField(labelWithString: "")
  private(set) var block = CodeBlock(language: "", text: "")
  var code: String { block.text }
  private var heightConstraint: NSLayoutConstraint!
  private var textTop: NSLayoutConstraint!
  private var isHovered = false
  private lazy var copying = CopyConfirmation { [weak self] copied in self?.applyCopyGlyph(copied ? .check : .copy) }
  var isCopyVisibleForTesting: Bool { !copyButton.isHidden }

  init() {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.paint(AgentPaletteMetrics.answerCodeBlockFill)
    addSubview(text)
    languageLabel.translatesAutoresizingMaskIntoConstraints = false
    languageLabel.font = roundedAppFont(size: AgentPaletteMetrics.answerCodeLanguageFontSize)
    languageLabel.textColor = PaletteInk.secondary
    languageLabel.isSelectable = false
    languageLabel.isHidden = true
    addSubview(languageLabel)
    copyButton.translatesAutoresizingMaskIntoConstraints = false
    copyButton.isBordered = false
    copyButton.title = ""
    copyButton.imagePosition = .imageOnly
    copyButton.restingTint = ComposerControlGroup.restingInk
    copyButton.hoverTint = PaletteInk.solid
    copyButton.hoverBackground = .clear
    copyButton.target = self
    copyButton.action = #selector(copyCode)
    copyButton.toolTip = String(localized: "Copy")
    copyButton.setAccessibilityLabel(String(localized: "Copy code"))
    copyButton.isHidden = true
    applyCopyGlyph(.copy)
    addSubview(copyButton)
    heightConstraint = heightAnchor.constraint(equalToConstant: 0)
    textTop = text.topAnchor.constraint(equalTo: topAnchor, constant: AgentPaletteMetrics.answerCodeBlockVerticalPadding)
    NSLayoutConstraint.activate([
      heightConstraint,
      textTop,
      text.leadingAnchor.constraint(
        equalTo: leadingAnchor, constant: AgentPaletteMetrics.answerCodeBlockLeadingPadding),
      text.trailingAnchor.constraint(
        equalTo: trailingAnchor, constant: -AgentPaletteMetrics.answerCodeBlockTrailingPadding),
      copyButton.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewCopyButtonSize),
      copyButton.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewCopyButtonSize),
      copyButton.topAnchor.constraint(equalTo: topAnchor, constant: AgentPaletteMetrics.answerCodeBlockCopyInset),
      copyButton.trailingAnchor.constraint(
        equalTo: trailingAnchor, constant: -AgentPaletteMetrics.answerCodeBlockCopyInset),
      languageLabel.leadingAnchor.constraint(
        equalTo: leadingAnchor, constant: AgentPaletteMetrics.answerCodeBlockLeadingPadding),
      languageLabel.centerYAnchor.constraint(equalTo: copyButton.centerYAnchor),
    ])
    addTrackingArea(NSTrackingArea(
      rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(_ value: CodeBlock) {
    guard value != block || text.string.isEmpty else { return }
    block = value
    text.attributedStringValue = Self.attributed(value)
    languageLabel.stringValue = value.language
    languageLabel.isHidden = value.language.isEmpty
    textTop.constant = Self.textTop(for: value)
    syncCopyButton()
  }

  func fit(width: CGFloat) {
    text.fit(width: Self.textWidth(in: width))
    let height = Self.height(for: block, width: width)
    if abs(heightConstraint.constant - height) > 0.5 { heightConstraint.constant = height }
  }

  override func layout() {
    super.layout()
    layer?.applyPaletteCorner(radius: AgentPaletteMetrics.answerCodeBlockCornerRadius)
  }

  override func mouseEntered(with event: NSEvent) { isHovered = true; syncCopyButton() }
  override func mouseExited(with event: NSEvent) { isHovered = false; syncCopyButton() }

  private func syncCopyButton() {
    copyButton.isHidden = code.isEmpty || (block.language.isEmpty && !isHovered)
  }

  @objc private func copyCode() {
    copying.copy(code)
  }

  private func applyCopyGlyph(_ icon: BolttyIcon) {
    MotionPreferences.crossfade(copyButton)
    let glyph = icon.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewFileGlyphPointSize), description: String(localized: "Copy code"))
    if icon == .check { copyButton.springImage(glyph) } else { copyButton.image = glyph }
  }

  private static func textTop(for block: CodeBlock) -> CGFloat {
    AgentPaletteMetrics.answerCodeBlockVerticalPadding
      + (block.language.isEmpty ? 0 : AgentPaletteMetrics.answerCodeBlockHeaderHeight)
  }

  static func attributed(_ block: CodeBlock) -> NSAttributedString {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byWordWrapping
    style.minimumLineHeight = AgentPaletteMetrics.answerCodeBlockLineHeight
    style.maximumLineHeight = AgentPaletteMetrics.answerCodeBlockLineHeight
    let out = NSMutableAttributedString(string: block.text, attributes: [
      .font: NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.answerCodeFontSize, weight: .regular),
      .foregroundColor: PaletteInk.primary,
      .paragraphStyle: style,
    ])
    for (range, ink) in CodeHighlighting.spans(in: block) {
      out.addAttribute(.foregroundColor, value: ink.color, range: range)
    }
    return out
  }

  private static func textWidth(in width: CGFloat) -> CGFloat {
    max(1, width - AgentPaletteMetrics.answerCodeBlockLeadingPadding
      - AgentPaletteMetrics.answerCodeBlockTrailingPadding)
  }

  @MainActor static func height(for block: CodeBlock, width: CGFloat) -> CGFloat {
    let text = max(
      AgentPaletteMetrics.answerCodeBlockLineHeight,
      PaletteAnswerText.height(of: attributed(block), width: textWidth(in: width)))
    return text + textTop(for: block) + AgentPaletteMetrics.answerCodeBlockVerticalPadding
  }
}

enum CodeHighlighting {
  enum Ink {
    case comment, string, number, type, keyword, function, added, removed, warning, path

    var color: NSColor {
      switch self {
      case .comment: PaletteInk.secondary
      case .keyword: AgentPaletteMetrics.answerCodeKeywordInk
      case .function: AgentPaletteMetrics.answerCodeFunctionInk
      case .warning: AgentPaletteMetrics.waitingAccent
      case .string: AgentPaletteMetrics.answerCodeStringInk
      case .number: AgentPaletteMetrics.answerCodeNumberInk
      case .type: AgentPaletteMetrics.answerCodeTypeInk
      case .added: AgentPaletteMetrics.previewDiffAddedInk
      case .removed: AgentPaletteMetrics.previewDiffRemovedInk
      case .path: PaletteInk.tertiary
      }
    }
  }

  private struct Grammar {
    var lineComment: [String] = []
    var blockComments = false
    var quotes: Set<unichar> = [34, 39]
    var types = false
    var keywords: Set<String> = []
  }

  private static let slashKeywords: Set<String> = [
    "func", "function", "fn", "def", "let", "var", "const", "val", "if", "else", "guard", "switch", "case",
    "default", "for", "while", "repeat", "do", "in", "of", "return", "break", "continue", "throw", "throws",
    "try", "catch", "finally", "await", "async", "import", "export", "from", "package", "class", "struct",
    "enum", "protocol", "interface", "extension", "impl", "trait", "type", "typealias", "public", "private",
    "fileprivate", "internal", "protected", "static", "final", "override", "mut", "pub", "use", "mod",
    "new", "this", "self", "Self", "super", "true", "false", "nil", "null", "undefined", "void", "where",
    "match", "go", "defer", "chan", "select", "yield", "extends", "implements", "init", "deinit", "some",
    "any", "is", "as", "instanceof", "typeof", "delete", "with", "inout", "lazy", "weak", "unowned",
  ]
  private static let scriptKeywords: Set<String> = [
    "def", "class", "if", "elif", "else", "for", "while", "in", "not", "and", "or", "is", "return", "import",
    "from", "as", "with", "try", "except", "finally", "raise", "lambda", "yield", "pass", "break", "continue",
    "True", "False", "None", "async", "await", "global", "end", "do", "then", "unless", "module", "require",
    "self", "nil", "true", "false",
  ]
  private static let shellKeywords: Set<String> = [
    "if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done", "case", "esac", "in",
    "function", "return", "export", "local", "readonly", "set", "unset", "source", "echo", "cd", "exit",
    "sudo", "true", "false",
  ]
  private static let queryKeywords: Set<String> = [
    "select", "from", "where", "join", "left", "right", "inner", "outer", "on", "group", "by", "order",
    "having", "insert", "into", "values", "update", "delete", "create", "table", "drop", "alter", "and",
    "or", "not", "null", "as", "limit", "distinct", "union", "local", "function", "end", "then", "if",
    "else", "return", "let", "in", "where", "do",
  ]

  private static let hashLanguages: Set<String> = [
    "sh", "bash", "zsh", "shell", "console", "fish", "python", "py", "ruby", "rb", "yaml", "yml",
    "toml", "make", "makefile", "dockerfile", "r", "perl", "pl", "nix", "elixir", "ex", "exs",
    "powershell", "ps1", "conf", "ini", "cmake", "gitignore",
  ]
  private static let dashLanguages: Set<String> = ["sql", "lua", "haskell", "hs", "elm"]
  private static let slashLanguages: Set<String> = [
    "swift", "js", "javascript", "jsx", "mjs", "ts", "typescript", "tsx", "go", "rust", "rs", "java",
    "kotlin", "kt", "c", "h", "cpp", "c++", "cc", "hpp", "objc", "objective-c", "m", "mm", "cs",
    "csharp", "scala", "dart", "php", "json5", "jsonc", "groovy", "gradle", "zig", "css", "scss",
    "less", "proto", "glsl", "metal", "hlsl", "sol",
  ]
  private static let plainLanguages: Set<String> = ["json", "html", "xml", "svg", "plist"]

  private static func grammar(for language: String) -> Grammar? {
    if slashLanguages.contains(language) {
      var grammar = Grammar(lineComment: ["//"], blockComments: true, types: true, keywords: slashKeywords)
      if ["js", "javascript", "jsx", "mjs", "ts", "typescript", "tsx", "go"].contains(language) {
        grammar.quotes.insert(96)
      }
      if ["rust", "rs"].contains(language) { grammar.quotes.remove(39) }
      return grammar
    }
    if hashLanguages.contains(language) {
      var grammar = Grammar(lineComment: ["#"])
      grammar.types = ["python", "py", "ruby", "rb"].contains(language)
      let isShell = ["sh", "bash", "zsh", "shell", "console", "fish"].contains(language)
      if isShell { grammar.quotes.insert(96) }
      grammar.keywords = isShell ? shellKeywords : ["yaml", "yml", "toml", "ini", "conf", "gitignore"].contains(language) ? [] : scriptKeywords
      return grammar
    }
    if dashLanguages.contains(language) { return Grammar(lineComment: ["--"], keywords: queryKeywords) }
    if plainLanguages.contains(language) { return Grammar() }
    return nil
  }

  static func spans(in block: CodeBlock) -> [(NSRange, Ink)] {
    let text = block.text as NSString
    if ["diff", "patch"].contains(block.language) { return diffSpans(in: text) }
    if ["", "text", "txt", "log", "output", "plaintext"].contains(block.language) { return outputSpans(in: text) }
    guard let grammar = grammar(for: block.language) else { return [] }
    let length = text.length
    var spans: [(NSRange, Ink)] = []
    var index = 0
    func isWord(_ character: unichar) -> Bool {
      guard let scalar = Unicode.Scalar(character) else { return false }
      return CharacterSet.alphanumerics.contains(scalar) || character == 95
    }
    func starts(_ token: String, at position: Int) -> Bool {
      let count = (token as NSString).length
      return position + count <= length && text.substring(with: NSRange(location: position, length: count)) == token
    }
    func lineEnd(from position: Int) -> Int {
      let found = text.range(of: "\n", range: NSRange(location: position, length: length - position))
      return found.location == NSNotFound ? length : found.location
    }
    while index < length {
      let character = text.character(at: index)
      if let comment = grammar.lineComment.first(where: { starts($0, at: index) }),
         comment != "#" || index == 0 || !isWord(text.character(at: index - 1)) && text.character(at: index - 1) != 36 {
        let end = lineEnd(from: index)
        spans.append((NSRange(location: index, length: end - index), .comment))
        index = end
        continue
      }
      if grammar.blockComments, starts("/*", at: index) {
        let found = text.range(of: "*/", range: NSRange(location: index + 2, length: length - index - 2))
        let end = found.location == NSNotFound ? length : NSMaxRange(found)
        spans.append((NSRange(location: index, length: end - index), .comment))
        index = end
        continue
      }
      if grammar.quotes.contains(character) {
        var end = index + 1
        while end < length {
          let next = text.character(at: end)
          if next == 92 { end += 2; continue }
          if next == character { end += 1; break }
          if next == 10, character != 96 { break }
          end += 1
        }
        end = min(end, length)
        spans.append((NSRange(location: index, length: end - index), .string))
        index = end
        continue
      }
      let follows = index > 0 && isWord(text.character(at: index - 1))
      if !follows, let scalar = Unicode.Scalar(character), CharacterSet.decimalDigits.contains(scalar) {
        var end = index + 1
        while end < length, isWord(text.character(at: end)) || text.character(at: end) == 46 { end += 1 }
        spans.append((NSRange(location: index, length: end - index), .number))
        index = end
        continue
      }
      if !follows, isWord(character) {
        var end = index + 1
        while end < length, isWord(text.character(at: end)) { end += 1 }
        let word = text.substring(with: NSRange(location: index, length: end - index))
        let keyword = grammar.keywords.contains(word)
          || grammar.keywords.contains(word.lowercased()) && dashLanguages.contains(block.language)
        if keyword {
          spans.append((NSRange(location: index, length: end - index), .keyword))
        } else if grammar.types, let scalar = Unicode.Scalar(character), CharacterSet.uppercaseLetters.contains(scalar) {
          spans.append((NSRange(location: index, length: end - index), .type))
        } else if !grammar.keywords.isEmpty, end < length, text.character(at: end) == 40 {
          spans.append((NSRange(location: index, length: end - index), .function))
        }
        index = end
        continue
      }
      index += 1
    }
    return spans
  }

  private static let failureWords: Set<String> = [
    "error", "errors", "fail", "failed", "failure", "fatal", "panic", "exception", "traceback", "✗", "✘",
  ]
  private static let warningWords: Set<String> = ["warning", "warn", "warnings", "deprecated"]
  private static let passWords: Set<String> = [
    "pass", "passed", "ok", "success", "succeeded", "done", "✓", "✔",
  ]

  static func outputSpans(in text: NSString) -> [(NSRange, Ink)] {
    var spans: [(NSRange, Ink)] = []
    text.enumerateSubstrings(
      in: NSRange(location: 0, length: text.length), options: [.byLines, .substringNotRequired]
    ) { _, range, _, _ in
      guard range.length > 0 else { return }
      let line = text.substring(with: range)
      let counted = line.lowercased().replacingOccurrences(
        of: #"\b(0|no) (errors?|failures?|failed|warnings?)\b"#, with: "", options: .regularExpression)
      let words = counted.split { !$0.isLetter && $0 != "✗" && $0 != "✘" && $0 != "✓" && $0 != "✔" }.map(String.init)
      if words.contains(where: failureWords.contains) {
        spans.append((range, .removed))
      } else if words.contains(where: warningWords.contains) {
        spans.append((range, .warning))
      } else if let first = words.first, passWords.contains(first) || words.contains("passed") || words.contains("succeeded") {
        let start = (line as NSString).range(of: first, options: .caseInsensitive)
        let mark = words.contains("passed") || words.contains("succeeded") ? range
          : NSRange(location: range.location + start.location, length: start.length)
        spans.append((mark, .added))
      } else if let length = pathPrefixLength(in: line) {
        spans.append((NSRange(location: range.location, length: length), .path))
      }
    }
    return spans
  }

  private static func pathPrefixLength(in line: String) -> Int? {
    let text = line as NSString
    let limit = min(text.length, 160)
    var index = 0
    while index < limit {
      let separator = text.character(at: index)
      if separator == 58 || separator == 45 {
        var digits = index + 1
        while digits < text.length, isDigit(text.character(at: digits)) { digits += 1 }
        if digits > index + 1, digits < text.length, text.character(at: digits) == 58 || text.character(at: digits) == 45 {
          let path = text.substring(to: index)
          if Self.looksLikePath(path) {
            var end = digits + 1
            if separator == 58 {
              var column = end
              while column < text.length, isDigit(text.character(at: column)) { column += 1 }
              if column > end, column < text.length, text.character(at: column) == 58 { end = column + 1 }
            }
            return end
          }
        }
      }
      index += 1
    }
    return nil
  }

  private static func looksLikePath(_ path: String) -> Bool {
    guard !path.isEmpty, !path.contains(where: \.isWhitespace) else { return false }
    if path.contains("/") { return true }
    let ext = (path as NSString).pathExtension
    return !ext.isEmpty && ext.count <= 8 && ext.contains(where: \.isLetter)
  }

  private static func isDigit(_ character: unichar) -> Bool {
    character >= 48 && character <= 57
  }

  private static func diffSpans(in text: NSString) -> [(NSRange, Ink)] {
    var spans: [(NSRange, Ink)] = []
    text.enumerateSubstrings(
      in: NSRange(location: 0, length: text.length), options: [.byLines, .substringNotRequired]
    ) { _, range, _, _ in
      guard range.length > 0 else { return }
      let line = text.substring(with: range)
      if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("@@") {
        spans.append((range, .comment))
      } else if line.hasPrefix("+") {
        spans.append((range, .added))
      } else if line.hasPrefix("-") {
        spans.append((range, .removed))
      }
    }
    return spans
  }
}

enum GitHubLink {
  static func short(_ url: URL) -> String? {
    guard let host = url.host?.lowercased(), host == "github.com" || host == "www.github.com" else { return nil }
    let parts = url.pathComponents.filter { $0 != "/" }
    guard parts.count >= 4 else { return nil }
    let repo = parts[1]
    switch parts[2] {
    case "pull", "issues":
      guard Int(parts[3]) != nil else { return nil }
      return "\(repo)#\(parts[3])"
    case "commit":
      let sha = parts[3]
      guard sha.count >= 7, sha.allSatisfy(\.isHexDigit) else { return nil }
      return "\(repo)@\(sha.prefix(7))"
    default:
      return nil
    }
  }
}

extension PaletteCodeBlockView: KeyStopping {
  var looksInside: Bool { false }

  var keyStops: [KeyStop] {
    guard !code.isEmpty else { return [] }
    return [KeyStop(button: copyButton) { [weak self] lit in
      self?.isHovered = lit
      self?.syncCopyButton()
    }]
  }
}
