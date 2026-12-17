import XCTest
@testable import Boltty

final class AskBolttyConfigurationTests: XCTestCase {
  func testUntilChosenThePreferredAgentAnswersInItsDefault() {
    var settings = AppSettings()
    settings.routesAutomatically = false
    settings.agentPreset = .codex
    let target = lineup(settings, candidates: ["claude", "codex"]).targets.first
    XCTAssertEqual(target, AskBolttyTarget(providerID: "codex", model: nil, effort: nil))
  }

  func testWithThePreferredAgentNotReadyTheFirstThatSeesAnswers() {
    var settings = AppSettings()
    settings.routesAutomatically = false
    settings.agentPreset = .grok
    XCTAssertEqual(lineup(settings, candidates: ["codex", "claude"]).targets.first?.providerID, "codex")
  }

  func testTheAgentChosenForTheQuestionGoesFirstThenThePresetThenTheRest() {
    var settings = AppSettings()
    settings.agentPreset = .codex
    XCTAssertEqual(
      AskBolttyConfiguration.ranked(
        settings: settings, candidates: ["claude", "codex", "grok"], chosen: "grok"),
      ["grok", "codex", "claude"])
    XCTAssertEqual(
      AskBolttyConfiguration.ranked(settings: AppSettings(), candidates: ["claude", "grok"]),
      ["claude", "grok"], "an agent that is not ready is not tried")
  }

  func testAPlanIsSpentOnlyUntilItsExhaustedWindowResets() {
    let now = Date()
    func usage(_ used: Int, resets: Date?) -> AgentUsage {
      AgentUsage(windows: [AgentUsageWindow(kind: .session, usedPercent: used, resetsAt: resets)])
    }
    XCTAssertTrue(AskBolttyConfiguration.isSpent(usage(100, resets: now + 60), now: now))
    XCTAssertTrue(AskBolttyConfiguration.isSpent(usage(100, resets: nil), now: now))
    XCTAssertFalse(AskBolttyConfiguration.isSpent(usage(100, resets: now - 60), now: now))
    XCTAssertFalse(AskBolttyConfiguration.isSpent(usage(90, resets: now + 60), now: now))
    XCTAssertFalse(AskBolttyConfiguration.isSpent(nil, now: now))
  }

  private func lineup(
    _ settings: AppSettings, candidates: [String], chosen: String? = nil, spent: Set<String> = []
  ) -> AskBolttyLineup {
    AskBolttyConfiguration.lineup(
      settings: settings, candidates: candidates, chosen: chosen,
      routed: { $0.reversed() }, isSpent: { spent.contains($0) })
  }

  func testWithNobodyChosenTheAutomaticRouteDecides() {
    let lineup = lineup(AppSettings(), candidates: ["claude", "codex"])
    XCTAssertEqual(lineup.targets.map(\.providerID), ["codex", "claude"])
    XCTAssertNil(lineup.note)
  }

  func testAChosenAgentGoesFirstWhateverTheRoute() {
    XCTAssertEqual(
      lineup(AppSettings(), candidates: ["claude", "codex"], chosen: "claude").targets.map(\.providerID),
      ["claude", "codex"])
    XCTAssertEqual(
      lineup(AppSettings(), candidates: ["claude", "codex", "grok"], chosen: "grok").targets.first?.providerID, "grok")
  }

  func testASpentAgentIsTriedLastAndTheSkipIsSaid() {
    let lineup = lineup(AppSettings(), candidates: ["claude", "codex"], chosen: "claude", spent: ["claude"])
    XCTAssertEqual(lineup.targets.map(\.providerID), ["codex", "claude"])
    XCTAssertEqual(lineup.note, "Claude Code's limit is used up · Codex CLI answers")
  }

  func testOnTheFixedRouteTheSkippedPresetIsSaid() {
    var settings = AppSettings()
    settings.routesAutomatically = false
    settings.agentPreset = .claude
    let lineup = lineup(settings, candidates: ["claude", "codex"], spent: ["claude"])
    XCTAssertEqual(lineup.targets.first?.providerID, "codex")
    XCTAssertNotNil(lineup.note)
  }

  func testOnTheAutomaticRouteNothingIsSaidOfASkip() {
    XCTAssertNil(lineup(AppSettings(), candidates: ["claude", "codex"], spent: ["codex"]).note)
  }

  func testNoAgentThatSeesIsNoAskBoltty() {
    XCTAssertTrue(lineup(AppSettings(), candidates: []).targets.isEmpty)
  }

