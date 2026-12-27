import AppKit
import ImageIO
import UniformTypeIdentifiers

extension PromptAttachment {
  var tooltip: String {
    switch payload {
    case let .file(url):
      url.path
    case let .imageData(data, type):
      String(localized: "Pasted \(type.localizedDescription ?? String(localized: "image")), \(Self.byteLabel(data.count))")
    case let .text(text) where kind == .quote:
      PromptAttachmentCard.excerpt(of: text)
    case let .text(text):
      String(localized: "Pasted text, \(Self.byteLabel(text.utf8.count))")
    case let .screen(selection):
      selection.context.map { String(localized: "Selected on screen in \($0)") } ?? String(localized: "Selected on screen")
    }
  }

  private static func byteLabel(_ count: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
  }
}

@MainActor
final class PromptAttachmentCard: NSView {
  struct Look: Equatable {
    enum Words: Equatable {
      case path(String)
      case excerpt(String)
      case quote(String)
    }

    var picture: PictureSource?
    var words: Words
    var tag: String
    var isMissing = false

    var showsWordsAtRest: Bool { picture == nil }

    var quote: String? {
      if case let .quote(text) = words { return text }
      return nil
    }
  }

  enum PictureSource: Equatable {
    case file(URL)
    case data(Data)
  }

  static func look(for attachment: PromptAttachment) -> Look {
    switch attachment.payload {
    case let .imageData(data, _):
      Look(picture: .data(data), words: .path(attachment.label), tag: String(localized: "Image"))
    case let .screen(selection):
      Look(picture: .data(selection.region), words: .path(attachment.label), tag: String(localized: "Image"))
    case .text where attachment.kind == .chat:
      Look(picture: nil, words: .excerpt(attachment.label), tag: chatTag)
    case let .text(text) where attachment.isQuote:
      Look(picture: nil, words: .quote(excerpt(of: text)), tag: quoteTag)
    case let .text(text):
      Look(picture: nil, words: .excerpt(excerpt(of: text)), tag: String(localized: "Text"))
    case let .file(url):
      Look(
        picture: attachment.kind == .image ? .file(url) : nil,
        words: .path(shownPath(of: url, named: restoredName(of: url))),
        tag: tag(forPath: url.path))
    }
  }

  static func look(forSentPath path: String, name: String?) -> Look {
    let url = URL(fileURLWithPath: path)
    let named = name ?? restoredName(of: url)
    guard FileManager.default.fileExists(atPath: path) else {
      return Look(picture: nil, words: .path(shownPath(of: url, named: named)), tag: String(localized: "Missing"), isMissing: true)
    }
    if PromptAttachment.isQuoteFile(path), let text = beginning(of: url) {
      return Look(picture: nil, words: .quote(excerpt(of: text)), tag: quoteTag)
    }
    if isBolttysOwn(path), url.pathExtension == "txt", let text = beginning(of: url),
       CarriedHistory.isReference(text) {
      return Look(picture: nil, words: .excerpt((named as NSString).deletingPathExtension), tag: chatTag)
    }
    if isBolttysOwn(path), url.pathExtension == "txt", let text = beginning(of: url) {
      return Look(picture: nil, words: .excerpt(excerpt(of: text)), tag: String(localized: "Text"))
    }
    let isPicture = UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    return Look(
      picture: isPicture ? .file(url) : nil,
      words: .path(shownPath(of: url, named: named)),
      tag: tag(forPath: path))
  }

  static var chatTag: String { String(localized: "chat.tag", defaultValue: "Chat", comment: "The tag on a card that brings another chat: a noun") }

  static var quoteTag: String { String(localized: "quote.tag", defaultValue: "Quote", comment: "The tag on a quoted passage's card: a noun") }

  static func width(for look: Look) -> CGFloat {
    guard let quote = look.quote else { return AgentPaletteMetrics.attachmentCardSide }
    let font = roundedAppFont(size: AgentPaletteMetrics.typeMeta)
    let line = quote.replacingOccurrences(of: "\n", with: " ")
    let words = ceil(NSAttributedString(string: line, attributes: [.font: font]).size().width)
    let chrome = AgentPaletteMetrics.attachmentCardInset * 2
      + labelCellPadding * 2
    return min(
      max(words + chrome, AgentPaletteMetrics.attachmentQuoteCardMinWidth),
      AgentPaletteMetrics.attachmentQuoteCardMaxWidth)
  }

  private static var sentWidths: [String: CGFloat] = [:]

