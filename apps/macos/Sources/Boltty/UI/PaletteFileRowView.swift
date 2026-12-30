import AppKit
import Quartz
import QuickLookThumbnailing
import UniformTypeIdentifiers

final class PaletteFileRowView: NSView {
  var onPreview: ((URL) -> Void)?
  var onReveal: ((URL) -> Void)?
  var onUse: ((URL) -> Void)? {
    didSet { useButton.isHidden = onUse == nil || isMissing }
  }

  private let url: URL
  private var isMissing: Bool = false

  private let icon = NSImageView()
  private let tile = NSView()
  private let thumbnail = NSView()
  private let nameLabel = NSTextField(labelWithString: "")
  private let sizeLabel = NSTextField(labelWithString: "")
  private let previewButton = PaletteIconButton()
  private let revealButton = PaletteIconButton()
  private let useButton = PaletteIconButton()
  private let background = NSView()
  private var actions: NSStackView!
  private var trackingArea: NSTrackingArea?
  private var isHovered = false
  private var isPressed = false

  var isDimmedForTesting: Bool { alphaValue < 1 }
  var showsThumbnailForTesting: Bool { thumbnail.layer?.contents != nil }
  var displayedNameForTesting: String { nameLabel.stringValue }
  var displayedSizeForTesting: String { sizeLabel.stringValue }
  var previewButtonForTesting: NSButton { previewButton }
  var revealButtonForTesting: NSButton { revealButton }
  var useButtonForTesting: NSButton { useButton }

