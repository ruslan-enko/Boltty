import AppKit
import CoreImage

struct PaletteHelpRow: Equatable {
  var title: String
  var shortcut: String
}

class PaletteIconButton: NSButton {
  var helpShortcut: String?
  var helpRows: [PaletteHelpRow] = []
  private var helpText: String?
  override var toolTip: String? {
    get { helpText }
    set {
      helpText = newValue
      super.toolTip = nil
      setAccessibilityHelp(newValue)
    }
  }
  var restingTint: NSColor = .secondaryLabelColor {
    didSet { applyTint() }
  }

  var restingBackground: NSColor = .clear {
    didSet { applyRestingBackground() }
  }

  var hoverBackground: NSColor = PaletteInk.fill {
    didSet { if isHovered, !isKeyboardTarget { paint(hoverBackground) } }
  }

  var hoverBackdropBlurRadius: CGFloat = 0 {
    didSet {
      guard hoverBackdropBlurRadius != oldValue else { return }
      layerUsesCoreImageFilters = hoverBackdropBlurRadius > 0
      applyHoverBackdropBlur()
    }
  }

  var hoverTint: NSColor = .labelColor {
    didSet { applyTint() }
  }

  var disabledTint: NSColor? {
    didSet { applyTint() }
  }

  override var isEnabled: Bool {
    didSet { if isEnabled != oldValue { applyTint() } }
  }

  var pressScale: CGFloat = AgentPaletteMetrics.controlPressedScale

  private(set) var isHovered = false {
    didSet {
      guard isHovered != oldValue else { return }
      applyTint()
      animateHoverBackground()
      applyHoverBackdropBlur()
    }
  }

  var isKeyboardTarget = false {
    didSet {
      guard isKeyboardTarget != oldValue else { return }
      applyTint()
      animateHoverBackground(animated: false)
    }
  }

  var keyboardTargetFill: NSColor = PaletteInk.fill

  private var shownBackground: NSColor {
    isKeyboardTarget ? keyboardTargetFill : isHovered ? hoverBackground : restingBackground
  }
  private var isPressed = false
  private var trackingArea: NSTrackingArea?
  var tracksInAnyWindow = false {
    didSet { updateTrackingAreas() }
  }

