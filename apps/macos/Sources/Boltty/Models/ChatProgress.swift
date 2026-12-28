import Foundation

struct ChatProgress: Equatable, Sendable {
  enum End: Equatable, Sendable { case broke, stopped, limit(until: Date?) }

  var done = 0
  var steps = 0
  var startedAt: Date?
  var end: End?
  var why: AgentFailureReport.Brief?
  var ask: Attention.Ask?
  var added = 0
  var removed = 0
  var files = 0
  /// What it does this moment; none while it thinks.
  var doing: AgentActivity.Kind?

  var share: Double? { steps > 0 ? Double(done) / Double(steps) : nil }

  static func of(_ conversation: Conversation, _ transcript: ConversationTranscript, stands: Bool = false) -> ChatProgress {
    let state = conversation.lastKnownState
    guard state == .working || state == .waiting || conversation.hasUnread || stands else { return ChatProgress() }
    var progress = ChatProgress()
    let asked = transcript.messages.lastIndex { $0.role == .user }
    let turn = transcript.messages[(asked.map { $0 + 1 } ?? 0)...]
    progress.startedAt = asked.map { transcript.messages[$0].createdAt }
    var changed = Set<String>()
    for message in turn {
      for case let .activity(activity) in message.parts {
        if let plan = activity.plan {
          (progress.done, progress.steps) = (plan.count { $0.status == .completed }, plan.count)
          continue
        }
        if state == .working {
          progress.doing = activity.state == .running || activity.state == .pending
            ? AgentActivityGroup.kind(of: activity) : nil
        }
        guard activity.state == .completed else { continue }
        let paths = TurnChanges.changed(by: activity)
        guard !paths.isEmpty else { continue }
        changed.formUnion(paths)
        progress.added += activity.diff?.added ?? 0
        progress.removed += activity.diff?.removed ?? 0
      }
    }
    progress.files = changed.count
    let failure = turn.last { $0.failure != nil }?.failure
    switch state {
    case .failed: progress.end = .broke
    case .interrupted: progress.end = .stopped
    case .rateLimited: progress.end = .limit(until: failure?.rateLimit?.resetsAt)
    case .idle, .working, .waiting: break
    }
    if state == .failed { progress.why = failure.flatMap(AgentFailureReport.brief) }
    if state == .waiting, let open = transcript.openInteraction ?? transcript.interactions.last {
      progress.ask = Attention.ask(for: open.kind)
    }
    return progress
  }
}

struct ChatRing: Equatable, Sendable {
  enum Share: Equatable, Sendable {
    case part(Double)
    case left(from: Date, to: Date)

    func value(now: Date) -> Double {
      switch self {
      case .part(let part): return min(1, max(0, part))
      case let .left(from, to):
        let whole = to.timeIntervalSince(from)
        return whole > 0 ? min(1, max(0, to.timeIntervalSince(now) / whole)) : 0
      }
    }
  }

  var tone: RingTone
  /// None measures nothing, as work with no plan: then there is no ring, only the face and its badge.
  var share: Share?
  var parts = 1
  var icon: BolttyIcon
  var figure: RowFigure

  /// The sign on the face, only where something is to be noticed: work and a wait for the next run are how things are.
  var badge: BolttyIcon? {
    if case .left = share, tone == .idle { return nil }
    return tone == .working ? nil : icon
  }

  /// How the face looks: the same news as the ring's, seen before it is read.
  var mood: MascotEmotion {
    switch tone {
    case .working: .thinking
    case .waiting: icon == .solidHourglass ? .sleeping : .concerned
    case .done: .happy
    case .failed: .sad
    case .idle: .curious
    }
  }

  func drawn(now: Date = Date()) -> Double? { parts > 1 ? 1 : share?.value(now: now) }

  func words(now: Date = Date()) -> String { figure.value.said(now: now) }

  var beat: TimeInterval? {
    var beats = [figure.beat].compactMap { $0 }
    if case .left = share { beats.append(20) }
    return beats.min()
  }

  static func of(_ item: BolttyAISessionItem, now: Date = Date()) -> ChatRing? {
    let progress = item.progress
    let part = progress.share.map(Share.part)
    switch item.state {
    case .running:
      let clock = progress.startedAt.map { LiveWords.clock(since: $0) } ?? .words("")
      let figure = progress.steps > 0
        ? RowFigure(String(localized: "\(progress.done) of \(progress.steps)"), clock)
        : RowFigure(clock)
      return ChatRing(tone: .working, share: part, icon: progress.doing.map(DeckIcons.solid) ?? .solidThinking, figure: figure)
    case .blocked:
      return ChatRing(
        tone: .waiting, icon: progress.ask == .answer ? .solidQuestion : .solidLock,
        figure: RowFigure(RowFigure.asks))
    case .failed where item.isNews:
      switch progress.end {
      case .limit(let until):
        return ChatRing(tone: .waiting, share: part, icon: .solidHourglass, figure: .limit(until: until, now: now))
      case .stopped: return ChatRing(tone: .idle, share: part, icon: .solidStop, figure: RowFigure(RowFigure.stopped))
      case .broke, nil: return ChatRing(tone: .failed, share: part, icon: .solidAlert, figure: RowFigure(RowFigure.failed))
      }
    case .finished where item.isNews, nil where item.isNews:
      return ChatRing(tone: .done, icon: .solidCheck, figure: RowFigure(RowFigure.done))
    case .failed, .finished, nil:
      return nil
    }
  }

  /// The one number at an Active row's end: what a finished turn changed, else what the ring says.
  static func figure(of item: BolttyAISessionItem) -> RowFigure? {
    guard let ring = of(item), !NowFeed.saysWhy(item) else { return nil }
    let progress = item.progress
    guard ring.tone == .done, progress.files > 0 else { return ring.figure }
    return .changed(added: progress.added, removed: progress.removed, files: progress.files)
  }
}

extension RowFigure {
  static var asks: String {
    String(localized: "history.ring.asks", defaultValue: "Asks",
           comment: "One short word at a chat's row's end: the agent asks the person something")
  }
  static var failed: String {
    String(localized: "history.ring.failed", defaultValue: "Failed",
           comment: "One short word at a chat's row's end: the turn failed")
  }
  static var stopped: String {
    String(localized: "history.ring.stopped", defaultValue: "Stopped",
           comment: "One short word at a chat's row's end: the turn was cut off")
  }
  static var done: String {
    String(localized: "history.ring.done", defaultValue: "Done",
           comment: "One short word at a chat's row's end: it finished and was not read yet")
  }

  static func limit(until: Date?, now: Date) -> RowFigure {
    guard let until, until > now else {
      return RowFigure(String(localized: "history.ring.limit", defaultValue: "Limit",
                              comment: "One short word at a chat's row's end: the plan's limit is used up"))
    }
    return RowFigure(.left(until: until), .words(String(
      localized: "history.limit.toReset", defaultValue: "to reset",
      comment: "Under a time left, on a chat's row: until the plan's limit resets, as in '3h' over 'to reset'")))
  }

  static func changed(added: Int, removed: Int, files: Int) -> RowFigure {
    RowFigure(
      added > 0 || removed == 0 ? "+\(added)" : "−\(removed)", .words(String(localized: "\(files) files")),
      isAdded: added > 0)
  }
}