  init(path: String, name: String? = nil) {
    self.url = URL(fileURLWithPath: path)
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false

    let exists = FileManager.default.fileExists(atPath: path)
    isMissing = !exists

    icon.translatesAutoresizingMaskIntoConstraints = false
    icon.image = NSWorkspace.shared.icon(forFile: path)
    icon.imageScaling = .scaleProportionallyDown

    nameLabel.translatesAutoresizingMaskIntoConstraints = false
    nameLabel.font = appFont(size: AgentPaletteMetrics.previewFileNameFontSize)
    nameLabel.textColor = PaletteInk.primary
    nameLabel.stringValue = name ?? url.lastPathComponent
    nameLabel.lineBreakMode = .byTruncatingMiddle
    nameLabel.isSelectable = false
    nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    nameLabel.toolTip = path

    sizeLabel.translatesAutoresizingMaskIntoConstraints = false
    sizeLabel.font = appFont(size: AgentPaletteMetrics.previewFileSizeFontSize)
    sizeLabel.textColor = PaletteInk.secondary
    sizeLabel.stringValue = exists ? Self.detail(ofPath: path) : String(localized: "No longer on disk")
    sizeLabel.setContentHuggingPriority(.required, for: .horizontal)
    sizeLabel.isSelectable = false

    makeButton(
      previewButton,
      icon: .eye,
      description: String(localized: "Preview file"),
      identifier: "boltty.ask.chat.file.preview",
      tooltip: String(localized: "Quick Look"),
      action: #selector(didPressPreview)
    )
    makeButton(
      revealButton,
      icon: .folder,
      description: String(localized: "Reveal file in Finder"),
      identifier: "boltty.ask.chat.file.reveal",
      tooltip: String(localized: "Show in Finder"),
      action: #selector(didPressReveal)
    )
    makeButton(
      useButton,
      icon: .plus,
      description: String(localized: "Use file in a follow-up"),
      identifier: "boltty.ask.chat.file.use",
      tooltip: String(localized: "Use in Follow-up"),
      action: #selector(didPressUse)
    )

    wantsLayer = true
    background.translatesAutoresizingMaskIntoConstraints = false
    background.wantsLayer = true
    background.layer?.paint(AgentPaletteMetrics.previewFileCardFill)
    addSubview(background)
    tile.translatesAutoresizingMaskIntoConstraints = false
    tile.wantsLayer = true
    tile.layer?.paint(AgentPaletteMetrics.previewFileIconTileFill)
    tile.addSubview(icon)
    thumbnail.translatesAutoresizingMaskIntoConstraints = false
    thumbnail.wantsLayer = true
    thumbnail.layer?.contentsGravity = .resizeAspectFill
    thumbnail.layer?.masksToBounds = true
    tile.addSubview(thumbnail)
    let words = NSStackView(views: [nameLabel, sizeLabel])
    words.orientation = .vertical
    words.alignment = .leading
    words.spacing = 1
    words.setClippingResistancePriority(.defaultLow, for: .horizontal)
    actions = NSStackView(views: [previewButton, revealButton, useButton])
    actions.orientation = .horizontal
    actions.spacing = 2
    actions.isHidden = true
    let row = NSStackView(views: [tile, words, actions])
    row.translatesAutoresizingMaskIntoConstraints = false
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 6
    row.setCustomSpacing(10, after: tile)
    row.distribution = .fill
    words.setHuggingPriority(.init(1), for: .horizontal)
    words.setContentHuggingPriority(.init(1), for: .horizontal)
    row.setClippingResistancePriority(.defaultLow, for: .horizontal)
    background.addSubview(row)

    let inset = AgentPaletteMetrics.previewFileCardInset
    thumbnailInset = [
      thumbnail.leadingAnchor.constraint(equalTo: tile.leadingAnchor),
      tile.trailingAnchor.constraint(equalTo: thumbnail.trailingAnchor),
      thumbnail.topAnchor.constraint(equalTo: tile.topAnchor),
      tile.bottomAnchor.constraint(equalTo: thumbnail.bottomAnchor),
    ]
    NSLayoutConstraint.activate(thumbnailInset)
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewFileRowHeight),
      background.leadingAnchor.constraint(equalTo: leadingAnchor),
      background.trailingAnchor.constraint(equalTo: trailingAnchor),
      background.topAnchor.constraint(equalTo: topAnchor),
      background.bottomAnchor.constraint(equalTo: bottomAnchor),
      row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
      row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
      row.topAnchor.constraint(equalTo: topAnchor),
      row.bottomAnchor.constraint(equalTo: bottomAnchor),
      tile.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewFileIconTileSize),
      tile.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewFileIconTileSize),
      icon.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
      icon.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
      icon.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewFileIconSize),
      icon.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewFileIconSize),
      previewButton.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewFileButtonSize),
      previewButton.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewFileButtonSize),
      revealButton.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewFileButtonSize),
      revealButton.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewFileButtonSize),
      useButton.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewFileButtonSize),
      useButton.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewFileButtonSize),
    ])

    onPreview = { [weak self] in FileQuickLookStore.shared.show(url: $0, from: self?.thumbnail ?? self) }
    onReveal = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }

    if isMissing {
      alphaValue = 0.5
      previewButton.isEnabled = false
      revealButton.isEnabled = false
      useButton.isHidden = true
    }

    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel("\(nameLabel.stringValue), \(sizeLabel.stringValue)")

    if exists {
      FileThumbnails.shared.thumbnail(of: url, done: { [weak self] image in
        self?.showThumbnail(image)
      })
    }
  }

  private var thumbnailInset: [NSLayoutConstraint] = []
  private var showsPage = false

  private func showThumbnail(_ image: CGImage) {
    guard let layer = thumbnail.layer, layer.contents == nil else { return }
    layer.contents = image
    icon.isHidden = true
    let isPage = UTType(filenameExtension: url.pathExtension)?.conforms(to: .pdf) == true
    if isPage {
      showsPage = true
      needsLayout = true
      layer.contentsGravity = .resizeAspect
      layer.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1)
      for edge in thumbnailInset { edge.constant = AgentPaletteMetrics.previewFilePageInset }
      layer.backgroundColor = nil
    }
    guard window?.isVisible == true else { return }
    if !isPage, !MotionPreferences.reduceMotion, tile.bounds.width > 1,
       let reveal = PaletteRevealView.make(
         image: image, cornerRadius: AgentPaletteMetrics.previewFileIconTileCornerRadius) {
      reveal.frame = tile.bounds
      reveal.autoresizingMask = [.width, .height]
      tile.addSubview(reveal)
      layer.opacity = 0
      reveal.finished = { [weak self, weak reveal] in
        self?.thumbnail.layer?.opacity = 1
        reveal?.removeFromSuperview()
      }
      reveal.start()
      return
    }
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = 0
    fade.toValue = 1
    fade.duration = Motion.standard
    fade.timingFunction = Motion.emphasizedCurve
    layer.add(fade, forKey: "thumbnail")
  }


  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layout() {
    super.layout()
    background.layer?.applyPaletteCorner(radius: AgentPaletteMetrics.previewFileCardCornerRadius)
    tile.layer?.applyPaletteCorner(radius: AgentPaletteMetrics.previewFileIconTileCornerRadius)
    thumbnail.layer?.applyPaletteCorner(radius: showsPage ? 0 : AgentPaletteMetrics.previewFileIconTileCornerRadius)
  }

  private func makeButton(
    _ button: PaletteIconButton,
    icon: BolttyIcon,
    description: String,
    identifier: String,
    tooltip: String,
    action: Selector
  ) {
    button.translatesAutoresizingMaskIntoConstraints = false
    button.isBordered = false
    button.title = ""
    button.imagePosition = .imageOnly
    button.image = icon.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewFileGlyphPointSize), description: description)
    button.contentTintColor = PaletteInk.solid
    button.restingTint = PaletteInk.secondary
    button.hoverTint = PaletteInk.solid
    button.target = self
    button.action = action
    button.toolTip = tooltip
    button.setAccessibilityIdentifier(identifier)
    button.setAccessibilityLabel(description)
  }

  static func detail(ofPath path: String) -> String {
    let url = URL(fileURLWithPath: path)
    let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
    if values?.isDirectory == true { return String(localized: "Folder") }
    let size = values?.fileSize.map {
      ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)
    }
    return size ?? kindWord(ofPath: path) ?? ""
  }

  static func kindWord(ofPath path: String) -> String? {
    let url = URL(fileURLWithPath: path)
    if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { return "Folder" }
    let kind = url.pathExtension.uppercased()
    return kind.isEmpty ? nil : kind
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea { removeTrackingArea(trackingArea) }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingArea = area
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

  override func mouseDown(with event: NSEvent) {
    guard !isMissing else { return }
    setPressed(true)
  }

  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

  override func mouseUp(with event: NSEvent) {
    guard isPressed else { return }
    setPressed(false)
    if bounds.contains(convert(event.locationInWindow, from: nil)) { didPressPreview() }
  }

  override func accessibilityPerformPress() -> Bool {
    guard !isMissing else { return false }
    didPressPreview()
    return true
  }

  func setHoveredForTesting(_ hovered: Bool) { setHovered(hovered) }

  private func setHovered(_ hovered: Bool) {
    let shown = hovered && !isMissing
    guard shown != isHovered else { return }
    isHovered = shown
    actions.isHidden = !shown
    MotionPreferences.animate(duration: Motion.quick) {
      background.layer?.paint(shown
        ? AgentPaletteMetrics.previewFileCardHoverFill
        : AgentPaletteMetrics.previewFileCardFill)
    }
  }

  private func setPressed(_ pressed: Bool) {
    guard pressed != isPressed, let layer = background.layer else { return }
    isPressed = pressed
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    MotionPreferences.springScale(
      layer, to: pressed ? AgentPaletteMetrics.rowPressedScale : 1)
    CATransaction.commit()
  }

  @objc private func didPressPreview() { onPreview?(url) }
  @objc private func didPressReveal() { onReveal?(url) }

  override func menu(for event: NSEvent) -> NSMenu? { fileMenu() }

  private func fileMenu() -> NSMenu {
    let menu = FileActions.menu(for: url) { [weak self] in
      guard let self else { return }
      self.onPreview?(self.url)
    }
    if let onUse, !isMissing {
      menu.addItem(.separator())
      menu.addItem(WorkingDirectoryMenuItem(title: String(localized: "Use in Follow-up")) { [url] in onUse(url) })
    }
    return menu
  }
  @objc private func didPressUse() { onUse?(url) }
}

