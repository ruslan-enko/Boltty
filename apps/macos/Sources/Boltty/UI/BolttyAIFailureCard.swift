import AppKit

final class BolttyAIFailureCard: NSView {
  var onAction: ((ChatAction) -> Void)?

  private let sentence = NSTextField(wrappingLabelWithString: "")
  private let retryButton = GlassPillButton.titled(String(localized: "Retry"))
  private let chooseModelButton = GlassPillButton.titled(String(localized: "Choose Model"))
  private let chooseFolderButton = GlassPillButton.titled(String(localized: "Choose Folder…"))
  private let handOverButton = GlassPillButton.titled("")
  private let chooseAgentButton = GlassPillButton.titled(String(localized: "Choose Agent"))
  private let resumeButton = GlassPillButton.titled("")
  private let signInButton = GlassPillButton.titled(String(localized: "Copy Command"))
  private lazy var signInCopying = CopyConfirmation { [weak self] copied in
    guard let self else { return }
    MotionPreferences.crossfade(self.signInButton)
    self.signInButton.title = copied ? BolttyAIApprovalBar.copiedTitle : String(localized: "Copy Command")
  }
  private let detailsText = NSTextField(wrappingLabelWithString: "")
  private let detailsBlock = NSView()
  private let column = NSStackView()
  private let controls = NSStackView()
  private var report: AgentFailureReport?

  var visibleSentenceForTesting: String { report?.sentence ?? "" }
  var isShowingDetailsForTesting: Bool { !detailsBlock.isHidden }
  var detailsTextForTesting: String { detailsText.stringValue }
  var isRetryVisibleForTesting: Bool { !retryButton.isHidden }
  var shownReport: AgentFailureReport? { report }
  func retryForTesting() { retry(retryButton.button) }
  func copyDetailsForTesting() { copyDetails(nil) }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.cornerCurve = .continuous
    layer?.applyPaletteCorner(radius: AgentPaletteMetrics.failureCardCornerRadius)
    layer?.backgroundColor = AgentPaletteMetrics.failureCardFill.cgColor

    sentence.translatesAutoresizingMaskIntoConstraints = false
    sentence.textColor = PaletteInk.primary
    sentence.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    for button in [retryButton, chooseModelButton, chooseFolderButton, resumeButton, handOverButton, chooseAgentButton, signInButton] as [NSView] {
      button.translatesAutoresizingMaskIntoConstraints = false
    }
    retryButton.button.target = self
    retryButton.button.action = #selector(retry(_:))
    retryButton.setAccessibilityIdentifier("boltty.ask.failure.retry")
    chooseModelButton.button.target = self
    chooseModelButton.button.action = #selector(chooseModel(_:))
    chooseModelButton.setAccessibilityIdentifier("boltty.ask.failure.model")
    chooseModelButton.isHidden = true
    chooseFolderButton.button.target = self
    chooseFolderButton.button.action = #selector(chooseFolder(_:))
    chooseFolderButton.setAccessibilityIdentifier("boltty.ask.failure.folder")
    chooseFolderButton.isHidden = true
    handOverButton.button.target = self
    handOverButton.button.action = #selector(handOver(_:))
    handOverButton.setAccessibilityIdentifier("boltty.ask.failure.handOver")
    handOverButton.isHidden = true
    chooseAgentButton.button.target = self
    chooseAgentButton.button.action = #selector(chooseAgent(_:))
    chooseAgentButton.setAccessibilityIdentifier("boltty.ask.failure.chooseAgent")
    chooseAgentButton.isHidden = true
    resumeButton.button.target = self
    resumeButton.button.action = #selector(resume(_:))
    resumeButton.setAccessibilityIdentifier("boltty.ask.failure.resume")
    resumeButton.isHidden = true
    signInButton.button.target = self
    signInButton.button.action = #selector(copySignIn(_:))
    signInButton.setAccessibilityIdentifier("boltty.ask.failure.signIn")
    signInButton.isHidden = true
    detailsText.translatesAutoresizingMaskIntoConstraints = false
    detailsText.font = roundedAppFont(size: AgentPaletteMetrics.previewActivityDetailFontSize)
    detailsText.textColor = PaletteInk.secondary
    detailsText.isSelectable = false
    detailsText.maximumNumberOfLines = AgentPaletteMetrics.failureDetailsLines
    detailsText.lineBreakMode = .byTruncatingTail
    detailsText.cell?.truncatesLastVisibleLine = true
    detailsText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    controls.orientation = .horizontal
    controls.alignment = .centerY
    controls.spacing = AgentPaletteMetrics.transcriptCardButtonGap
    controls.translatesAutoresizingMaskIntoConstraints = false
    controls.setViews(
      [chooseFolderButton, chooseModelButton, resumeButton, handOverButton, chooseAgentButton, signInButton, retryButton],
      in: .leading)

