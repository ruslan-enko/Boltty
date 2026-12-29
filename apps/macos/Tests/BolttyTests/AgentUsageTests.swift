import XCTest
@testable import Boltty

final class AgentUsageTests: XCTestCase {
  func testAntigravityHasAWeeklyLimitPerGroupOfModels() throws {
    let line = #"{"conversation_id":"","status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.5217975974082947,"reset_time":"2026-10-22T21:42:35Z"}]},{"name":"Claude and GPT models","buckets":[{"id":"3p-weekly","window":"weekly","remaining_fraction":1,"reset_time":"2026-10-23T11:55:52Z"}]}]}}}"#
    let usage = try XCTUnwrap(AgentUsage.antigravity(XCTUnwrap(JSONObject(line: line))))
    XCTAssertEqual(usage.windows.map(\.title), ["Gemini Weekly", "Claude and GPT Weekly"])
    XCTAssertEqual(usage.windows.map(\.usedPercent), [48, 0], "remaining is turned into used")
    XCTAssertEqual(usage.windows.first?.resetsAt, ISO8601Stamp.date(from: "2026-10-22T21:42:35Z"))
    XCTAssertEqual(usage.pressing?.label, "Gemini")
  }

  func testAntigravityWithNoGroupsHasNoLimits() throws {
    XCTAssertNil(AgentUsage.antigravity(try XCTUnwrap(JSONObject(line: #"{"status":"SUCCESS","response":""}"#))))
  }

  private func object(_ json: String) -> JSONObject {
    JSONObject(line: json)!
  }

  func testClaudeCodeReportsItsFiveHourAndWeeklyWindows() throws {
    let usage = try XCTUnwrap(AgentUsage.claudeCode(object("""
      {"subscription_type":"pro","rate_limits_available":true,"rate_limits":{
        "five_hour":{"utilization":4,"resets_at":"2026-09-26T21:30:00.278159+00:00"},
        "seven_day":{"utilization":18,"resets_at":"2026-10-01T07:00:00.278176+00:00"},
        "seven_day_opus":null,"nimbus_quill":{"utilization":0,"resets_at":null}}}
      """)))
    XCTAssertEqual(usage.windows.map(\.kind), [.session, .weekly])
    XCTAssertEqual(usage.windows.map(\.usedPercent), [4, 18])
    XCTAssertEqual(
      usage.windows[0].resetsAt?.timeIntervalSince1970 ?? 0, 1_790_458_200, accuracy: 1)
    XCTAssertEqual(usage.pressing?.kind, .weekly, "code-named windows are not guessed at")
  }

  func testClaudeCodeWithoutLimitsSaysNothing() {
    XCTAssertNil(AgentUsage.claudeCode(object(#"{"rate_limits_available":false,"rate_limits":{}}"#)))
  }

  func testCodexNamesItsWindowsByLength() throws {
    let usage = try XCTUnwrap(AgentUsage.codex(object("""
      {"ordinaryUsageAllowed":true,"rateLimits":{"limitId":"codex",
        "primary":{"usedPercent":8,"windowDurationMins":300,"resetsAt":1790458344},
        "secondary":{"usedPercent":45,"windowDurationMins":10080,"resetsAt":1790501367},
        "planType":"plus"}}
      """)))
    XCTAssertEqual(usage.windows.map(\.kind), [.session, .weekly])
    XCTAssertEqual(usage.pressing?.usedPercent, 45)
    XCTAssertEqual(usage.windows[1].resetsAt, Date(timeIntervalSince1970: 1_790_501_367))
  }

  func testGrokFreePlanIsOneWindowNamedByThePlan() throws {
    let usage = try XCTUnwrap(AgentUsage.grok(object("""
      {"status":"ok","plan":"Free","period":null,"usedPercent":2.0,
        "resetsAt":"2026-12-25T09:41:41Z","payAsYouGo":{"mode":"disabled"},"partialFailure":null}
      """)))
    XCTAssertEqual(usage.windows.map(\.kind), [.named("Free", order: 3)])
    XCTAssertEqual(usage.pressing?.usedPercent, 2)
    XCTAssertEqual(usage.windows[0].resetsAt?.timeIntervalSince1970 ?? 0, 1_798_191_701, accuracy: 1)
  }

  func testGrokPeriodNamesTheWindowByItsLength() throws {
    let usage = try XCTUnwrap(AgentUsage.grok(object("""
      {"status":"ok","plan":"SuperGrok","usedPercent":13,"resetsAt":"2026-10-01T15:27:03Z",
        "period":{"start":"2026-09-24T15:27:03Z","end":"2026-10-01T15:27:03Z"}}
      """)))
    XCTAssertEqual(usage.windows.map(\.kind), [.weekly])
    XCTAssertEqual(usage.pressing?.usedPercent, 13)
  }

  func testGrokWithoutAReadingSaysNothing() {
    XCTAssertNil(AgentUsage.grok(object(#"{"status":"error","usedPercent":5,"plan":"Free"}"#)))
    XCTAssertNil(AgentUsage.grok(object(#"{"status":"ok","plan":"Free"}"#)))
    XCTAssertNil(
      AgentUsage.grok(object(#"{"status":"ok","usedPercent":5}"#)),
      "a percentage of no stated period or plan is not a window")
  }

  func testGrokBillingReportsItsCreditPeriodAsOneWindow() throws {
    let usage = try XCTUnwrap(AgentUsage.grok(object("""
      {"config":{"creditUsagePercent":13.0,"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY",
        "start":"2026-09-24T15:27:03.926825+00:00","end":"2026-10-01T15:27:03.926825+00:00"},
        "onDemandCap":{"val":0},"onDemandUsed":{"val":0},"prepaidBalance":{"val":0},
        "isUnifiedBillingUser":true},"subscription_tier":"X Premium"}
      """)))
    XCTAssertEqual(usage.windows.map(\.kind), [.weekly])
    XCTAssertEqual(usage.pressing?.usedPercent, 13)
    XCTAssertEqual(
      usage.windows[0].resetsAt?.timeIntervalSince1970 ?? 0, 1_790_868_424, accuracy: 1)
  }

  func testGrokBillingOmitsAZeroPercentAndThatReadsAsNothingSpent() throws {
    let usage = try XCTUnwrap(AgentUsage.grok(object("""
      {"config":{"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY",
        "start":"2026-10-01T15:27:03.926825+00:00","end":"2026-10-08T15:27:03.926825+00:00"}},
        "subscription_tier":"X Premium"}
      """)))
    XCTAssertEqual(usage.windows.map(\.kind), [.weekly])
    XCTAssertEqual(usage.pressing?.usedPercent, 0)
  }

  func testGrokBillingWithoutAPeriodSaysNothing() {
    XCTAssertNil(AgentUsage.grok(object(#"{"config":{"creditUsagePercent":5,"prepaidBalance":{"val":0}}}"#)))
  }

  func testAFullWindowOutranksAFullerLookingOne() {
    let usage = AgentUsage(windows: [
      AgentUsageWindow(kind: .session, usedPercent: 100, resetsAt: nil),
      AgentUsageWindow(kind: .weekly, usedPercent: 60, resetsAt: nil),
    ])
    XCTAssertEqual(usage.pressing?.severity, .exhausted)
    let tie = AgentUsage(windows: [
      AgentUsageWindow(kind: .session, usedPercent: 50, resetsAt: nil),
      AgentUsageWindow(kind: .weekly, usedPercent: 50, resetsAt: nil),
    ])
    XCTAssertEqual(tie.pressing?.kind, .weekly, "on a tie the week lasts longer")
  }

  func testSeverityThresholds() {
    func severity(_ percent: Int) -> AgentUsageWindow.Severity {
      AgentUsageWindow(kind: .weekly, usedPercent: percent, resetsAt: nil).severity
    }
    XCTAssertEqual(severity(79), .normal)
    XCTAssertEqual(severity(80), .high)
    XCTAssertEqual(severity(100), .exhausted)
  }

  func testThePillNamesTheFullestWindow() {
    let usage = AgentUsage(windows: [
      AgentUsageWindow(kind: .session, usedPercent: 8, resetsAt: nil),
      AgentUsageWindow(kind: .weekly, usedPercent: 45, resetsAt: nil),
    ])
    XCTAssertEqual(UsagePillText.title(for: usage), "Weekly 55% left")
  }

  func testASpentWindowSaysWhenItComesBack() throws {
    let now = Date(timeIntervalSince1970: 1_790_440_000)
    let reset = now.addingTimeInterval(3_600)
    let usage = AgentUsage(windows: [
      AgentUsageWindow(kind: .session, usedPercent: 100, resetsAt: reset),
    ])
    let title = try XCTUnwrap(UsagePillText.title(for: usage, now: now))
    XCTAssertTrue(title.hasPrefix("Limit used up, back "), title)
    XCTAssertFalse(title.hasSuffix("back "), "the time is not blank: \(title)")
  }

  func testTheTooltipListsEveryWindow() {
    let usage = AgentUsage(windows: [
      AgentUsageWindow(kind: .session, usedPercent: 8, resetsAt: nil),
      AgentUsageWindow(kind: .weekly, usedPercent: 45, resetsAt: nil),
    ])
    XCTAssertEqual(
      UsagePillText.windowDetails(for: usage),
      "5-hour 92% left\nWeekly 55% left")
  }
}

final class AgentContextTests: XCTestCase {
  private func object(_ json: String) -> JSONObject { JSONObject(line: json)! }

  func testClaudeCodeCountsTheWholeWindow() throws {
    let usage = try XCTUnwrap(AgentContextUsage.claudeCode(object(
      #"{"totalTokens":21517,"maxTokens":200000,"rawMaxTokens":200000,"percentage":11}"#)))
    XCTAssertEqual(usage.percent, 11)
  }

  func testCodexLiveAndOnDiskAgree() throws {
    let live = try XCTUnwrap(AgentContextUsage.codex(object(
      #"{"total":{"totalTokens":6498905},"last":{"totalTokens":175904},"modelContextWindow":258400}"#)))
    let disk = try XCTUnwrap(AgentContextUsage.codexRollout(object(
      #"{"total_token_usage":{"total_tokens":6498905},"last_token_usage":{"total_tokens":175904},"model_context_window":258400}"#)))
    XCTAssertEqual(live, disk)
    XCTAssertEqual(live.percent, 68, "the last request, not the thread's lifetime total")
  }

  func testTheRolloutsLastCountWins() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("boltty-rollout-\(UUID().uuidString)")
    let day = dir.appendingPathComponent("sessions/2026/09/26")
    try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let id = "01a0ded2-a2cd-7792-a671-0a4edaa20b84"
    func count(_ used: Int) -> String {
      #"{"type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"total_tokens":"# + "\(used)" + #"},"model_context_window":1000}}}"#
    }
    try [count(100), #"{"type":"response_item","payload":{}}"#, count(400)]
      .joined(separator: "\n")
      .write(to: day.appendingPathComponent("rollout-2026-09-26T10-00-00-\(id).jsonl"), atomically: true, encoding: .utf8)
    XCTAssertEqual(CodexRolloutTranscript.contextUsage(threadID: id, codexHome: dir)?.percent, 40)
    XCTAssertNil(CodexRolloutTranscript.contextUsage(threadID: "missing", codexHome: dir))
  }

  func testOnlyARejectedEventIsARefusal() {
    XCTAssertNil(RateLimitHit.claudeCode(object(
      #"{"status":"allowed","resetsAt":1790458200,"rateLimitType":"five_hour"}"#)))
    XCTAssertEqual(
      RateLimitHit.claudeCode(object(#"{"status":"rejected","resetsAt":1790458200}"#))?.resetsAt,
      Date(timeIntervalSince1970: 1_790_458_200))
    XCTAssertTrue(RateLimitHit.isCodexLimit("usageLimitExceeded"))
    XCTAssertTrue(RateLimitHit.isCodexLimit("rateLimitExceeded"))
    XCTAssertFalse(RateLimitHit.isCodexLimit("contextWindowExceeded"))
    XCTAssertFalse(RateLimitHit.isCodexLimit(["httpConnectionFailed": [:]]))
  }

  func testGrokRefusingATurnForItsLimitIsALimit() {
    let grok = JSONRPCPeer.Failure(
      code: -32003, message: "Rate limited", reason: "rate_limited_changeable",
      detail: "You've hit your usage limit: Premium gives you more Agent usage, plus Grok Bot, Grok, and X.")
    XCTAssertEqual(RateLimitHit.acp(grok)?.usesUpPlan, true)
    XCTAssertEqual(
      RateLimitHit.acp(JSONRPCPeer.Failure(code: -32003, message: "Rate limited", reason: "rate_limited")),
      RateLimitHit(), "too many requests is not a spent plan")
    XCTAssertNil(RateLimitHit.acp(JSONRPCPeer.Failure(code: -32603, message: "Internal error")))
  }

  func testOpenCodeContextIsWhatTheWindowMeasured() throws {
    let measured = try JSONDecoder().decode(JSONValue.self, from: Data(
      #"{"estimatedTotal":12601,"window":{"measured":11743,"limit":200000}}"#.utf8))
    XCTAssertEqual(AgentContextUsage.openCode(measured), AgentContextUsage(usedTokens: 11743, limitTokens: 200_000))
    let compacted = try JSONDecoder().decode(JSONValue.self, from: Data(
      #"{"estimatedTotal":12736,"window":{"measured":0,"limit":200000}}"#.utf8))
    XCTAssertEqual(AgentContextUsage.openCode(compacted)?.usedTokens, 12736, "after a compaction nothing is measured yet")
    XCTAssertNil(AgentContextUsage.openCode(nil))
  }

  func testACodexPictureIsACardOfItsAnswer() {
    guard case let .activity(picture)? = CodexMapper.part(
      from: object(#"{"type":"imageGeneration","id":"ig1","status":"completed","revisedPrompt":"A red square","savedPath":"/tmp/ig1.png"}"#),
      completed: true)
    else { return XCTFail("a picture is a row of the turn") }
    XCTAssertEqual(picture.made, ["/tmp/ig1.png"])
    let answer = ConversationMessage(id: "a", role: .agent, createdAt: Date(), parts: [.activity(picture)])
    XCTAssertEqual(answer.fileCards, ["/tmp/ig1.png"])
  }

  func testACodexPictureReadsBackFromItsRollout() {
    guard case let .activity(picture)? = CodexMapper.rolloutItem(
      object(#"{"type":"ImageGeneration","id":"ig1","status":"completed","saved_path":"/tmp/ig1.png"}"#))
    else { return XCTFail("the rollout's picture is a row of the turn") }
    XCTAssertEqual(picture.made, ["/tmp/ig1.png"])
  }

  func testACodexThoughtKeepsItsSummariesOnceItEnds() {
    guard case let .reasoning(thought)? = CodexMapper.part(
      from: object(#"{"type":"reasoning","id":"r1","summary":["**Reading**\n\nThe dock.","**Fixing**"],"content":[]}"#),
      completed: true)
    else { return XCTFail("a reasoning item should map to a thought") }
    XCTAssertEqual(thought.text, "**Reading**\n\nThe dock.\n\n**Fixing**")
  }

  func testACodexCompactionIsARowInTheTranscript() {
    guard case let .activity(row)? = CodexMapper.part(
      from: object(#"{"type":"contextCompaction","id":"c1"}"#), completed: true)
    else { return XCTFail("a compaction item should map to a row") }
    XCTAssertEqual(row.headline, "Compacted the chat")
    XCTAssertEqual(
      AgentCompaction.activity(id: "x", before: 21_568, after: 2_974).headline,
      "Compacted the chat from 21.6k to 3.0k tokens")
  }

  func testARefusedTurnSaysTheLimitIsUsedUp() throws {
    let now = Date(timeIntervalSince1970: 1_790_440_000)
    var refused = ConversationMessage(id: "r", role: .agent, createdAt: now)
    refused.failure = MessageFailure(name: "rate_limit_event", message: "limit", rateLimit: RateLimitHit())
    let preview = BolttyAISessionPreview(
      id: UUID(), title: "t", agent: .claude, state: .failed, body: "", messages: [refused])
    let report = try XCTUnwrap(AgentFailureReport.make(from: preview))
    XCTAssertEqual(report.words.spoken, "Claude's limit is used up")
    XCTAssertTrue(report.details.contains("limit"), "the CLI's own words stay in the drawer")
  }

  func testATranscriptWrittenBeforeRefusalsExistedStillDecodes() throws {
    let old = try JSONDecoder().decode(
      MessageFailure.self, from: Data(#"{"name":"x","message":"y"}"#.utf8))
    XCTAssertNil(old.rateLimit)
  }
}

@MainActor
final class HistoryLimitTests: XCTestCase {
  func testTheListFootShowsEveryListedAgentWithAReading() {
    let claude = AgentUsage(windows: [AgentUsageWindow(kind: .session, usedPercent: 41, resetsAt: nil)])
    let codex = AgentUsage(windows: [
      AgentUsageWindow(kind: .session, usedPercent: 5, resetsAt: nil), AgentUsageWindow(kind: .weekly, usedPercent: 86, resetsAt: nil),
    ])
    let usage: [AgentId: AgentUsage] = [.claude: claude, .codex: codex, .opencode: AgentUsage(windows: [])]
    let shown = HistoryLimit.shown(among: [.opencode, .codex, .claude, .grok]) { usage[$0] }
    XCTAssertEqual(shown.map(\.agent), [.codex, .claude], "an agent that reports no plan has nothing to show")
    XCTAssertEqual(shown.map(\.look.share), [0.14, 0.59], "what is left of the most pressing window")
    XCTAssertEqual(shown.map(\.look.ink), [.left(0.14), .left(0.59)])
  }

  func testALimitsColourGoesFromGreenToRedWithNoStep() {
    let hues = stride(from: 100, through: 0, by: -1).map { LimitRing(left: $0).ink.dark.fill.h }
    XCTAssertEqual(hues.first, RingInk.done.dark.fill.h)
    XCTAssertEqual(LimitRing(left: 20).ink.dark.fill, RingInk.waiting.dark.fill, "nearly spent is the colour of what needs the person")
    XCTAssertEqual(hues.last, RingInk.failed.dark.fill.h)
    XCTAssertTrue(zip(hues, hues.dropFirst()).allSatisfy { $0 >= $1 && $0 - $1 < 3 }, "each percent is a small step the same way")
  }

  func testASpentLimitIsAWholeRing() {
    XCTAssertEqual(LimitRing(left: 0).share, 1)
    XCTAssertEqual(LimitRing(left: 64).share, 0.64)
  }
}

@MainActor
final class AgentUsageEngineTests: XCTestCase {
  func testTheEngineAsksOnlyAgentsThatDeclareIt() async throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("boltty-usage-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = ConversationStore(persistence: ConversationPersistence(root: root))
    let limited = FakeAgentClient()
    limited.provider = .codex
    limited.capabilities.insert(.usageLimits)
    limited.usage = AgentUsage(windows: [AgentUsageWindow(kind: .weekly, usedPercent: 45, resetsAt: nil)])
    let silent = FakeAgentClient()
    silent.provider = .claude
    silent.usage = AgentUsage(windows: [AgentUsageWindow(kind: .weekly, usedPercent: 99, resetsAt: nil)])
    let engine = ConversationEngine(store: store, registry: AgentRegistry(clients: [limited, silent]))
    await engine.refreshAvailability()
    XCTAssertTrue(engine.awaitsUsage(providerID: "codex"))
    XCTAssertFalse(engine.awaitsUsage(providerID: "claude"))

    await engine.refreshUsage(force: true)
    XCTAssertEqual(engine.usageByProvider["codex"]?.pressing?.usedPercent, 45)
    XCTAssertNil(engine.usageByProvider["claude"])
    XCTAssertFalse(engine.awaitsUsage(providerID: "codex"))
  }

  func testOneAgentsLimitsAreReadWithoutTheOthers() async throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("boltty-usage-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = ConversationStore(persistence: ConversationPersistence(root: root))
    let clients = [AgentId.codex, .claude].map { provider in
      let client = FakeAgentClient()
      client.provider = provider
      client.capabilities.insert(.usageLimits)
      client.usage = AgentUsage(windows: [AgentUsageWindow(kind: .weekly, usedPercent: 45, resetsAt: nil)])
      return client
    }
    let engine = ConversationEngine(store: store, registry: AgentRegistry(clients: clients))
    await engine.refreshAvailability()
    await engine.refreshUsage(of: "codex")
    XCTAssertEqual(engine.usageByProvider["codex"]?.pressing?.usedPercent, 45)
    XCTAssertNil(engine.usageByProvider["claude"])
    XCTAssertTrue(engine.awaitsUsage(providerID: "claude"))
  }

  func testAnAgentSwitchedOffIsNotAskedForItsLimits() async throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("boltty-usage-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = ConversationStore(persistence: ConversationPersistence(root: root))
    let client = FakeAgentClient()
    client.provider = .antigravity
    client.capabilities.insert(.usageLimits)
    client.usage = AgentUsage(windows: [AgentUsageWindow(kind: .weekly, usedPercent: 45, resetsAt: nil)])
    let engine = ConversationEngine(store: store, client: client)
    await engine.refreshAvailability()
    var isOn = false
    engine.routing.isEnabled = { _ in isOn }

    await engine.refreshUsage(force: true)
    XCTAssertNil(engine.usageByProvider["agy"])
    XCTAssertFalse(engine.awaitsUsage(providerID: "agy"))

    isOn = true
    XCTAssertTrue(engine.awaitsUsage(providerID: "agy"))
    await engine.refreshUsage()
    XCTAssertEqual(engine.usageByProvider["agy"]?.pressing?.usedPercent, 45, "read as soon as it is on")
  }

  func testLimitsThatWereNotReadAgainStayAndSaySo() async throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("boltty-usage-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = ConversationStore(persistence: ConversationPersistence(root: root))
    let client = FakeAgentClient()
    client.provider = .codex
    client.capabilities.insert(.usageLimits)
    client.usage = AgentUsage(windows: [AgentUsageWindow(kind: .weekly, usedPercent: 41, resetsAt: nil)])
    let engine = ConversationEngine(store: store, client: client)
    await engine.refreshAvailability()
    await engine.refreshUsage(force: true)
    let chat = ChatWorkspaceCoordinator(store: store, engine: engine)
    XCTAssertEqual(chat.usageGlanceRow(for: .codex).isStale, false)
    let readAt = try XCTUnwrap(chat.usageGlanceRow(for: .codex).readAt)

    client.usage = nil
    await engine.refreshUsage(force: true)

    let row = chat.usageGlanceRow(for: .codex)
    XCTAssertEqual(row.content, .limits(AgentUsage(windows: [AgentUsageWindow(kind: .weekly, usedPercent: 41, resetsAt: nil)])))
    XCTAssertTrue(row.isStale)
    XCTAssertEqual(row.readAt, readAt)
  }

  func testAWindowPastItsResetReadsAsUnused() async throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("boltty-usage-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = ConversationStore(persistence: ConversationPersistence(root: root))
    let client = FakeAgentClient()
    client.provider = .codex
    client.capabilities.insert(.usageLimits)
    let later = Date().addingTimeInterval(86_400)
    client.usage = AgentUsage(windows: [
      AgentUsageWindow(kind: .session, usedPercent: 100, resetsAt: Date().addingTimeInterval(-60)),
      AgentUsageWindow(kind: .weekly, usedPercent: 40, resetsAt: later),
    ])
    let engine = ConversationEngine(store: store, client: client)
    await engine.refreshAvailability()
    await engine.refreshUsage(force: true)

    let windows = try XCTUnwrap(engine.usageByProvider["codex"]?.windows)
    XCTAssertEqual(windows.map(\.usedPercent), [0, 40])
    XCTAssertEqual(windows.map(\.resetsAt), [nil, later])
  }

  func testARefusalEndsRateLimitedWithTheResetThePlanKnows() async throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("boltty-usage-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = ConversationStore(persistence: ConversationPersistence(root: root))
    let client = FakeAgentClient()
    client.provider = .codex
    client.capabilities.formUnion([.usageLimits, .contextUsage, .compaction])
    let reset = Date().addingTimeInterval(86_400)
    client.usage = AgentUsage(windows: [AgentUsageWindow(kind: .weekly, usedPercent: 100, resetsAt: reset)])
    client.context = AgentContextUsage(usedTokens: 180_000, limitTokens: 200_000)
    let engine = ConversationEngine(store: store, client: client)
    await engine.refreshAvailability()
    await engine.refreshUsage(force: true)

    let conversation = store.createConversation(workingDirectory: NSHomeDirectory(), providerID: "codex").id
    await engine.send(text: "hi", in: conversation)
    let remote = try XCTUnwrap(store.conversation(id: conversation)?.remoteSessionID)
    client.emit(.messageUpdated(sessionID: remote, message: ConversationMessage(id: "turn", role: .agent, createdAt: Date())))
    client.emit(.sessionFailed(sessionID: remote, failure: MessageFailure(
      name: "usageLimitExceeded", message: "limit", rateLimit: RateLimitHit())))
    client.emit(.executionStateChanged(sessionID: remote, state: .rateLimited))
    for _ in 0..<50 where engine.contextByConversation[conversation] == nil {
      try await Task.sleep(for: .milliseconds(20))
    }

    XCTAssertEqual(store.conversation(id: conversation)?.lastKnownState, .rateLimited)
    let failure = store.transcripts[conversation]?.messages.last?.failure
    XCTAssertEqual(failure?.rateLimit?.resetsAt, reset, "filled from the plan reading")
    XCTAssertEqual(engine.contextByConversation[conversation]?.percent, 90, "re-read when the turn ended")

    await engine.compact(conversationID: conversation)
    XCTAssertEqual(client.compacted, [remote])
  }

  func testARefusedPlanIsSpentWhateverTheCLIStillReports() async throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("boltty-usage-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = ConversationStore(persistence: ConversationPersistence(root: root))
    let client = FakeAgentClient()
    client.provider = .grok
    client.capabilities.insert(.usageLimits)
    let reset = Date().addingTimeInterval(27 * 86_400)
    client.usage = AgentUsage(windows: [
      AgentUsageWindow(kind: .named("Free", order: 3), usedPercent: 50, resetsAt: reset)
    ])
    let engine = ConversationEngine(store: store, client: client)
    await engine.refreshAvailability()
    await engine.refreshUsage(force: true)
    XCTAssertFalse(engine.routing.isSpent("grok"))

    let conversation = store.createConversation(workingDirectory: NSHomeDirectory(), providerID: "grok").id
    await engine.send(text: "hi", in: conversation)
    let remote = try XCTUnwrap(store.conversation(id: conversation)?.remoteSessionID)
    client.emit(.messageUpdated(sessionID: remote, message: ConversationMessage(id: "a", role: .agent, createdAt: Date())))
    client.emit(.sessionFailed(sessionID: remote, failure: MessageFailure(
      name: "rate_limited_changeable", message: "limit", rateLimit: RateLimitHit(usesUpPlan: true))))
    client.emit(.executionStateChanged(sessionID: remote, state: .rateLimited))
    for _ in 0..<100 where store.conversation(id: conversation)?.lastKnownState != .rateLimited {
      try await Task.sleep(for: .milliseconds(20))
    }
    await engine.refreshUsage(force: true)
    XCTAssertEqual(engine.usageByProvider["grok"]?.pressing?.leftPercent, 0)
    XCTAssertTrue(engine.routing.isSpent("grok"))
    XCTAssertEqual(store.transcripts[conversation]?.messages.last?.failure?.rateLimit?.resetsAt, reset)

    client.emit(.messageUpdated(sessionID: remote, message: ConversationMessage(
      id: "b", role: .agent, createdAt: Date(), completedAt: Date(),
      parts: [.text(TextPart(id: "t", kind: .text, text: "Done"))])))
    client.emit(.executionStateChanged(sessionID: remote, state: .idle))
    for _ in 0..<100 where engine.usageByProvider["grok"]?.pressing?.usedPercent != 50 {
      try await Task.sleep(for: .milliseconds(20))
    }
    XCTAssertEqual(engine.usageByProvider["grok"]?.pressing?.usedPercent, 50, "an answer says the plan is back")
  }

  func testARefusalHoldsForItsPlanAndPeriodOnly() throws {
    let now = Date(), reset = now.addingTimeInterval(27 * 86_400)
    func usage(_ plan: String, _ resetsAt: Date) -> AgentUsage {
      AgentUsage(windows: [AgentUsageWindow(kind: .named(plan, order: 3), usedPercent: 50, resetsAt: resetsAt)])
    }
    let refusal = try XCTUnwrap(PlanRefusal(at: now).applied(to: usage("Free", reset), now: now)).refusal
    XCTAssertEqual(refusal.applied(to: usage("Free", reset), now: now)?.usage.pressing?.usedPercent, 100)
    XCTAssertNil(refusal.applied(to: usage("Premium", reset), now: now))
    XCTAssertNil(refusal.applied(to: usage("Free", reset.addingTimeInterval(30 * 86_400)), now: now))

    func weekly(_ plan: String) -> AgentUsage {
      AgentUsage(windows: [AgentUsageWindow(kind: .weekly, usedPercent: 50, resetsAt: reset)], plan: plan)
    }
    let premium = try XCTUnwrap(PlanRefusal(at: now).applied(to: weekly("X Premium"), now: now)).refusal
    XCTAssertNotNil(premium.applied(to: weekly("X Premium"), now: now))
    XCTAssertNil(premium.applied(to: weekly("SuperGrok"), now: now), "both plans call their window Weekly")
  }
}

@MainActor
final class MeterMotionTests: XCTestCase {
  func testItGrowsFromNothingOnASpringAndSettlesOnTheReading() {
    let motion = MeterMotion {}
    motion.set(0.4)
    XCTAssertEqual(motion.shown, 0.4, "unseen, it stands at the reading")
    motion.appear()
    XCTAssertEqual(motion.shown, MotionPreferences.reduceMotion ? 0.4 : 0)
    for _ in 0..<240 { motion.step(1.0 / 60.0) }
    XCTAssertEqual(motion.shown, 0.4, accuracy: 0.001)
    XCTAssertTrue(motion.isSettled)
  }
}

@MainActor
final class PlanUsageRingTests: XCTestCase {
  func testUnavailableAndOverfullReadings() {
    XCTAssertEqual(PlanUsageRingReading.left(nil), 0)
    XCTAssertEqual(PlanUsageRingReading.left(AgentUsage(windows: [])), 0)
    XCTAssertEqual(PlanUsageRingReading.left(AgentUsage(windows: [
      .init(kind: .weekly, usedPercent: 150, resetsAt: nil)])), 0)
  }
  func testFullestPlanDrivesArcAndContextRemainsSeparate() {
    let ring = PlanUsageRingView(frame: .zero)
    ring.chatIsOpen = true
    ring.apply(AgentUsage(windows: [
      .init(kind: .session, usedPercent: 10, resetsAt: Date().addingTimeInterval(3600)),
      .init(kind: .weekly, usedPercent: 26, resetsAt: nil)]), agent: .codex)
    ring.apply(context: .init(usedTokens: 180_000, limitTokens: 200_000), canCompact: false)
    XCTAssertEqual(ring.percentForTesting, 74)
    XCTAssertTrue(ring.detailForTesting.contains("5-hour 90% left"))
    XCTAssertTrue(ring.detailForTesting.contains("Weekly 74% left"))
    XCTAssertTrue(ring.detailForTesting.contains("Chat context: 10% left"))
    XCTAssertFalse(ring.offersCompactForTesting)
  }
  func testServiceCardsKeepTheirContentAndCanBeMeasuredBeforeDrawing() throws {
    let question = AgentQuestion(kind: .permission, requestID: "p", header: nil,
      prompt: "May I update the files in this project?", detail: "swift build --configuration debug",
      options: [.init(label: "Allow Once", detail: nil, value: "once"),
                .init(label: "Always Allow", detail: "to this chat", value: "always"),
                .init(label: "Reject", detail: nil, value: "reject")],
      allowsMultiple: false, allowsCustom: false)
    var queued = BolttyAISessionPreview(id: UUID(), title: "Chat", agent: .codex,
      state: .running, body: "")
    queued.queuedPrompt = String(repeating: "Then review the changes and verify the interface. ", count: 4)
    var failed = BolttyAISessionPreview(id: UUID(), title: "Chat", agent: .codex,
      state: .failed, body: "", notice: "Connection refused", retryPrompt: "Try again")
    failed.canStop = false
    let previews = [
      ("permission", BolttyAISessionPreview(id: UUID(), title: "Chat", agent: .codex,
        state: .blocked, body: question.prompt, question: question)),
      ("queue", queued), ("error", failed)]
    for (name, preview) in previews {
      let card = BolttyAIPreviewCard()
      card.appearance = NSAppearance(named: .darkAqua)
      card.frame = NSRect(x: 0, y: 0, width: 520, height: 600)
      card.apply(preview)
      card.layoutSubtreeIfNeeded()
      if name == "permission" {
        XCTAssertEqual(card.permissionWellTextForTesting, question.detail)
      }
      if let directory = ProcessInfo.processInfo.environment["BOLTTY_DESIGN_RENDER_DIR"] {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 600))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.cgColor
        let window = NSWindow(contentRect: root.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = root
        card.frame = root.bounds
        root.addSubview(card)
        root.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        let bitmap = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
        root.cacheDisplay(in: root.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
        window.close()
      }
    }
  }

  func testPinnedPlanDisclosureSurvivesUnchangedPanelLayouts() throws {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 900),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let view = AgentPaletteView(frame: window.contentView!.bounds)
    view.appearance = NSAppearance(named: .darkAqua)
    window.contentView = view
    view.enterAddressing(.init(id: UUID(), title: "Chat", agent: .codex, state: .finished, body: "Done"))
    view.cancelAllAnimationsAndSettle()
    view.setUsage(AgentUsage(windows: [.init(kind: .weekly, usedPercent: 52, resetsAt: nil)]), agent: .codex)
    view.setContext(.init(usedTokens: 160_000, limitTokens: 200_000), canCompact: true)
    view.layoutSubtreeIfNeeded()
    window.makeFirstResponder(view.field)
    let first = window.firstResponder
    let ring = view.planRingForTesting
    ring.performClick(nil)
    let bubble = try XCTUnwrap(PaletteHelpPresenter.shared.bubbleForTesting)
    for _ in 0..<3 { view.needsLayout = true; view.layoutSubtreeIfNeeded() }
    XCTAssertTrue(PaletteHelpPresenter.shared.bubbleForTesting === bubble)
    XCTAssertTrue(window.firstResponder === first)
    if let directory = ProcessInfo.processInfo.environment["BOLTTY_DESIGN_RENDER_DIR"] {
      let bitmap = try XCTUnwrap(bubble.bitmapImageRepForCachingDisplay(in: bubble.bounds))
      bubble.cacheDisplay(in: bubble.bounds, to: bitmap)
      let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
      try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
      try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("limits-popover.png"))
    }
    PaletteHelpPresenter.shared.dismiss()
    window.close()
  }

  func testPopoverActionKeepsItsTargetThroughThePress() throws {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let ring = PlanUsageRingView(frame: NSRect(x: 200, y: 100, width: 40, height: 40))
    window.contentView?.addSubview(ring)
    ring.chatIsOpen = true
    ring.apply(context: .init(usedTokens: 160_000, limitTokens: 200_000), canCompact: true)
    var compacted = 0
    ring.onCompact = { compacted += 1 }
    ring.performClick(nil)
    func buttons(in view: NSView) -> [PaletteIconButton] {
      (view as? PaletteIconButton).map { [$0] } ?? view.subviews.flatMap { buttons(in: $0) }
    }
    let bubble = try XCTUnwrap(PaletteHelpPresenter.shared.bubbleForTesting)
    let button = try XCTUnwrap(buttons(in: bubble).first)
    PaletteHelpPresenter.shared.dismissBeforePressing(button)
    XCTAssertTrue(PaletteHelpPresenter.shared.isVisibleForTesting)
    button.performClick(nil)
    XCTAssertEqual(compacted, 1)
    XCTAssertFalse(PaletteHelpPresenter.shared.isVisibleForTesting)
    window.close()
  }

  func testHelpDoesNotMoveEditorFocusAndDismissesCleanly() {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 40))
    let ring = PlanUsageRingView(frame: NSRect(x: 200, y: 100, width: 44, height: 44))
    window.contentView?.addSubview(editor)
    window.contentView?.addSubview(ring)
    window.makeFirstResponder(editor)
    let first = window.firstResponder
    PaletteHelpPresenter.shared.show(for: ring, text: "Plan limits", pinned: true)
    XCTAssertTrue(PaletteHelpPresenter.shared.isVisibleForTesting)
    XCTAssertTrue(window.firstResponder === first)
    PaletteHelpPresenter.shared.dismiss()
    XCTAssertFalse(PaletteHelpPresenter.shared.isVisibleForTesting)
    window.close()
  }
}

@MainActor
final class PaletteHelpPresenterTests: XCTestCase {
  func testTheNextTagShowsAtOnceWhileOneWasJustUp() async throws {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let folder = NSView(frame: NSRect(x: 20, y: 20, width: 26, height: 26))
    let mic = NSView(frame: NSRect(x: 46, y: 20, width: 26, height: 26))
    window.contentView?.addSubview(folder)
    window.contentView?.addSubview(mic)
    let presenter = PaletteHelpPresenter.shared
    presenter.dismiss()
    defer {
      presenter.dismiss()
      window.close()
    }

    presenter.schedule(for: folder, text: "Folder")
    XCTAssertFalse(presenter.isVisibleForTesting, "the first tag waits for the pointer to rest")
    let deadline = Date().addingTimeInterval(AgentPaletteMetrics.helpTagDelay + 3)
    while !presenter.isVisibleForTesting, Date() < deadline {
      try await Task.sleep(for: .milliseconds(50))
    }
    XCTAssertTrue(presenter.isVisibleForTesting, "precondition: it showed")

    presenter.dismiss(for: folder)
    XCTAssertFalse(presenter.isVisibleForTesting)
    presenter.schedule(for: mic, text: "Dictate")
    XCTAssertTrue(presenter.isVisibleForTesting, "the next one shows at once")

    presenter.dismiss()
    presenter.schedule(for: folder, text: "Folder")
    XCTAssertFalse(presenter.isVisibleForTesting, "after a click the next tag waits again")
    presenter.dismiss(for: folder)
    XCTAssertFalse(presenter.isWarmForTesting, "a tag that never showed warms nothing")
  }

  func testAShortcutIsSplitIntoItsKeys() {
    XCTAssertEqual(PaletteHelpPresenter.keys(of: "⌘."), ["⌘", "."])
    XCTAssertEqual(PaletteHelpPresenter.keys(of: "↵"), ["↵"])
    XCTAssertEqual(PaletteHelpPresenter.keys(of: "Esc"), ["Esc"])
    XCTAssertEqual(PaletteHelpPresenter.keys(of: "⇧⌘P"), ["⇧", "⌘", "P"])
  }

  func testRenderTheHelpTags() throws {
    guard let directory = ProcessInfo.processInfo.environment["BOLTTY_DESIGN_RENDER_DIR"] else {
      throw XCTSkip("set BOLTTY_DESIGN_RENDER_DIR to render")
    }
    let tags: [(String, String, String?)] = [
      ("send", "Send", "↵"),
      ("stop", "Stop", "⌘."),
      ("back", "Back", "Esc"),
      ("folder", "/Users/me", "⌘O"),
      ("attach", "Attach", "⇧⌘A"),
    ]
    let presenter = PaletteHelpPresenter.shared
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    for (name, text, shortcut) in tags {
      let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 160))
      root.wantsLayer = true
      root.layer?.backgroundColor = NSColor(white: 0.05, alpha: 1).cgColor
      let window = NSWindow(contentRect: root.bounds, styleMask: [.borderless],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: .darkAqua)
      window.contentView = root
      let control = NSView(frame: NSRect(x: 190, y: 20, width: 32, height: 32))
      root.addSubview(control)
      presenter.show(for: control, text: text, shortcut: shortcut)
      let bubble = try XCTUnwrap(presenter.bubbleForTesting)
      root.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      CATransaction.flush()
      let area = bubble.frame.insetBy(dx: -16, dy: -16)
      let bitmap = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: area))
      root.cacheDisplay(in: area, to: bitmap)
      try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        .write(to: URL(fileURLWithPath: directory).appendingPathComponent("help-\(name).png"))
      presenter.dismiss()
      window.close()
    }
  }
}
