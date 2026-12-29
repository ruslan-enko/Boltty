import Foundation

struct AgentUsage: Equatable, Sendable {
  var windows: [AgentUsageWindow]
  var notes: [String] = []
  var plan: String? = nil

  var pressing: AgentUsageWindow? {
    windows.max { lhs, rhs in
      lhs.usedPercent == rhs.usedPercent
        ? lhs.kind.order < rhs.kind.order
        : lhs.usedPercent < rhs.usedPercent
    }
  }
}

struct AgentUsageWindow: Equatable, Sendable {
  enum Kind: Equatable, Sendable {
    case session
    case weekly
    case other(minutes: Int)
    case named(String, order: Int)

    init(minutes: Int) {
      switch minutes {
      case 300: self = .session
      case 10_080: self = .weekly
      default: self = .other(minutes: minutes)
      }
    }

    var order: Int {
      switch self {
      case .session: 0
      case let .other(minutes): minutes < 10_080 ? 1 : 3
      case .weekly: 2
      case let .named(_, order): order
      }
    }

    var title: String {
      switch self {
      case .session: String(localized: "5-hour")
      case .weekly: String(localized: "Weekly")
      case let .other(minutes):
        minutes % 1_440 == 0 ? String(localized: "\(minutes / 1_440)-day") : String(localized: "\(max(minutes / 60, 1))-hour")
      case let .named(name, _): name
      }
    }
  }

  enum Severity: Equatable, Sendable {
    case normal, high, exhausted
  }

  var kind: Kind
  var usedPercent: Int
  var resetsAt: Date?
  var label: String?

  var title: String { label.map { "\($0) \(kind.title)" } ?? kind.title }

  var severity: Severity {
    if usedPercent >= 100 { return .exhausted }
    if usedPercent >= Self.highThreshold { return .high }
    return .normal
  }

  static let highThreshold = 80

  /// What the person is shown everywhere: how much of the plan is still theirs.
  var leftPercent: Int { min(100, max(0, 100 - usedPercent)) }
  var isNearlySpent: Bool { usedPercent >= Self.highThreshold }
}

extension AgentUsage {
  static func claudeCode(_ response: JSONObject) -> AgentUsage? {
    guard response.bool("rate_limits_available") != false,
          let limits = response.object("rate_limits")
    else { return nil }
    let windows: [AgentUsageWindow] = [
      ("five_hour", AgentUsageWindow.Kind.session),
      ("seven_day", .weekly),
    ].compactMap { key, kind in
      guard let window = limits.object(key),
            let used = window.double("utilization")
      else { return nil }
      return AgentUsageWindow(
        kind: kind,
        usedPercent: Int(used.rounded()),
        resetsAt: window.string("resets_at").flatMap(ISO8601Stamp.date(from:))
      )
    }
    return windows.isEmpty ? nil : AgentUsage(windows: windows)
  }

  static func codex(_ result: JSONObject) -> AgentUsage? {
    guard let limits = result.object("rateLimits") ?? (result.object("primary") != nil ? result : nil)
    else { return nil }
    let windows: [AgentUsageWindow] = ["primary", "secondary"].compactMap { key in
      guard let window = limits.object(key),
            let used = window.double("usedPercent")
      else { return nil }
      return AgentUsageWindow(
        kind: .init(minutes: window.int("windowDurationMins") ?? 0),
        usedPercent: Int(used.rounded()),
        resetsAt: window.double("resetsAt").map { Date(timeIntervalSince1970: $0) }
      )
    }
    return windows.isEmpty ? nil : AgentUsage(windows: windows)
  }

  static func antigravity(_ result: JSONObject) -> AgentUsage? {
    let groups = result.object("command")?.object("data")?.array("groups") ?? []
    let windows: [AgentUsageWindow] = groups.flatMap { group in
      group.array("buckets").compactMap { bucket -> AgentUsageWindow? in
        guard let remaining = bucket.double("remaining_fraction") else { return nil }
        let minutes: Int? = switch bucket.string("window") {
        case "weekly": 10_080
        case "daily": 1_440
        default: nil
        }
        guard let minutes else { return nil }
        return AgentUsageWindow(
          kind: .init(minutes: minutes),
          usedPercent: Int(((1 - remaining) * 100).rounded()),
          resetsAt: bucket.string("reset_time").flatMap(ISO8601Stamp.date(from:)),
          label: Self.shortGroupName(group.string("name"))
        )
      }
    }
    return windows.isEmpty ? nil : AgentUsage(windows: windows)
  }

  private static func shortGroupName(_ name: String?) -> String? {
    guard var name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
    if name.lowercased().hasSuffix(" models") { name = String(name.dropLast(7)) }
    return name
  }

  private static func periodWindow(in period: JSONObject?) -> (kind: AgentUsageWindow.Kind, end: Date)? {
    guard let period,
          let start = period.string("start").flatMap(ISO8601Stamp.date(from:)),
          let end = period.string("end").flatMap(ISO8601Stamp.date(from:)),
          end > start
    else { return nil }
    return (.init(minutes: Int((end.timeIntervalSince(start) / 60).rounded())), end)
  }