extension PaletteFileRowView: KeyStopping {
  var looksInside: Bool { false }

  var keyStops: [KeyStop] {
    guard !isMissing else { return [] }
    let light = { [weak self] (lit: Bool) in
      guard let self else { return }
      self.setHovered(lit)
    }
    let menu = { [weak self] in self?.fileMenu() }
    let row = KeyStop(self, leads: true, menu: menu, light: light)
    return [row] + [previewButton, revealButton, useButton].filter { !$0.isHidden }.map { button in
      var stop = KeyStop(button: button, light: light)
      stop.menu = menu
      return stop
    }
  }
}

@MainActor
final class FileQuickLookStore: NSObject, @preconcurrency QLPreviewPanelDataSource {
  static let shared = FileQuickLookStore()
  private var url: URL?

  func show(url: URL, from source: NSView? = nil, crop: CGRect? = nil, grows: Bool = true) {
    if let source, let host = source.window?.contentView as? LightboxHosting {
      guard FileManager.default.fileExists(atPath: url.path) else { return NSSound.beep() }
      let content: PaletteLightboxView.Content
      if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true,
         let image = PaletteLightboxView.picture(at: url) {
        content = .picture(image)
      } else {
        content = .document(url)
      }
      if host.showLightbox(
        content, named: url.lastPathComponent, file: url, from: grows ? source : NSView(), crop: crop) { return }
    }
    self.url = url
    guard let panel = QLPreviewPanel.shared() else { return }
    panel.dataSource = self
    panel.makeKeyAndOrderFront(nil)
  }

  func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { url == nil ? 0 : 1 }

  func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
    url as NSURL?
  }
}

@MainActor
final class FileThumbnails {
  static let shared = FileThumbnails()