  var isHoveredForTesting: Bool { isHovered }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    tracksInAnyWindow || super.acceptsFirstMouse(for: event)
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.backgroundColor = NSColor.clear.cgColor
  }

  private func paint(_ fill: NSColor) {
    effectiveAppearance.performAsCurrentDrawingAppearance { layer?.paint(fill) }
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    paint(shownBackground)
    applyTint()
  }

  func applyRestingBackground() {
    guard !isHovered, !isKeyboardTarget else { return }
    paint(restingBackground)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }

  var cornerRadius: CGFloat? {
    didSet { if cornerRadius != oldValue { needsLayout = true } }
  }

  override func layout() {
    super.layout()
    layer?.applyPaletteCorner(radius: cornerRadius ?? bounds.height / 2)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea {
      removeTrackingArea(trackingArea)
    }
    let area = NSTrackingArea(
      rect: bounds,
      options: [tracksInAnyWindow ? .activeAlways : .activeInKeyWindow, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingArea = area
  }

  override func mouseEntered(with event: NSEvent) { syncHover(at: event.locationInWindow) }

  var showsPointingHand = true
  private var wearsHand = false

  override func cursorUpdate(with event: NSEvent) {
    if isHovered, isEnabled, showsPointingHand { wearHand() } else { super.cursorUpdate(with: event) }
  }

  private func wearHand() {
    guard !AppDelegate.isHostingUnitTests else { return }
    NSCursor.pointingHand.set()
    wearsHand = true
  }

  private func dropHand() {
    guard wearsHand else { return }
    wearsHand = false
    NSCursor.arrow.set()
  }

  override func mouseMoved(with event: NSEvent) {
    syncHover(at: event.locationInWindow)
    super.mouseMoved(with: event)
  }

  // A button may stand past its parent's bounds or under another view: it is hovered where a click would press it.
  private func reaches(_ windowPoint: NSPoint) -> Bool {
    guard let content = window?.contentView, let hit = content.hitTest(windowPoint) else { return false }
    return hit === self || hit.isDescendant(of: self)
  }

  private func syncHover(at windowPoint: NSPoint) {
    let inside = reaches(windowPoint)
    if inside, !isHovered {
      beginHover()
    } else if !inside, isHovered {
      endHover()
    }
    if inside, isEnabled, showsPointingHand { wearHand() }
  }

  private func endHover() {
    isHovered = false
    dropHand()
    PaletteHelpPresenter.shared.dismiss(for: self)
  }

  private func beginHover() {
    guard !isOutOfSight else { return }
    isHovered = true
    if let helpText {
      PaletteHelpPresenter.shared.schedule(
        for: self, text: helpText, shortcut: helpShortcut, rows: helpRows)
    }
  }

  override func mouseExited(with event: NSEvent) { endHover() }

  override func viewDidUnhide() {
    super.viewDidUnhide()
    guard let window, window.isKeyWindow else { return }
    guard !isHovered, reaches(window.mouseLocationOutsideOfEventStream) else { return }
    beginHover()
  }

  override func viewDidHide() {
    super.viewDidHide()
    guard isHovered else { return }
    isHovered = false
    dropHand()
    PaletteHelpPresenter.shared.dismiss(for: self)
  }

  var opensMenuOnPress = false

  override class var cellClass: AnyClass? {
    get { PaletteIconButtonCell.self }
    set {}
  }

  private var pressedScale: CGFloat {
    pressScale < 1 ? max(pressScale, 1 - AgentPaletteMetrics.controlPressedTravel / max(bounds.width, 1)) : 1
  }

  fileprivate func pointerHeld(inside: Bool) {
    guard isPressed else { return }
    setScale(inside ? pressedScale : 1)
  }

  override func mouseDown(with event: NSEvent) {
    PaletteHelpPresenter.shared.dismissBeforePressing(self)
    isPressed = true
    applyTint()
    setScale(pressedScale)

    if opensMenuOnPress, isEnabled {
      sendAction(action, to: target)
    } else {
      super.mouseDown(with: event)
    }

    isPressed = false
    if let location = window?.mouseLocationOutsideOfEventStream {
      isHovered = reaches(location)
      if !isHovered { dropHand() }
    }
    applyTint()
    setScale(1)
  }

  private var currentScale: CGFloat = 1

  var pressTarget: CALayer? { layer }


  private func setScale(_ scale: CGFloat) {
    guard let target = pressTarget, scale != currentScale else { return }
    currentScale = scale
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    MotionPreferences.springScale(target, to: scale)
    CATransaction.commit()
  }

  func springImage(_ next: NSImage?) {
    guard let next, !MotionPreferences.reduceMotion, window?.isVisible == true else {
      image = next
      return
    }
    let glyph = NSImageView(frame: bounds)
    glyph.image = next
    glyph.imageScaling = .scaleNone
    glyph.contentTintColor = contentTintColor
    glyph.wantsLayer = true
    addSubview(glyph)
    image = nil
    let grow = CABasicAnimation(keyPath: "transform")
    grow.fromValue = NSValue(caTransform3D: Motion.centredScale(0.85, size: bounds.size))
    grow.toValue = NSValue(caTransform3D: CATransform3DIdentity)
    grow.duration = Motion.pressSpringDuration
    grow.timingFunction = Motion.emphasizedCurve
    glyph.layer?.add(grow, forKey: "springImage")
    DispatchQueue.main.asyncAfter(deadline: .now() + Motion.scaled(Motion.pressSpringDuration)) { [weak self, weak glyph] in
      if self?.image == nil { self?.image = next }
      glyph?.removeFromSuperview()
    }
  }

  func applyTint() {
    if !isEnabled {
      contentTintColor = disabledTint ?? restingTint
    } else if isPressed {
      contentTintColor = restingTint.withAlphaComponent(1)
    } else if isHovered || isKeyboardTarget {
      contentTintColor = hoverTint
    } else {
      contentTintColor = restingTint
    }
  }

  private func applyHoverBackdropBlur() {
    guard
      isHovered,
      hoverBackdropBlurRadius > 0,
      let blur = CIFilter(name: "CIGaussianBlur")
    else {
      layer?.backgroundFilters = nil
      return
    }
    blur.setValue(hoverBackdropBlurRadius, forKey: kCIInputRadiusKey)
    layer?.backgroundFilters = [blur]
  }

  private func animateHoverBackground(animated: Bool = true) {
    guard let layer else { return }
    let previous = layer.backgroundColor
    paint(shownBackground)
    let target = layer.backgroundColor
    guard animated, !MotionPreferences.reduceMotion else {
      layer.removeAnimation(forKey: "hoverBackground")
      return
    }
    let fade = CABasicAnimation(keyPath: "backgroundColor")
    fade.fromValue = previous
    fade.toValue = target
    fade.duration = AgentPaletteMetrics.hoverFadeDuration
    fade.timingFunction = Motion.standardCurve
    layer.add(fade, forKey: "hoverBackground")
  }
}

final class PaletteDisclosureButton: NSButton {
  var onHover: ((Bool) -> Void)?
  private(set) var isHovered = false {
    didSet { if isHovered != oldValue { onHover?(isHovered) } }
  }
  private var hoverArea: NSTrackingArea?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    isBordered = false
    title = ""
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var isEnabled: Bool {
    didSet {
      if !isEnabled { isHovered = false }
      window?.invalidateCursorRects(for: self)
    }
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverArea { removeTrackingArea(hoverArea) }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
      owner: self
    )
    addTrackingArea(area)
    hoverArea = area
  }

  override func mouseEntered(with event: NSEvent) { isHovered = isEnabled }
  override func mouseExited(with event: NSEvent) { isHovered = false }

  var onPress: ((Bool) -> Void)?
  private(set) var isPressed = false {
    didSet { if isPressed != oldValue { onPress?(isPressed) } }
  }

  override func resetCursorRects() {
    if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
  }

  override func mouseDown(with event: NSEvent) {
    isPressed = isEnabled
    super.mouseDown(with: event)
    isPressed = false
  }
}

