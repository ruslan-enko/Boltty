import AppKit
import ImageIO
import UniformTypeIdentifiers

final class MentionPreview: NSView {
  private enum Body {
    case picture(aspect: CGFloat)
    case lines(String, mono: Bool)
    case icon
  }

  private let content = NSView()
  private let well = NSView()
  private let picture = NSView()
  private let icon = NSImageView()
  private let lines = NSTextField(wrappingLabelWithString: "")
  private let title = NSTextField(labelWithString: "")
  private let detail = NSTextField(labelWithString: "")
  private var body = Body.icon
  private(set) var url: URL?
  private var reading = 0
  private weak var reveal: PaletteRevealView?

  override init(frame: NSRect) {
    super.init(frame: frame)
    let glass = PaletteGlassHost(
      content: content, cornerRadius: AgentPaletteMetrics.mentionCornerRadius,
      style: .bolttyAIPrompt(clearGlass: false))
    addSubview(glass)
    NSLayoutConstraint.activate([
      glass.leadingAnchor.constraint(equalTo: leadingAnchor),
      glass.trailingAnchor.constraint(equalTo: trailingAnchor),
      glass.topAnchor.constraint(equalTo: topAnchor),
      glass.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    well.wantsLayer = true
    well.layer?.applyPaletteCorner(radius: AgentPaletteMetrics.mentionRowCornerRadius)
    well.layer?.masksToBounds = true
    picture.wantsLayer = true
    picture.layer?.contentsGravity = .resizeAspect
    picture.layer?.applyPaletteCorner(radius: AgentPaletteMetrics.mentionRowCornerRadius)
    picture.layer?.masksToBounds = true
    well.addSubview(picture)
    content.addSubview(well)
    lines.textColor = PaletteInk.secondary
    lines.maximumNumberOfLines = AgentPaletteMetrics.mentionPreviewLines
    lines.lineBreakMode = .byTruncatingTail
    lines.cell?.truncatesLastVisibleLine = true
    content.addSubview(lines)
    icon.imageScaling = .scaleProportionallyUpOrDown
    content.addSubview(icon)
    title.font = roundedAppFont(size: AgentPaletteMetrics.typeMeta, weight: .medium)
    title.textColor = PaletteInk.primary
    title.lineBreakMode = .byTruncatingMiddle
    detail.font = roundedAppFont(size: AgentPaletteMetrics.typeFootnote, weight: .regular)
    detail.textColor = PaletteInk.secondary
    detail.lineBreakMode = .byTruncatingTail
    [title, detail, lines].forEach { $0.isSelectable = false }
    content.addSubview(title)
    content.addSubview(detail)
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  private var inner: CGFloat { AgentPaletteMetrics.mentionPreviewWidth - AgentPaletteMetrics.mentionInset * 2 }

  private var bodyHeight: CGFloat {
    switch body {
    case .picture(let aspect):
      return min(AgentPaletteMetrics.mentionPreviewPictureMaxHeight,
                 max(AgentPaletteMetrics.mentionPreviewPictureMinHeight, inner / max(aspect, 0.01)))
    case .lines(_, let mono):
      let count = max(1, min(lines.stringValue.split(separator: "\n", omittingEmptySubsequences: false).count,
                             AgentPaletteMetrics.mentionPreviewLines))
      return CGFloat(count) * AgentPaletteMetrics.mentionPreviewLineHeight + (mono ? AgentPaletteMetrics.mentionInset * 2 : 0)
    case .icon:
      return 0
    }
  }

  var preferredSize: NSSize {
    let pad = AgentPaletteMetrics.mentionInset
    let text = AgentPaletteMetrics.mentionPreviewTextHeight * 2
    let bare = if case .lines(_, false) = body { true } else { false }
    let head = bodyHeight == 0 || bare
      ? bodyHeight + (bare ? AgentPaletteMetrics.mentionPreviewTitleGap : 0) + pad * 1.5
      : bodyHeight + AgentPaletteMetrics.mentionPreviewTitleGap + pad
    return NSSize(width: AgentPaletteMetrics.mentionPreviewWidth, height: pad * 1.5 + text + head)
  }

  override func layout() {
    super.layout()
    let pad = AgentPaletteMetrics.mentionInset
    let text = AgentPaletteMetrics.mentionPreviewTextHeight
    let words = pad + AgentPaletteMetrics.mentionRowPadding
    var leading = words
    if case .icon = body {
      let side = AgentPaletteMetrics.mentionPreviewIconSide
      icon.frame = NSRect(x: words, y: pad * 1.5 + text - side / 2, width: side, height: side)
      leading += side + AgentPaletteMetrics.mentionIconGap
    }
    let width = bounds.width - leading - words
    detail.frame = NSRect(x: leading, y: pad * 1.5, width: width, height: text)
    title.frame = NSRect(x: leading, y: pad * 1.5 + text, width: width, height: text)
    well.frame = NSRect(
      x: pad, y: title.frame.maxY + AgentPaletteMetrics.mentionPreviewTitleGap,
      width: bounds.width - pad * 2, height: bodyHeight)
    if case .picture(let aspect) = body {
      picture.frame = Self.fitted(aspect: aspect, in: well.bounds)
      reveal?.frame = picture.frame
    }
    let mono = if case .lines(_, true) = body { true } else { false }
    lines.frame = well.frame.insetBy(dx: AgentPaletteMetrics.mentionRowPadding, dy: mono ? pad : 0)
  }

  func show(_ file: URL) {
    guard file != url else { return }
    url = file
    reading += 1
    let current = reading
    title.stringValue = file.lastPathComponent
    reveal?.removeFromSuperview()
    picture.layer?.opacity = 1
    picture.layer?.contents = nil
    let facts = Self.facts(of: file)
    detail.stringValue = facts.detail
    body = facts.body
    if case .lines(let words, let mono) = facts.body {
      lines.stringValue = words
      lines.font = mono
        ? NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.typeFootnote, weight: .regular)
        : roundedAppFont(size: AgentPaletteMetrics.typeFootnote, weight: .regular)
    } else {
      lines.stringValue = ""
    }
    let mono = if case .lines(_, true) = facts.body { true } else { false }
    well.layer?.backgroundColor = mono || isPicture ? AgentPaletteMetrics.failureDetailsFill.cgColor : nil
    lines.isHidden = lines.stringValue.isEmpty
    icon.isHidden = !(isIcon)
    icon.image = isIcon ? NSWorkspace.shared.icon(forFile: file.path) : nil
    needsLayout = true
    guard isPicture else { return }
    let side = inner
    let scale = window?.backingScaleFactor ?? 2
    FileThumbnails.shared.generate(file, CGSize(width: side, height: side), scale) { image in
      DispatchQueue.main.async {
        MainActor.assumeIsolated { [weak self] in
          guard let self, self.reading == current, let image else { return }
          self.showPicture(image)
        }
      }
    }
  }

  private var isPicture: Bool { if case .picture = body { true } else { false } }
  private var isIcon: Bool { if case .icon = body { true } else { false } }

  private func showPicture(_ image: CGImage) {
    guard let layer = picture.layer else { return }
    layer.contents = image
    guard window?.isVisible == true, !MotionPreferences.reduceMotion,
          let reveal = PaletteRevealView.make(image: image, cornerRadius: AgentPaletteMetrics.mentionRowCornerRadius)
    else { return }
    reveal.frame = picture.frame
    well.addSubview(reveal)
    self.reveal = reveal
    layer.opacity = 0
    reveal.finished = { [weak self, weak reveal] in
      self?.picture.layer?.opacity = 1
      reveal?.removeFromSuperview()
    }
    reveal.start()
  }

  private static func fitted(aspect: CGFloat, in box: NSRect) -> NSRect {
    let aspect = max(aspect, 0.01)
    var size = NSSize(width: box.width, height: box.width / aspect)
    if size.height > box.height { size = NSSize(width: box.height * aspect, height: box.height) }
    return NSRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2,
                  width: size.width, height: size.height).integral
  }

  private static func facts(of file: URL) -> (detail: String, body: Body) {
    let values = try? file.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentTypeKey])
    if values?.isDirectory == true {
      let names = ((try? FileManager.default.contentsOfDirectory(atPath: file.path)) ?? [])
        .filter { !$0.hasPrefix(".") }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
      guard !names.isEmpty else { return (String(localized: "Folder"), .icon) }
      let shown = names.count > AgentPaletteMetrics.mentionPreviewLines
        ? names.prefix(AgentPaletteMetrics.mentionPreviewLines - 1) : names.prefix(AgentPaletteMetrics.mentionPreviewLines)
      var list = shown.joined(separator: "\n")
      if names.count > shown.count {
        list += "\n" + String(localized: "and \(names.count - shown.count) more")
      }
      return (String(localized: "Folder"), .lines(list, mono: false))
    }
    let type = values?.contentType
    var parts = [type?.preferredFilenameExtension?.uppercased() ?? file.pathExtension.uppercased()]
    if let size = values?.fileSize {
      parts.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
    }
    var body = Body.icon
    if type?.conforms(to: .image) == true, let pixels = pixelSize(of: file) {
      parts.append("\(pixels.width) × \(pixels.height)")
      body = .picture(aspect: CGFloat(pixels.width) / CGFloat(max(1, pixels.height)))
    } else if type?.conforms(to: .pdf) == true {
      body = .picture(aspect: pageAspect(of: file) ?? 0.77)
    } else if type?.conforms(to: .movie) == true {
      body = .picture(aspect: 16 / 9)
    } else if let type, type.conforms(to: .text), !type.conforms(to: .rtf), !type.conforms(to: .html),
              let text = firstLines(of: file), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      body = .lines(text, mono: true)
    }
    return (parts.filter { !$0.isEmpty }.joined(separator: " · "), body)
  }

  private static func pixelSize(of file: URL) -> (width: Int, height: Int)? {
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int
    else { return nil }
    return (width, height)
  }

  private static func pageAspect(of file: URL) -> CGFloat? {
    guard let page = CGPDFDocument(file as CFURL)?.page(at: 1) else { return nil }
    let box = page.getBoxRect(.cropBox)
    return box.height > 0 ? box.width / box.height : nil
  }

  private static func firstLines(of file: URL) -> String? {
    guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
    defer { try? handle.close() }
    guard let data = try? handle.read(upToCount: 2048),
          let text = String(data: data, encoding: .utf8) ?? String(data: data.dropLast(3), encoding: .utf8)
    else { return nil }
    return text.split(separator: "\n", omittingEmptySubsequences: false)
      .prefix(AgentPaletteMetrics.mentionPreviewLines)
      .joined(separator: "\n")
  }
}
