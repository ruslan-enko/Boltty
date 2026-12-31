import AppKit
import SwiftUI

struct SettingsStage<Content: View>: View {
  var width: CGFloat? = SettingsStageMetrics.size.width
  var height: CGFloat = SettingsStageMetrics.size.height
  var corner: CGFloat = 16
  @ViewBuilder let content: () -> Content
  private let wallpaper = StageWallpaper.shown

  var body: some View {
    ZStack {
      Color.black.opacity(0.4)
      if let wallpaper {
        Image(decorative: wallpaper.image, scale: 1)
          .resizable()
          .interpolation(.high)
          .aspectRatio(contentMode: .fill)
          .frame(width: width, height: height)
          .frame(maxWidth: width == nil ? .infinity : nil)
          .clipped()
      }
      content()
    }
    .frame(width: width, height: height)
    .frame(maxWidth: width == nil ? .infinity : nil)
    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    .accessibilityHidden(true)
  }
}

enum SettingsStageMetrics {
  static let size = CGSize(width: 320, height: 150)
  static let sectionCorner: CGFloat = 11
  static let rowInset: CGFloat = 10
  static let rowVerticalInset: CGFloat = 10
  static let sectionGap: CGFloat = 8
  static var fillingCorner: CGFloat { sectionCorner - sectionGap }
}

struct SettingsPreview<Content: View>: View {
  let height: CGFloat
  @ViewBuilder let content: () -> Content

  var body: some View {
    SettingsStage(width: nil, height: height, corner: SettingsStageMetrics.fillingCorner, content: content)
      .fillsSettingsRow(gap: SettingsStageMetrics.sectionGap)
  }
}

extension View {
  /// A row grows to hold its first baseline, and an AppKit view's is its top edge, which lies past the inset here.
  func fillsSettingsRow(gap: CGFloat = 0) -> some View {
    padding(.horizontal, gap - SettingsStageMetrics.rowInset)
      .padding(.vertical, gap - SettingsStageMetrics.rowVerticalInset)
      .alignmentGuide(.firstTextBaseline) { $0[.top] }
  }
}

struct PromptSample: NSViewRepresentable {
  let look: MascotLook

  func makeNSView(context: Context) -> PromptSampleView {
    PromptSampleView(look: look)
  }

  func updateNSView(_ view: PromptSampleView, context: Context) {
    view.show(look: look)
  }
}

final class PromptSampleView: NSView {
  static let size = CGSize(width: 264, height: 48)

  private let row = PromptSampleRow()
  private let host: PaletteGlassHost

  init(look: MascotLook) {
    host = PaletteGlassHost(content: NSView(), cornerRadius: Self.size.height / 2, style: .bolttyAIPrompt)
    super.init(frame: CGRect(origin: .zero, size: Self.size))
    for view in [host, row] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = true
      view.frame = bounds
      view.autoresizingMask = [.width, .height]
      addSubview(view)
    }
    row.apply(look: look)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func show(look: MascotLook) {
    host.apply(surfaceStyle: .bolttyAIPrompt)
    row.apply(look: look)
  }
}

final class PromptSampleRow: NSView {
  private static let face: CGFloat = 26
  private static let inset: CGFloat = 14

  private let face: MascotNSView
  private let hint = NSTextField(labelWithString: SampleText.placeholder)