extension NSView {
  var isOutOfSight: Bool {
    var view: NSView? = self
    while let current = view {
      if current.isHidden || current.alphaValue == 0 { return true }
      view = current.superview
    }
    return false
  }
}

@MainActor
protocol PaletteHelpRoomProviding: NSView {
  /// Nil where the glass is too low for a tag: it stands under the shell.
  var helpRoom: NSRect? { get }
  var helpShell: NSRect { get }
}

@MainActor
final class PaletteHelpPresenter {
  static let shared = PaletteHelpPresenter()
  private weak var owner: NSView?
  private var bubble: NSView?
  private var delay: Timer?
  private var eventMonitor: Any?
  private var closeObserver: NSObjectProtocol?
  private(set) var isPinned = false
  private var warmUntil: CFTimeInterval = 0
  var isVisibleForTesting: Bool { bubble?.superview != nil }
  var bubbleForTesting: NSView? { bubble }
  var isWarmForTesting: Bool { CACurrentMediaTime() < warmUntil }

  func schedule(for view: NSView, text: String, shortcut: String? = nil, rows: [PaletteHelpRow] = []) {
    guard !isPinned else { return }
    let warm = bubble != nil || CACurrentMediaTime() < warmUntil
    tearDown()
    owner = view
    if warm, view.window != nil, !view.isOutOfSight {
      show(for: view, text: text, shortcut: shortcut, rows: rows)
      return
    }
    delay = Timer.scheduledTimer(
      withTimeInterval: AgentPaletteMetrics.helpTagDelay, repeats: false
    ) { [weak self, weak view] _ in
      Task { @MainActor in
        guard let self, let view, self.owner === view, view.window != nil,
              !view.isOutOfSight else { return }
        self.show(for: view, text: text, shortcut: shortcut, rows: rows, cold: true)
      }
    }
  }

