import Foundation

/// The chat of a group as one stream: what the lead said and every errand with its answer under it.
enum GroupTalk {
  static func merged(
    lead: [ConversationMessage], by leader: String, jobs: [GroupJob], messages: (UUID) -> [ConversationMessage]
  ) -> [ConversationMessage] {
    var units: [(date: Date, messages: [ConversationMessage])] = []
    for var message in lead {
      if message.role == .agent { message.member = message.carriedFrom ?? leader }
      if message.role == .user || units.isEmpty {
        units.append((max(message.createdAt, units.last?.date ?? message.createdAt), [message]))
      } else {
        units[units.count - 1].messages.append(message)
      }
    }
    var merged: [ConversationMessage] = []
    var next = 0
    for job in jobs.sorted(by: { $0.askedAt < $1.askedAt }) {
      while next < units.count, units[next].date <= job.askedAt {
        merged += units[next].messages
        next += 1
      }
      merged += unit(of: job, in: job.chat.map(messages) ?? [])
    }
    return merged + units[next...].flatMap(\.messages)
  }

  private static func unit(of job: GroupJob, in messages: [ConversationMessage]) -> [ConversationMessage] {
    var question = ConversationMessage(
      id: job.id, role: .user, createdAt: job.askedAt,
      parts: [.text(TextPart(id: "words", kind: .text, text: job.words))])
    question.member = job.to
    let answer = (GroupProtocol.turn(of: job, in: messages) ?? [])
      .filter { $0.role == .agent || !GroupProtocol.isOwn($0.plainText) }
    return [question] + answer.enumerated().map { index, message in
      var named = ConversationMessage(
        id: "\(job.id)-\(index)", role: message.role, createdAt: message.createdAt, completedAt: message.completedAt,
        parts: message.parts, failure: message.failure)
      named.member = job.to
      return named
    }
  }
}
