import Foundation

struct WorkCheck: Codable, Equatable, Hashable, Sendable {
  var source: UUID
  var questions: Int
}

struct WorkCheckReport: Equatable, Sendable {
  enum State: Equatable, Sendable {
    case checking
    case waiting
    case clean
    case problems(Int)
    case unsaid
    case failed
  }

  var check: UUID
  var source: UUID
  var checker: AgentId
  var author: AgentId
  var state: State
  var isInCheck = false

  var opens: UUID { isInCheck ? source : check }

  static func state(
    _ execution: ConversationExecutionState, isSending: Bool, reply: String?
  ) -> State? {
    if isSending { return .checking }
    switch execution {
    case .working: return .checking
    case .waiting: return .waiting
    case .failed, .rateLimited: return .failed
    case .interrupted: return nil
    case .idle:
      guard let reply else { return nil }
      return switch WorkCheckVerdict.problems(in: reply) {
      case nil: .unsaid
      case 0?: .clean
      case let count?: .problems(count)
      }
    }
  }
}

enum WorkCheckVerdict {
  static func problems(in reply: String) -> Int? {
    guard let found = reply.matches(of: /<verdict\s+problems\s*=\s*"?(\d{1,4})"?\s*\/?>/).last else { return nil }
    return Int(found.1)
  }

  static func without(_ reply: String) -> String {
    guard let tag = reply.range(of: "<verdict", options: .backwards),
          !reply[tag.upperBound...].contains("\n\n")
    else { return reply }
    return reply[..<tag.lowerBound].trimmingTrailingWhitespace()
  }

  static func without(_ messages: [ConversationMessage]) -> [ConversationMessage] {
    messages.map { message in
      guard message.role == .agent, message.containsText("<verdict") else { return message }
      var message = message
      message.parts = message.parts.compactMap { part in
        guard case var .text(text) = part else { return part }
        text.text = without(text.text)
        return text.text.isEmpty ? nil : .text(text)
      }
      return message
    }
  }
}

private extension Substring {
  func trimmingTrailingWhitespace() -> String {
    var rest = self
    while rest.last?.isWhitespace == true { rest.removeLast() }
    return String(rest)
  }
}

enum WorkCheckRequest {
  static let words = "Check this work."
  static let changesLimit = 24_000

  static func fixWords(checker: String) -> String { "Fix the problems \(checker) found in your work." }

  static let fixInstructions = """
    [Boltty: that conversation is another agent's check of the work you did here. Verify each problem before you \
    change anything. Fix the ones that are real; for one that is not, say in a sentence why instead of changing it.]
    """

  static func instructions(author: String) -> String {
    """
    [Boltty: \(author) did the work in that conversation, in this folder, and the person wants a second pair of \
    eyes on its last turn. The files stand as \(author) left them. Read them, not only the changes, and judge \
    whether the work does what the person asked, correctly and completely: wrong behaviour, missed parts of the \
    request, cases that break, things said to be done or tested that are not. Change nothing. Put the most serious \
    problem first, each with its file and line, what goes wrong and when. Leave matters of taste out. If the work \
    holds up, say so in a sentence or two and do not look for something to report. Say what you could not verify. \
    Answer in the language the person wrote in. End with this on a line of its own, N being how many problems you \
    reported, 0 for none: <verdict problems="N"/>]
    """
  }

  static func changes(_ turn: TurnChanges?) -> String? {
    guard let turn else { return nil }
    var left = changesLimit
    var cut = 0
    let files: [String] = turn.files.compactMap { file in
      let counts = "\(file.path) (+\(file.added) −\(file.removed))"
      guard let diff = file.diff else { return counts }
      guard diff.lines.count <= left else {
        cut += 1
        return counts
      }
      left -= diff.lines.count
      return counts + "\n" + diff.lines
    }
    let note = cut == 0 ? "" : " The lines of \(cut) of them are too long to be here: read the files."
    let body = ("What that last turn changed." + note + "\n\n" + files.joined(separator: "\n\n"))
      .replacingOccurrences(of: "</changes>", with: "</changes >")
    return "<changes>\n\(body)\n</changes>"
  }
}
