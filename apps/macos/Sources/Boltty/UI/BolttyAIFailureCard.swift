import AppKit

final class BolttyAIFailureCard: NSView {
  var onAction: ((ChatAction) -> Void)?

  private let card = SignalCardView(frame: .zero)
  private let retryButton = BolttyAIFailureCard.button("boltty.ask.failure.retry")
  private let chooseModelButton = BolttyAIFailureCard.button("boltty.ask.failure.model")
  private let chooseFolderButton = BolttyAIFailureCard.button("boltty.ask.failure.folder")
  private let handOverButton = BolttyAIFailureCard.button("boltty.ask.failure.handOver")
  private let resumeButton = BolttyAIFailureCard.button("boltty.ask.failure.resume")
  private let signInButton = BolttyAIFailureCard.button("boltty.ask.failure.signIn")
  private let moreButton = BolttyAIFailureCard.button("boltty.ask.failure.more")
  private lazy var signInCopying = CopyConfirmation { [weak self] copied in
    guard let self else { return }
    MotionPreferences.crossfade(self.signInButton)
    self.signInButton.title = copied ? CardAnswerButtons.copiedTitle : Self.copyCommand
  }
  private let words = SignalWords()
  private var showsDetails = false
  private var lit: Int?
  private var shownAt: Date?
  static let pressGuard: TimeInterval = 0.5
  private var report: AgentFailureReport?
  private static let copyCommand = String(localized: "Copy Command")

  var visibleWordsForTesting: String { report?.words.spoken ?? "" }
  var isShowingDetailsForTesting: Bool { showsDetails }
  var detailsTextForTesting: String { words.words }
  var isRetryVisibleForTesting: Bool { card.buttons.contains { $0 === retryButton } }
  var buttonTitlesForTesting: [String] { card.buttons.map(\.title) }
  var shownReport: AgentFailureReport? { report }
  func retryForTesting() { retry(retryButton) }
  func copyDetailsForTesting() { copyDetails() }