  private let cache = NSCache<NSString, CGImage>()
  private var waiting: [String: [(CGImage?) -> Void]] = [:]
  var generate: (URL, CGSize, CGFloat, @escaping @Sendable (CGImage?) -> Void) -> Void = { url, size, scale, done in
    let request = QLThumbnailGenerator.Request(
      fileAt: url, size: size, scale: scale, representationTypes: .thumbnail)
    QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
      done(representation?.cgImage)
    }
  }

  static func wantsThumbnail(_ url: URL) -> Bool {
    guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
    return type.conforms(to: .image) || type.conforms(to: .pdf) || type.conforms(to: .movie)
  }

  func thumbnail(
    of url: URL,
    side: CGFloat = AgentPaletteMetrics.previewFileIconTileSize,
    done: @escaping (CGImage) -> Void,
    failed: @escaping () -> Void = {}
  ) {
    guard Self.wantsThumbnail(url) else { return failed() }
    let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
      .contentModificationDate?.timeIntervalSince1970 ?? 0
    let key = "\(url.path)#\(modified)#\(side)"
    if let image = cache.object(forKey: key as NSString) { return done(image) }
    let answer: (CGImage?) -> Void = { image in
      if let image { done(image) } else { failed() }
    }
    if waiting[key] != nil {
      waiting[key]?.append(answer)
      return
    }
    waiting[key] = [answer]
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    generate(url, CGSize(width: side, height: side), scale) { image in
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          let callbacks = FileThumbnails.shared.waiting.removeValue(forKey: key) ?? []
          if let image { FileThumbnails.shared.cache.setObject(image, forKey: key as NSString) }
          callbacks.forEach { $0(image) }
        }
      }
    }
  }
}

@MainActor
protocol LightboxSource: NSView {
  var lightboxFile: URL? { get }
}

extension PaletteFileRowView: LightboxSource {
  var lightboxFile: URL? { url }
}

extension PromptAttachmentCard: LightboxSource {}

extension PaletteAskedRegionView: LightboxSource {
  var lightboxFile: URL? { URL(fileURLWithPath: regionPath) }
}

@MainActor
protocol LightboxHosting: AnyObject {
  func showLightbox(
    _ content: PaletteLightboxView.Content, named name: String, file: URL?, from source: NSView, crop: CGRect?
  ) -> Bool
}

final class PaletteLightboxView: NSView {
  enum Content {
    case picture(CGImage)
    case document(URL)
  }

  struct GalleryItem {
    let file: URL
    weak var source: NSView?
  }

  private let backdrop = NSView()
  private var document: QLPreviewView?
  private let picture = NSView()
  private var file: URL?
  private var name: String
  private let caption = NSTextField(labelWithString: "")
  private let captionPill = NSView()
  private let actions = NSStackView()
  private weak var source: NSView? {
    didSet { if oldValue !== source { oldValue?.alphaValue = 1; leaveSourceEmpty() } }
  }
  private var emptiesSource = false
  private let room: CGRect
  private let scale: CGFloat
  private var natural: CGSize
  private var crop: CGRect
  private var gallery: [GalleryItem] = []
  private var index = 0
  private var zoom: CGFloat = 1
  private var pan = CGPoint.zero
  private var dragStart: (point: CGPoint, pan: CGPoint)?
  private(set) var isClosing = false
  var onClosed: (() -> Void)?

