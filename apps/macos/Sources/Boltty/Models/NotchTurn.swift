import Foundation

struct NotchTurn: Equatable {
  struct Plan: Equatable {
    var done: Int
    var count: Int

    var share: Double { count > 0 ? min(1, Double(done) / Double(count)) : 1 }
  }

  /// Steps that did something: a thought is not one.
  var made = 0
  var plan: Plan?
  var doing = ""
  var answer = ""
  var since: Date?
  var until: Date?
  var files = 0
  var added = 0
  var removed = 0

  func seconds(now: Date) -> Int? {
    since.map { max(0, Int((until ?? now).timeIntervalSince($0))) }
  }

  static func reading(_ transcript: ConversationTranscript, isOver: Bool) -> NotchTurn {
    let asked = transcript.messages.lastIndex { $0.role == .user }
    let messages = Array(transcript.messages[(asked.map { $0 + 1 } ?? 0)...])
    let work = PaletteTurnWork.steps(of: messages)
    var turn = NotchTurn(made: work.count { !$0.isThought })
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

  private mutating func count(_ messages: [ConversationMessage]) {
    var changed = Set<String>()
    for message in messages where message.role == .agent {
      for case let .activity(activity) in message.parts {
        if let steps = activity.plan, !steps.isEmpty {
          plan = Plan(done: steps.count { $0.status == .completed }, count: steps.count)
          continue
        }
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
  struct Failure: Equatable {
    var words: AgentFailureReport.Words?
    var retry: String?
    var resets: Date?
    var window: TimeInterval?
    var resumesAt: Date?
    var resumes = false
    var next: AgentId?
  }

  var turn = NotchTurn()
  var limitLeft: Int?
  var contextLeft: Int?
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
