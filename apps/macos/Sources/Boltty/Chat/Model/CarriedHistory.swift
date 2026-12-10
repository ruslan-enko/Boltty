import Foundation

enum CarriedHistory {
  static let tag = "earlier-conversation"
  static let referenceTag = "referenced-conversation"
  static let limit = 60_000
  static let messageLimit = 8_000

  static func isIn(_ text: String) -> Bool { text.contains("<\(tag)>") }

  static func without(_ text: String) -> String { InjectedText.without(text, tag: tag) }

  static func reference(to messages: [ConversationMessage], titled title: String) -> String? {
    let chosen = selection(of: messages)
    guard !chosen.kept.isEmpty else { return nil }
    let kept = chosen.kept.map { message, body in
      "[\(message.role == .user ? "The person" : agentName(message.carriedFrom))]\n" + body
    }
    var opening = "The person points you to another conversation of theirs, “\(title)”, which they had "
      + "with \(chosen.agents). It is below, as context for their message: read it, but what was done in "
      + "it is done (files it changed are already changed), so do not do it again unless they ask."
    if chosen.omitted > 0 {
      opening += " Its first request is kept; the \(chosen.omitted) messages after it, up to the latest "
        + "ones, are left out."
    }
    let body = ([opening] + kept).joined(separator: "\n\n")
      .replacingOccurrences(of: "</\(referenceTag)>", with: "</\(referenceTag) >")
    return "<\(referenceTag)>\n\(body)\n</\(referenceTag)>"
  }

  static func isReference(_ text: String) -> Bool {
    text.hasPrefix("<\(referenceTag)>")
  }

  static func request(_ words: String, carrying messages: [ConversationMessage]) -> String {
    let opensWithCommand = !words.isEmpty && AgentCommand.leading(in: words) != nil
    let history = block(
      of: messages, messageFollows: !opensWithCommand, asksAgain: asksAgain(words, carrying: messages))
    guard !history.isEmpty else { return words }
    guard !words.isEmpty else { return history }
    return opensWithCommand ? words + "\n\n" + history : history + "\n\n" + words
  }

  struct Turn: Equatable, Sendable {
    let role: ConversationMessage.Role
    let text: String
  }

  static func asksAgain(_ words: String, carrying messages: [ConversationMessage]) -> Bool {
    let lastRequest = messages.last { $0.role == .user }.map { squeezed($0.plainText) }
    return !words.isEmpty && lastRequest == squeezed(words)
  }

  static func turns(of messages: [ConversationMessage], asksAgain: Bool = false) -> [Turn] {
    let chosen = selection(of: messages)
    guard !chosen.kept.isEmpty || toDo(in: messages) != nil else { return [] }
    var note = "The messages after this one, up to the person's new message, are the conversation they "
      + "had with \(chosen.agents), in the same folder. They go on with it here, with you: take it as your "
      + "own. What was done in it is done (files it changed are already changed), so do not do it again "
      + "unless they ask."
    if chosen.omitted > 0 {
      note += " Their first request is kept; the \(chosen.omitted) messages after it, up to the latest ones, "
        + "are left out."
    }
    if asksAgain {
      note += " Their new message is their last request again: it stopped before it was done. "
        + "What was done of it is in the conversation; go on from there rather than start over."
    }
    if let toDo = toDo(in: messages) { note += "\n\n" + toDo }
    return [Turn(role: .user, text: note)] + chosen.kept.map { Turn(role: $0.0.role, text: $0.1) }
  }

  private static func selection(of messages: [ConversationMessage]) -> (
    kept: [(ConversationMessage, String)], omitted: Int, agents: String
  ) {
    let lastCommand = messages.lazy.reversed().flatMap { $0.parts.reversed() }.compactMap { part -> String? in
      guard case let .activity(activity) = part, isCommand(activity) else { return nil }
      return activity.id
    }.first
    let said = messages.compactMap { message in
      entry(for: message, showingOutputOf: lastCommand).map { (message, $0) }
    }
    let whole = said.reduce(0) { $0 + $1.1.count + 2 }
    let firstIndex = whole > limit ? said.firstIndex { $0.0.role == .user } : nil
    var kept: [(ConversationMessage, String)] = []
    var size = firstIndex.map { said[$0].1.count + 2 } ?? 0
    for (index, pair) in said.enumerated().reversed() where index != firstIndex {
      guard kept.isEmpty || size + pair.1.count <= limit else { break }
      kept.insert(pair, at: 0)
      size += pair.1.count + 2
    }
    if let firstIndex { kept.insert(said[firstIndex], at: 0) }
    var names: [String] = []
    for (message, _) in said where message.role == .agent {
      let name = agentName(message.carriedFrom)
      if !names.contains(name) { names.append(name) }
    }
    let agents = names.count > 1
      ? names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
      : names.first ?? "another agent"
    return (kept, said.count - kept.count, agents)
  }

