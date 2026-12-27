import AppKit

final class PaletteWorkCheckView: NSStackView {
  var onAction: ((ChatAction) -> Void)?
  var onResize: (() -> Void)? {
    didSet { card.onResize = onResize }
  }
  private let card = SignalCardView(frame: .zero)
  private var shown: WorkCheckReport?
  private var actions: [ChatAction] = []

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    orientation = .vertical
    alignment = .leading
    addArrangedSubview(card)
    card.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    card.setAccessibilityIdentifier("boltty.ask.chat.check")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(_ report: WorkCheckReport?) {
    isHidden = report == nil
    guard report != shown else { return }
    shown = report
    actions = []
    guard let report else { return }
    card.show(Self.content(report), buttons: buttons(report))
  }

  static func content(_ report: WorkCheckReport) -> SignalCardView.Content {
    let checker = report.checker.shortDisplayName
    let (tone, sign, title): (RingTone, BolttyIcon, String) = switch report.state {
    case .checking: (.working, .solidMagnifier, String(localized: "\(checker) is checking this"))
    case .waiting: (.waiting, .solidQuestion, String(localized: "\(checker) has a question about this"))
    case .clean: (.done, .solidCheck, String(localized: "\(checker) found no problems"))
    case .problems(let count): (.waiting, .solidAlert, String(localized: "\(checker) found \(count) problems"))
    case .unsaid: (.idle, .solidMagnifier, String(localized: "\(checker) has checked this"))
    case .failed: (.failed, .solidAlert, String(localized: "\(checker) couldn't finish the check"))
    }
    return SignalCardView.Content(tone: tone, mark: .sign(sign), title: title, lines: 2)
  }

  private func buttons(_ report: WorkCheckReport) -> [GlassPillLabelButton] {
    let open = button(
      report.isInCheck ? String(localized: "Back to Chat") : String(localized: "Open Check"), .openChat(report.opens))
    switch report.state {
    case .checking:
      return [button(String(localized: "Stop"), .stopCheck(report.check)), open]
    case .problems:
      let fix = button(
        String(localized: "Ask \(report.author.shortDisplayName) to Fix"), .fixChecked(report.check))
      fix.isPrimary = true
      return [open, fix]
    case .waiting, .clean, .unsaid, .failed:
      return [open]
    }
  }

  private func button(_ title: String, _ action: ChatAction) -> GlassPillLabelButton {
    let button = GlassPillLabelButton(frame: .zero)
    button.title = title
    button.tag = actions.count
    button.target = self
    button.action = #selector(press(_:))
    actions.append(action)
    return button
  }

  @objc private func press(_ sender: GlassPillLabelButton) {
    guard actions.indices.contains(sender.tag) else { return }
    onAction?(actions[sender.tag])
  }
}