    column.orientation = .vertical
    column.alignment = .leading
    column.spacing = AgentPaletteMetrics.serviceActionsGap
    column.translatesAutoresizingMaskIntoConstraints = false
    detailsBlock.translatesAutoresizingMaskIntoConstraints = false
    detailsBlock.wantsLayer = true
    detailsBlock.layer?.backgroundColor = AgentPaletteMetrics.deckWellFill.cgColor
    detailsBlock.addSubview(detailsText)
    column.setViews([sentence, detailsBlock, controls], in: .leading)
    column.setCustomSpacing(AgentPaletteMetrics.transcriptCardHeadGap, after: sentence)
    addSubview(column)
    let blockPad = AgentPaletteMetrics.transcriptBlockPadding

    let pad = AgentPaletteMetrics.failureCardPadding
    NSLayoutConstraint.activate([
      column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
      column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
      column.topAnchor.constraint(equalTo: topAnchor, constant: PaletteServiceStack.eyebrowTopInset),
      column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -pad),
      sentence.widthAnchor.constraint(equalTo: column.widthAnchor),
      detailsBlock.widthAnchor.constraint(equalTo: column.widthAnchor),
      detailsText.leadingAnchor.constraint(equalTo: detailsBlock.leadingAnchor, constant: blockPad),
      detailsText.trailingAnchor.constraint(equalTo: detailsBlock.trailingAnchor, constant: -blockPad),
      detailsText.topAnchor.constraint(equalTo: detailsBlock.topAnchor, constant: blockPad - 2),
      detailsText.bottomAnchor.constraint(equalTo: detailsBlock.bottomAnchor, constant: -(blockPad - 2)),
    ])

    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityIdentifier("boltty.ask.failure")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layout() {
    super.layout()
    wrapContents(inCardWidth: bounds.width)
    detailsBlock.layer?.applyPaletteCorner(radius: AgentPaletteMetrics.transcriptBlockCorner)
  }

  private func wrapContents(inCardWidth cardWidth: CGFloat) {
    let inner = cardWidth - AgentPaletteMetrics.failureCardPadding * 2
    guard inner > 0 else { return }
    let sentenceWidth = inner
    if abs(sentence.preferredMaxLayoutWidth - sentenceWidth) > 0.5 {
      sentence.preferredMaxLayoutWidth = sentenceWidth
      sentence.invalidateIntrinsicContentSize()
    }
    let detailsWidth = inner - AgentPaletteMetrics.transcriptBlockPadding * 2
    if abs(detailsText.preferredMaxLayoutWidth - detailsWidth) > 0.5 {
      detailsText.preferredMaxLayoutWidth = detailsWidth
      detailsText.invalidateIntrinsicContentSize()
    }
  }

  func apply(_ report: AgentFailureReport) {
    guard self.report != report else { return }
    self.report = report
    let look = PaletteNoticeView.Look(report.kind)
    sentence.attributedStringValue = TranscriptCardTitle.make(report.sentence, icon: look.icon, tint: look.tint)
    detailsText.stringValue = report.details
    detailsText.toolTip = report.details.isEmpty ? nil : report.details
    detailsBlock.isHidden = report.details.isEmpty
    column.setCustomSpacing(
      report.details.isEmpty ? AgentPaletteMetrics.transcriptCardActionsGap : AgentPaletteMetrics.transcriptCardHeadGap,
      after: sentence)
    retryButton.isHidden = !report.canRetry
    retryButton.button.isEnabled = report.canRetry
    chooseModelButton.isHidden = !report.offersModelChoice
    chooseFolderButton.isHidden = !report.offersFolderChoice
    handOverButton.isHidden = report.handOver == nil
    chooseAgentButton.isHidden = report.otherAgents.isEmpty
    resumeButton.isHidden = report.resumesAt == nil
    if let at = report.resumesAt {
      resumeButton.title = report.resumes
        ? String(localized: "Don't Continue")
        : String(localized: "Continue at \(AgentUsageWindow.resetPhrase(at))")
    }
    signInButton.isHidden = report.signInCommand == nil
    if let agent = report.handOver { handOverButton.title = String(localized: "Ask \(agent.shortDisplayName)") }
    controls.isHidden = controls.arrangedSubviews.allSatisfy(\.isHidden)
    setAccessibilityLabel(report.sentence)
    needsLayout = true
  }

  func measuredHeight(width: CGFloat) -> CGFloat {
    guard report != nil else { return 0 }
    wrapContents(inCardWidth: width)
    layoutSubtreeIfNeeded()
    return fittingSize.height
  }

  @objc private func retry(_ sender: NSButton) {
    guard retryButton.button.isEnabled, let prompt = report?.retryPrompt else { return }
    retryButton.button.isEnabled = false
    onAction?(.retry(prompt))
  }

  @objc private func chooseModel(_ sender: NSButton) { onAction?(.chooseModel) }
  @objc private func chooseFolder(_ sender: NSButton) { onAction?(.chooseFolder) }
  @objc private func copySignIn(_ sender: NSButton) {
    guard let command = report?.signInCommand else { return }
    signInCopying.copy(command)
  }

  @objc private func chooseAgent(_ sender: NSButton) { onAction?(.chooseAgent(from: chooseAgentButton)) }

  @objc private func resume(_ sender: NSButton) {
    guard let report, let at = report.resumesAt else { return }
    onAction?(.resume(at: report.resumes ? nil : at))
  }

  @objc private func handOver(_ sender: NSButton) {
    guard let agent = report?.handOver else { return }
    onAction?(.handOver(to: agent))
  }

  @objc private func copyDetails(_ sender: Any?) {
    guard let details = report?.details, !details.isEmpty else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(details, forType: .string)
  }

  override func menu(for event: NSEvent) -> NSMenu? {
    guard let details = report?.details, !details.isEmpty else { return nil }
    let menu = NSMenu()
    let copy = NSMenuItem(title: String(localized: "Copy"), action: #selector(copyDetails(_:)), keyEquivalent: "")
    copy.target = self
    menu.addItem(copy)
    return menu
  }
}