  func show(
    for view: NSView, text: String, shortcut: String? = nil, rows: [PaletteHelpRow] = [],
    pinned: Bool = false, actionTitle: String? = nil, action: (() -> Void)? = nil, cold: Bool = false
  ) {
    guard let host = view.window?.contentView else { return }
    dismiss()
    owner = view
    isPinned = pinned
    let tag = PaletteHelpTag(text: text, shortcut: shortcut, rows: rows,
                             actionTitle: actionTitle, action: action)
    let place = Self.place(tag.fittingSize, for: view, in: host)
    tag.frame = place.frame
    if place.isUnderShell { tag.castShadow() }
    tag.isInteractive = pinned
    host.addSubview(tag, positioned: .above, relativeTo: nil)
    tag.layoutSubtreeIfNeeded()
    bubble = tag
    if cold { MotionPreferences.popIn(tag) }
    eventMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]
    ) { [weak self] event in
      guard let self else { return event }
      if event.type == .keyDown, event.keyCode == 53, self.isPinned {
        self.dismiss()
        return nil
      }
      if let bubble = self.bubble, event.window === bubble.window,
         event.type == .leftMouseDown,
         bubble.bounds.contains(bubble.convert(event.locationInWindow, from: nil)) {
        return event
      }
      self.dismiss()
      return event
    }
    closeObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didResignKeyNotification, object: view.window, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.dismiss() }
    }
  }

  static func keys(of shortcut: String) -> [String] {
    var keys: [String] = []
    var rest = ""
    for character in shortcut {
      if rest.isEmpty, "⌘⌥⌃⇧".contains(character) {
        keys.append(String(character))
      } else {
        rest.append(character)
      }
    }
    if !rest.isEmpty { keys.append(rest) }
    return keys
  }

  static let tagGap: CGFloat = 6

  static func frame(of size: NSSize, for anchor: NSRect, in room: NSRect,
                    flipped: Bool) -> NSRect {
    let gap = tagGap
    let aboveY = flipped ? anchor.minY - gap - size.height : anchor.maxY + gap
    let belowY = flipped ? anchor.maxY + gap : anchor.minY - gap - size.height
    let roomAbove = flipped ? anchor.minY - room.minY : room.maxY - anchor.maxY
    let roomBelow = flipped ? room.maxY - anchor.maxY : anchor.minY - room.minY
    let needed = size.height + gap * 2
    let proposedY = roomAbove >= needed || roomAbove >= roomBelow ? aboveY : belowY
    let y = min(max(proposedY, room.minY + gap), max(room.minY + gap, room.maxY - size.height - gap))
    let x = min(max(anchor.midX - size.width / 2, room.minX + gap),
                max(room.minX + gap, room.maxX - size.width - gap))
    return NSRect(x: x, y: y, width: size.width, height: size.height)
  }

  private static func place(
    _ size: NSSize, for view: NSView, in host: NSView
  ) -> (frame: NSRect, isUnderShell: Bool) {
    let anchor = host.convert(view.bounds, from: view), screen = room(in: host), flipped = host.isFlipped
    guard let shell = shell(around: view) else {
      return (frame(of: size, for: anchor, in: screen, flipped: flipped), false)
    }
    if let room = shell.helpRoom {
      let glass = screen.intersection(host.convert(room, from: shell))
      return (frame(of: size, for: anchor, in: glass.isEmpty ? screen : glass, flipped: flipped), false)
    }
    let edge = host.convert(shell.helpShell, from: shell), gap = AgentPaletteMetrics.noticeShellSpacing
    let lower = edge.minY - gap - size.height, upper = edge.maxY + gap
    let y = flipped ? (upper + size.height <= screen.maxY ? upper : lower) : (lower >= screen.minY ? lower : upper)
    let x = min(max(anchor.midX - size.width / 2, screen.minX + tagGap), screen.maxX - size.width - tagGap)
    return (NSRect(x: x, y: y, width: size.width, height: size.height), true)
  }

  private static func shell(around view: NSView) -> PaletteHelpRoomProviding? {
    var ancestor = view.superview
    while let current = ancestor {
      if let shell = current as? PaletteHelpRoomProviding { return shell }
      ancestor = current.superview
    }
    return nil
  }

  static func room(in host: NSView) -> NSRect {
    guard let window = host.window, let screen = window.screen else { return host.bounds }
    let top = min(screen.visibleFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top)
    let topInHost = host.convert(window.convertPoint(fromScreen: NSPoint(x: 0, y: top)), from: nil).y
    var room = host.bounds
    if host.isFlipped {
      let cut = min(max(topInHost - room.minY, 0), room.height)
      room.origin.y += cut
      room.size.height -= cut
    } else {
      room.size.height = min(max(topInHost - room.minY, 0), room.height)
    }
    return room
  }

  func dismissBeforePressing(_ view: NSView) {
    if let bubble, view.isDescendant(of: bubble) { return }
    dismiss()
  }

  func isPinned(for view: NSView) -> Bool { isPinned && owner === view }

  func dismiss(for view: NSView) {
    guard owner === view, !isPinned else { return }
    let wasShowing = bubble != nil
    tearDown()
    if wasShowing {
      warmUntil = CACurrentMediaTime() + AgentPaletteMetrics.helpTagWarmWindow
    }
  }

  func dismiss() {
    warmUntil = 0
    tearDown()
  }

  private func tearDown() {
    delay?.invalidate()
    delay = nil
    bubble?.removeFromSuperview()
    bubble = nil
    owner = nil
    isPinned = false
    if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
    eventMonitor = nil
    if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
    closeObserver = nil
  }
}

final class PaletteHelpBackdrop: NSView {
  private let surface = NSView()

  @discardableResult
  static func install(in tag: NSView) -> PaletteHelpBackdrop {
    let backdrop = PaletteHelpBackdrop()
    backdrop.translatesAutoresizingMaskIntoConstraints = false
    tag.addSubview(backdrop, positioned: .below, relativeTo: nil)
    NSLayoutConstraint.activate([
      backdrop.leadingAnchor.constraint(equalTo: tag.leadingAnchor),
      backdrop.trailingAnchor.constraint(equalTo: tag.trailingAnchor),
      backdrop.topAnchor.constraint(equalTo: tag.topAnchor),
      backdrop.bottomAnchor.constraint(equalTo: tag.bottomAnchor),
    ])
    return backdrop
  }

  func castShadow() {
    surface.layer?.paint(AgentPaletteMetrics.helpShadowInk, .shadowColor)
    surface.layer?.shadowOpacity = 1
    surface.layer?.shadowRadius = AgentPaletteMetrics.helpShadowRadius
    surface.layer?.shadowOffset = AgentPaletteMetrics.helpShadowOffset
  }

  private init() {
    super.init(frame: .zero)
    surface.wantsLayer = true
    surface.layer?.paint(AgentPaletteMetrics.helpSurface)
    surface.layer?.paint(AgentPaletteMetrics.helpEdge, .borderColor)
    surface.layer?.borderWidth = AgentPaletteMetrics.helpEdgeWidth
    addSubview(surface)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    surface.frame = bounds
    let corner = min(AgentPaletteMetrics.helpCornerRadius, bounds.height / 2)
    surface.layer?.applyPaletteCorner(radius: corner)
    surface.layer?.shadowPath = PaletteCorner(radius: corner, curve: .continuous).path(in: surface.bounds)
  }
}