  init() {
    face = MascotNSView(conversationID: UUID(), look: .face(for: nil))
    face.reduceMotion = MotionPreferences.reduceMotion
    super.init(frame: .zero)
    hint.font = appFont(size: AgentPaletteMetrics.typeMeta)
    hint.textColor = PaletteInk.secondary
    hint.lineBreakMode = .byTruncatingTail
    let glyphs = [BolttyIcon.folder, .mic].map { icon -> NSImageView in
      let view = NSImageView(image: icon.image(size: AgentPaletteMetrics.iconSide(15)) ?? NSImage())
      view.contentTintColor = PaletteInk.secondary
      return view
    }
    for view in [face, hint] + glyphs {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    NSLayoutConstraint.activate([
      face.widthAnchor.constraint(equalToConstant: Self.face),
      face.heightAnchor.constraint(equalToConstant: Self.face),
      face.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset - 2),
      face.centerYAnchor.constraint(equalTo: centerYAnchor),
      hint.leadingAnchor.constraint(equalTo: face.trailingAnchor, constant: 8),
      hint.centerYAnchor.constraint(equalTo: centerYAnchor),
      hint.trailingAnchor.constraint(lessThanOrEqualTo: glyphs[0].leadingAnchor, constant: -8),
      glyphs[0].trailingAnchor.constraint(equalTo: glyphs[1].leadingAnchor, constant: -10),
      glyphs[0].centerYAnchor.constraint(equalTo: centerYAnchor),
      glyphs[1].trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.inset - 2),
      glyphs[1].centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(look: MascotLook) { face.apply(look: look) }

  func apply(look: MascotLook, agent: AgentId?) {
    face.apply(look: look)
    let words = AgentPaletteView.promptPlaceholder(chosen: nil, planned: agent)
    if hint.stringValue != words { hint.stringValue = words }
  }
}

struct BackdropSwatch: NSViewRepresentable {
  let backdrop: ChatBackdrop
  let palette: MascotPalette
  let corner: CGFloat

  func makeNSView(context: Context) -> BackdropSwatchView { BackdropSwatchView() }

  func updateNSView(_ view: BackdropSwatchView, context: Context) {
    view.show(backdrop, palette: palette, corner: corner)
  }
}

final class BackdropSwatchView: NSView {
  private static let inset: CGFloat = 6
  private static let sceneScale: CGFloat = 3

  private let host = PaletteGlassHost(content: NSView(), cornerRadius: 6, style: .bolttyAIPrompt)
  private let sky = NSView()
  private let bubble = NSView()
  private var shown: (backdrop: ChatBackdrop, palette: String, size: CGSize, isDark: Bool)?
  private var backdrop = ChatBackdrop.standard
  private var palette = MascotPalette.standard
  private var corner: CGFloat = 12

  override init(frame: NSRect) {
    super.init(frame: frame)
    sky.wantsLayer = true
    sky.layer?.masksToBounds = true
    sky.layer?.contentsGravity = .resizeAspectFill
    bubble.wantsLayer = true
    bubble.layer?.cornerCurve = .continuous
    for view in [host, sky, bubble] {
      view.translatesAutoresizingMaskIntoConstraints = true
      addSubview(view)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsLayout = true
  }

  func show(_ backdrop: ChatBackdrop, palette: MascotPalette, corner: CGFloat) {
    host.apply(surfaceStyle: .bolttyAIReading(backdrop))
    self.backdrop = backdrop
    self.palette = palette
    self.corner = corner
    needsLayout = true
  }

  override func layout() {
    super.layout()
    let shell = bounds.insetBy(dx: Self.inset, dy: Self.inset)
    host.frame = shell
    host.cornerRadius = max(0, corner - Self.inset)
    host.layoutSubtreeIfNeeded()

    sky.frame = shell
    sky.layer?.applyCorner(host.renderedCorner)
    let scale = window?.backingScaleFactor ?? 2
    let isDark = effectiveAppearance.isDark
    if shown?.backdrop != backdrop || shown?.palette != palette.id || shown?.size != shell.size
      || shown?.isDark != isDark {
      shown = (backdrop, palette.id, shell.size, isDark)
      let scene = CGSize(width: shell.width * Self.sceneScale, height: shell.height * Self.sceneScale)
      sky.layer?.contents = AgentBackdropRenderer.still(
        of: backdrop, palette: palette, isLight: !isDark, scene: scene, scale: scale / Self.sceneScale)
      sky.layer?.contentsScale = scale
    }

    let side = CGSize(width: (shell.width * 0.42).rounded(), height: 9)
    bubble.frame = CGRect(
      x: shell.maxX - 5 - side.width, y: shell.maxY - 5 - side.height, width: side.width, height: side.height)
    bubble.layer?.cornerRadius = side.height / 2
    bubble.layer?.paint(PaletteInk.track)
  }
}

struct ThemeSwatch: NSViewRepresentable {
  let theme: AppTheme
  let corner: CGFloat

  func makeNSView(context: Context) -> ThemeSwatchView { ThemeSwatchView(theme: theme, corner: corner) }
  func updateNSView(_ view: ThemeSwatchView, context: Context) {}
}

final class ThemeSwatchView: NSView {
  private let halves: [NSView]
  private let swatches: [BackdropSwatchView]

  init(theme: AppTheme, corner: CGFloat) {
    let themes = theme == .auto ? [AppTheme.light, .dark] : [theme]
    swatches = themes.map { theme in
      let swatch = BackdropSwatchView()
      swatch.appearance = theme.appearance
      swatch.show(.standard, palette: .standard, corner: corner)
      return swatch
    }
    halves = swatches.map { swatch in
      let half = NSView()
      half.wantsLayer = true
      half.layer?.masksToBounds = true
      half.addSubview(swatch)
      return half
    }
    super.init(frame: .zero)
    halves.forEach(addSubview)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    let width = bounds.width / CGFloat(halves.count)
    for (index, half) in halves.enumerated() {
      half.frame = CGRect(x: CGFloat(index) * width, y: 0, width: width, height: bounds.height)
      swatches[index].frame = CGRect(x: -half.frame.minX, y: 0, width: bounds.width, height: bounds.height)
    }
  }
}

struct FinderSelectionSample: NSViewRepresentable {
  let attaches: Bool
  let agent: AgentId?
  let look: MascotLook

  func makeNSView(context: Context) -> FinderSelectionSampleView { FinderSelectionSampleView(look: look) }

  func updateNSView(_ view: FinderSelectionSampleView, context: Context) {
    view.show(attaches: attaches, agent: agent, look: look)
  }
}

final class FinderSelectionSampleView: NSView {
  private static let lineHeight: CGFloat = 56
  private static let corner = lineHeight / 2
  private static let inset: CGFloat = 12
  private static var side: CGFloat { AgentPaletteMetrics.attachmentCardSide }
  private static var band: CGFloat { inset + side }
  private static var unattachedAlpha: CGFloat { 0.3 }
  static var size: CGSize { CGSize(width: 280, height: band + lineHeight) }

  private let host: PaletteGlassHost
  private let row = PromptSampleRow()
  private let cardsHost = NSView()
  private var attaches: Bool?

  init(look: MascotLook) {
    host = PaletteGlassHost(content: NSView(), cornerRadius: Self.corner, style: .bolttyAIPrompt)
    super.init(frame: CGRect(origin: .zero, size: Self.size))
    for view in [host, cardsHost, row] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = true
      addSubview(view)
    }
    row.apply(look: look)
    let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
    for (index, name) in SampleText.selectedFiles.enumerated() {
      let card = PromptAttachmentCard(
        attachment: .file(home.appendingPathComponent(name), label: name),
        corner: Self.corner - Self.inset)
      card.frame = CGRect(
        x: Self.inset + CGFloat(index) * (Self.side + AgentPaletteMetrics.attachmentCardGap),
        y: 0, width: Self.side, height: Self.side)
      cardsHost.addSubview(card)
    }
    lay(attaches: true)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  private func lay(attaches: Bool) {
    host.frame = CGRect(origin: .zero, size: Self.size)
    row.frame = CGRect(x: 0, y: 0, width: Self.size.width, height: Self.lineHeight)
    cardsHost.frame = CGRect(x: 0, y: Self.lineHeight, width: Self.size.width, height: Self.side)
    cardsHost.alphaValue = attaches ? 1 : Self.unattachedAlpha
    host.cornerRadius = Self.corner
  }

  func show(attaches: Bool, agent: AgentId?, look: MascotLook) {
    host.apply(surfaceStyle: .bolttyAIPrompt)
    row.apply(look: look, agent: agent)
    guard attaches != self.attaches else { return }
    let first = self.attaches == nil
    self.attaches = attaches
    guard !first, !MotionPreferences.reduceMotion else { return lay(attaches: attaches) }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Motion.standard
      context.timingFunction = Motion.emphasizedCurve
      cardsHost.animator().alphaValue = attaches ? 1 : Self.unattachedAlpha
    }
  }
}

final class ArrivingWordsSampleView: NSView {
  private let words = ListeningWordsView()
  private var phrase: [String] = []
  private var shown = 0
  private var timer: Timer?
  var pause: TimeInterval = 2.2
  var step: TimeInterval = 0.32

  override init(frame: NSRect) {
    super.init(frame: frame)
    words.translatesAutoresizingMaskIntoConstraints = true
    words.autoresizingMask = [.width, .height]
    words.frame = bounds
    addSubview(words)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func configure(phrase: String, colors: [NSColor], centred: Bool, width: CGFloat) {
    words.colors = colors
    words.isCentred = centred
    words.wrapWidth = width
    let incoming = phrase.split(separator: " ").map(String.init)
    guard incoming != self.phrase else { return }
    self.phrase = incoming
    restart()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    window == nil ? stop() : restart()
  }

  private func stop() {
    timer?.invalidate()
    timer = nil
  }

  private func restart() {
    stop()
    shown = 0
    words.setText("", animated: false)
    guard window != nil else { return }
    if MotionPreferences.reduceMotion {
      words.setText(phrase.joined(separator: " "), animated: false)
      return
    }
    schedule(after: 0.3)
  }

  private func schedule(after delay: TimeInterval) {
    timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.advance() }
    }
  }

  private func advance() {
    if shown >= phrase.count {
      shown = 0
      words.setText("", animated: false)
      schedule(after: 0.5)
      return
    }
    shown += 1
    words.setText(phrase.prefix(shown).joined(separator: " "), animated: true)
    schedule(after: shown == phrase.count ? pause : step)
  }
}

struct DictationSample: NSViewRepresentable {
  let phrase: String
  let look: MascotLook

