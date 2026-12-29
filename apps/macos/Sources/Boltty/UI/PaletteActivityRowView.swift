import AppKit
import ImageIO

final class PaletteActivityRowView: NSView {
  typealias M = AgentPaletteMetrics

  var onToggle: ((String) -> Void)?
  var onAsk: ((String) -> Void)? {
    didSet { card?.onAsk = onAsk }
  }

  private(set) var activity: AgentActivity
  private(set) var isExpanded: Bool
  private var showsAll = false

  private let line = PaletteWorkLine()
  private var card: PaletteStepCardView?
  private var prose: PaletteAnswerTextView?
  private var picture: PaletteStepPictureView?
  private var plan: NSStackView?
  private var rowHeight: NSLayoutConstraint!

  var headlineForTesting: String { line.content.words }
  var detailForTesting: String { card?.textForTesting ?? prose?.string ?? "" }
  var isDetailVisibleForTesting: Bool { card != nil || prose != nil }
  var hasDisclosureForTesting: Bool { line.content.opens }
  var stepTextsForTesting: [String] {
    plan?.arrangedSubviews.compactMap { ($0.subviews.first { $0 is NSTextField } as? NSTextField)?.stringValue } ?? []
  }
  func pressForTesting() { didPress() }

  override var isFlipped: Bool { true }