  static func block(
    of messages: [ConversationMessage], messageFollows: Bool = true, asksAgain: Bool = false
  ) -> String {
    let chosen = selection(of: messages)
    guard !chosen.kept.isEmpty || toDo(in: messages) != nil else { return "" }
    let kept = chosen.kept.map { message, body in
      "[\(message.role == .user ? "The person" : agentName(message.carriedFrom))]\n" + body
    }
    let with = chosen.agents
    var opening = "Before this message, the person had the conversation below with \(with), in the same "
      + "folder. They go on with it here, with you: take it as your own. What was done in it is done "
      + "(files it changed are already changed), so do not do it again unless they ask. Their new "
      + (messageFollows ? "message follows this block." : "message is the one just before this block.")
    if chosen.omitted > 0 {
      opening += " Their first request is kept; the \(chosen.omitted) messages after it, up to the "
        + "latest ones, are left out."
    }
    if asksAgain {
      opening += " Their new message is their last request again: it stopped before it was done. "
        + "What was done of it is above; go on from there rather than start over."
    }
    let body = ([opening] + kept + [toDo(in: messages)].compactMap { $0 }).joined(separator: "\n\n")
      .replacingOccurrences(of: "</\(tag)>", with: "</\(tag) >")
    return "<\(tag)>\n\(body)\n</\(tag)>"
  }

  private static func isCommand(_ activity: AgentActivity) -> Bool {
    activity.input != nil && (activity.kind == .command || activity.exitCode != nil)
  }

  private static func did(_ activity: AgentActivity, showingOutputOf lastCommand: String?) -> String {
    guard isCommand(activity), let input = activity.input else {
      let did = activity.files.isEmpty
        ? activity.headline
        : "\(activity.name) \(activity.files.joined(separator: ", "))"
      return String(did.prefix(240)) + (activity.state == .failed ? " (failed)" : "")
    }
    var line = "Ran `\(input.prefix(240))`"
    if let code = activity.exitCode { line += " · exit \(code)" } else if activity.state == .failed { line += " (failed)" }
    let failed = (activity.exitCode ?? 0) != 0 || activity.state == .failed
    guard failed || activity.id == lastCommand,
          let output = activity.detail.map(TerminalText.clean)?.trimmingCharacters(in: .whitespacesAndNewlines),
          !output.isEmpty
    else { return line }
    let tail = output.count > outputTail ? "…" + output.suffix(outputTail) : output
    return line + ", its output ending:\n" + tail + "\n"
  }

  static let outputTail = 800

  private static func entry(for message: ConversationMessage, showingOutputOf lastCommand: String?) -> String? {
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
        guard activity.plan == nil else { continue }
        work.append(did(activity, showingOutputOf: lastCommand))
      case let .attachment(attachment):
        closeWork()
        paragraphs.append("Attached: \(attachment.url?.path ?? attachment.displayName)")
      case .reasoning:
        continue
      }
    }
    closeWork()
    guard !paragraphs.isEmpty else { return nil }
    return shortened(paragraphs.joined(separator: "\n\n"))
  }

  private static func toDo(in messages: [ConversationMessage]) -> String? {
    let steps = messages.lazy.reversed().flatMap { $0.parts.reversed() }.compactMap { part -> [PlanStep]? in
      guard case let .activity(activity) = part else { return nil }
      return activity.plan
    }.first
    guard let steps, steps.contains(where: { $0.status != .completed }) else { return nil }
    let lines = steps.map { step in
      switch step.status {
      case .completed: "[x] \(step.text)"
      case .inProgress: "[~] \(step.text)"
      case .pending: "[ ] \(step.text)"
      }
    }
    return (["[The to-do list as it stood: x done, ~ under way]"] + lines).joined(separator: "\n")
  }

  private static func squeezed(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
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