  func makeNSView(context: Context) -> DictationSampleView { DictationSampleView(look: look) }

  func updateNSView(_ view: DictationSampleView, context: Context) {
    view.show(phrase: phrase, look: look)
  }
}

final class DictationSampleView: NSView {
  static let size = CGSize(width: 320, height: 124)
  private static let faceSide: CGFloat = 30

  private let host: PaletteGlassHost
  private let face: MascotNSView
  private let words = ArrivingWordsSampleView()

  init(look: MascotLook) {
    face = MascotNSView(conversationID: UUID(), look: look)
    face.reduceMotion = MotionPreferences.reduceMotion
    face.emotion = .listening
    host = PaletteGlassHost(content: NSView(), cornerRadius: 34, style: .bolttyAIPrompt)
    super.init(frame: CGRect(origin: .zero, size: Self.size))
    host.translatesAutoresizingMaskIntoConstraints = true
    host.frame = bounds
    host.autoresizingMask = [.width, .height]
    addSubview(host)
    face.translatesAutoresizingMaskIntoConstraints = true
    face.frame = CGRect(
      x: ((Self.size.width - Self.faceSide) / 2).rounded(), y: Self.size.height - Self.faceSide - 10,
      width: Self.faceSide, height: Self.faceSide)
    addSubview(face)
    words.translatesAutoresizingMaskIntoConstraints = true
    words.frame = CGRect(x: 14, y: 12, width: Self.size.width - 28, height: Self.size.height - Self.faceSide - 26)
    addSubview(words)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func show(phrase: String, look: MascotLook) {
    host.apply(surfaceStyle: .bolttyAIPrompt)
    face.apply(look: look)
    words.configure(
      phrase: phrase, colors: look.palette.arrivalLight,
      centred: true, width: words.frame.width - AgentPaletteMetrics.listeningWordBlur * 2)
  }
}

enum SampleText {
  static let placeholder = String(localized: "Describe a task or ask", comment: "The first screen's placeholder, in a Settings sample")
  static let spoken = String(localized: "Rename the photos on my desktop by date", comment: "Words being dictated, in a Settings sample")

  static let selectedFiles = [
    String(localized: "Report.pdf", comment: "A file selected in Finder, on a Settings sample card"),
    String(localized: "Trip.mp4", comment: "A file selected in Finder, on a Settings sample card"),
  ]
}

struct StageWallpaper: @unchecked Sendable {
  let image: CGImage

  @MainActor static var shown: StageWallpaper? = bundled()

  private static func bundled() -> StageWallpaper? {
    guard let url = Bundle.main.url(forResource: "stage-wallpaper", withExtension: "webp"),
      let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { return nil }
    return StageWallpaper(image: image)
  }
}
