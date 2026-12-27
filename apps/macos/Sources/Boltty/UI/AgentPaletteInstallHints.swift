import AppKit

final class BolttyAINoAgentsView: NSView {
  var onOpenSettings: (() -> Void)?

  private let face = MascotNSView(conversationID: UUID(), look: .boltty)
  private let settingsButtonPill = GlassPillButton.titled(String(localized: "Open Settings"))
  private var settingsButton: NSButton { settingsButtonPill.button }

  var faceLookForTesting: MascotLook { face.look }
  var buttonTitleForTesting: String { settingsButton.title }
  func pressOpenSettingsForTesting() { openSettings(settingsButton) }

  init(areInstalled: Bool = false) {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false

    face.emotion = .concerned
    face.reduceMotion = MotionPreferences.reduceMotion
    face.translatesAutoresizingMaskIntoConstraints = false

    let title = NSTextField(labelWithString: areInstalled ? String(localized: "No agent is ready") : String(localized: "No agents found"))
    title.font = roundedAppFont(size: AgentPaletteMetrics.resultsTitleFontSize, weight: .medium)
    title.textColor = .labelColor

    let subtitle = NSTextField(
      wrappingLabelWithString:
        areInstalled
          ? String(localized: "Sign in to one, or switch one on in Settings.")
          : String(localized: "Boltty works with the CLI agents on this Mac. Install one in Settings.")
    )
    subtitle.font = roundedAppFont(size: AgentPaletteMetrics.resultsSubtitleFontSize)
    subtitle.textColor = .secondaryLabelColor
    subtitle.alignment = .center
    subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    title.alignment = .center

    settingsButton.target = self
    settingsButton.action = #selector(openSettings(_:))
    settingsButton.setAccessibilityIdentifier("boltty.ask.noAgents.openSettings")

    let stack = NSStackView(views: [title, subtitle, settingsButtonPill])
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 6
    stack.setCustomSpacing(2, after: title)
    stack.setCustomSpacing(12, after: subtitle)
    stack.translatesAutoresizingMaskIntoConstraints = false

    addSubview(face)
    addSubview(stack)
    NSLayoutConstraint.activate([
      face.centerXAnchor.constraint(equalTo: centerXAnchor),
      face.topAnchor.constraint(
        equalTo: topAnchor, constant: AgentPaletteMetrics.resultsEmptyOwnVerticalPadding),
      face.widthAnchor.constraint(
        equalToConstant: AgentPaletteMetrics.resultsEmptyMascotSize),
      face.heightAnchor.constraint(
        equalToConstant: AgentPaletteMetrics.resultsEmptyMascotSize),

      stack.topAnchor.constraint(
        equalTo: face.bottomAnchor, constant: AgentPaletteMetrics.resultsEmptyMascotTextSpacing),
      stack.bottomAnchor.constraint(
        equalTo: bottomAnchor, constant: -AgentPaletteMetrics.resultsEmptyOwnVerticalPadding),
      stack.centerXAnchor.constraint(equalTo: centerXAnchor),
      stack.leadingAnchor.constraint(
        greaterThanOrEqualTo: leadingAnchor, constant: AgentPaletteMetrics.resultsRowHorizontalInset),
      stack.trailingAnchor.constraint(
        lessThanOrEqualTo: trailingAnchor, constant: -AgentPaletteMetrics.resultsRowHorizontalInset),
      subtitle.widthAnchor.constraint(
        lessThanOrEqualTo: widthAnchor, constant: -AgentPaletteMetrics.resultsRowHorizontalInset * 2),
    ])
  }

  @objc private func openSettings(_ sender: NSButton) {
    onOpenSettings?()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
}
