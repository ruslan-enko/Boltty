import Foundation

enum BolttyAIFollowUp {
  enum Action: Equatable, Sendable {
    case launchNew
    case send(UUID)
    case open(UUID)
    case nothing
  }

  static func confirmPrompt(
    promptIsEmpty: Bool,
    addressedConversation: Conversation?
  ) -> Action {
    guard let addressed = addressedConversation else { return promptIsEmpty ? .nothing : .launchNew }
    return promptIsEmpty ? .open(addressed.id) : .send(addressed.id)
  }

  static func isBusy(reported: AgentReportedState?) -> Bool {
    reported == .running
  }

  enum QueuedSend: Equatable, Sendable {
    case queued
    case added
    case steered
  }

  static func queuedMessage(_ outcome: QueuedSend, agent: AgentId) -> String {
    switch outcome {
    case .queued:
      return String(localized: "Waiting for this turn to finish — this sends next.")
    case .added:
      return String(localized: "Added to the message that was waiting — both send next.")
    case .steered:
      return String(localized: "Added to the turn that's running.")
    }
  }

  static func busyMessage(agent: AgentId) -> String {
    String(localized: "There's a question above waiting for an answer. Reply to it first.")
  }

  static func statusLabel(reported: AgentReportedState?) -> String {
    switch reported {
    case .blocked: String(localized: "Waiting for you")
    case .running: String(localized: "Working")
    case .finished: String(localized: "Finished")
    case .failed: String(localized: "Failed")
    case nil: String(localized: "Running")
    }
  }
}

struct BolttyAIModelChip: Equatable, Sendable {
  let name: String
  var effort: String? = nil
  var mode: String? = nil
  var isGone = false
  var help: String

  var title: String { [name, effort, mode].compactMap { $0 }.joined(separator: " · ") }
}

struct BolttyAIModelMenu: Equatable, Sendable {
  let agent: AgentId
  let models: [AgentModelOption]
  let current: AgentModelOption?
  let goneName: String?
  let efforts: [AgentEffortOption]
  let effort: String?
  var canResetEffort = true
  var permissionModes: [PermissionMode] = []
  var permissionMode: PermissionMode? = nil
}

struct BolttyAISessionPreview: Equatable, Sendable {
  let id: UUID
  let title: String
  let agent: AgentId
  let state: AgentReportedState?
  let body: String
  var question: AgentQuestion? = nil

  var messages: [ConversationMessage] = []
  var canStop = false
  var stopIsAbrupt = false
  var canSteer = false
  var modelChip: BolttyAIModelChip? = nil
  var notice: String? = nil
  var folderIsGone = false
  var canChooseFolder = false
  var handOverNote: String? = nil
  var retryPrompt: String? = nil
  var queuedPrompt: String? = nil
  var canFork = false
  var forkAgents: [AgentId] = []
  var nextAgent: AgentId? = nil
  var canUndo = false
  var canBranch = false
  var note: AgentNote? = nil
  var statusLabel: String { BolttyAIFollowUp.statusLabel(reported: state) }
  var isBusy: Bool { BolttyAIFollowUp.isBusy(reported: state) }

  var withholdsAnswer: Bool {
    guard isBusy, question == nil, notice == nil, retryPrompt == nil,
          queuedPrompt == nil
    else { return false }
    return !messages.contains { $0.failure != nil }
  }

  var visibleMessages: [ConversationMessage] {
    guard withholdsAnswer else { return messages }
    return messages.compactMap { message in
      message.role == .user || message.completedAt != nil ? message : message.settledPart
    }
  }

  var streamingTail: String? {
    guard withholdsAnswer,
          let reply = messages.last(where: { $0.role == .agent && $0.completedAt == nil })
    else { return nil }
    let lastActivity = reply.parts.lastIndex {
      if case .activity = $0 { return true }
      return false
    }
    let afterWork = lastActivity.map { $0 + 1 } ?? 0
    guard let growing = reply.parts[afterWork...].last(where: {
      if case .text = $0 { return true }
      return false
    }), case let .text(part) = growing else { return nil }
    let tail = StreamingProse.split(part.text).open
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return tail.isEmpty ? nil : tail
  }

  var displayBody: String {
    guard let question, !body.contains(question.prompt) else { return body }
    return body.isEmpty ? question.prompt : body + "\n\n" + question.prompt
  }
}

extension ConversationMessage {
  var settledPart: ConversationMessage? {
    let lastActivity = parts.lastIndex(where: {
      if case .activity = $0 { return true }
      return false
    })
    let afterWork = lastActivity.map { $0 + 1 } ?? 0
    let growing = parts[afterWork...].lastIndex(where: {
      if case .text = $0 { return true }
      return false
    })
    guard let growing else {
      guard let lastActivity else { return nil }
      var settled = self
      settled.parts = Array(parts[...lastActivity])
      return settled
    }
    var kept = Array(parts[..<growing])
    if case var .text(part) = parts[growing] {
      let closed = StreamingProse.split(part.text).closed
      if !closed.isEmpty {
        part.text = closed + "\n\n"
        kept.append(.text(part))
      }
    }
    guard kept.contains(where: {
      switch $0 {
      case .activity: return true
      case let .text(part): return !part.text.isEmpty
      default: return false
      }
    }) else { return nil }
    var settled = self
    settled.parts = kept
    return settled
  }

  var proseIsClosed: Bool {
    guard let index = parts.lastIndex(where: { if case .text = $0 { return true }; return false }),
          case let .text(part) = parts[index]
    else { return true }
    if parts[(index + 1)...].contains(where: { if case .activity = $0 { return true }; return false }) {
      return true
    }
    return StreamingProse.split(part.text).open.isEmpty
  }
}

enum StreamingProse {
  static func split(_ text: String) -> (closed: String, open: String) {
    let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
      .split(separator: "\n", omittingEmptySubsequences: false)
    var fence: Character?
    var sawContent = false
    var boundary: Int?
    for (index, line) in lines.enumerated() {
      let trimmed = line.drop { $0 == " " || $0 == "\t" }
      if let open = fence {
        if trimmed.hasPrefix(String(repeating: open, count: 3)) { fence = nil }
        continue
      }
      if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
        fence = trimmed.first
        sawContent = true
        continue
      }
      if trimmed.isEmpty {
        if sawContent { boundary = index }
        continue
      }
      sawContent = true
    }
    guard let boundary else { return ("", text.replacingOccurrences(of: "\r\n", with: "\n")) }
    let closed = lines[..<boundary].joined(separator: "\n")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let open = lines[boundary...].joined(separator: "\n")
      .trimmingCharacters(in: .newlines)
    return (closed, open)
  }
}
