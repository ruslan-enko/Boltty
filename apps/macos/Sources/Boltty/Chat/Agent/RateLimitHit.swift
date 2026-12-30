import Foundation

struct RateLimitHit: Codable, Equatable, Sendable {
  var resetsAt: Date?
  var usesUpPlan: Bool? = nil

  static func claudeCode(_ info: JSONObject) -> RateLimitHit? {
    guard info.string("status") == "rejected" else { return nil }
    return RateLimitHit(resetsAt: info.double("resetsAt").map { Date(timeIntervalSince1970: $0) })
  }

  static func isCodexLimit(_ errorInfo: Any?) -> Bool {
    guard let code = errorInfo as? String else { return false }
    return code == "usageLimitExceeded" || code == "rateLimitExceeded"
  }

  static let acpRateLimited = -32003

  static func acp(_ failure: JSONRPCPeer.Failure) -> RateLimitHit? {
    let named = failure.reason?.hasPrefix("rate_limited") == true
    guard failure.code == acpRateLimited || named else { return nil }
    let isPlan = failure.detail?.range(of: "usage limit", options: .caseInsensitive) != nil
    return RateLimitHit(resetsAt: nil, usesUpPlan: isPlan ? true : nil)
  }

  static func antigravityRecord(status: UInt64?, infos: [String], at created: Date) -> RateLimitHit? {
    guard status == 429 || infos.contains(where: { $0.contains("QUOTA_EXHAUSTED") }) else { return nil }
    let delay = infos.lazy.compactMap { JSONObject(line: $0)?.string("retryDelay") }
      .compactMap { Double($0.hasSuffix("s") ? String($0.dropLast()) : $0) }.first
    return RateLimitHit(resetsAt: delay.map { created.addingTimeInterval($0) })
  }
}

struct PlanRefusal: Codable, Equatable, Sendable {
  var at: Date
  var plan: String?
  var planName: String?
  var resetsAt: Date?

  static let sameReset: TimeInterval = 24 * 60 * 60

  func applied(to usage: AgentUsage, now: Date = Date()) -> (usage: AgentUsage, refusal: PlanRefusal)? {
    guard usage.windows.count == 1, let window = usage.windows.first,
          let reset = window.resetsAt, reset > now
    else { return nil }
    if let plan, plan != window.title { return nil }
    if let planName, let now = usage.plan, planName != now { return nil }
    if let resetsAt, abs(resetsAt.timeIntervalSince(reset)) > Self.sameReset { return nil }
    var spent = usage
    spent.windows[0].usedPercent = max(window.usedPercent, 100)
    return (spent, PlanRefusal(at: at, plan: window.title, planName: usage.plan ?? planName, resetsAt: reset))
  }

  func isOver(after messages: some BidirectionalCollection<ConversationMessage>) -> Bool {
    guard let last = messages.last, last.role == .agent, last.failure == nil, !last.plainText.isEmpty
    else { return false }
    return last.completedAt.map { $0 > at } ?? false
  }
}