  func testOnlyAnAgentThatTakesAPictureCanAskBoltty() {
    XCTAssertTrue(AskBolttyConfiguration.canAnswer([.images]))
    XCTAssertTrue(AskBolttyConfiguration.canAnswer([.attachments]))
    XCTAssertFalse(AskBolttyConfiguration.canAnswer([.modelSelection]))
  }

  func testThePromptSaysWhatIsOnScreenAndHowToAnswer() {
    let region = AskBolttyRegion(
      screenPath: "/tmp/s.png", areaPath: "/tmp/a.png", context: "Preview — “Anatomy.png”",
      recognizedText: "Deltoid", isWholeScreen: false)
    let text = AskBolttyPrompt.text(question: "що це?", region: region)
    XCTAssertTrue(text.hasSuffix("що це?"))
    XCTAssertTrue(text.contains("in Preview — “Anatomy.png”"))
    XCTAssertTrue(text.contains("red outline"))
    XCTAssertTrue(text.contains("/tmp/s.png"))
    XCTAssertTrue(text.contains("/tmp/a.png"))
    XCTAssertTrue(text.contains("<screen-text>\nDeltoid\n</screen-text>"))
    XCTAssertTrue(text.contains("When they clearly ask you to do something"))
    XCTAssertTrue(text.contains("search the web"))
  }

  func testWhatWasStoredUnderTalksNameIsStillRead() throws {
    var conversation = Conversation(title: "Test", workingDirectory: "/tmp")
    conversation.isAskBoltty = true
    let json = try JSONEncoder().encode(conversation)
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
    XCTAssertEqual(object["isTalk"] as? Bool, true, "chats on disk carry the old key")
    XCTAssertTrue(try JSONDecoder().decode(Conversation.self, from: json).isAskBoltty)
  }

  func testTheFastestEffortPrefersLowOverMinimal() {
    let options = ["high", "minimal", "medium", "low"].map { AgentEffortOption(value: $0) }
    XCTAssertEqual(AskBolttyConfiguration.fastestEffort(options), "low")
    XCTAssertEqual(AskBolttyConfiguration.fastestEffort([AgentEffortOption(value: "high")]), "high")
    XCTAssertNil(AskBolttyConfiguration.fastestEffort([]))
  }

  private func region(wholeScreen: Bool = false, place: FinderPlace? = nil) -> AskBolttyRegion {
    AskBolttyRegion(
      screenPath: "/s.png", areaPath: "/a.png", context: nil, recognizedText: nil,
      isWholeScreen: wholeScreen, finderPlace: place)
  }

  func testThePromptSaysTheRestOfTheScreenIsHiddenUnlessAllOfItWasAsked() {
    XCTAssertTrue(AskBolttyPrompt.bracket(region: region()).contains("hidden on purpose"))
    XCTAssertFalse(
      AskBolttyPrompt.bracket(region: region(wholeScreen: true)).contains("hidden on purpose"))
  }

  func testAQuestionOverFinderIsToldWhatHereMeans() {
    let place = FinderPlace(folder: "/Users/me/Downloads/", selected: ["a.pdf", "b.png"])
    let bracket = AskBolttyPrompt.bracket(region: region(place: place))
    XCTAssertTrue(bracket.contains("/Users/me/Downloads/"))
    XCTAssertTrue(bracket.contains("a.pdf, b.png"))
    XCTAssertFalse(AskBolttyPrompt.bracket(region: region()).contains("Finder folder"))
  }

  func testOverFinderWithNoFolderItIsToldToAskRatherThanGuess() {
    var unread = region()
    unread.isOverUnreadFinder = true
    XCTAssertTrue(AskBolttyPrompt.bracket(region: unread).contains("rather than guess"))
    XCTAssertFalse(AskBolttyPrompt.bracket(region: region()).contains("rather than guess"))
  }

  func testAChangeStaysInsideTheSelectedArea() {
    let changing = AskBolttyPrompt.bracket(region: region())
    XCTAssertTrue(changing.contains("only inside that area"))
    XCTAssertTrue(changing.contains("The rest of the screen is locked"))
    XCTAssertFalse(AskBolttyPrompt.bracket(region: region(wholeScreen: true)).contains("only inside that area"))
  }

  @MainActor
  func testTheFaceAtRestNamesTheKeyThatGoesOn() {
    XCTAssertEqual(AskBolttyController.restHints(launchKey: "⌥Space").map(\.key), ["⌥Space", "esc"])
    XCTAssertEqual(AskBolttyController.restHints(launchKey: nil).map(\.key), ["esc"])
  }
}