private final class PaletteHelpTag: NSView {
  var isInteractive = false
  private var action: (() -> Void)?
  private var backdrop: PaletteHelpBackdrop?

  func castShadow() { backdrop?.castShadow() }

  init(text: String, shortcut: String?, rows: [PaletteHelpRow] = [], actionTitle: String?, action: (() -> Void)?) {
    self.action = action
    let showsKeys = shortcut?.isEmpty == false || rows.contains { !$0.shortcut.isEmpty }
    super.init(frame: .zero)
    wantsLayer = true
    backdrop = PaletteHelpBackdrop.install(in: self)

    let lines = text.components(separatedBy: "\n")
    let maxWidth = AgentPaletteMetrics.helpTextMaxWidth
    let titleRow = Self.row(lines.first ?? "", shortcut: shortcut, maxWidth: maxWidth)
    let moreRows = rows.map { Self.row($0.title, shortcut: $0.shortcut, maxWidth: maxWidth) }
    let column = NSStackView(views: [titleRow] + moreRows)
    column.orientation = .vertical
    column.alignment = .leading
    column.spacing = AgentPaletteMetrics.helpRowSpacing
    column.translatesAutoresizingMaskIntoConstraints = false
    let rest = lines.dropFirst().joined(separator: "\n")
    let hasWords = !rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    if hasWords {
      let body = Self.label(rest, ink: PaletteInk.secondary, maxWidth: maxWidth)
      column.setCustomSpacing(AgentPaletteMetrics.helpLineSpacing, after: moreRows.last ?? titleRow)
      column.addArrangedSubview(showsKeys ? Self.keepingTextInset(body) : body)
    }
    if let actionTitle, action != nil {
      let button = GlassPillButton.titled(actionTitle)
      button.button.controlSize = .regular
      button.button.titleFontSize = AgentPaletteMetrics.typeMeta
      button.button.height = AgentPaletteMetrics.helpActionHeight
      button.invalidateIntrinsicContentSize()
      button.button.target = self
      button.button.action = #selector(performAction)
      button.button.setAccessibilityIdentifier("boltty.ask.context.compact")
      if let last = column.arrangedSubviews.last {
        column.setCustomSpacing(AgentPaletteMetrics.helpActionSpacing, after: last)
      }
      column.addArrangedSubview(button)
    }
    addSubview(column)
    let horizontal = AgentPaletteMetrics.helpHorizontalPadding
    let vertical = AgentPaletteMetrics.helpVerticalPadding
    let foot = showsKeys && hasWords && actionTitle == nil ? vertical + AgentPaletteMetrics.helpWordsFoot : vertical
    NSLayoutConstraint.activate([
      column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontal),
      column.trailingAnchor.constraint(
        equalTo: trailingAnchor, constant: showsKeys ? -AgentPaletteMetrics.helpKeysInset : -horizontal),
      column.topAnchor.constraint(equalTo: topAnchor, constant: vertical),
      column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -foot),
    ] + ([titleRow] + moreRows).map { $0.widthAnchor.constraint(equalTo: column.widthAnchor) })
    setAccessibilityRole(.group)
    setAccessibilityLabel(([text] + rows.map(\.title)).joined(separator: "\n"))
  }

  private static func row(_ title: String, shortcut: String?, maxWidth: CGFloat) -> NSStackView {
    let label = Self.label(title, ink: PaletteInk.primary, maxWidth: maxWidth)
    let row = NSStackView()
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = AgentPaletteMetrics.helpKeysGap
    row.setViews([label], in: .leading)
    guard let shortcut, !shortcut.isEmpty else { return row }
    let caps = PaletteHelpPresenter.keys(of: shortcut).map { PaletteKeycapView(key: $0) }
    let keys = NSStackView(views: caps)
    keys.orientation = .horizontal
    keys.spacing = AgentPaletteMetrics.helpKeycapSpacing
    keys.setHuggingPriority(.required, for: .horizontal)
    label.setContentHuggingPriority(.defaultLow, for: .horizontal)
    row.setViews([keys], in: .trailing)
    return row
  }

  private static func keepingTextInset(_ view: NSView) -> NSView {
    let inset = AgentPaletteMetrics.helpHorizontalPadding - AgentPaletteMetrics.helpKeysInset
    let wrap = NSStackView(views: [view])
    wrap.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: inset)
    return wrap
  }

  private static func label(_ text: String, ink: NSColor, maxWidth: CGFloat) -> NSTextField {
    let label = NSTextField(wrappingLabelWithString: text)
    let lines = NSMutableParagraphStyle()
    lines.lineSpacing = AgentPaletteMetrics.helpLineSpacing
    label.attributedStringValue = NSAttributedString(string: text, attributes: [
      .font: appFont(size: AgentPaletteMetrics.typeMeta), .foregroundColor: ink, .paragraphStyle: lines,
    ])
    label.preferredMaxLayoutWidth = maxWidth
    label.setContentCompressionResistancePriority(.required, for: .horizontal)
    return label
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  override func hitTest(_ point: NSPoint) -> NSView? {
    isInteractive ? super.hitTest(point) : nil
  }
  override func mouseDown(with event: NSEvent) {}

  @objc private func performAction() {
    PaletteHelpPresenter.shared.dismiss()
    action?()
  }
}