  static func width(forSentPath path: String) -> CGFloat {
    guard PromptAttachment.isQuoteFile(path) else { return AgentPaletteMetrics.attachmentCardSide }
    if let known = sentWidths[path] { return known }
    let width = width(for: look(forSentPath: path, name: nil))
    sentWidths[path] = width
    return width
  }

  static func tag(forPath path: String) -> String {
    PaletteFileRowView.kindWord(ofPath: path) ?? String(localized: "File")
  }

  static func shownPath(of url: URL, named name: String) -> String {
    guard !isBolttysOwn(url.path) else { return name }
    return (url.path as NSString).abbreviatingWithTildeInPath
  }

  private static func isBolttysOwn(_ path: String) -> Bool {
    path.contains("/Application Support/Boltty/")
  }

  private static func restoredName(of url: URL) -> String {
    let chat = url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
    return UUID(uuidString: chat).map { ConversationStore.attachedName(of: url, in: $0) }
      ?? url.lastPathComponent
  }

  private static func beginning(of url: URL) -> String? {
    guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? file.close() }
    let bytes = (try? file.read(upToCount: 600)) ?? Data()
    return String(decoding: bytes, as: UTF8.self)
  }

  nonisolated static func excerpt(of text: String) -> String {
    String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
  }

  static func fitted(path: String, font: NSFont, width: CGFloat, lines: Int) -> String {
    let room = CGFloat(lines) * AgentPaletteMetrics.attachmentCardLineHeight + 0.5
    func fits(_ candidate: String) -> Bool {
      pathText(candidate, font: font, ink: .white).boundingRect(
        with: NSSize(width: width, height: .greatestFiniteMagnitude),
        options: [.usesLineFragmentOrigin, .usesFontLeading]
      ).height <= room
    }
    guard !fits(path) else { return path }
    var parts = path.split(separator: "/", omittingEmptySubsequences: true)
    while parts.count > 1 {
      parts.removeFirst()
      let shorter = "…/" + parts.joined(separator: "/")
      if fits(shorter) { return shorter }
    }
    let name = String(parts.last ?? "")
    var budget = name.count
    while budget > 8 {
      budget -= 4
      let cut = name.middleTruncated(to: budget)
      if fits(cut) { return cut }
    }
    return name.middleTruncated(to: 8)
  }

  private static func pathText(_ path: String, font: NSFont, ink: NSColor) -> NSAttributedString {
    wordsText(path.replacingOccurrences(of: "/", with: "/\u{200B}"), font: font, ink: ink, breaks: .byWordWrapping)
  }

  private static func wordsText(
    _ words: String, font: NSFont, ink: NSColor, breaks: NSLineBreakMode = .byCharWrapping
  ) -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = breaks
    paragraph.minimumLineHeight = AgentPaletteMetrics.attachmentCardLineHeight
    paragraph.maximumLineHeight = AgentPaletteMetrics.attachmentCardLineHeight
    return NSAttributedString(string: words, attributes: [
      .font: font, .foregroundColor: ink, .paragraphStyle: paragraph,
    ])
  }

  let look: Look
  private(set) var attachmentID: UUID?
  private let sentURL: URL?
  private var heldFile: URL?
  var lightboxFile: URL? {
    get { sentURL ?? heldFile }
    set { heldFile = newValue }
  }

  var onOpen: (() -> Void)?
  var onRemove: (() -> Void)? {
    didSet { syncClose() }
  }
  var onUse: ((URL) -> Void)?

  var corner: CGFloat {
    didSet {
      guard corner != oldValue else { return }
      needsLayout = true
      placeClose()
    }
  }

  private let surface = CardSurface()
  private let thumbnail = NSView()
  private let wordsLabel = NSTextField(wrappingLabelWithString: "")
  private let tagBackground = NSView()
  private let tagLabel = NSTextField(labelWithString: "")
  private let closeButton: GlassCircleButton
  private lazy var closeTop = closeButton.topAnchor.constraint(equalTo: topAnchor)
  private lazy var closeTrailing = closeButton.trailingAnchor.constraint(equalTo: trailingAnchor)
  private var closeOverhang: CGFloat { AgentPaletteMetrics.attachmentCloseOverhang(corner: corner) }

  private func placeClose() {
    closeTop.constant = -closeOverhang
    closeTrailing.constant = closeOverhang
    updateTrackingAreas()
  }
  private var trackingArea: NSTrackingArea?
  private var isHovered = false
  private var isPressed = false

  var isCloseShownForTesting: Bool { !closeButton.isHidden }
  func setHoveredForTesting(_ hovered: Bool) { setHovered(hovered) }
  func pressCloseForTesting() { didPressClose() }

  convenience init(attachment: PromptAttachment, corner: CGFloat) {
    self.init(look: Self.look(for: attachment), url: nil, corner: corner)
    attachmentID = attachment.id
    if look.quote == nil { toolTip = attachment.tooltip }
    setAccessibilityLabel(attachment.tooltip)
  }

  convenience init(sentPath path: String, name: String?, corner: CGFloat) {
    self.init(look: Self.look(forSentPath: path, name: name), url: URL(fileURLWithPath: path), corner: corner)
    if look.quote == nil { toolTip = path }
    setAccessibilityLabel(look.quote ?? name ?? URL(fileURLWithPath: path).lastPathComponent)
  }

  private init(look: Look, url: URL?, corner: CGFloat) {
    self.look = look
    self.sentURL = url
    self.corner = corner
    closeButton = GlassCircleButton(
      icon: .xmark, accessibilityDescription: String(localized: "Remove"),
      diameter: AgentPaletteMetrics.attachmentCloseDiameter,
      size: AgentPaletteMetrics.attachmentCloseGlyph)
    super.init(frame: NSRect(
      x: 0, y: 0, width: Self.width(for: look), height: AgentPaletteMetrics.attachmentCardSide))
    wantsLayer = true
    layer?.masksToBounds = false

    surface.wantsLayer = true
    surface.layer?.masksToBounds = true
    surface.layer?.paint(AgentPaletteMetrics.attachmentCardFill)
    surface.autoresizingMask = [.width, .height]
    surface.frame = bounds
    addSubview(surface)

    thumbnail.wantsLayer = true
    thumbnail.layer?.contentsGravity = .resizeAspectFill
    thumbnail.layer?.masksToBounds = true
    thumbnail.autoresizingMask = [.width, .height]
    thumbnail.frame = surface.bounds
    surface.addSubview(thumbnail)

    wordsLabel.isSelectable = false
    wordsLabel.isEditable = false
    wordsLabel.drawsBackground = false
    wordsLabel.isBordered = false
    wordsLabel.cell?.wraps = true
    wordsLabel.cell?.truncatesLastVisibleLine = true
    wordsLabel.maximumNumberOfLines = AgentPaletteMetrics.attachmentCardLines
    surface.addSubview(wordsLabel)

    tagBackground.wantsLayer = true
    tagBackground.layer?.paint(AgentPaletteMetrics.attachmentTagFill)
    surface.addSubview(tagBackground)
    tagLabel.font = roundedAppFont(size: AgentPaletteMetrics.typeFootnote)
    tagLabel.textColor = PaletteInk.secondary
    tagLabel.isSelectable = false
    tagLabel.alignment = .center
    tagLabel.lineBreakMode = .byClipping
    tagLabel.stringValue = look.tag
    surface.addSubview(tagLabel)
    applyWords()
    showRestingContent(look.showsWordsAtRest)

    closeButton.button.controlSize = .small
    closeButton.button.refusesFirstResponder = true
    closeButton.button.target = self
    closeButton.button.action = #selector(didPressClose)
    closeButton.button.setAccessibilityLabel(String(localized: "Remove"))
    closeButton.isHidden = true
    addSubview(closeButton)
    NSLayoutConstraint.activate([closeTop, closeTrailing])
    placeClose()

    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    if look.isMissing { alphaValue = 0.5 }
    needsLayout = true
    loadPicture()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var isFlipped: Bool { true }
  override var allowsVibrancy: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func layout() {
    super.layout()
    surface.layer?.applyPaletteCorner(radius: corner)
    let inset = AgentPaletteMetrics.attachmentCardInset
    let width = bounds.width - inset * 2
    let tagHeight = AgentPaletteMetrics.attachmentTagHeight
    let padding = AgentPaletteMetrics.attachmentTagPadding
    let word = ceil(tagLabel.attributedStringValue.size().width)
    let tagTop = bounds.height - inset - tagHeight
    let tag = NSRect(x: inset, y: tagTop, width: min(width, word + padding * 2), height: tagHeight)
    tagBackground.frame = tag
    tagBackground.layer?.applyPaletteCorner(radius: tagHeight / 2)
    let labelHeight = ceil(tagLabel.intrinsicContentSize.height)
    tagLabel.frame = NSRect(
      x: tag.minX, y: tag.midY - labelHeight / 2, width: tag.width, height: labelHeight)
    let cellPadding = Self.labelCellPadding
    let leading = inset
    let wordsWidth = bounds.width - leading - inset
    wordsLabel.preferredMaxLayoutWidth = wordsWidth + cellPadding * 2
    wordsLabel.frame = NSRect(
      x: leading - cellPadding, y: inset - 1,
      width: wordsWidth + cellPadding * 2, height: tagTop - inset)
  }

  private static let labelCellPadding: CGFloat = 2

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea { removeTrackingArea(trackingArea) }
    let overhang = onRemove == nil ? 0 : closeOverhang
    let area = NSTrackingArea(
      rect: NSRect(
        x: 0, y: -overhang, width: bounds.width + overhang, height: bounds.height + overhang),
      options: [.activeAlways, .mouseEnteredAndExited],
      owner: self)
    addTrackingArea(area)
    trackingArea = area
  }

  /// The × stands past the card's own frame, where the hit test would never look.
  override func hitTest(_ point: NSPoint) -> NSView? {
    if !closeButton.isHidden {
      let local = convert(point, from: superview)
      if closeButton.frame.contains(local) {
        return closeButton.hitTest(convert(local, to: closeButton.superview)) ?? closeButton.button
      }
    }
    return super.hitTest(point)
  }

  override func mouseEntered(with event: NSEvent) { setHovered(true) }
  override func mouseExited(with event: NSEvent) {
    setHovered(false)
    setPressed(false)
  }

  /// A card taken out from under the pointer never hears `mouseExited`.
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard window == nil else { return }
    setHovered(false)
    setPressed(false)
  }

  private var opens: Bool { !look.isMissing && look.quote == nil }

  override func resetCursorRects() {
    if opens { addCursorRect(bounds, cursor: .pointingHand) }
  }

  override func mouseDown(with event: NSEvent) {
    guard opens else { return }
    setPressed(true)
  }

  override func mouseUp(with event: NSEvent) {
    guard isPressed else { return }
    setPressed(false)
    guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
    open()
  }

  override func accessibilityPerformPress() -> Bool {
    guard opens else { return false }
    open()
    return true
  }

  private func open() {
    if let onOpen { return onOpen() }
    if let sentURL { FileQuickLookStore.shared.show(url: sentURL, from: self) }
  }

  override func menu(for event: NSEvent) -> NSMenu? { cardMenu() ?? super.menu(for: event) }

  private func cardMenu() -> NSMenu? {
    guard let sentURL, !look.isMissing else { return nil }
    if look.quote != nil {
      guard onUse != nil else { return nil }
      let menu = NSMenu()
      menu.addItem(withTitle: String(localized: "Use in Follow-up"), action: #selector(useInFollowUp), keyEquivalent: "").target = self
      return menu
    }
    let menu = FileActions.menu(for: sentURL) { [weak self] in self?.open() }
    if onUse != nil {
      menu.addItem(.separator())
      menu.addItem(withTitle: String(localized: "Use in Follow-up"), action: #selector(useInFollowUp), keyEquivalent: "").target = self
    }
    return menu
  }

  @objc private func useInFollowUp() {
    if let sentURL { onUse?(sentURL) }
  }
  @objc private func didPressClose() { onRemove?() }

  private var helpText: String?
  override var toolTip: String? {
    get { helpText }
    set {
      helpText = newValue
      super.toolTip = nil
    }
  }

  private func setHovered(_ hovered: Bool) {
    if hovered, let helpText {
      PaletteHelpPresenter.shared.schedule(for: self, text: helpText)
    } else if !hovered {
      PaletteHelpPresenter.shared.dismiss(for: self)
    }
    let shown = hovered && !look.isMissing
    guard shown != isHovered else { return }
    isHovered = shown
    syncClose()
    guard opens else { return }
    MotionPreferences.animate(duration: Motion.quick) {
      surface.layer?.paint(shown
        ? AgentPaletteMetrics.attachmentCardHoverFill
        : AgentPaletteMetrics.attachmentCardFill)
    }
  }

  private func syncClose() {
    closeButton.isHidden = !isHovered || onRemove == nil
  }

  private func setPressed(_ pressed: Bool) {
    guard pressed != isPressed, let layer = surface.layer else { return }
    isPressed = pressed
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    MotionPreferences.springScale(layer, to: pressed ? AgentPaletteMetrics.attachmentCardPressedScale : 1)
    CATransaction.commit()
  }

  private func applyWords() {
    let inset = AgentPaletteMetrics.attachmentCardInset
    let width = bounds.width - inset * 2
    let font = roundedAppFont(size: AgentPaletteMetrics.typeMeta)
    switch look.words {
    case let .path(path):
      wordsLabel.attributedStringValue = Self.pathText(
        Self.fitted(path: path, font: font, width: width, lines: AgentPaletteMetrics.attachmentCardLines),
        font: font, ink: PaletteInk.primary)
    case let .excerpt(text):
      wordsLabel.attributedStringValue = Self.wordsText(
        text, font: font, ink: PaletteInk.secondary, breaks: .byWordWrapping)
    case let .quote(text):
      wordsLabel.attributedStringValue = Self.wordsText(
        text, font: font, ink: PaletteInk.primary, breaks: .byWordWrapping)
    }
  }

  private func showRestingContent(_ shown: Bool) {
    wordsLabel.isHidden = !shown
    tagBackground.isHidden = !shown
    tagLabel.isHidden = !shown
  }

  private func loadPicture() {
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    switch look.picture {
    case nil:
      break
    case let .file(url):
      var answeredAtOnce = true
      FileThumbnails.shared.thumbnail(
        of: url, side: AgentPaletteMetrics.attachmentThumbnailSide,
        done: { [weak self] image in self?.show(picture: image, reveals: !answeredAtOnce) },
        failed: { [weak self] in self?.showRestingContent(true) })
      answeredAtOnce = false
    case let .data(data):
      let pixels = Int(AgentPaletteMetrics.attachmentThumbnailSide * scale)
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        let image = Self.downsampled(data, maxPixels: pixels)
        DispatchQueue.main.async {
          MainActor.assumeIsolated {
            guard let self else { return }
            if let image { self.show(picture: image, reveals: true) } else { self.showRestingContent(true) }
          }
        }
      }
    }
  }

  nonisolated private static func downsampled(_ data: Data, maxPixels: Int) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(source, 0, [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPixels,
    ] as CFDictionary)
  }

  private func show(picture image: CGImage, reveals: Bool) {
    guard let layer = thumbnail.layer else { return }
    layer.contents = image
    showRestingContent(false)
    guard reveals, window?.isVisible == true, !MotionPreferences.reduceMotion,
          let reveal = PaletteRevealView.make(image: image, cornerRadius: corner) else { return }
    reveal.frame = surface.bounds
    reveal.autoresizingMask = [.width, .height]
    surface.addSubview(reveal)
    layer.opacity = 0
    reveal.finished = { [weak self, weak reveal] in
      self?.thumbnail.layer?.opacity = 1
      reveal?.removeFromSuperview()
    }
    reveal.start()
  }

  func playEntrance() {
    guard !MotionPreferences.reduceMotion, let layer = surface.layer else { return }
    let scale = CABasicAnimation(keyPath: "transform")
    scale.fromValue = NSValue(caTransform3D: Motion.centredScale(
      AgentPaletteMetrics.attachmentCardAppearScale, size: layer.bounds.size))
    scale.toValue = NSValue(caTransform3D: CATransform3DIdentity)
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = 0
    fade.toValue = 1
    let group = CAAnimationGroup()
    group.animations = [scale, fade]
    group.duration = AgentPaletteMetrics.attachmentCardAppearDuration
    group.timingFunction = Motion.emphasizedCurve
    layer.add(group, forKey: "entrance")
  }

  func playExit(completion: @escaping @MainActor () -> Void) {
    guard !MotionPreferences.reduceMotion, let layer = surface.layer else { return completion() }
    closeButton.isHidden = true
    CATransaction.begin()
    CATransaction.setCompletionBlock {
      MainActor.assumeIsolated(completion)
    }
    let scale = CABasicAnimation(keyPath: "transform")
    scale.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
    scale.toValue = NSValue(caTransform3D: Motion.centredScale(
      AgentPaletteMetrics.attachmentCardAppearScale, size: layer.bounds.size))
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = 1
    fade.toValue = 0
    let group = CAAnimationGroup()
    group.animations = [scale, fade]
    group.duration = Motion.quick
    group.timingFunction = Motion.standardCurve
    group.fillMode = .forwards
    group.isRemovedOnCompletion = false
    layer.add(group, forKey: "exit")
    CATransaction.commit()
  }

  func snapshot() -> NSImage? {
    guard let bitmap = surface.bitmapImageRepForCachingDisplay(in: surface.bounds) else { return nil }
    surface.cacheDisplay(in: surface.bounds, to: bitmap)
    let image = NSImage(size: surface.bounds.size)
    image.addRepresentation(bitmap)
    return image
  }
}

private final class CardSurface: NSView {
  override var isFlipped: Bool { true }
  override var allowsVibrancy: Bool { false }
}

extension PromptAttachmentCard: KeyStopping {
  var looksInside: Bool { false }

  var keyStops: [KeyStop] {
    guard opens || onRemove != nil || cardMenu() != nil else { return [] }
    return [KeyStop(self, menu: { [weak self] in self?.cardMenu() }, light: { [weak self] in self?.setHovered($0) })]
  }
}
