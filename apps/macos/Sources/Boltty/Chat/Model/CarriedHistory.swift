import Foundation

enum CarriedHistory {
  static let tag = "earlier-conversation"
  static let limit = 60_000
  static let messageLimit = 8_000

  static func isIn(_ text: String) -> Bool { text.contains("<\(tag)>") }

  static func without(_ text: String) -> String { InjectedText.without(text, tag: tag) }

  /// A command must still open the request, or the CLI does not run it.
  static func request(_ words: String, carrying messages: [ConversationMessage]) -> String {
    let opensWithCommand = !words.isEmpty && AgentCommand.leading(in: words) != nil
    let history = block(of: messages, messageFollows: !opensWithCommand)
    guard !history.isEmpty else { return words }
    guard !words.isEmpty else { return history }
    return opensWithCommand ? words + "\n\n" + history : history + "\n\n" + words
  }

  static func block(of messages: [ConversationMessage], messageFollows: Bool = true) -> String {
    let said = messages.compactMap { message in entry(for: message).map { (message, $0) } }
    guard !said.isEmpty else { return "" }
    var kept: [String] = []
    var size = 0
    for (_, entry) in said.reversed() {
      guard kept.isEmpty || size + entry.count <= limit else { break }
      kept.insert(entry, at: 0)
      size += entry.count + 2
    }
    var agents: [String] = []
    for (message, _) in said where message.role == .agent {
      let name = agentName(message.carriedFrom)
      if !agents.contains(name) { agents.append(name) }
    }
    let with = agents.count > 1
      ? agents.dropLast().joined(separator: ", ") + " and " + agents[agents.count - 1]
      : agents.first ?? "another agent"
    var opening = "Before this message, the person had the conversation below with \(with), in the same "
      + "folder. They go on with it here, with you: take it as your own. What was done in it is done "
      + "(files it changed are already changed), so do not do it again unless they ask. Their new "
      + (messageFollows ? "message follows this block." : "message is the one just before this block.")
    if said.count > kept.count { opening += " The first \(said.count - kept.count) messages are left out." }
    let body = ([opening] + kept).joined(separator: "\n\n")
      .replacingOccurrences(of: "</\(tag)>", with: "</\(tag) >")
    return "<\(tag)>\n\(body)\n</\(tag)>"
  }

  private static func entry(for message: ConversationMessage) -> String? {
    var paragraphs: [String] = []
    var work: [String] = []
    func closeWork() {
      guard !work.isEmpty else { return }
      paragraphs.append("(" + work.joined(separator: " · ") + ")")
      work = []
    }
    for part in message.parts {
      switch part {
      case let .text(text):
        let words = text.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { continue }
        closeWork()
        paragraphs.append(words)
      case let .activity(activity):
        let did = activity.files.isEmpty
          ? activity.headline
          : "\(activity.name) \(activity.files.joined(separator: ", "))"
        work.append(String(did.prefix(240)))
      case let .attachment(attachment):
        closeWork()
        paragraphs.append("Attached: \(attachment.url?.path ?? attachment.displayName)")
      case .reasoning:
        continue
      }
    }
    closeWork()
    guard !paragraphs.isEmpty else { return nil }
    let speaker = message.role == .user ? "The person" : agentName(message.carriedFrom)
    return "[\(speaker)]\n" + shortened(paragraphs.joined(separator: "\n\n"))
  }

  private static func agentName(_ providerID: String?) -> String {
    providerID.flatMap(AgentId.init(rawValue:))?.displayName ?? "Another agent"
  }

  private static func shortened(_ text: String) -> String {
    guard text.count > messageLimit else { return text }
    let head = messageLimit * 3 / 5
    return String(text.prefix(head)) + "\n[…]\n" + String(text.suffix(messageLimit - head))
  }
}
