import Foundation

struct RateLimitHit: Codable, Equatable, Sendable {
  var resetsAt: Date?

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
    return RateLimitHit(resetsAt: nil)
  }

  static func antigravityRecord(status: UInt64?, infos: [String], at created: Date) -> RateLimitHit? {
    guard status == 429 || infos.contains(where: { $0.contains("QUOTA_EXHAUSTED") }) else { return nil }
    let delay = infos.lazy.compactMap { JSONObject(line: $0)?.string("retryDelay") }
      .compactMap { Double($0.hasSuffix("s") ? String($0.dropLast()) : $0) }.first
    return RateLimitHit(resetsAt: delay.map { created.addingTimeInterval($0) })
  }
}