  static func picture(at url: URL) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: AgentPaletteMetrics.lightboxMaxPixels,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }

  static func isPicture(_ url: URL) -> Bool {
    UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
  }

  init(
    content: Content, named name: String, file: URL? = nil, source: NSView, room: CGRect, scale: CGFloat,
    crop: CGRect? = nil
  ) {
    self.source = source
    self.file = file
    self.name = name
    self.scale = scale
    let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
    let part = crop?.intersection(whole) ?? whole
    self.crop = part.width > 0 && part.height > 0
      ? CGRect(x: part.minX, y: 1 - part.maxY, width: part.width, height: part.height) : whole
    self.room = room
    switch content {
    case let .picture(image):
      natural = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    case let .document(url):
      natural = Self.documentSize(of: url)
    }
    super.init(frame: .zero)
    appearance = NSAppearance(named: .darkAqua)
    wantsLayer = true
    backdrop.wantsLayer = true
    backdrop.layer?.backgroundColor = NSColor.black.withAlphaComponent(AgentPaletteMetrics.lightboxDim).cgColor
    backdrop.alphaValue = 0
    backdrop.autoresizingMask = [.width, .height]
    addSubview(backdrop)
    picture.wantsLayer = true
    switch content {
    case let .picture(image):
      picture.layer?.contents = image
      picture.layer?.contentsGravity = .resizeAspect
    case let .document(url):
      picture.layer?.backgroundColor = NSColor.black.cgColor
      if let preview = QLPreviewView(frame: .zero, style: .normal) {
        preview.autoresizingMask = [.width, .height]
        preview.autostarts = true
        preview.previewItem = url as NSURL
        picture.addSubview(preview)
        document = preview
      }
    }
    picture.layer?.cornerCurve = .continuous
    picture.layer?.cornerRadius = AgentPaletteMetrics.lightboxCorner
    picture.layer?.masksToBounds = true
    addSubview(picture)
    caption.font = appFont(size: AgentPaletteMetrics.typeMeta, weight: .medium)
    caption.textColor = PaletteInk.primary
    caption.alignment = .center
    caption.lineBreakMode = .byTruncatingMiddle
    caption.maximumNumberOfLines = 1
    caption.isSelectable = false
    captionPill.wantsLayer = true
    captionPill.layer?.paint(ColorScale.neutral.color(800))
    captionPill.alphaValue = 0
    captionPill.addSubview(caption)
    addSubview(captionPill)
    if file != nil {
      actions.orientation = .horizontal
      actions.spacing = AgentPaletteMetrics.lightboxActionSpacing
      actions.alphaValue = 0
      addSubview(actions)
      buildActions()
    }
    syncCaption()
    setAccessibilityElement(true)
    setAccessibilityRole(document == nil ? .image : .group)
    setAccessibilityLabel(name)
    setAccessibilityIdentifier("boltty.ask.chat.lightbox")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func showGallery(_ items: [GalleryItem]) {
    guard document == nil, let file, items.count > 1,
          let at = items.firstIndex(where: { $0.file.standardizedFileURL == file.standardizedFileURL })
    else { return }
    gallery = items
    index = at
    syncCaption()
  }

  private func buildActions() {
    guard let file else { return }
    var views: [NSView] = []
    let open = GlassPillButton.titled(FileActions.openTitle(for: file))
    open.button.target = self
    open.button.action = #selector(openFile)
    open.button.setAccessibilityIdentifier("boltty.ask.chat.lightbox.open")
    views.append(open)
    let reveal = GlassPillButton.titled(WorkingDirectoryMenu.showInFinderTitle)
    reveal.button.target = self
    reveal.button.action = #selector(revealFile)
    reveal.button.setAccessibilityIdentifier("boltty.ask.chat.lightbox.reveal")
    views.append(reveal)
    if document == nil {
      let copy = GlassPillButton.titled(String(
        localized: "lightbox.copy", defaultValue: "Copy", comment: "Copies the picture shown over the panel"))
      copy.button.target = self
      copy.button.action = #selector(copyPicture)
      views.append(copy)
    }
    let share = GlassPillButton.titled(String(localized: "Share…"))
    share.button.target = self
    share.button.action = #selector(shareFile(_:))
    views.append(share)
    for case let pill as GlassPillButton in views {
      pill.button.tracksInAnyWindow = true
      pill.button.restingBackground = AgentPaletteMetrics.lightboxActionFill
      pill.button.hoverBackground = AgentPaletteMetrics.lightboxActionHoverFill
    }
    actions.setViews(views, in: .center)
  }

  private func syncCaption() {
    var parts = [name]
    if let file { parts.append(PaletteFileRowView.detail(ofPath: file.path)) }
    if gallery.count > 1 {
      parts.append(String(
        localized: "\(index + 1) of \(gallery.count)", comment: "Which picture of how many, over the picture shown"))
    }
    caption.stringValue = parts.filter { !$0.isEmpty }.joined(separator: "   ")
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    let inside = convert(point, from: superview)
    if !isClosing, file != nil, actions.frame.contains(inside) {
      return super.hitTest(point) ?? self
    }
    if !isClosing, document != nil, picture.frame.contains(inside) {
      return super.hitTest(point) ?? self
    }
    return self
  }

  @objc private func openFile() {
    guard let file else { return }
    FileActions.open(file)
    close()
  }

  @objc private func revealFile() {
    guard let file else { return }
    FileActions.reveal(file)
    close()
  }

  @objc func copyPicture() {
    guard let file, document == nil, let image = NSImage(contentsOf: file) else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.writeObjects([image, file as NSURL])
  }

  @objc private func shareFile(_ sender: NSButton) {
    guard let file else { return }
    NSSharingServicePicker(items: [file]).show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
  }

  private static func documentSize(of url: URL) -> CGSize {
    let type = UTType(filenameExtension: url.pathExtension)
    if type?.conforms(to: .pdf) == true,
       let page = PDFDocument(url: url)?.page(at: 0) {
      let box = page.bounds(for: .cropBox)
      let turned = page.rotation % 180 != 0
      return turned ? CGSize(width: box.height, height: box.width) : box.size
    }
    if type?.conforms(to: .movie) == true || type?.conforms(to: .video) == true {
      if let item = MDItemCreateWithURL(nil, url as CFURL),
         let width = MDItemCopyAttribute(item, kMDItemPixelWidth) as? Double,
         let height = MDItemCopyAttribute(item, kMDItemPixelHeight) as? Double,
         width > 0, height > 0 {
        return CGSize(width: width, height: height)
      }
      return CGSize(width: 16, height: 9)
    }
    return AgentPaletteMetrics.lightboxDocumentSize
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    guard document == nil, !isClosing, picture.frame.contains(point) else {
      if event.clickCount < 2 { close() }
      return
    }
    if event.clickCount == 2 {
      toggleActualSize(at: point)
      return
    }
    dragStart = (point, pan)
  }

  override func mouseDragged(with event: NSEvent) {
    guard let dragStart, zoom > 1 else { return }
    let point = convert(event.locationInWindow, from: nil)
    pan = CGPoint(x: dragStart.pan.x + point.x - dragStart.point.x, y: dragStart.pan.y + point.y - dragStart.point.y)
    applyZoom(animated: false)
  }

  override func mouseUp(with event: NSEvent) { dragStart = nil }

  override func rightMouseDown(with event: NSEvent) {
    guard let file, !isClosing else { return close() }
    NSMenu.popUpContextMenu(FileActions.menu(for: file), with: event, for: self)
  }

  override func otherMouseDown(with event: NSEvent) { close() }

  override func scrollWheel(with event: NSEvent) {
    guard zoom > 1, !isClosing else { return }
    pan = CGPoint(x: pan.x + event.scrollingDeltaX, y: pan.y - event.scrollingDeltaY)
    applyZoom(animated: false)
  }

  override func magnify(with event: NSEvent) {
    zoom(by: 1 + event.magnification, animated: false)
  }

  override func accessibilityPerformPress() -> Bool {
    close()
    return true
  }

  override func resetCursorRects() {
    addCursorRect(bounds, cursor: .arrow)
  }

  private var fitted: CGRect {
    var space = room.insetBy(dx: AgentPaletteMetrics.lightboxMargin, dy: AgentPaletteMetrics.lightboxMargin)
    space.size.height -= AgentPaletteMetrics.lightboxCaptionHeight + AgentPaletteMetrics.lightboxActionGap
    if file != nil {
      let bar = AgentPaletteMetrics.paletteWordButtonHeight + AgentPaletteMetrics.lightboxActionGap
      space.origin.y += bar
      space.size.height -= bar
    }
    guard natural.width > 0, natural.height > 0, space.width > 0, space.height > 0 else { return space }
    let largest = min(space.width / natural.width, space.height / natural.height)
    let s = document == nil ? min(1, largest) : largest
    let size = CGSize(width: max(1, (natural.width * s).rounded()), height: max(1, (natural.height * s).rounded()))
    return CGRect(x: (space.midX - size.width / 2).rounded(), y: (space.midY - size.height / 2).rounded(),
                  width: size.width, height: size.height)
  }

  private var actualZoom: CGFloat {
    let fit = fitted
    guard fit.width > 0 else { return 1 }
    return max(1, natural.width / fit.width)
  }

  private func zoomedFrame() -> CGRect {
    let fit = fitted
    guard zoom > 1 else { return fit }
    let size = CGSize(width: fit.width * zoom, height: fit.height * zoom)
    let slackX = max(0, (size.width - fit.width) / 2)
    let slackY = max(0, (size.height - fit.height) / 2)
    pan = CGPoint(x: min(slackX, max(-slackX, pan.x)), y: min(slackY, max(-slackY, pan.y)))
    return CGRect(
      x: (fit.midX - size.width / 2 + pan.x).rounded(), y: (fit.midY - size.height / 2 + pan.y).rounded(),
      width: size.width.rounded(), height: size.height.rounded())
  }

  func zoom(by factor: CGFloat, animated: Bool = true) {
    guard document == nil, !isClosing else { return }
    zoom = min(AgentPaletteMetrics.lightboxMaxZoom * actualZoom, max(1, zoom * factor))
    if zoom == 1 { pan = .zero }
    applyZoom(animated: animated)
  }

  func resetZoom() {
    guard zoom != 1 else { return }
    zoom = 1
    pan = .zero
    applyZoom(animated: true)
  }

  private func toggleActualSize(at point: CGPoint) {
    if zoom > 1 { return resetZoom() }
    let target = max(actualZoom, AgentPaletteMetrics.lightboxDoubleClickZoom)
    let fit = fitted
    pan = CGPoint(x: (fit.midX - point.x) * (target - 1), y: (fit.midY - point.y) * (target - 1))
    zoom = target
    applyZoom(animated: true)
  }

  private func applyZoom(animated: Bool) {
    let target = zoomedFrame()
    let chrome: CGFloat = zoom > 1 ? 0 : 1
    guard animated, !MotionPreferences.reduceMotion else {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      picture.frame = target
      captionPill.alphaValue = chrome
      actions.alphaValue = chrome
      CATransaction.commit()
      return
    }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Motion.scaled(AgentPaletteMetrics.lightboxDuration)
      context.timingFunction = Motion.emphasizedCurve
      context.allowsImplicitAnimation = true
      picture.animator().frame = target
      captionPill.animator().alphaValue = chrome
      actions.animator().alphaValue = chrome
    }
  }

  @discardableResult
  func step(_ delta: Int) -> Bool {
    guard !isClosing, gallery.count > 1 else { return false }
    let next = (index + delta + gallery.count) % gallery.count
    let item = gallery[next]
    guard let image = Self.picture(at: item.file) else { return false }
    index = next
    file = item.file
    name = item.file.lastPathComponent
    source = item.source
    crop = Self.whole
    natural = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    zoom = 1
    pan = .zero
    if let layer = picture.layer {
      layer.removeAnimation(forKey: "contentsRect")
      layer.contentsRect = Self.whole
      if !MotionPreferences.reduceMotion {
        let fade = CATransition()
        fade.type = .fade
        fade.duration = Motion.scaled(AgentPaletteMetrics.lightboxStepDuration)
        layer.add(fade, forKey: "step")
      }
      layer.contents = image
    }
    syncCaption()
    setAccessibilityLabel(name)
    buildActions()
    let target = fitted
    placeChrome(around: target)
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Motion.scaled(MotionPreferences.reduceMotion ? 0 : AgentPaletteMetrics.lightboxDuration)
      context.timingFunction = Motion.emphasizedCurve
      context.allowsImplicitAnimation = true
      picture.animator().frame = target
      captionPill.animator().alphaValue = 1
      actions.animator().alphaValue = 1
    }
    return true
  }

  private func placeChrome(around target: CGRect) {
    let wordsHeight = ceil(caption.intrinsicContentSize.height), inset = AgentPaletteMetrics.lightboxCaptionInset
    let height = AgentPaletteMetrics.lightboxCaptionHeight
    let width = min(
      room.width - AgentPaletteMetrics.lightboxMargin * 2, PaletteChangeSummaryView.fullWidth(of: caption) + 2 * inset)
    captionPill.frame = CGRect(
      x: (target.midX - width / 2).rounded(), y: (target.maxY + AgentPaletteMetrics.lightboxActionGap).rounded(),
      width: width, height: height)
    captionPill.layer?.applyPaletteCorner(radius: height / 2)
    // Given only the width it measures, a label cuts a name that fits.
    caption.frame = CGRect(
      x: inset / 2, y: ((height - wordsHeight) / 2).rounded(), width: width - inset, height: wordsHeight)
    if file != nil {
      let size = actions.fittingSize
      actions.frame = CGRect(
        x: (target.midX - size.width / 2).rounded(),
        y: (target.minY - AgentPaletteMetrics.lightboxActionGap - size.height).rounded(),
        width: size.width, height: size.height)
    }
  }

  private var sourceFrame: CGRect? {
    guard let source, let from = source.window, from.isVisible, let to = window,
          !source.isHiddenOrHasHiddenAncestor, !source.visibleRect.isEmpty else { return nil }
    let screen = from.convertToScreen(source.convert(source.bounds, to: nil))
    let frame = convert(to.convertFromScreen(screen), from: nil)
    let shown = CGSize(width: natural.width * crop.width, height: natural.height * crop.height)
    guard frame.width > 0, frame.height > 0, shown.width > 0, shown.height > 0 else { return nil }
    let s = min(frame.width / shown.width, frame.height / shown.height)
    let size = CGSize(width: shown.width * s, height: shown.height * s)
    return CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                  width: size.width, height: size.height)
  }

  func open() {
    backdrop.frame = bounds
    let target = fitted
    let start = zooms ? sourceFrame : nil
    picture.frame = start ?? target
    picture.alphaValue = start == nil ? 0 : 1
    emptiesSource = start != nil
    leaveSourceEmpty()
    placeChrome(around: target)
    if start != nil { uncrop(from: crop, to: Self.whole, duration: AgentPaletteMetrics.lightboxDuration) }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Motion.scaled(AgentPaletteMetrics.lightboxDuration)
      context.timingFunction = Motion.emphasizedCurve
      context.allowsImplicitAnimation = true
      backdrop.animator().alphaValue = 1
      actions.animator().alphaValue = 1
      captionPill.animator().alphaValue = 1
      picture.animator().alphaValue = 1
      picture.animator().frame = target
    }
  }

  func close(animated: Bool = true) {
    guard !isClosing else { return finish() }
    isClosing = true
    guard animated else { return finish() }
    let duration = Motion.scaled(AgentPaletteMetrics.lightboxDuration * 0.8)
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(duration + AgentPaletteMetrics.lightboxCloseGrace))
      self?.finish()
    }
    let back = zooms ? sourceFrame : nil
    if back != nil { uncrop(from: Self.whole, to: crop, duration: AgentPaletteMetrics.lightboxDuration * 0.8) }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = duration
      context.timingFunction = Motion.emphasizedCurve
      context.allowsImplicitAnimation = true
      backdrop.animator().alphaValue = 0
      actions.animator().alphaValue = 0
      captionPill.animator().alphaValue = 0
      if let back { picture.animator().frame = back } else { picture.animator().alphaValue = 0 }
    } completionHandler: { [weak self] in
      MainActor.assumeIsolated { self?.finish() }
    }
  }

  private static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)

  private var zooms: Bool { document == nil && !MotionPreferences.reduceMotion }

  private func uncrop(from: CGRect, to: CGRect, duration: TimeInterval) {
    guard let layer = picture.layer, from != to else { return }
    let move = CABasicAnimation(keyPath: "contentsRect")
    move.fromValue = NSValue(rect: from)
    move.toValue = NSValue(rect: to)
    move.duration = Motion.scaled(duration)
    move.timingFunction = Motion.emphasizedCurve
    layer.contentsRect = to
    layer.add(move, forKey: "contentsRect")
  }

  private var isFinished = false

  private func leaveSourceEmpty() {
    guard emptiesSource, !isFinished else { return }
    source?.alphaValue = 0
  }

  private func finish() {
    guard !isFinished else { return }
    isFinished = true
    source?.alphaValue = 1
    document?.close()
    onClosed?()
  }
}