  init(activity: AgentActivity, toggled: Set<String>) {
    self.activity = activity
    isExpanded = Self.isOpen(activity, in: toggled)
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    line.onPress = { [weak self] in self?.didPress() }
    addSubview(line)
    rowHeight = heightAnchor.constraint(equalToConstant: M.workLineHeight)
    rowHeight.isActive = true
    setAccessibilityElement(false)
    apply(activity, in: toggled)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private func didPress() {
    guard Self.opens(activity) else { return }
    onToggle?(activity.id)
  }

  static func moreKey(of id: String) -> String { id + "#lines" }

  static func opensByItself(_ activity: AgentActivity) -> Bool {
    activity.plan == nil && picture(of: activity) != nil
  }

  static func isOpen(_ activity: AgentActivity, in toggled: Set<String>) -> Bool {
    opensByItself(activity) != toggled.contains(activity.id)
  }

  static func showsAll(_ activity: AgentActivity, in toggled: Set<String>) -> Bool {
    toggled.contains(moreKey(of: activity.id))
  }

  static func opens(_ activity: AgentActivity) -> Bool {
    if let plan = activity.plan, !plan.isEmpty { return activity.state == .completed }
    if activity.isThought { return !(activity.detail ?? "").isEmpty }
    return StepCardContent.content(for: activity) != nil || picture(of: activity) != nil
  }

  static func fact(of activity: AgentActivity) -> NSAttributedString {
    if ChatDeck.showsDiff(activity), let diff = activity.diff {
      return PaletteChangeSummaryView.counts(added: diff.added, removed: diff.removed)
    }
    if let exit = activity.exitCode, exit != 0 {
      return quietFact(String(localized: "Exit \(exit)"), ink: M.previewDiffRemovedInk)
    }
    switch activity.state {
    case .failed: return quietFact(String(localized: "Failed"), ink: M.previewDiffRemovedInk)
    case .interrupted: return quietFact(String(localized: "Stopped"))
    case .completed where !activity.subagentDiffs.isEmpty:
      return PaletteChangeSummaryView.counts(
        added: activity.subagentDiffs.reduce(0) { $0 + $1.added },
        removed: activity.subagentDiffs.reduce(0) { $0 + $1.removed })
    case .completed:
      return ChatDeck.seconds(of: activity).map { quietFact(PaletteTurnWork.duration($0)) } ?? NSAttributedString()
    case .pending, .running: return NSAttributedString()
    }
  }

  static func quietFact(_ words: String, ink: NSColor = PaletteInk.tertiary) -> NSAttributedString {
    NSAttributedString(string: words, attributes: [
      .font: appFont(size: M.stepCardFontSize).withMonospacedDigits, .foregroundColor: ink,
    ])
  }

  static func showsSteps(_ activity: AgentActivity, isExpanded: Bool) -> Bool {
    guard let plan = activity.plan, !plan.isEmpty else { return false }
    return isExpanded || activity.state != .completed
  }

  func apply(_ value: AgentActivity, in toggled: Set<String>) {
    let wasOpen = isExpanded && !line.content.words.isEmpty
    let expanded = Self.isOpen(value, in: toggled)
    activity = value
    isExpanded = expanded
    showsAll = Self.showsAll(value, in: toggled)
    let opens = Self.opens(value)
    let isOpen = opens && expanded || Self.showsSteps(value, isExpanded: expanded)
    line.show(PaletteWorkLine.Content(
      icon: Self.icon(for: value), agent: value.subagent?.agent.flatMap(AgentId.init(rawValue:)),
      iconInk: value.state == .failed ? M.failureCardAccent : PaletteInk.secondary,
      words: ChatDeck.words(of: value, isOpen: isOpen),
      fact: isOpen && ChatDeck.showsDiff(value) ? NSAttributedString() : Self.fact(of: value),
      opens: opens, isOpen: isOpen))
    var fresh: [NSView] = []
    syncCard(isOpen: isOpen, fresh: &fresh)
    syncProse(isOpen: isOpen, fresh: &fresh)
    syncPicture(isOpen: isOpen)
    syncPlan(isOpen: Self.showsSteps(value, isExpanded: expanded), fresh: &fresh)
    if !wasOpen { for view in fresh { MotionPreferences.fadeIn(view, over: Motion.quick) } }
    needsLayout = true
  }

  private func syncCard(isOpen: Bool, fresh: inout [NSView]) {
    guard isOpen, StepCardContent.content(for: activity) != nil else {
      card?.removeFromSuperview()
      card = nil
      return
    }
    let shown = card ?? {
      let made = PaletteStepCardView()
      made.onAsk = onAsk
      made.onMore = { [weak self] in
        guard let self else { return }
        self.onToggle?(Self.moreKey(of: self.activity.id))
      }
      addSubview(made)
      card = made
      fresh.append(made)
      return made
    }()
    shown.show(activity, showsAll: showsAll)
  }

  private func syncProse(isOpen: Bool, fresh: inout [NSView]) {
    guard isOpen, activity.isThought else {
      prose?.removeFromSuperview()
      prose = nil
      return
    }
    let shown = prose ?? {
      let made = PaletteAnswerTextView()
      addSubview(made)
      prose = made
      fresh.append(made)
      return made
    }()
    shown.attributedStringValue = StepWords.thought(activity)
  }

  private func syncPicture(isOpen: Bool) {
    guard isOpen, let url = Self.picture(of: activity) else {
      picture?.removeFromSuperview()
      picture = nil
      return
    }
    let shown = picture ?? {
      let made = PaletteStepPictureView()
      addSubview(made)
      picture = made
      return made
    }()
    shown.show(url)
  }

  private func syncPlan(isOpen: Bool, fresh: inout [NSView]) {
    plan?.removeFromSuperview()
    let wasShown = plan != nil
    plan = nil
    guard isOpen, let steps = activity.plan else { return }
    let list = NSStackView(views: steps.map(Self.stepRow))
    list.orientation = .vertical
    list.alignment = .leading
    list.spacing = 0
    addSubview(list)
    plan = list
    if !wasShown { fresh.append(list) }
  }

  override func layout() {
    super.layout()
    let width = bounds.width
    line.frame = NSRect(x: 0, y: 0, width: width, height: M.workLineHeight)
    var y = M.workLineHeight + M.stepCardTop
    if let card {
      let height = PaletteStepCardView.height(for: activity, showsAll: showsAll, width: width)
      card.frame = NSRect(x: 0, y: y, width: width, height: height)
      y += height + M.stepPictureGap
    }
    if let prose {
      let room = Self.proseWidth(in: width)
      prose.place(at: NSPoint(x: M.workLineIndent, y: M.workLineHeight), width: room)
    }
    if let picture, let url = picture.url {
      picture.frame = NSRect(origin: NSPoint(x: 0, y: y), size: Self.pictureSize(url, width: width))
    }
    if let plan {
      plan.frame = NSRect(
        x: M.workLineIndent, y: M.workLineHeight, width: max(0, width - M.workLineIndent),
        height: CGFloat(activity.plan?.count ?? 0) * M.workLineHeight)
    }
  }

  func setWidth(_ width: CGFloat, height: CGFloat) {
    guard abs(rowHeight.constant - height) > 0.5 else { return }
    rowHeight.constant = height
    needsLayout = true
  }

  static func icon(for activity: AgentActivity) -> BolttyIcon {
    if activity.state == .failed { return .warning }
    if activity.name == AgentCompaction.toolName { return .compact }
    if activity.isThought { return .brain }
    return DeckIcons.icon(for: AgentActivityGroup.kind(of: activity))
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
      size: M.workLineIconSide, description: step.status.rawValue)
    glyph.contentTintColor = tint
    let label = NSTextField(labelWithString: step.text)
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = appFont(size: M.workLineFontSize)
    label.textColor = tint
    label.lineBreakMode = .byTruncatingTail
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    label.toolTip = step.text
    let row = NSStackView(views: [glyph, label])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = M.workLineIconGap
    row.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      row.heightAnchor.constraint(equalToConstant: M.workLineHeight),
      glyph.widthAnchor.constraint(equalToConstant: M.workLineIconSide),
      glyph.heightAnchor.constraint(equalToConstant: M.workLineIconSide),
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

  private static func proseWidth(in width: CGFloat) -> CGFloat { max(1, width - M.workLineIndent) }

  static func height(for activity: AgentActivity, width: CGFloat, toggled: Set<String>) -> CGFloat {
    let head = M.workLineHeight
    let isExpanded = isOpen(activity, in: toggled)
    if showsSteps(activity, isExpanded: isExpanded) {
      return head + CGFloat(activity.plan?.count ?? 0) * M.workLineHeight + M.stepCardBottom
    }
    guard isExpanded, opens(activity) else { return head }
    if activity.isThought {
      return head + PaletteAnswerText.height(of: StepWords.thought(activity), width: proseWidth(in: width)) + M.stepCardBottom
    }
    let card = PaletteStepCardView.height(for: activity, showsAll: showsAll(activity, in: toggled), width: width)
    let shown = picture(of: activity).map { pictureSize($0, width: width).height } ?? 0
    return head + M.stepCardTop + card + (card > 0 && shown > 0 ? M.stepPictureGap : 0) + shown + M.stepCardBottom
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
    let fit = min(1, width / natural.width, AgentPaletteMetrics.stepPictureMaxHeight / natural.height)
    return CGSize(width: floor(natural.width * fit), height: floor(natural.height * fit))
  }
}

final class PaletteStepPictureView: NSView {
  private(set) var url: URL?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.contentsGravity = .resizeAspectFill
    layer?.paint(AgentPaletteMetrics.answerInlineCodeFill)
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
    FileThumbnails.shared.thumbnail(of: value, side: AgentPaletteMetrics.stepPictureMaxHeight * 2) {
      [weak self] image in
      guard let self, self.url == value else { return }
      self.layer?.contents = image
      MotionPreferences.fadeIn(self, over: Motion.quick)
    }
  }

