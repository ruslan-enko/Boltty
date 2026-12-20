import AppKit

final class BolttyAIFailureCard: NSView {
  var onAction: ((ChatAction) -> Void)?

  private let symbol = NSImageView()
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
  private let column = NSStackView()
  private let controls = NSStackView()
  private var report: AgentFailureReport?

  var visibleSentenceForTesting: String { sentence.stringValue }
  var isShowingDetailsForTesting: Bool { !detailsText.isHidden }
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

    symbol.translatesAutoresizingMaskIntoConstraints = false
    symbol.image = BolttyIcon.warning.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.failureSymbolSize))
    symbol.contentTintColor = AgentPaletteMetrics.failureCardAccent
    symbol.setContentHuggingPriority(.required, for: .horizontal)

    sentence.translatesAutoresizingMaskIntoConstraints = false
    sentence.font = roundedAppFont(size: AgentPaletteMetrics.failureSentenceFontSize, weight: .medium)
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
    controls.spacing = 12
    controls.translatesAutoresizingMaskIntoConstraints = false
    controls.setViews(
      [chooseFolderButton, chooseModelButton, resumeButton, handOverButton, chooseAgentButton, signInButton, retryButton],
      in: .leading)

    column.orientation = .vertical
    column.alignment = .leading
    column.spacing = AgentPaletteMetrics.serviceActionsGap
    column.translatesAutoresizingMaskIntoConstraints = false
    column.setViews([symbol, sentence, detailsText, controls], in: .leading)
    column.setCustomSpacing(AgentPaletteMetrics.failureSymbolGap, after: symbol)
    column.setCustomSpacing(AgentPaletteMetrics.failureDetailsGap, after: sentence)
    addSubview(column)

    let pad = AgentPaletteMetrics.failureCardPadding
    NSLayoutConstraint.activate([
      column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
      column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
      column.topAnchor.constraint(equalTo: topAnchor, constant: pad),
      column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -pad),
      sentence.widthAnchor.constraint(equalTo: column.widthAnchor),
      detailsText.widthAnchor.constraint(equalTo: column.widthAnchor),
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
  }

  private func wrapContents(inCardWidth cardWidth: CGFloat) {
    let inner = cardWidth - AgentPaletteMetrics.failureCardPadding * 2
    guard inner > 0 else { return }
    let sentenceWidth = inner
    if abs(sentence.preferredMaxLayoutWidth - sentenceWidth) > 0.5 {
      sentence.preferredMaxLayoutWidth = sentenceWidth
      sentence.invalidateIntrinsicContentSize()
    }
    let detailsWidth = inner
    if abs(detailsText.preferredMaxLayoutWidth - detailsWidth) > 0.5 {
      detailsText.preferredMaxLayoutWidth = detailsWidth
      detailsText.invalidateIntrinsicContentSize()
    }
  }

  func apply(_ report: AgentFailureReport) {
    guard self.report != report else { return }
    self.report = report
    sentence.stringValue = report.sentence
    let look = PaletteNoticeView.Look(report.kind)
    symbol.image = look.icon.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.failureSymbolSize))
    symbol.contentTintColor = look.tint
    detailsText.stringValue = report.details
    detailsText.toolTip = report.details.isEmpty ? nil : report.details
    detailsText.isHidden = report.details.isEmpty
    column.setCustomSpacing(
      report.details.isEmpty ? AgentPaletteMetrics.serviceActionsGap : AgentPaletteMetrics.failureDetailsGap,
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
  var fill = AgentPaletteMetrics.failureCardFill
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
    layer?.backgroundColor = (styled && !wearsGlass ? fill : .clear).cgColor
    layer?.applyPaletteCorner(radius: wearsGlass ? AgentPaletteMetrics.deckCardCornerRadius : AgentPaletteMetrics.failureCardCornerRadius)
  }

  override func layout() {
    super.layout()
    glassBack?.frame = bounds
  }

  static var eyebrowFont: NSFont { roundedAppFont(size: AgentPaletteMetrics.serviceEyebrowFontSize) }

  static func makeEyebrow(_ words: String = "") -> NSTextField {
    let eyebrow = NSTextField(labelWithString: words)
    eyebrow.translatesAutoresizingMaskIntoConstraints = false
    eyebrow.font = eyebrowFont
    eyebrow.textColor = PaletteInk.secondary
    eyebrow.lineBreakMode = .byTruncatingTail
    eyebrow.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return eyebrow
  }

  static var eyebrowTopInset: CGFloat {
    AgentPaletteMetrics.inkInset(
      AgentPaletteMetrics.failureCardPadding, less: AgentPaletteMetrics.capTrim(eyebrowFont))
  }

  static var eyebrowHeight: CGFloat { AgentPaletteMetrics.labelHeight(eyebrowFont) }
}
