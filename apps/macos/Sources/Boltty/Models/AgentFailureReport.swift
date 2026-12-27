import Foundation

struct AgentFailureReport: Equatable, Sendable {
  let sentence: String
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

  var canRetry: Bool { retryPrompt != nil }

  static let universalSentence = String(localized: "This turn didn't finish. Your chat is saved.")

  static let quitSentence = String(localized: "Boltty quit while this turn ran. Your chat is saved.")

  static let continueRequest = "Continue where you left off."

  static let modelGoneSentence = String(localized: "This model isn't available any more. Choose another, then try again.")

  static let freeLimitSentence = String(localized: "This free model's limit is used up for now. Choose another model, then try again.")

  static let folderGoneSentence = String(localized: "This chat's folder is gone. Choose another, then try again.")

  static let folderGoneFixedSentence = String(localized: "This chat's folder is gone. Put it back to go on here.")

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

  static func sentence(for reason: Reason, agent: String) -> String {
    switch reason {
    case .signedOut: String(localized: "\(agent) isn't signed in. Sign in from a terminal, then try again. Your chat is saved.")
    case .busy: String(localized: "\(agent)'s servers are busy. Try again in a few minutes. Your chat is saved.")
    case .offline: String(localized: "\(agent) couldn't reach its server. Check your connection, then try again. Your chat is saved.")
    case .stopped: String(localized: "\(agent) stopped unexpectedly. Your chat is saved.")
    }
  }

  static func brief(_ failure: MessageFailure) -> String? {
    if saysModelIsGone(failure) {
      return String(localized: "failure.brief.model", defaultValue: "Model isn't available",
                    comment: "Why a chat failed, a few words in its row of the chat list")
    }
    return switch reason(in: [describe(failure)]) {
    case .signedOut: String(localized: "failure.brief.signedOut", defaultValue: "Signed out",
                            comment: "Why a chat failed, a few words in its row of the chat list")
    case .busy: String(localized: "failure.brief.busy", defaultValue: "Servers are busy",
                       comment: "Why a chat failed, a few words in its row of the chat list")
    case .offline: String(localized: "failure.brief.offline", defaultValue: "No connection",
                          comment: "Why a chat failed, a few words in its row of the chat list")
    case .stopped, nil: nil
    }
  }

  static func rateLimitSentence(_ hit: RateLimitHit, now: Date = Date()) -> String {
    guard let reset = hit.resetsAt, reset > now else {
      return String(localized: "Your plan's limit is used up — try again once it resets.")
    }
    return String(localized: "Your plan's limit is used up until \(AgentUsageWindow.resetPhrase(reset, now: now)).")
  }

  static func resumingSentence(at date: Date, now: Date = Date()) -> String {
    String(localized: "Your plan's limit is used up. This chat goes on by itself at \(AgentUsageWindow.resetPhrase(date, now: now)).")
  }

  static func make(from preview: BolttyAISessionPreview) -> AgentFailureReport? {
    guard !preview.isBusy, preview.question == nil else { return nil }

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
        sentence: preview.canChooseFolder ? folderGoneSentence : folderGoneFixedSentence,
        details: evidence.joined(separator: "\n\n"),
        retryPrompt: preview.retryPrompt,
        offersFolderChoice: preview.canChooseFolder,
        kind: .folder
      )
    }
    if preview.cutOffByQuit, evidence.isEmpty {
      return AgentFailureReport(
        sentence: quitSentence,
        details: "",
        retryPrompt: preview.retryPrompt ?? continueRequest,
        kind: .quit
      )
    }
    let cause = reason(in: evidence)
    let signIn = latestHit == nil && !modelGone && !freeLimit && cause == .signedOut
      ? preview.agent.signInCommand : nil
    let armed = preview.resumesAt
    let resumeAt = armed ?? (preview.canResume ? reset : nil)
    return AgentFailureReport(
      sentence: freeLimit ? freeLimitSentence
        : armed.map { resumingSentence(at: $0) }
        ?? latestHit.map { rateLimitSentence($0) } ?? (modelGone ? modelGoneSentence
          : cause.map { sentence(for: $0, agent: preview.agent.displayName) } ?? universalSentence),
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
      kind: freeLimit || latestHit != nil ? .limit : modelGone ? .model : cause == .signedOut ? .signIn : .broke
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