  static func grok(_ result: JSONObject) -> AgentUsage? {
    if let config = result.object("config") {
      guard let period = periodWindow(in: config.object("currentPeriod")) else { return nil }
      let used = config.double("creditUsagePercent") ?? 0
      return AgentUsage(windows: [
        AgentUsageWindow(kind: period.kind, usedPercent: Int(used.rounded()), resetsAt: period.end)
      ], plan: result.string("subscription_tier"))
    }
    guard result.string("status") == "ok", let used = result.double("usedPercent") else { return nil }
    let resetsAt = result.string("resetsAt").flatMap(ISO8601Stamp.date(from:))
    let kind: AgentUsageWindow.Kind
    if let period = periodWindow(in: result.object("period")) {
      kind = period.kind
    } else if let plan = result.string("plan"), !plan.isEmpty {
      kind = .named(plan, order: 3)
    } else {
      return nil
    }
    return AgentUsage(
      windows: [AgentUsageWindow(kind: kind, usedPercent: Int(used.rounded()), resetsAt: resetsAt)],
      plan: result.string("plan"))
  }
}

extension AgentUsageWindow {
  static func countdown(to date: Date, now: Date = Date()) -> String {
    let minutes = max(1, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
    let days = minutes / 1_440, hours = minutes % 1_440 / 60, rest = minutes % 60
    if days > 0 { return hours > 0 ? String(localized: "\(days)d \(hours)h") : String(localized: "\(days)d") }
    if hours > 0 { return rest > 0 ? String(localized: "\(hours)h \(rest)m") : String(localized: "\(hours)h") }
    return String(localized: "\(rest)m")
  }

  static func resetPhrase(_ date: Date, now: Date = Date()) -> String {
    let formatter = DateFormatter()
    if Calendar.current.isDate(date, inSameDayAs: now) {
      formatter.setLocalizedDateFormatFromTemplate("jmm")
    } else if date.timeIntervalSince(now) < 6 * 86_400 {
      formatter.setLocalizedDateFormatFromTemplate("EEE jmm")
    } else {
      formatter.setLocalizedDateFormatFromTemplate("d MMM")
    }
    return formatter.string(from: date)
  }
}

struct AgentContextUsage: Equatable, Sendable {
  var usedTokens: Int
  var limitTokens: Int

  var percent: Int {
    guard limitTokens > 0 else { return 0 }
    return min(100, Int((Double(usedTokens) / Double(limitTokens) * 100).rounded()))
  }

  var leftPercent: Int { 100 - percent }

  static let compactOfferThreshold = 70

  static let coldCacheOfferThreshold = 40
  static let promptCacheLifetime: TimeInterval = 3600

  static func offersCompact(percent: Int, cacheIsCold: Bool) -> Bool {
    percent >= (cacheIsCold ? coldCacheOfferThreshold : compactOfferThreshold)
  }

  static func claudeCode(_ response: JSONObject) -> AgentContextUsage? {
    guard let used = response.int("totalTokens"), let limit = response.int("maxTokens"),
          limit > 0
    else { return nil }
    return AgentContextUsage(usedTokens: used, limitTokens: limit)
  }

  static func codex(_ tokenUsage: JSONObject) -> AgentContextUsage? {
    guard let used = tokenUsage.object("last")?.int("totalTokens"),
          let limit = tokenUsage.int("modelContextWindow"), limit > 0
    else { return nil }
    return AgentContextUsage(usedTokens: used, limitTokens: limit)
  }

  static func openCode(_ usage: JSONValue?) -> AgentContextUsage? {
    guard let limit = usage?["window"]?["limit"]?.intValue, limit > 0 else { return nil }
    let measured = usage?["window"]?["measured"]?.intValue ?? 0
    let used = measured > 0 ? measured : usage?["estimatedTotal"]?.intValue ?? 0
    return AgentContextUsage(usedTokens: used, limitTokens: limit)
  }

  static func codexRollout(_ info: JSONObject) -> AgentContextUsage? {
    guard let used = info.object("last_token_usage")?.int("total_tokens"),
          let limit = info.int("model_context_window"), limit > 0
    else { return nil }
    return AgentContextUsage(usedTokens: used, limitTokens: limit)
  }
}

enum AgentCompaction {
  static let toolName = "compact"

  static func activity(id: String, before: Int? = nil, after: Int? = nil) -> AgentActivity {
    var summary = String(localized: "Compacted the chat")
    if let before, let after, before > after {
      summary = String(localized: "Compacted the chat from \(tokens(before)) to \(tokens(after)) tokens")
    }
    return AgentActivity(
      id: id, name: toolName, summary: summary, state: .completed,
      startedAt: Date(), endedAt: Date())
  }

  static func tokens(_ count: Int) -> String {
    count < 1_000 ? "\(count)" : String(format: "%.1fk", Double(count) / 1_000)
  }
}
