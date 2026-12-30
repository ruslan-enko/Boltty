import Foundation

struct AgentFailureReport: Equatable, Sendable {
  /// What happened, then what to do about it.
  let words: Words
  let details: String
  let retryPrompt: String?

  var offersModelChoice = false

  var offersFolderChoice = false

  var handOver: AgentId? = nil
  var otherAgents: [AgentId] = []

  var retryReturns: Date? = nil

  var resumesAt: Date? = nil
  var resumes = false

  var signInCommand: String? = nil

  enum Kind: Equatable, Sendable { case broke, limit, signIn, folder, model, quit }

  var kind: Kind = .broke

  /// The wait a spent limit asks for, from when it began to when it ends.
  var wait: DateInterval? = nil
  /// The CLI's own words stand in the card only when Boltty has none better.
  var opensDetails = false

  struct Words: Equatable, Sendable {
    var title: String
    var hint: String? = nil
    var code: String? = nil

    var spoken: String { [title, hint].compactMap { $0 }.joined(separator: ". ") }
  }

  var canRetry: Bool { retryPrompt != nil }

  static let unfinished = String(localized: "This turn didn't finish")

  static let continueRequest = "Continue where you left off."

  static func saysModelIsGone(_ failure: MessageFailure) -> Bool {
    if failure.name == "provider.no-route" { return true }
    let words = "\(failure.name) \(failure.message)".lowercased()
    return ["model unavailable", "model_not_found", "model not found", "unknown model", "invalid model"]
      .contains { words.contains($0) }
  }

  static func saysFreeLimitIsUsed(_ failure: MessageFailure) -> Bool {
    failure.name == "provider.free-limit"
      || failure.message.lowercased().contains("free usage limit reached")
  }

  enum Reason: Equatable {
    case signedOut, busy, offline, stopped
  }

