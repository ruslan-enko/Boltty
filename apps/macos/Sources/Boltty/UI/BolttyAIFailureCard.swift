import AppKit

final class BolttyAIFailureCard: NSView {
  var onRetry: ((String) -> Void)?
  var onChooseModel: (() -> Void)?
  var onChooseFolder: (() -> Void)?
  var onHandOver: ((AgentId) -> Void)?
  var onChooseAgent: ((NSView) -> Void)?
  var onResume: ((Date?) -> Void)?

  private let symbol = NSImageView()
  private let sentence = NSTextField(wrappingLabelWithString: "")
  private let retryButton = GlassPillButton.titled(String(localized: "Retry"))
  private let chooseModelButton = GlassPillButton.titled(String(localized: "Choose Model"))
  private let chooseFolderButton = GlassPillButton.titled(String(localized: "Choose Folder…"))
  private let handOverButton = GlassPillButton.titled("")
  private let chooseAgentButton = GlassPillButton.titled(String(localized: "Choose Agent…"))
  private let resumeButton = GlassPillButton.titled("")
  private let signInButton = GlassPillButton.titled(String(localized: "Copy Command"))
  private lazy var signInCopying = CopyConfirmation { [weak self] copied in
    guard let self else { return }
    MotionPreferences.crossfade(self.signInButton)
    self.signInButton.title = copied ? BolttyAIApprovalBar.copiedTitle : String(localized: "Copy Command")
  }
  private let disclosure = PaletteDisclosureButton()
  private let detailsText = NSTextField(wrappingLabelWithString: "")
  private let copyButton = PaletteIconButton()
  private lazy var copying = CopyConfirmation { [weak self] copied in self?.applyCopyGlyph(copied ? .check : .copy) }
  private let detailsBox = NSView()
  private let column = NSStackView()
  private let controls = NSStackView()
  private var report: AgentFailureReport?

  var visibleSentenceForTesting: String { sentence.stringValue }
  var isShowingDetailsForTesting: Bool { !detailsBox.isHidden }
  var detailsTextForTesting: String { detailsText.stringValue }
  var isRetryVisibleForTesting: Bool { !retryButton.isHidden }
  var handOverTitleForTesting: String? { handOverButton.isHidden ? nil : handOverButton.title }
  var isAgentChoiceVisibleForTesting: Bool { !chooseAgentButton.isHidden }
  var resumeTitleForTesting: String? { resumeButton.isHidden ? nil : resumeButton.title }
  func pressResumeForTesting() { resume(resumeButton.button) }
  var isSignInVisibleForTesting: Bool { !signInButton.isHidden }
  var shownReport: AgentFailureReport? { report }
  func toggleDetailsForTesting() { toggleDetails(disclosure) }
  func retryForTesting() { retry(retryButton.button) }
  func copyDetailsForTesting() { copyDetails(copyButton) }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.cornerCurve = .continuous
    layer?.applyPaletteCorner(radius: AgentPaletteMetrics.failureCardCornerRadius)
    layer?.backgroundColor = AgentPaletteMetrics.failureCardFill.cgColor