final class PaletteServiceStack: NSStackView {
  private var styled = true
  private var glassBack: DeckGlassBack?
  var wearsGlass = false {
    didSet {
      guard wearsGlass != oldValue else { return }
      if wearsGlass, glassBack == nil {
        let back = DeckGlassBack()
        back.casts = true
        addSubview(back, positioned: .below, relativeTo: nil)
        glassBack = back
      }
      glassBack?.isHidden = !wearsGlass
      paint()
      needsLayout = true
    }
  }
  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    orientation = .vertical
    alignment = .leading
    spacing = 12
    setStyled(true)
  }
  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  func setStyled(_ styled: Bool, bottom: CGFloat? = nil) {
    let inset = styled ? AgentPaletteMetrics.failureCardPadding : 0
    edgeInsets = NSEdgeInsets(
      top: styled ? Self.eyebrowTopInset : 0, left: inset,
      bottom: styled ? bottom ?? inset : 0, right: inset)
    self.styled = styled
    paint()
  }

  private func paint() {
    layer?.masksToBounds = false
    layer?.backgroundColor = (styled && !wearsGlass ? AgentPaletteMetrics.transcriptCardFill : .clear).cgColor
    layer?.applyPaletteCorner(radius: wearsGlass ? AgentPaletteMetrics.deckCardCornerRadius : AgentPaletteMetrics.failureCardCornerRadius)
  }

  override func layout() {
    super.layout()
    glassBack?.frame = bounds
  }

  static var eyebrowFont: NSFont { roundedAppFont(size: AgentPaletteMetrics.serviceEyebrowFontSize) }

  static var eyebrowTopInset: CGFloat {
    AgentPaletteMetrics.inkInset(
      AgentPaletteMetrics.failureCardPadding, less: AgentPaletteMetrics.capTrim(TranscriptCardTitle.font, lineHeight: AgentPaletteMetrics.previewBodyLineHeight))
  }

}

enum TranscriptCardTitle {
  static var font: NSFont { roundedAppFont(size: AgentPaletteMetrics.typeChat, weight: .semibold) }
  static var iconSide: CGFloat { AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewActivityGlyphPointSize) }

  static func make(_ text: String, icon: BolttyIcon?, tint: NSColor = PaletteInk.secondary) -> NSAttributedString {
    let line = AgentPaletteMetrics.previewBodyLineHeight
    let paragraph = NSMutableParagraphStyle()
    paragraph.minimumLineHeight = line
    paragraph.maximumLineHeight = line
    paragraph.lineBreakMode = .byWordWrapping
    let out = NSMutableAttributedString()
    if let icon, let picture = icon.image(size: iconSide, colour: tint) {
      let room = AgentPaletteMetrics.transcriptCardIconGap
      paragraph.headIndent = iconSide + room
      let attachment = NSTextAttachment()
      attachment.image = picture
      attachment.bounds = NSRect(x: 0, y: ((font.capHeight - iconSide) / 2).rounded(), width: iconSide, height: iconSide)
      out.append(NSAttributedString(attachment: attachment))
      let gap = NSTextAttachment()
      gap.image = NSImage(size: NSSize(width: room, height: 1))
      gap.bounds = NSRect(x: 0, y: 0, width: room, height: 1)
      out.append(NSAttributedString(attachment: gap))
    }
    out.append(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: PaletteInk.primary]))
    out.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: out.length))
    return out
  }

  static func icon(for kind: AgentQuestion.Kind) -> BolttyIcon {
    switch kind {
    case .permission: .lock
    case .plan: .brain
    case .question: .sparkles
    }
  }
}