final class PaletteKeycapView: NSView {
  private let edge = CALayer()
  private let isOnLight: Bool
  private let lit: SignalInk?

  init(
    key: String, side: CGFloat = AgentPaletteMetrics.helpKeycapSize, isOnLight: Bool = false, ink: NSColor? = nil,
    lit: SignalInk? = nil
  ) {
    (self.isOnLight, self.lit) = (isOnLight, lit)
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    edge.borderWidth = 1
    layer?.addSublayer(edge)
    applyColours()
    let inkColour = ink ?? lit?.pressWords ?? (isOnLight ? AgentPaletteMetrics.keyHintsFilledInk : AgentPaletteMetrics.keycapInk)
    let scale = side / AgentPaletteMetrics.keycapScaleReference
    let font = appFont(size: (AgentPaletteMetrics.typeFootnote * scale).rounded())
    let size = side
    var constraints = [
      heightAnchor.constraint(equalToConstant: size),
      widthAnchor.constraint(greaterThanOrEqualToConstant: size),
      {
        let snug = widthAnchor.constraint(equalToConstant: size)
        snug.priority = .defaultHigh
        return snug
      }(),
    ]
    if let icon = Self.icons[key],
      let image = icon.image(size: (Self.opticalBox(of: icon, capHeight: font.capHeight) * 2).rounded() / 2, description: key)
    {
      let mark = NSImageView(image: image)
      mark.contentTintColor = inkColour
      mark.translatesAutoresizingMaskIntoConstraints = false
      addSubview(mark)
      constraints += [
        mark.centerXAnchor.constraint(equalTo: centerXAnchor),
        mark.centerYAnchor.constraint(equalTo: centerYAnchor),
      ]
    } else {
      let mark = PaletteKeyLettersView(key: key, font: font, colour: inkColour)
      mark.translatesAutoresizingMaskIntoConstraints = false
      addSubview(mark)
      constraints += [
        mark.leadingAnchor.constraint(equalTo: leadingAnchor),
        mark.trailingAnchor.constraint(equalTo: trailingAnchor),
        mark.topAnchor.constraint(equalTo: topAnchor),
        mark.bottomAnchor.constraint(equalTo: bottomAnchor),
      ]
      if key.count > 1 {
        constraints.append(widthAnchor.constraint(
          greaterThanOrEqualToConstant: ceil(mark.inkWidth) + (AgentPaletteMetrics.helpKeycapInset * scale).rounded() * 2))
      }
    }
    NSLayoutConstraint.activate(constraints)
    setAccessibilityElement(false)
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    applyColours()
  }

  // A dynamic colour's cgColor is resolved in the appearance current where it is read: on a light Mac the edge came out black.
  private func applyColours() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.paint(lit?.press ?? (isOnLight ? AgentPaletteMetrics.keyHintsFilledCap : AgentPaletteMetrics.keycapFill))
      edge.paint(
        lit != nil ? .clear : isOnLight ? AgentPaletteMetrics.keyHintsFilledEdge : AgentPaletteMetrics.keycapEdge, .borderColor)
    }
  }

  override func layout() {
    super.layout()
    let corner = bounds.height * AgentPaletteMetrics.keycapCornerRatio
    edge.frame = bounds
    edge.applyPaletteCorner(radius: corner)
    layer?.applyPaletteCorner(radius: corner)
  }

  private static func opticalBox(of icon: BolttyIcon, capHeight: CGFloat) -> CGFloat {
    let ink = inkSize(of: icon)
    let weighted = capHeight * 1.2 / (ink.width * ink.height).squareRoot()
    return min(weighted, capHeight * 1.1 / ink.height, capHeight * 1.5 / ink.width)
  }

  private static var inkSizes: [BolttyIcon: CGSize] = [:]

  private static func inkSize(of icon: BolttyIcon) -> CGSize {
    if let known = inkSizes[icon] { return known }
    let side = 64
    var found = CGSize(width: 0.8, height: 0.8)
    if let image = icon.image(size: CGFloat(side)),
      let context = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue),
      let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    {
      context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
      if let data = context.data?.assumingMemoryBound(to: UInt8.self) {
        var minX = side, minY = side, maxX = -1, maxY = -1
        for y in 0..<side {
          for x in 0..<side where data[y * side + x] > 40 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
          }
        }
        if maxX >= minX {
          found = CGSize(
            width: CGFloat(maxX - minX + 1) / CGFloat(side), height: CGFloat(maxY - minY + 1) / CGFloat(side))
        }
      }
    }
    inkSizes[icon] = found
    return found
  }

  private static let icons: [String: BolttyIcon] = [
    "↵": .keyReturn, "⏎": .keyReturn, "↩": .keyReturn, "⌘": .keyCommand, "⇧": .keyShift,
    "⌥": .keyOption, "⌃": .keyControl, "⌫": .keyDelete, "⇥": .keyTab,
  ]

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

