import AppKit

/// Now · Chats · Automations over the chat list: one glass capsule, and a lens of brighter glass
/// under the chosen page. On a change the lens stretches over both pages, then settles on the new
/// one, with no overshoot; under Reduce Motion it jumps (HISTORY-SPEC.md, sections 4 and 10).
@MainActor
final class HistoryPageStripView: NSView {
  var onSelect: ((HistoryPage) -> Void)?
  private(set) var page: HistoryPage = .chats
  private var badgeCount = 0

  private let track = PaletteGlassCircle.makeCapsule(height: HistoryListMetrics.stripHeight, interactive: false)
  private let lens = NSGlassEffectView()
  private var buttons: [HistoryPage: NSButton] = [:]
  private let badge = HistoryPageBadge()
  private var isMovingLens = false
  private var pointerArea: NSTrackingArea?

  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    addSubview(track)
    lens.cornerRadius = HistoryListMetrics.lensHeight / 2
    addSubview(lens)
    for page in HistoryPage.allCases {
      let button = NSButton(title: page.title, target: self, action: #selector(press(_:)))
      button.isBordered = false
      button.focusRingType = .none
      button.tag = page.rawValue
      button.setAccessibilityRole(.radioButton)
      button.setAccessibilityIdentifier("boltty.ask.history.page.\(page)")
      addSubview(button)
      buttons[page] = button
    }
    badge.isHidden = true
    addSubview(badge)
    setAccessibilityElement(true)
    setAccessibilityRole(.tabGroup)
    setAccessibilityLabel(String(localized: "history.pages", defaultValue: "Pages",
                                 comment: "VoiceOver name of the Now, Chats and Automations strip"))
    heightAnchor.constraint(equalToConstant: HistoryListMetrics.stripAreaHeight).isActive = true
    restyleTitles()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func setVisible(_ visible: Bool) { isHidden = !visible }

  func apply(page newPage: HistoryPage, badge count: Int, urgency: NowFeed.Urgency? = nil, animated: Bool) {
    let old = page
    page = newPage
    if count != badgeCount {
      badgeCount = count
      badge.count = count
      badge.isHidden = count == 0
    }
    if badge.urgency != urgency { badge.urgency = urgency }
    restyleTitles()
    layoutSegments()
    guard animated, old != newPage, window != nil, !MotionPreferences.reduceMotion else {
      placeLens()
      return
    }
    moveLens(from: lensFrame(for: old), to: lensFrame(for: newPage))
  }

  @objc private func press(_ sender: NSButton) {
    guard let chosen = HistoryPage(rawValue: sender.tag) else { return }
    onSelect?(chosen)
  }

  // Set on every move: a cursor rect alone gives way to a text view's I-beam.
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let pointerArea { removeTrackingArea(pointerArea) }
    let area = NSTrackingArea(
      rect: .zero, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .inVisibleRect], owner: self)
    addTrackingArea(area)
    pointerArea = area
  }

  override func mouseEntered(with event: NSEvent) { syncCursor(event) }
  override func mouseMoved(with event: NSEvent) { syncCursor(event) }
  override func cursorUpdate(with event: NSEvent) { syncCursor(event) }
  override func mouseExited(with event: NSEvent) {
    guard !AppDelegate.isHostingUnitTests, !isHidden else { return }
    NSCursor.arrow.set()
  }

  private func syncCursor(_ event: NSEvent) {
    guard !AppDelegate.isHostingUnitTests, !isHiddenOrHasHiddenAncestor else { return }
    (page(at: event) == nil ? NSCursor.arrow : .pointingHand).set()
  }

  private func page(at event: NSEvent) -> HistoryPage? {
    let point = convert(event.locationInWindow, from: nil)
    return HistoryPage.allCases.first { segmentFrame(for: $0).contains(point) }
  }

  override func mouseDown(with event: NSEvent) {
    guard let page = page(at: event) else { return super.mouseDown(with: event) }
    onSelect?(page)
  }

  override func layout() {
    super.layout()
    layoutSegments()
    if !isMovingLens { placeLens() }
  }

  // MARK: Geometry

  private func segmentWidth(_ page: HistoryPage) -> CGFloat {
    let title = buttons[page]?.attributedTitle.size().width ?? 0
    let extra = page == .now && badgeCount > 0 ? HistoryListMetrics.badgeGap + badge.fittingSize.width : 0
    return ceil(title + extra) + HistoryListMetrics.segmentPadding * 2
  }

  private var trackWidth: CGFloat {
    HistoryPage.allCases.map(segmentWidth).reduce(0, +)
      + HistoryListMetrics.segmentGap * CGFloat(HistoryPage.allCases.count - 1)
      + HistoryListMetrics.stripPadding * 2
  }

  private var trackFrame: NSRect {
    let width = trackWidth
    return NSRect(
      x: ((bounds.width - width) / 2).rounded(), y: HistoryListMetrics.stripTopInset,
      width: width, height: HistoryListMetrics.stripHeight)
  }

  private func segmentFrame(for page: HistoryPage) -> NSRect {
    let track = trackFrame
    var x = track.minX + HistoryListMetrics.stripPadding
    for earlier in HistoryPage.allCases where earlier.rawValue < page.rawValue {
      x += segmentWidth(earlier) + HistoryListMetrics.segmentGap
    }
    return NSRect(
      x: x, y: track.minY + (HistoryListMetrics.stripHeight - HistoryListMetrics.lensHeight) / 2,
      width: segmentWidth(page), height: HistoryListMetrics.lensHeight)
  }

  private func lensFrame(for page: HistoryPage) -> NSRect { segmentFrame(for: page) }

  private func layoutSegments() {
    track.frame = trackFrame
    for page in HistoryPage.allCases {
      guard let button = buttons[page] else { continue }
      let segment = segmentFrame(for: page)
      let titleWidth = ceil(button.attributedTitle.size().width)
      let showsBadge = page == .now && badgeCount > 0
      let badgeSize = badge.fittingSize
      let content = titleWidth + (showsBadge ? HistoryListMetrics.badgeGap + badgeSize.width : 0)
      let left = segment.minX + ((segment.width - content) / 2).rounded()
      button.frame = NSRect(x: segment.minX, y: segment.minY, width: segment.width, height: segment.height)
      button.alignment = showsBadge ? .left : .center
      if showsBadge {
        button.frame = NSRect(x: left, y: segment.minY, width: titleWidth + 2, height: segment.height)
        badge.frame = NSRect(
          x: left + titleWidth + HistoryListMetrics.badgeGap,
          y: segment.midY - badgeSize.height / 2,
          width: badgeSize.width, height: badgeSize.height)
      }
    }
  }

  private func placeLens() {
    lens.frame = lensFrame(for: page)
  }

  /// Stretch over both pages, then settle on the new one: a drop of glass, not a slide.
  private func moveLens(from: NSRect, to: NSRect) {
    isMovingLens = true
    let half = Motion.standard * 0.75
    NSAnimationContext.runAnimationGroup({ context in
      context.duration = half
      context.timingFunction = CAMediaTimingFunction(name: .easeIn)
      context.allowsImplicitAnimation = true
      lens.animator().frame = from.union(to)
    }, completionHandler: { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        NSAnimationContext.runAnimationGroup({ context in
          context.duration = half
          context.timingFunction = Motion.standardCurve
          context.allowsImplicitAnimation = true
          self.lens.animator().frame = self.lensFrame(for: self.page)
        }, completionHandler: { [weak self] in
          MainActor.assumeIsolated { self?.isMovingLens = false }
        })
      }
    })
  }

  private func restyleTitles() {
    for (page, button) in buttons {
      let chosen = page == self.page
      button.attributedTitle = NSAttributedString(string: page.title, attributes: [
        .font: roundedAppFont(size: AgentPaletteMetrics.typeMeta, weight: .semibold),
        .foregroundColor: chosen ? PaletteInk.primary : AgentPaletteMetrics.historyRowRestingInk,
      ])
      button.setAccessibilityValue(chosen ? 1 : 0)
      button.setAccessibilityLabel(page == .now && badgeCount > 0
        ? String(localized: "history.page.now.count", defaultValue: "Now, \(badgeCount) waiting",
                 comment: "VoiceOver name of the Now page with a count of chats that want the person")
        : page.title)
    }
  }
}
