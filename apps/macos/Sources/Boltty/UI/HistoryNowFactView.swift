import AppKit

enum HistoryNowFact: Equatable {
  case limit(Int)
  case context(Int)
  case changes(added: Int, files: Int)
  case time(Int?)
  case commands(Int)

  static func of(_ item: BolttyAISessionItem, limit: Int?, context: Int?) -> [HistoryNowFact] {
    let progress = item.progress
    var facts: [HistoryNowFact] = []
    if let limit { facts.append(.limit(limit)) }
    if let context { facts.append(.context(context)) }
    if progress.files > 0 {
      facts.append(.changes(added: progress.added, files: progress.files))
    } else if progress.commands > 0 {
      facts.append(.commands(progress.commands))
    }
    if let seconds = progress.seconds {
      facts.append(.time(seconds))
    } else if progress.steps > 0, NowFeed.works(item) {
      facts.append(.time(nil))
    }
    return facts
  }

  var icon: BolttyIcon {
    switch self {
    case .limit: .bolt
    case .context: .doc
    case .changes: .pencil
    case .time: .clock
    case .commands: .terminal
    }
  }

  var ink: RingInk {
    switch self {
    case .limit(let used): RingInk.limit(used: used)
    case .context: RingInk.context
    case .changes: RingInk.done
    case .time: RingInk.time
    case .commands: RingInk.count
    }
  }

  var share: Double? {
    switch self {
    case .limit(let percent), .context(let percent): Double(percent) / 100
    case .changes, .time, .commands: nil
    }
  }

  func value(startedAt: Date?, now: Date = Date()) -> String {
    switch self {
    case .limit(let percent), .context(let percent): "\(percent)%"
    case .changes(let added, _): "+\(added)"
    case .time(let seconds):
      ChatRing.clock(seconds ?? startedAt.map { max(0, Int(now.timeIntervalSince($0))) } ?? 0)
    case .commands(let count): "\(count)"
    }
  }

  var caption: String? {
    switch self {
    case .limit, .context: nil
    case .changes(_, let files):
      String(localized: "history.fact.files", defaultValue: "\(files) files",
             comment: "Under the lines added, on a chat's row on Now: how many files the turn changed")
    case .time:
      String(localized: "history.fact.time", defaultValue: "time",
             comment: "Under how long a turn took, on a chat's row on Now")
    case .commands(1):
      String(localized: "history.fact.command", defaultValue: "command",
             comment: "Under the number of commands a turn ran, on a chat's row on Now: a label, the number stands over it")
    case .commands:
      String(localized: "history.fact.commands", defaultValue: "commands",
             comment: "Under the number of commands a turn ran, on a chat's row on Now: a label, the number stands over it")
    }
  }

  func spoken(startedAt: Date?) -> String {
    let value = value(startedAt: startedAt)
    return switch self {
    case .limit: String(localized: "history.fact.limit", defaultValue: "\(value) of the plan used",
                        comment: "VoiceOver, on a chat's row on Now")
    case .context: String(localized: "history.fact.context", defaultValue: "\(value) of the context used",
                          comment: "VoiceOver, on a chat's row on Now")
    case .changes, .time, .commands: "\(value) \(caption ?? "")"
    }
  }
}

final class HistoryNowFactView: NSView {
  static let ringSide: CGFloat = 38
  static let height: CGFloat = 48
  private static let line: CGFloat = 4
  private static let icon: CGFloat = 13
  private static let countIcon: CGFloat = 14

  private(set) var fact: HistoryNowFact
  var startedAt: Date?
  private let ring = RingView(line: HistoryNowFactView.line)
  private let icon = NSImageView()
  private let value = NSTextField(labelWithString: "")
  private let caption = NSTextField(labelWithString: "")

  override var isFlipped: Bool { true }

  init(_ fact: HistoryNowFact, startedAt: Date?) {
    self.fact = fact
    self.startedAt = startedAt
    super.init(frame: .zero)
    addSubview(ring)
    icon.imageScaling = .scaleNone
    addSubview(icon)
    addSubview(value)
    caption.font = roundedAppFont(size: AgentPaletteMetrics.typeFootnote)
    caption.textColor = PaletteInk.secondary
    addSubview(caption)
    setAccessibilityElement(false)
    draw(animated: false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  /// The same number grown is the same view, so its ring runs on from where it stood.
  func takes(_ next: HistoryNowFact) -> Bool { next.icon == fact.icon }

  func show(_ next: HistoryNowFact, startedAt: Date?) {
    self.startedAt = startedAt
    fact = next
    draw(animated: true)
  }

  func tick() {
    if fact == .time(nil) { draw(animated: false) }
  }

  private func draw(animated: Bool) {
    let isRing = fact.share != nil
    ring.isHidden = !isRing
    ring.show(fact.share.map { RingView.Look(fill: .share($0), ink: fact.ink.arc) }, animated: animated)
    icon.image = fact.icon.image(size: AgentPaletteMetrics.iconSide(isRing ? Self.icon : Self.countIcon))
    icon.contentTintColor = fact.ink.words
    value.font = (isRing
      ? roundedAppFont(size: AgentPaletteMetrics.typeFootnote, weight: .semibold)
      : roundedAppFont(size: AgentPaletteMetrics.typeSecondary, weight: .semibold)).withMonospacedDigits
    value.textColor = fact.ink.words
    value.stringValue = fact.value(startedAt: startedAt)
    caption.stringValue = fact.caption ?? ""
    needsLayout = true
  }

  var width: CGFloat {
    let words = max(value.attributedStringValue.size().width, fact.caption == nil ? 0 : caption.attributedStringValue.size().width)
    return ceil(max(fact.share == nil ? 0 : Self.ringSide, words))
  }

  override func layout() {
    super.layout()
    let side = icon.image?.size.width ?? 0
    if fact.share != nil {
      ring.frame = CGRect(x: (bounds.width - Self.ringSide) / 2, y: 2, width: Self.ringSide, height: Self.ringSide)
      icon.frame = CGRect(x: ring.frame.midX - side / 2, y: ring.frame.midY - side / 2, width: side, height: side)
      value.centre(at: CGPoint(x: bounds.midX, y: ring.frame.midY + Self.ringSide * 0.53))
    } else {
      let valueHeight = ceil(value.intrinsicContentSize.height), captionHeight = ceil(caption.intrinsicContentSize.height)
      let top = ((bounds.height - side - valueHeight - captionHeight) / 2).rounded()
      icon.frame = CGRect(x: ((bounds.width - side) / 2).rounded(), y: top, width: side, height: side)
      value.centre(at: CGPoint(x: bounds.midX, y: top + side + valueHeight / 2))
      caption.centre(at: CGPoint(x: bounds.midX, y: top + side + valueHeight + captionHeight / 2))
    }
  }
}