private final class PaletteKeyLettersView: NSView {
  private let line: CTLine
  private let ink: CGRect
  var inkWidth: CGFloat { ink.width }

  private let colour: NSColor

  init(key: String, font: NSFont, colour: NSColor) {
    self.colour = colour
    line = CTLineCreateWithAttributedString(NSAttributedString(string: key, attributes: [
      .font: font,
      NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
    ]))
    ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    super.init(frame: .zero)
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let scale = window?.backingScaleFactor ?? 2
    colour.setFill()
    context.textMatrix = .identity
    context.textPosition = CGPoint(
      x: ((bounds.midX - ink.midX) * scale).rounded() / scale,
      y: ((bounds.midY - ink.midY) * scale).rounded() / scale)
    CTLineDraw(line, context)
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

final class PaletteKeyHints: NSView {
  struct Hint: Equatable {
    var key: String?
    var words: String
  }

  private let row = NSStackView()
  private let filledRow = NSStackView()
  private let glass = PaletteGlassHost(
    content: NSView(), cornerRadius: 0, style: .bolttyAIPrompt)
  private let clip = NSView()
  private let fill = CAGradientLayer()
  private let front = CALayer()
  private var leadings: [NSLayoutConstraint] = []
  private var link: CADisplayLink?
  private var shownProgress: CGFloat = 0
  private var lastTick: CFTimeInterval = 0
  var shadesRim: Bool {
    get { glass.shadesRim }
    set { glass.shadesRim = newValue }
  }
  var colours: [NSColor] = [] {
    didSet { if colours != oldValue { paintFill() } }
  }
  private(set) var hints: [Hint] = []
  var progress: CGFloat = 0 {
    didSet { if progress != oldValue { follow() } }
  }

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    glass.translatesAutoresizingMaskIntoConstraints = true
    addSubview(glass)
    addSubview(row)
    clip.wantsLayer = true
    clip.layer?.masksToBounds = true
    fill.startPoint = CGPoint(x: 0, y: 0.5)
    fill.endPoint = CGPoint(x: 1, y: 0.5)
    front.backgroundColor = NSColor.black.cgColor
    fill.masksToBounds = true
    clip.layer?.mask = front
    clip.layer?.addSublayer(fill)
    clip.isHidden = true
    addSubview(clip)
    addSubview(filledRow)
    paintFill()
    for stack in [row, filledRow] {
      stack.orientation = .horizontal
      stack.alignment = .centerY
      stack.spacing = AgentPaletteMetrics.keyHintsGap
      stack.translatesAutoresizingMaskIntoConstraints = false
    }
    leadings = [
      row.leadingAnchor.constraint(equalTo: leadingAnchor),
      filledRow.leadingAnchor.constraint(equalTo: leadingAnchor),
    ]
    NSLayoutConstraint.activate(leadings + [
      row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -AgentPaletteMetrics.keyHintsWordsInset),
      row.topAnchor.constraint(equalTo: topAnchor, constant: AgentPaletteMetrics.keyHintsCapInset),
      row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -AgentPaletteMetrics.keyHintsCapInset),
      row.heightAnchor.constraint(greaterThanOrEqualToConstant: AgentPaletteMetrics.helpKeycapSize),
      filledRow.centerYAnchor.constraint(equalTo: row.centerYAnchor),
    ])
    setAccessibilityElement(false)
    alphaValue = 0
    isHidden = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    glass.frame = bounds
    glass.cornerRadius = bounds.height * AgentPaletteMetrics.keycapCornerRatio
    clip.frame = bounds
    CATransaction.commit()
    drawProgress()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil { stopFollowing() }
  }

  private var goal: CGFloat {
    let ignored = AgentPaletteMetrics.keyHintsIgnoredPause
    return min(1, max(0, (progress - ignored) / (1 - ignored)))
  }

  private func follow() {
    guard window != nil, !isHidden, !MotionPreferences.reduceMotion else {
      shownProgress = goal
      drawProgress()
      return
    }
    guard link == nil, shownProgress != goal else { return }
    lastTick = Motion.now
    let link = displayLink(target: self, selector: #selector(tick))
    link.preferredFrameRateRange = MotionPreferences.highFrameRateRange
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  private func stopFollowing() {
    link?.invalidate()
    link = nil
  }

  @objc private func tick() {
    let now = Motion.now
    let elapsed = min(0.05, max(0, now - lastTick))
    lastTick = now
    let goal = goal
    let time = goal > shownProgress
      ? AgentPaletteMetrics.keyHintsFillTime : AgentPaletteMetrics.keyHintsDrainTime
    shownProgress += (goal - shownProgress) * CGFloat(1 - exp(-elapsed / time))
    if abs(goal - shownProgress) < 0.01 {
      shownProgress = goal
      stopFollowing()
    }
    drawProgress()
  }

  private var pill: CGRect {
    let inset = AgentPaletteMetrics.keyHintsFillInset
    var end = bounds.width - inset
    if row.arrangedSubviews.count > 1, let first = row.arrangedSubviews.first {
      end = convert(first.frame, from: row).maxX + AgentPaletteMetrics.keyHintsGap / 2
    }
    return CGRect(x: inset, y: inset, width: max(0, end - inset), height: max(0, bounds.height - inset * 2))
  }

  private func drawProgress() {
    let shown = shownProgress
    clip.isHidden = shown <= 0
    let pill = pill
    let corner = bounds.height * AgentPaletteMetrics.keycapCornerRatio - AgentPaletteMetrics.keyHintsFillInset
    let reach = pill.width * max(0, shown)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if shown > 0 {
      let side = max(reach, pill.height)
      fill.frame = pill
      fill.applyPaletteCorner(radius: corner)
      front.frame = CGRect(x: pill.minX + reach - side, y: pill.minY, width: side, height: pill.height)
      front.applyPaletteCorner(radius: corner)
    }
    CATransaction.commit()
    for (bare, lit) in zip(row.arrangedSubviews, filledRow.arrangedSubviews) {
      for (bareMark, litMark) in zip(bare.subviews, lit.subviews) {
        let middle = convert(bareMark.frame, from: bare).midX
        let isLit = shown > 0 && middle < pill.minX + reach
        bareMark.alphaValue = isLit ? 0 : 1
        litMark.alphaValue = isLit ? 1 : 0
      }
    }
  }

  private func paintFill() {
    let light = colours.isEmpty ? [NSColor.white] : colours
    fill.colors = OklabGradient.cgColors(light.count > 1 ? light : light + light)
  }

  func setHints(_ next: [Hint]) {
    guard next != hints else { return }
    hints = next
    stopFollowing()
    shownProgress = 0
    drawProgress()
    row.setViews(next.map { Self.item($0, isOnLight: false) }, in: .leading)
    filledRow.setViews(next.map { Self.item($0, isOnLight: true) }, in: .leading)
    let inset = next.first?.key == nil
      ? AgentPaletteMetrics.keyHintsWordsInset : AgentPaletteMetrics.keyHintsCapInset
    leadings.forEach { $0.constant = inset }
    layoutSubtreeIfNeeded()
    drawProgress()
  }

  var size: NSSize {
    let fitting = fittingSize
    return NSSize(width: ceil(fitting.width), height: ceil(fitting.height))
  }

  func show() {
    guard isHidden else { return }
    isHidden = false
    NSAnimationContext.runAnimationGroup { context in
      context.duration = MotionPreferences.reduceMotion ? 0 : Motion.quick
      animator().alphaValue = 1
    }
  }

  func hide() {
    guard !isHidden else { return }
    alphaValue = 0
    isHidden = true
    stopFollowing()
    shownProgress = 0
    drawProgress()
  }

  private static func item(_ hint: Hint, isOnLight: Bool) -> NSView {
    let words = NSTextField(labelWithString: hint.words)
    words.font = appFont(size: AgentPaletteMetrics.typeMeta)
    words.textColor = isOnLight ? AgentPaletteMetrics.keyHintsFilledInk : PaletteInk.primary
    words.isSelectable = false
    let caps = hint.key.map(PaletteHelpPresenter.keys(of:))?.map {
      PaletteKeycapView(key: $0, isOnLight: isOnLight)
    } ?? []
    let item = NSStackView(views: caps + [words])
    item.orientation = .horizontal
    item.alignment = .centerY
    item.spacing = AgentPaletteMetrics.helpKeycapSpacing
    if let last = caps.last { item.setCustomSpacing(AgentPaletteMetrics.helpKeyWordsGap, after: last) }
    return item
  }
}

final class PaletteIconButtonCell: NSButtonCell {
  override func highlight(_ flag: Bool, withFrame cellFrame: NSRect, in controlView: NSView) {
    super.highlight(flag, withFrame: cellFrame, in: controlView)
    (controlView as? PaletteIconButton)?.pointerHeld(inside: flag)
  }
}