  static func reason(in evidence: [String]) -> Reason? {
    let words = evidence.joined(separator: "\n").lowercased()
    func says(_ any: [String]) -> Bool { any.contains { words.contains($0) } }
    func code(_ any: String) -> Bool { words.range(of: #"\b(\#(any))\b"#, options: .regularExpression) != nil }
    if says(["not logged in", "/login", "invalid api key", "unauthorized", "authentication_error",
             "authentication failed", "not signed in", "token has expired"]) || code("401") {
      return .signedOut
    }
    if says(["overloaded", "service unavailable", "internal server error"]) || code("529|503") { return .busy }
    if says(["enotfound", "econnrefused", "econnreset", "network", "offline", "could not resolve host",
             "fetch failed", "connection refused", "connection reset", "timed out"]) {
      return .offline
    }
    if says(["process exited", "stopped unexpectedly", "exited (status", "crashed"]) { return .stopped }
    return nil
  }

  static func words(for reason: Reason?, agent: AgentId, signIn: String?) -> Words {
    let name = agent.shortDisplayName
    return switch reason {
    case .signedOut:
      Words(
        title: String(localized: "\(name) is signed out"),
        hint: signIn.map { String(localized: "Run \($0) in a terminal") } ?? String(localized: "Sign in from a terminal"),
        code: signIn)
    case .busy:
      Words(title: String(localized: "\(name)'s servers are busy"), hint: String(localized: "Try again in a few minutes"))
    case .offline:
      Words(title: String(localized: "\(name) can't reach its server"), hint: String(localized: "Check your connection"))
    case .stopped: Words(title: String(localized: "\(name) stopped unexpectedly"))
    case nil: Words(title: unfinished)
    }
  }

  /// The reset is said once: by the button that goes on then, or here.
  private static func limitWords(agent: AgentId, reset: Date?, resumesAt: Date?, armed: Date?) -> Words {
    if let armed {
      return Words(title: String(localized: "Goes on by itself at \(AgentUsageWindow.resetPhrase(armed))"))
    }
    return Words(
      title: String(localized: "\(agent.shortDisplayName)'s limit is used up"),
      hint: resumesAt != nil ? nil : reset.map { String(localized: "Back at \(AgentUsageWindow.resetPhrase($0))") })
  }

  /// Why it failed in a few words; stored with an automation's run, so it is kept as a name, not as words.
  enum Brief: String, Codable, Equatable, Sendable {
    case model, signedOut, busy, offline

    var words: String {
      switch self {
      case .model: String(localized: "failure.brief.model", defaultValue: "Model isn't available",
                          comment: "Why a chat failed, a few words in its row of the chat list")
      case .signedOut: String(localized: "failure.brief.signedOut", defaultValue: "Signed out",
                              comment: "Why a chat failed, a few words in its row of the chat list")
      case .busy: String(localized: "failure.brief.busy", defaultValue: "Servers are busy",
                         comment: "Why a chat failed, a few words in its row of the chat list")
      case .offline: String(localized: "failure.brief.offline", defaultValue: "No connection",
                            comment: "Why a chat failed, a few words in its row of the chat list")
      }
    }
  }

  static func brief(_ failure: MessageFailure) -> Brief? {
    if saysModelIsGone(failure) { return .model }
    return switch reason(in: [describe(failure)]) {
    case .signedOut: .signedOut
    case .busy: .busy
    case .offline: .offline
    case .stopped, nil: nil
    }
  }

  static func make(from preview: BolttyAISessionPreview) -> AgentFailureReport? {
    guard !preview.isBusy, preview.question == nil else { return nil }
    let agent = preview.group?.failing ?? preview.agent

    let failedState = preview.state == .failed
    if !failedState, let failedAt = preview.messages.lastIndex(where: {
      $0.failure?.isAbort == false
    }),
      preview.messages[(failedAt + 1)...].contains(where: { $0.role == .agent }) {
      return nil
    }

    var evidence: [String] = []
    if let notice = preview.notice?.trimmingCharacters(in: .whitespacesAndNewlines),
       !notice.isEmpty {
      evidence.append(notice)
    }
    let lastFailure = preview.messages.lastIndex { $0.failure != nil } ?? preview.messages.endIndex
    let turnStart = preview.messages[..<lastFailure].lastIndex { $0.role == .user }.map { $0 + 1 } ?? 0
    for message in preview.messages[turnStart...] {
      guard let failure = message.failure, !failure.isAbort else { continue }
      let line = describe(failure)
      if !evidence.contains(line) { evidence.append(line) }
    }

    guard failedState || !evidence.isEmpty else { return nil }
    let latest = preview.messages.last(where: { $0.failure != nil })?.failure
    let latestHit = latest?.rateLimit
    let modelGone = preview.modelChip?.isGone == true || latest.map(saysModelIsGone) == true
    let freeLimit = latest.map(saysFreeLimitIsUsed) == true
    let reset = latestHit?.resetsAt.flatMap { $0 > Date() ? $0 : nil }
    let limitHolds = latestHit != nil && (reset != nil || latestHit?.resetsAt == nil)
    let handOver = latestHit == nil || limitHolds ? preview.nextAgent : nil

    if preview.folderIsGone {
      return AgentFailureReport(
        words: Words(
          title: String(localized: "This chat's folder is gone"),
          hint: preview.canChooseFolder ? preview.folder.map(ChatFolder.shortPath)
            : String(localized: "Put it back to go on here")),
        details: evidence.joined(separator: "\n\n"),
        retryPrompt: preview.retryPrompt,
        offersFolderChoice: preview.canChooseFolder,
        kind: .folder
      )
    }
    if preview.cutOffByQuit, evidence.isEmpty {
      return AgentFailureReport(
        words: Words(title: String(localized: "Boltty quit while this turn ran")),
        details: "",
        retryPrompt: preview.retryPrompt ?? continueRequest,
        kind: .quit
      )
    }
    let cause = reason(in: evidence)
    let signIn = latestHit == nil && !modelGone && !freeLimit && cause == .signedOut
      ? preview.signInCommand ?? agent.signInCommand : nil
    let armed = preview.resumesAt
    let resumeAt = armed ?? (preview.canResume ? reset : nil)
    let waitEnds = armed ?? reset
    let began = preview.messages.last { $0.failure != nil }.map { $0.completedAt ?? $0.createdAt } ?? Date()
    let another = String(localized: "Choose another model to go on")
    return AgentFailureReport(
      words: freeLimit ? Words(title: String(localized: "This free model's limit is used up"), hint: another)
        : armed != nil || latestHit != nil ? limitWords(agent: agent, reset: reset, resumesAt: resumeAt, armed: armed)
        : modelGone ? Words(title: String(localized: "This model isn't available any more"), hint: another)
        : words(for: cause, agent: agent, signIn: signIn),
      details: evidence.isEmpty
        ? String(localized: "The agent stopped without giving a reason.")
        : evidence.joined(separator: "\n\n"),
      retryPrompt: !(limitHolds && handOver != nil) && reset == nil && signIn == nil ? preview.retryPrompt : nil,
      offersModelChoice: (modelGone || freeLimit) && preview.modelChip != nil,
      handOver: handOver,
      otherAgents: handOver == nil ? [] : preview.forkAgents.filter { $0 != handOver },
      retryReturns: reset,
      resumesAt: freeLimit ? nil : resumeAt,
      resumes: armed != nil,
      signInCommand: signIn,
      kind: freeLimit || latestHit != nil ? .limit : modelGone ? .model : cause == .signedOut ? .signIn : .broke,
      wait: freeLimit ? nil : waitEnds.map { ends in
        DateInterval(start: min(ends, preview.limitWindow.map { ends.addingTimeInterval(-$0) } ?? began), end: ends)
      },
      opensDetails: !freeLimit && armed == nil && latestHit == nil && !modelGone && cause == nil && !evidence.isEmpty
    )
  }

  private static func describe(_ failure: MessageFailure) -> String {
    let name = failure.name.trimmingCharacters(in: .whitespacesAndNewlines)
    let message = failure.message.trimmingCharacters(in: .whitespacesAndNewlines)
    if name.isEmpty { return message }
    if message.isEmpty || message == name { return name }
    return "\(name): \(message)"
  }
}
