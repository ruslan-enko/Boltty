import Foundation

struct ChatProgress: Equatable, Sendable {
  enum End: Equatable, Sendable { case broke, stopped, limit(until: Date?) }

  var done = 0
  var steps = 0
  var startedAt: Date?
  var seconds: Int?
  var end: End?
  var reason: String?
  var added = 0
  var removed = 0
  var files = 0
  var commands = 0

  var share: Double? { steps > 0 ? Double(done) / Double(steps) : nil }

  static func of(_ conversation: Conversation, _ transcript: ConversationTranscript) -> ChatProgress {
    let state = conversation.lastKnownState
    guard state == .working || state == .waiting || conversation.hasUnread else { return ChatProgress() }
    var progress = ChatProgress()
    let asked = transcript.messages.lastIndex { $0.role == .user }
    let turn = transcript.messages[(asked.map { $0 + 1 } ?? 0)...]
    progress.startedAt = asked.map { transcript.messages[$0].createdAt }
    if state != .working, state != .waiting, let start = progress.startedAt,
       let ended = turn.compactMap(\.completedAt).max() {
      progress.seconds = max(1, Int(ended.timeIntervalSince(start).rounded()))
    }
    var changed = Set<String>()
    for message in turn {
      for case let .activity(activity) in message.parts {
        if let plan = activity.plan {
          (progress.done, progress.steps) = (plan.count { $0.status == .completed }, plan.count)
          continue
        }
        guard activity.state == .completed else { continue }
        if AgentActivityGroup.kind(of: activity) == .command { progress.commands += 1 }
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
    if state == .failed { progress.reason = failure.flatMap(AgentFailureReport.brief) }
    return progress
  }
}

struct ChatRing: Equatable {
  enum Tone: Equatable { case working(AgentId), waiting, done, failed, stopped }
  enum Label: Equatable { case words(String), clock(since: Date) }

  var tone: Tone
  /// None is work with no plan to measure it by: it is drawn as beads, never as a share.
  var share: Double?
  var label: Label

  static func of(_ item: BolttyAISessionItem, now: Date = Date()) -> ChatRing? {
    let progress = item.progress
    switch item.state {
    case .running:
      let label: Label = progress.steps > 0
        ? .words(String(localized: "\(progress.done) of \(progress.steps)"))
        : progress.startedAt.map { .clock(since: $0) } ?? .words("")
      return ChatRing(tone: .working(item.agent), share: progress.share, label: label)
    case .blocked:
      return ChatRing(tone: .waiting, share: 1, label: .words(String(
        localized: "history.ring.asks", defaultValue: "Asks",
        comment: "One short word in a chat's ring and at its row's end: the agent asks the person something")))
    case .failed where item.hasUnread:
      let share = progress.share ?? 1
      switch progress.end {
      case .limit(let until):
        let back = until.flatMap { $0 > now ? AgentUsageWindow.countdown(to: $0, now: now) : nil }
        return ChatRing(tone: .waiting, share: share, label: .words(back ?? String(
          localized: "history.ring.limit", defaultValue: "Limit",
          comment: "One short word in a chat's ring: the plan's limit is used up")))
      case .stopped:
        return ChatRing(tone: .stopped, share: share, label: .words(String(
          localized: "history.ring.stopped", defaultValue: "Stopped",
          comment: "One short word in a chat's ring: the turn was cut off")))
      case .broke, nil:
        return ChatRing(tone: .failed, share: share, label: .words(String(
          localized: "history.ring.failed", defaultValue: "Failed",
          comment: "One short word in a chat's ring: the turn failed")))
      }
    case .finished where item.hasUnread, nil where item.hasUnread:
      return ChatRing(tone: .done, share: 1, label: .words(String(
        localized: "history.ring.done", defaultValue: "Done",
        comment: "One short word in a chat's ring: it finished and was not read yet")))
    case .failed, .finished, nil:
      return nil
    }
  }

  func words(now: Date = Date()) -> String {
    switch label {
    case let .words(words): words
    case let .clock(since): Self.clock(max(0, Int(now.timeIntervalSince(since))))
    }
  }

  var ticks: Bool { if case .clock = label { true } else { false } }

  static func clock(_ seconds: Int) -> String {
    guard seconds >= 3600 else { return "\(seconds / 60):\(String(format: "%02d", seconds % 60))" }
    return String(localized: "\(seconds / 3600)h \(seconds % 3600 / 60)m")
  }
}