@MainActor
enum FileActions {
  static func defaultApp(for file: URL) -> URL? {
    NSWorkspace.shared.urlForApplication(toOpen: file)
  }

  static func appName(_ app: URL) -> String {
    FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
  }

  static func openTitle(for file: URL) -> String {
    guard !isFolder(file), let app = defaultApp(for: file) else { return String(localized: "Open") }
    let name = appName(app)
    return String(localized: "Open in \(name)")
  }

  static func isFolder(_ file: URL) -> Bool {
    var folder: ObjCBool = false
    return FileManager.default.fileExists(atPath: file.path, isDirectory: &folder) && folder.boolValue
  }

  static func open(_ file: URL) {
    guard FileManager.default.fileExists(atPath: file.path) else { return NSSound.beep() }
    NSWorkspace.shared.open(file)
  }

  static func open(_ file: URL, with app: URL) {
    NSWorkspace.shared.open([file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
  }

  static func reveal(_ file: URL) {
    guard FileManager.default.fileExists(atPath: file.path) else { return NSSound.beep() }
    NSWorkspace.shared.activateFileViewerSelecting([file])
  }

  static func copyPath(_ file: URL) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(file.path, forType: .string)
  }

  static func items(for file: URL, quickLook: (() -> Void)? = nil) -> [NSMenuItem] {
    let exists = FileManager.default.fileExists(atPath: file.path)
    var items: [NSMenuItem] = []
    if let quickLook, !isFolder(file) {
      items.append(WorkingDirectoryMenuItem(title: String(localized: "Quick Look"), handler: quickLook))
    }
    items.append(WorkingDirectoryMenuItem(title: openTitle(for: file)) { open(file) })
    if !isFolder(file) {
      let others = otherApps(for: file)
      if !others.isEmpty {
        let openWith = NSMenuItem(title: String(localized: "Open With"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for app in others {
          let item = WorkingDirectoryMenuItem(title: appName(app)) { open(file, with: app) }
          let icon = NSWorkspace.shared.icon(forFile: app.path)
          icon.size = NSSize(width: 16, height: 16)
          item.image = icon
          submenu.addItem(item)
        }
        openWith.submenu = submenu
        items.append(openWith)
      }
    }
    items.append(WorkingDirectoryMenuItem(title: WorkingDirectoryMenu.showInFinderTitle) { reveal(file) })
    items.append(WorkingDirectoryMenuItem(title: WorkingDirectoryMenu.copyPathTitle) { copyPath(file) })
    if !exists {
      for item in items where item.title != WorkingDirectoryMenu.copyPathTitle { item.isEnabled = false }
    }
    return items
  }

  static func menu(for file: URL, quickLook: (() -> Void)? = nil) -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false
    items(for: file, quickLook: quickLook).forEach(menu.addItem)
    return menu
  }

  private static func otherApps(for file: URL) -> [URL] {
    let chosen = defaultApp(for: file)?.standardizedFileURL
    var seen = Set<String>()
    return NSWorkspace.shared.urlsForApplications(toOpen: file)
      .filter { $0.standardizedFileURL != chosen }
      .filter { seen.insert(appName($0)).inserted }
      .sorted { appName($0).localizedStandardCompare(appName($1)) == .orderedAscending }
      .prefix(16)
      .map { $0 }
  }
}