  private static func button(_ id: String) -> GlassPillLabelButton {
    let made = GlassPillLabelButton(frame: .zero)
    made.setAccessibilityIdentifier(id)
    return made
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    for (button, action) in [
      (retryButton, #selector(retry(_:))), (chooseModelButton, #selector(chooseModel(_:))),
      (chooseFolderButton, #selector(chooseFolder(_:))), (handOverButton, #selector(handOver(_:))),
      (resumeButton, #selector(resume(_:))), (signInButton, #selector(copySignIn(_:))),
      (moreButton, #selector(showMore(_:))),
    ] {
      button.target = self
      button.action = action
    }
    chooseModelButton.title = String(localized: "Choose Model")
    chooseFolderButton.title = String(localized: "Choose Folder…")
    signInButton.title = Self.copyCommand
    moreButton.leadingIcon = .ellipsis
    moreButton.opensMenuOnPress = true
    moreButton.toolTip = String(localized: "More")
    moreButton.setAccessibilityLabel(String(localized: "More"))
    addSubview(card)
    NSLayoutConstraint.activate([
      card.leadingAnchor.constraint(equalTo: leadingAnchor),
      card.trailingAnchor.constraint(equalTo: trailingAnchor),
      card.topAnchor.constraint(equalTo: topAnchor),
      card.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    setAccessibilityIdentifier("boltty.ask.failure")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(_ report: AgentFailureReport) {
    retryButton.isEnabled = report.canRetry
    guard self.report != report else { return }
    if self.report?.details != report.details || self.report?.opensDetails != report.opensDetails {
      showsDetails = report.opensDetails
    }
    self.report = report
    lit = nil
    shownAt = Date()
    retryButton.title = report.kind == .quit ? String(localized: "Continue") : String(localized: "Retry")
    if let agent = report.handOver { handOverButton.title = String(localized: "Ask \(agent.shortDisplayName)") }
    if let at = report.resumesAt {
      resumeButton.title = report.resumes
        ? String(localized: "Don't Continue")
        : String(localized: "Continue at \(AgentUsageWindow.resetPhrase(at))")
    }
    show(report)
  }

  private func show(_ report: AgentFailureReport) {
    let mark: SignalMark = report.wait.map { .wait(from: $0.start, until: $0.end) } ?? .sign(report.kind.sign)
    words.show(report.details)
    let buttons = buttons(for: report)
    lit = lit.map { min($0, buttons.count - 1) } ?? (report.resumes || buttons.isEmpty ? nil : buttons.count - 1)
    for (index, button) in buttons.enumerated() { button.isPrimary = index == lit }
    card.show(
      SignalCardView.Content(
        tone: report.tone, mark: mark, title: report.words.title, detail: report.words.hint, code: report.words.code),
      buttons: buttons,
      extras: menuAgents(for: report).isEmpty && report.details.isEmpty ? [] : [moreButton],
      body: showsDetails && !report.details.isEmpty
        ? SignalCardView.Body(view: words, height: { [words] in words.height(width: $0) }) : nil)
    card.setAccessibilityLabel(report.words.spoken)
  }

  func moveFocus(by step: Int) -> Bool {
    guard !card.buttons.isEmpty else { return false }
    let next = (lit ?? card.buttons.count) + step
    lit = min(max(next, 0), card.buttons.count - 1)
    for (index, button) in card.buttons.enumerated() { button.isPrimary = index == lit }
    return true
  }

  var takesReturn: Bool { lit != nil }

  func pressLit(now: Date = Date()) {
    guard let lit, card.buttons.indices.contains(lit), card.buttons[lit].isEnabled,
          now.timeIntervalSince(shownAt ?? .distantPast) >= Self.pressGuard else { return NSSound.beep() }
    let button = card.buttons[lit]
    button.sendAction(button.action, to: button.target)
  }

  /// The one to press is last, and bright.
  private func buttons(for report: AgentFailureReport) -> [GlassPillLabelButton] {
    let offered: [(GlassPillLabelButton, Bool)] = [
      (handOverButton, report.handOver != nil && !report.resumes), (retryButton, report.canRetry),
      (signInButton, report.signInCommand != nil), (resumeButton, report.resumesAt != nil),
      (chooseModelButton, report.offersModelChoice), (chooseFolderButton, report.offersFolderChoice),
    ]
    return offered.filter(\.1).map(\.0)
  }

  private func menuAgents(for report: AgentFailureReport) -> [AgentId] {
    (report.resumes ? [report.handOver].compactMap { $0 } : []) + report.otherAgents
  }

  @objc private func retry(_ sender: NSButton) {
    guard retryButton.isEnabled, let prompt = report?.retryPrompt else { return }
    retryButton.isEnabled = false
    onAction?(.retry(prompt))
  }

  @objc private func chooseModel(_ sender: NSButton) { onAction?(.chooseModel) }
  @objc private func chooseFolder(_ sender: NSButton) { onAction?(.chooseFolder) }

  @objc private func copySignIn(_ sender: NSButton) {
    guard let command = report?.signInCommand else { return }
    signInCopying.copy(command)
  }

  @objc private func resume(_ sender: NSButton) {
    guard let report, let at = report.resumesAt else { return }
    onAction?(.resume(at: report.resumes ? nil : at))
  }

  @objc private func handOver(_ sender: NSButton) {
    guard let agent = report?.handOver else { return }
    onAction?(.handOver(to: agent))
  }

  @objc private func showMore(_ sender: NSButton) {
    guard let menu = moreMenu() else { return }
    onAction?(.showMenu(menu, under: moreButton))
  }

  private func moreMenu() -> NSMenu? {
    guard let report else { return nil }
    let menu = ModelMenu.continueIn(menuAgents(for: report)) { [weak self] in self?.onAction?(.handOver(to: $0)) }
    if !report.details.isEmpty {
      if !menu.items.isEmpty { menu.addItem(.separator()) }
      menu.addItem(WorkingDirectoryMenuItem(
        title: showsDetails ? String(localized: "Hide Details") : String(localized: "Show Details")
      ) { [weak self] in self?.toggleDetails() })
      menu.addItem(WorkingDirectoryMenuItem(title: String(localized: "Copy Details")) { [weak self] in self?.copyDetails() })
    }
    return menu.items.isEmpty ? nil : menu
  }

  private func toggleDetails() {
    guard let report else { return }
    showsDetails.toggle()
    show(report)
    if showsDetails { MotionPreferences.fadeIn(words, over: Motion.quick) }
  }

  private func copyDetails() {
    guard let details = report?.details, !details.isEmpty else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(details, forType: .string)
  }

  override func menu(for event: NSEvent) -> NSMenu? { moreMenu() }
}

extension AgentFailureReport {
  var tone: RingTone {
    switch kind {
    case .broke: .failed
    case .quit: .idle
    case .limit where resumes: .working
    case .limit, .signIn, .folder, .model: .waiting
    }
  }
}

extension AgentFailureReport.Kind {
  var sign: BolttyIcon {
    switch self {
    case .broke, .model: .solidAlert
    case .limit: .solidHourglass
    case .signIn: .solidPerson
    case .folder: .solidFolder
    case .quit: .solidPower
    }
  }
}
