import Foundation

struct NotchStep: Equatable {
  enum Kind: Equatable, CaseIterable { case read, edit, run, think }

  static let longest = 4.0

  var kind: Kind
  var seconds: TimeInterval = 0
  var since: Date?

  func weight(now: Date = Date()) -> Double {
    let spent = max(0, since.map { now.timeIntervalSince($0) } ?? seconds)
    return 1 + (Self.longest - 1) * min(1, log2(1 + spent) / 6)
  }
}

struct NotchTurn: Equatable {
  struct Plan: Equatable {
    var done: Int
    var count: Int
    var stepsSince = 0
  }

  var steps: [NotchStep] = []
  var plan: Plan?
  var doing = ""
  var answer = ""
  var since: Date?
  var until: Date?
  var files = 0
  var added = 0
  var removed = 0

  var made: Int { steps.count { $0.kind != .think } }
  func count(_ kind: NotchStep.Kind) -> Int { steps.count { $0.kind == kind } }

  func seconds(now: Date) -> Int? {
    since.map { max(0, Int((until ?? now).timeIntervalSince($0))) }
  }

  static func reading(_ transcript: ConversationTranscript, isOver: Bool) -> NotchTurn {
    let asked = transcript.messages.lastIndex { $0.role == .user }
    let messages = Array(transcript.messages[(asked.map { $0 + 1 } ?? 0)...])
    let work = PaletteTurnWork.steps(of: messages)
    var turn = NotchTurn(steps: work.map { step(of: $0, isOver: isOver) })
    turn.since = asked.map { transcript.messages[$0].createdAt }
    if isOver {
      turn.until = messages.compactMap(\.completedAt).max()
        ?? work.compactMap(\.endedAt).max() ?? messages.last?.createdAt
      turn.answer = AnswerReading.reply(in: transcript.messages)
        .map { BolttyAISessionList.plainPreview($0.plainText, limit: 160) } ?? ""
    } else {
      turn.doing = ChatTimeline.liveWords(work)
    }
    turn.count(messages)
    return turn
  }

  private static func step(of activity: AgentActivity, isOver: Bool) -> NotchStep {
    let kind: NotchStep.Kind = if activity.isThought {
      .think
    } else if AgentActivityGroup.runsInShell(activity) {
      .run
    } else {
      switch AgentActivityGroup.kind(of: activity) {
      case .edit: .edit
      case .read, .search, .browse: .read
      case .command, .agent, .other: .run
      }
    }
    let isLive = !isOver && (activity.state == .running || activity.state == .pending)
    return NotchStep(
      kind: kind, seconds: Double(ChatDeck.seconds(of: activity) ?? 0), since: isLive ? activity.startedAt : nil)
  }

  private mutating func count(_ messages: [ConversationMessage]) {
    var changed = Set<String>()
    for message in messages where message.role == .agent {
      for case let .activity(activity) in message.parts {
        if let steps = activity.plan, !steps.isEmpty {
          plan = Plan(done: steps.count { $0.status == .completed }, count: steps.count)
          continue
        }
        plan?.stepsSince += 1
        guard activity.state == .completed else { continue }
        let paths = TurnChanges.changed(by: activity)
        guard !paths.isEmpty else { continue }
        changed.formUnion(paths)
        added += activity.diff?.added ?? 0
        removed += activity.diff?.removed ?? 0
      }
    }
    files = changed.count
  }
}

struct NotchFacts: Equatable {
  struct Limit: Equatable {
    var used: Int
    var grew = 0
  }

  struct Failure: Equatable {
    var sentence = ""
    var retry: String?
    var resets: Date?
    var window: TimeInterval?
    var resumesAt: Date?
    var resumes = false
    var next: AgentId?
  }

  var turn = NotchTurn()
  var limit: Limit?
  var context: Int?
  var question: AgentQuestion?
  var askedAt: Date?
  var failure: Failure?
}

enum NotchAction: Equatable {
  case open
  case answer(AgentQuestion, CardAnswer)
  case retry(String)
  case ask(AgentId)
  case resume(Date?)
}