  override func layout() {
    super.layout()
    layer?.applyPaletteCorner(radius: AgentPaletteMetrics.stepPictureCornerRadius)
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

extension PaletteStepPictureView: KeyStopping {
  var keyStops: [KeyStop] {
    [KeyStop(self, menu: { [weak self] in
      guard let self, let url = self.url else { return nil }
      return FileActions.menu(for: url) { _ = self.accessibilityPerformPress() }
    })]
  }
}

final class PaletteActivityGroupView: NSView {
  typealias M = AgentPaletteMetrics

  var onToggle: ((String) -> Void)?
  var onAsk: ((String) -> Void)? {
    didSet { for row in rows { row.onAsk = onAsk } }
  }

  private(set) var activities: [AgentActivity]
  private(set) var isExpanded = false
  private(set) var rows: [PaletteActivityRowView] = []
  private var expanded: Set<String> = []
  private var live: PaletteWorkLine.Content?

  static let liveID = "live"

  private let line = PaletteWorkLine()
  private let thread = NSView()
  private var rowHeight: NSLayoutConstraint!

  var faceSlot: FaceSlot { line.faceSlot }
  private static func indent(under head: PaletteWorkLine.Content?) -> CGFloat {
    head?.wearsFace == true ? M.workLineFaceIndent : M.workLineIndent
  }

  var groupID: String { live == nil ? AgentActivityGroup.id(of: activities) : Self.liveID }
  var headlineForTesting: String { AgentActivityGroup.summary(of: activities) }
  var isOpenForTesting: Bool { isExpanded }
  func pressForTesting() { didPress() }

  override var isFlipped: Bool { true }

  init(activities: [AgentActivity], expanded: Set<String>) {
    self.activities = activities
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    thread.wantsLayer = true
    thread.layer?.paint(M.workThreadFill)
    line.onPress = { [weak self] in self?.didPress() }
    addSubview(thread)
    addSubview(line)
    rowHeight = heightAnchor.constraint(equalToConstant: M.workLineHeight)
    rowHeight.isActive = true
    setAccessibilityElement(false)
    apply(activities, expanded: expanded)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private func didPress() { onToggle?(groupID) }

  static func hasHead(_ activities: [AgentActivity]) -> Bool {
    activities.lazy.filter { !$0.isThought }.count > 1
  }

  static func drawn(_ activities: [AgentActivity]) -> [AgentActivity] {
    let said = activities.filter { !$0.isThought || PaletteActivityRowView.opens($0) || $0.summary != String(localized: "Thought") }
    return said.isEmpty ? Array(activities.prefix(1)) : said
  }

  func apply(_ value: [AgentActivity], expanded ids: Set<String>, live head: PaletteWorkLine.Content? = nil) {
    activities = value
    expanded = ids
    live = head
    let hasHead = head != nil || Self.hasHead(value)
    let wasShut = !isExpanded
    isExpanded = head?.isOpen ?? (!hasHead || ids.contains(groupID))
    line.isHidden = !hasHead
    if let head {
      line.show(head)
    } else if hasHead {
      let first = value.first { !$0.isThought } ?? value[0]
      line.show(PaletteWorkLine.Content(
        icon: DeckIcons.icon(for: AgentActivityGroup.kind(of: first)),
        words: AgentActivityGroup.summary(of: value), isOpen: isExpanded))
    }
    thread.isHidden = !hasHead || !isExpanded
    let shown = isExpanded ? Self.drawn(value) : []
    if rows.map(\.activity.id) != shown.map(\.id) {
      let kept = Dictionary(rows.map { ($0.activity.id, $0) }, uniquingKeysWith: { first, _ in first })
      let ids = Set(shown.map(\.id))
      for row in rows where !ids.contains(row.activity.id) { row.removeFromSuperview() }
      rows = shown.map { activity in
        if let row = kept[activity.id] { return row }
        let row = PaletteActivityRowView(activity: activity, toggled: expanded)
        row.translatesAutoresizingMaskIntoConstraints = true
        row.onToggle = { [weak self] id in self?.onToggle?(id) }
        row.onAsk = onAsk
        addSubview(row)
        MotionPreferences.fadeIn(row, over: Motion.quick)
        return row
      }
      if wasShut, hasHead { MotionPreferences.fadeIn(thread, over: Motion.quick) }
    }
    for (row, activity) in zip(rows, shown) { row.apply(activity, in: expanded) }
    needsLayout = true
  }

  override func layout() {
    super.layout()
    let hasHead = !line.isHidden
    line.frame = NSRect(x: 0, y: 0, width: bounds.width, height: M.workLineHeight)
    let inset = hasHead ? Self.indent(under: live) : 0
    let width = max(0, bounds.width - inset)
    var y = hasHead ? M.workLineHeight + M.workListTop : 0
    let top = y
    for row in rows {
      let height = PaletteActivityRowView.height(for: row.activity, width: width, toggled: expanded)
      row.setWidth(width, height: height)
      row.frame = NSRect(x: inset, y: y, width: width, height: height)
      y += height + M.workListGap
    }
    let icon = live?.wearsFace == true ? M.workLineFaceSide / 2 - M.workLineFaceBleed : M.workLineIconSide / 2
    let x = icon - M.workThreadWidth / 2
    thread.frame = NSRect(x: x, y: top, width: M.workThreadWidth, height: max(0, y - M.workListGap - top))
    thread.layer?.applyPaletteCorner(radius: M.workThreadWidth / 2)
  }

  func setWidth(_ width: CGFloat, height: CGFloat) {
    guard abs(rowHeight.constant - height) > 0.5 else { return }
    rowHeight.constant = height
    needsLayout = true
  }

  static func height(
    for activities: [AgentActivity], width: CGFloat, expanded: Set<String>, live: PaletteWorkLine.Content? = nil
  ) -> CGFloat {
    let hasHead = live != nil || hasHead(activities)
    guard live?.isOpen ?? (!hasHead || expanded.contains(AgentActivityGroup.id(of: activities))) else {
      return M.workLineHeight
    }
    let shown = drawn(activities)
    let inner = width - (hasHead ? indent(under: live) : 0)
    let rows = shown.reduce(CGFloat(0)) { $0 + PaletteActivityRowView.height(for: $1, width: inner, toggled: expanded) }
    return (hasHead ? M.workLineHeight + M.workListTop : 0) + rows + CGFloat(max(shown.count - 1, 0)) * M.workListGap
  }
}