    symbol.translatesAutoresizingMaskIntoConstraints = false
    symbol.image = BolttyIcon.warning.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewBodyFontSize + 3))
    symbol.contentTintColor = AgentPaletteMetrics.failureCardAccent
    symbol.setContentHuggingPriority(.required, for: .horizontal)

    sentence.translatesAutoresizingMaskIntoConstraints = false
    sentence.font = roundedAppFont(size: AgentPaletteMetrics.previewBodyFontSize)
    sentence.textColor = PaletteInk.primary
    sentence.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    for button in [retryButton, chooseModelButton, chooseFolderButton, resumeButton, handOverButton, chooseAgentButton, signInButton, disclosure, copyButton] as [NSView] {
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
    disclosure.font = roundedAppFont(size: AgentPaletteMetrics.previewActivityNameFontSize)
    disclosure.imagePosition = .imageTrailing
    disclosure.contentTintColor = PaletteInk.secondary
    disclosure.onHover = { [weak self] lit in
      self?.disclosure.contentTintColor = lit ? PaletteInk.primary : PaletteInk.secondary
    }
    disclosure.target = self
    disclosure.action = #selector(toggleDetails(_:))
    disclosure.setAccessibilityIdentifier("boltty.ask.failure.details")
    copyButton.isBordered = false
    copyButton.title = ""
    copyButton.imagePosition = .imageOnly
    copyButton.restingTint = ComposerControlGroup.restingInk
    copyButton.hoverTint = .white
    copyButton.hoverBackground = .clear
    copyButton.toolTip = String(localized: "Copy")
    copyButton.setAccessibilityLabel(String(localized: "Copy the details"))
    copyButton.target = self
    copyButton.action = #selector(copyDetails(_:))
    copyButton.setAccessibilityIdentifier("boltty.ask.failure.copy")
    applyCopyGlyph(.copy)

    detailsText.translatesAutoresizingMaskIntoConstraints = false
    detailsText.font = NSFont.monospacedSystemFont(
      ofSize: AgentPaletteMetrics.previewActivityDetailFontSize, weight: .regular
    )
    detailsText.textColor = PaletteInk.secondary
    detailsText.isSelectable = true
    detailsText.allowsEditingTextAttributes = true
    detailsText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    detailsBox.translatesAutoresizingMaskIntoConstraints = false
    detailsBox.wantsLayer = true
    detailsBox.layer?.cornerCurve = .continuous
    detailsBox.layer?.cornerRadius = AgentPaletteMetrics.failureDetailsCornerRadius
    detailsBox.layer?.backgroundColor = AgentPaletteMetrics.failureDetailsFill.cgColor
    detailsBox.addSubview(detailsText)
    detailsBox.addSubview(copyButton)
    detailsBox.isHidden = true

    let headline = NSView()
    headline.translatesAutoresizingMaskIntoConstraints = false
    headline.addSubview(symbol)
    headline.addSubview(sentence)

    controls.orientation = .horizontal
    controls.alignment = .centerY
    controls.spacing = 8
    controls.translatesAutoresizingMaskIntoConstraints = false
    controls.setViews(
      [chooseFolderButton, chooseModelButton, resumeButton, handOverButton, chooseAgentButton, signInButton, retryButton, disclosure],
      in: .leading)

    column.orientation = .vertical
    column.alignment = .leading
    column.spacing = 12
    column.translatesAutoresizingMaskIntoConstraints = false
    column.setViews([headline, controls, detailsBox], in: .leading)
    addSubview(column)

    let pad = AgentPaletteMetrics.failureCardPadding
    let detailsPad = AgentPaletteMetrics.failureDetailsPadding
    NSLayoutConstraint.activate([
      column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
      column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
      column.topAnchor.constraint(equalTo: topAnchor, constant: pad),
      column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -pad),
      headline.widthAnchor.constraint(equalTo: column.widthAnchor),
      symbol.leadingAnchor.constraint(equalTo: headline.leadingAnchor),
      symbol.centerYAnchor.constraint(
        equalTo: sentence.firstBaselineAnchor, constant: -(sentence.font?.capHeight ?? 0) / 2),
      sentence.leadingAnchor.constraint(equalTo: symbol.trailingAnchor, constant: 6),
      sentence.trailingAnchor.constraint(equalTo: headline.trailingAnchor),
      sentence.topAnchor.constraint(equalTo: headline.topAnchor),
      sentence.bottomAnchor.constraint(equalTo: headline.bottomAnchor),
      detailsBox.widthAnchor.constraint(equalTo: column.widthAnchor),

      detailsText.leadingAnchor.constraint(
        equalTo: detailsBox.leadingAnchor, constant: detailsPad
      ),
      detailsText.trailingAnchor.constraint(
        equalTo: copyButton.leadingAnchor, constant: -AgentPaletteMetrics.failureDetailsCopyGap
      ),
      detailsText.topAnchor.constraint(equalTo: detailsBox.topAnchor, constant: detailsPad),
      detailsBox.bottomAnchor.constraint(equalTo: detailsText.bottomAnchor, constant: detailsPad),
      copyButton.widthAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewCopyButtonSize),
      copyButton.heightAnchor.constraint(equalToConstant: AgentPaletteMetrics.previewCopyButtonSize),
      copyButton.trailingAnchor.constraint(
        equalTo: detailsBox.trailingAnchor, constant: -AgentPaletteMetrics.failureDetailsCopyInset),
      copyButton.centerYAnchor.constraint(
        equalTo: detailsText.firstBaselineAnchor,
        constant: -(detailsText.font?.capHeight ?? 0) / 2),
    ])

    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityIdentifier("boltty.ask.failure")
    applyDisclosure()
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
    let sentenceWidth = inner - 18
    if abs(sentence.preferredMaxLayoutWidth - sentenceWidth) > 0.5 {
      sentence.preferredMaxLayoutWidth = sentenceWidth
      sentence.invalidateIntrinsicContentSize()
    }
    let detailsWidth = inner - AgentPaletteMetrics.failureDetailsPadding
      - AgentPaletteMetrics.failureDetailsCopyGap - AgentPaletteMetrics.previewCopyButtonSize
      - AgentPaletteMetrics.failureDetailsCopyInset
    if abs(detailsText.preferredMaxLayoutWidth - detailsWidth) > 0.5 {
      detailsText.preferredMaxLayoutWidth = detailsWidth
      detailsText.invalidateIntrinsicContentSize()
    }
  }

  func apply(_ report: AgentFailureReport) {
    guard self.report != report else { return }
    let isNewFailure = self.report?.details != report.details
    self.report = report
    sentence.stringValue = report.sentence
    let look = PaletteNoticeView.Look(report.kind)
    symbol.image = look.icon.image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewBodyFontSize + 3))
    symbol.contentTintColor = look.tint
    detailsText.stringValue = report.details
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
    disclosure.isHidden = report.details.isEmpty
    if isNewFailure || report.details.isEmpty { collapseDetails() }
    applyCopyGlyph(.copy)
    setAccessibilityLabel(report.sentence)
    needsLayout = true
  }

  func measuredHeight(width: CGFloat) -> CGFloat {
    guard report != nil else { return 0 }
    wrapContents(inCardWidth: width)
    layoutSubtreeIfNeeded()
    return fittingSize.height
  }

  private func collapseDetails() {
    detailsBox.isHidden = true
    applyDisclosure()
  }

  @objc private func toggleDetails(_ sender: NSButton) {
    detailsBox.isHidden.toggle()
    if !detailsBox.isHidden { MotionPreferences.fadeIn(detailsBox, over: Motion.quick) }
    applyDisclosure()
    needsLayout = true
    superview?.needsLayout = true
  }

  private func applyDisclosure() {
    let open = !detailsBox.isHidden
    disclosure.title = String(localized: "Details")
    disclosure.image = BolttyIcon.disclosure(isOpen: open)
      .image(size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewActivityChevronPointSize))
    disclosure.setAccessibilityValue(open ? String(localized: "expanded") : String(localized: "collapsed"))
  }

  private func applyCopyGlyph(_ icon: BolttyIcon) {
    MotionPreferences.crossfade(copyButton)
    let glyph = icon.image(
      size: AgentPaletteMetrics.iconSide(AgentPaletteMetrics.previewFileGlyphPointSize), description: String(localized: "Copy the details"))
    if icon == .check { copyButton.springImage(glyph) } else { copyButton.image = glyph }
  }

  @objc private func retry(_ sender: NSButton) {
    guard retryButton.button.isEnabled, let prompt = report?.retryPrompt else { return }
    retryButton.button.isEnabled = false
    onRetry?(prompt)
  }

  @objc private func chooseModel(_ sender: NSButton) { onChooseModel?() }
  @objc private func chooseFolder(_ sender: NSButton) { onChooseFolder?() }
  @objc private func copySignIn(_ sender: NSButton) {
    guard let command = report?.signInCommand else { return }
    signInCopying.copy(command)
  }

  @objc private func chooseAgent(_ sender: NSButton) { onChooseAgent?(chooseAgentButton) }

  @objc private func resume(_ sender: NSButton) {
    guard let report, let at = report.resumesAt else { return }
    onResume?(report.resumes ? nil : at)
  }

  @objc private func handOver(_ sender: NSButton) {
    guard let agent = report?.handOver else { return }
    onHandOver?(agent)
  }

  @objc private func copyDetails(_ sender: NSButton) {
    guard let details = report?.details else { return }
    copying.copy(details)
  }
}

final class PaletteServiceStack: NSStackView {
  var fill = AgentPaletteMetrics.failureCardFill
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
    layer?.backgroundColor = (styled ? fill : .clear).cgColor
    layer?.applyPaletteCorner(radius: AgentPaletteMetrics.failureCardCornerRadius)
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
