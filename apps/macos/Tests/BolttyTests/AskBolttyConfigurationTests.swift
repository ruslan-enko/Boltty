import XCTest
@testable import Boltty

final class AskBolttyConfigurationTests: XCTestCase {
  private let models: [String: [AgentModelOption]] = [
    "claude": [
      AgentModelOption(selection: ModelSelection(providerID: "claude", modelID: "sonnet", displayName: "Sonnet"), isDefault: true),
      AgentModelOption(selection: ModelSelection(providerID: "claude", modelID: "haiku", displayName: "Haiku"), isDefault: false),
    ],
    "codex": [
      AgentModelOption(
        selection: ModelSelection(providerID: "codex", modelID: "gpt-6-luna"), isDefault: true,
        effortOptions: [AgentEffortOption(value: "low", label: "Low")]),
    ],
  ]

  func testUntilChosenThePreferredAgentAnswersInItsDefaultReadOnly() {
    var settings = AppSettings()
    settings.agentPreset = .codex
    let target = AskBolttyConfiguration.resolve(settings: settings, candidates: ["claude", "codex"], models: models)
    XCTAssertEqual(target?.providerID, "codex")
    XCTAssertNil(target?.model)
    XCTAssertEqual(target?.readOnly, true)
  }

  func testNoModelIsPickedByNameForAnAgentNobodyChose() {
    var settings = AppSettings()
    settings.agentPreset = .claude
    let target = AskBolttyConfiguration.resolve(settings: settings, candidates: ["claude"], models: models)
    XCTAssertEqual(target?.providerID, "claude")
    XCTAssertNil(target?.model, "the list has a Haiku; nobody chose it")
  }

  func testWithThePreferredAgentNotReadyTheFirstThatSeesAnswers() {
    var settings = AppSettings()
    settings.agentPreset = .grok
    let target = AskBolttyConfiguration.resolve(settings: settings, candidates: ["codex", "claude"], models: models)
    XCTAssertEqual(target?.providerID, "codex")
  }

  func testAChosenAgentAndModelAreKeptWhileTheyExist() {
    var settings = AppSettings()
    settings.askBolttyProviderID = "codex"
    settings.askBolttyModelID = "gpt-6-luna"
    settings.askBolttyReadOnly = false
    let target = AskBolttyConfiguration.resolve(settings: settings, candidates: ["claude", "codex"], models: models)
    XCTAssertEqual(target, AskBolttyTarget(
      providerID: "codex", model: ModelSelection(providerID: "codex", modelID: "gpt-6-luna"),
      effort: "low", readOnly: false))
  }

  func testAChosenAgentThatIsNotReadyFallsBackAndForgetsItsModel() {
    var settings = AppSettings()
    settings.askBolttyProviderID = "grok"
    settings.askBolttyModelID = "grok-4.7"
    let target = AskBolttyConfiguration.resolve(settings: settings, candidates: ["claude"], models: models)
    XCTAssertEqual(target?.providerID, "claude")
    XCTAssertNil(target?.model)
  }

  func testAChosenModelTheAgentNoLongerOffersIsItsDefault() {
    var settings = AppSettings()
    settings.askBolttyProviderID = "claude"
    settings.askBolttyModelID = "retired"
    let target = AskBolttyConfiguration.resolve(settings: settings, candidates: ["claude"], models: models)
    XCTAssertEqual(target?.providerID, "claude")
    XCTAssertNil(target?.model)
  }

  func testTheAgentChosenForTheQuestionGoesFirstThenAskBolttysThenTheRest() {
    var settings = AppSettings()
    settings.askBolttyProviderID = "codex"
    XCTAssertEqual(
      AskBolttyConfiguration.ranked(
        settings: settings, candidates: ["claude", "codex", "grok"], chosen: "grok"),
      ["grok", "codex", "claude"])
    XCTAssertEqual(
      AskBolttyConfiguration.ranked(settings: settings, candidates: ["claude", "grok"]),
      ["claude", "grok"], "an agent that is not ready is not tried")
  }

  func testOnlyAskBolttysAgentWearsTheChosenModel() {
    var settings = AppSettings()
    settings.askBolttyProviderID = "codex"
    settings.askBolttyModelID = "gpt-6-luna"
    XCTAssertNil(AskBolttyConfiguration.target(for: "claude", settings: settings, models: models).model)
    XCTAssertNotNil(AskBolttyConfiguration.target(for: "codex", settings: settings, models: models).model)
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
      routed: { $0.reversed() }, isSpent: { spent.contains($0) }, models: models)
  }

  func testWithNobodyChosenTheAutomaticRouteDecides() {
    let lineup = lineup(AppSettings(), candidates: ["claude", "codex"])
    XCTAssertEqual(lineup.targets.map(\.providerID), ["codex", "claude"])
    XCTAssertNil(lineup.note)
  }

  func testAChosenAgentGoesFirstWhateverTheRoute() {
    var settings = AppSettings()
    settings.askBolttyProviderID = "claude"
    XCTAssertEqual(lineup(settings, candidates: ["claude", "codex"]).targets.map(\.providerID), ["claude", "codex"])
    XCTAssertEqual(
      lineup(AppSettings(), candidates: ["claude", "codex", "grok"], chosen: "grok").targets.first?.providerID, "grok")
  }

  func testASpentAgentIsTriedLastAndTheSkipIsSaid() {
    var settings = AppSettings()
    settings.askBolttyProviderID = "claude"
    let lineup = lineup(settings, candidates: ["claude", "codex"], spent: ["claude"])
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
    XCTAssertNil(AskBolttyConfiguration.resolve(settings: AppSettings(), candidates: [], models: models))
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
    let text = AskBolttyPrompt.text(question: "що це?", region: region, readOnly: true)
    XCTAssertTrue(text.hasSuffix("що це?"))
    XCTAssertTrue(text.contains("in Preview — “Anatomy.png”"))
    XCTAssertTrue(text.contains("red outline"))
    XCTAssertTrue(text.contains("/tmp/s.png"))
    XCTAssertTrue(text.contains("/tmp/a.png"))
    XCTAssertTrue(text.contains("<screen-text>\nDeltoid\n</screen-text>"))
    XCTAssertTrue(text.contains("do not run commands"))
    XCTAssertTrue(text.contains("search the web"))
  }

  func testWhatWasStoredUnderTalksNameIsStillRead() throws {
    var conversation = Conversation(title: "Test", workingDirectory: "/tmp")
    conversation.isAskBoltty = true
    let json = try JSONEncoder().encode(conversation)
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
    XCTAssertEqual(object["isTalk"] as? Bool, true, "chats on disk carry the old key")
    XCTAssertTrue(try JSONDecoder().decode(Conversation.self, from: json).isAskBoltty)
    XCTAssertEqual(SettingsPage(rawValue: "talk"), .askBoltty)
  }

  func testAnAnswerThinksAtTheModelsFastest() {
    var settings = AppSettings()
    settings.askBolttyProviderID = "codex"
    settings.askBolttyModelID = "gpt-6-luna"
    let target = AskBolttyConfiguration.resolve(settings: settings, candidates: ["codex"], models: models)
    XCTAssertEqual(target?.effort, "low")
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
    XCTAssertTrue(AskBolttyPrompt.bracket(region: region(), readOnly: true).contains("hidden on purpose"))
    XCTAssertFalse(
      AskBolttyPrompt.bracket(region: region(wholeScreen: true), readOnly: true).contains("hidden on purpose"))
  }

  func testAQuestionOverFinderIsToldWhatHereMeans() {
    let place = FinderPlace(folder: "/Users/me/Downloads/", selected: ["a.pdf", "b.png"])
    let bracket = AskBolttyPrompt.bracket(region: region(place: place), readOnly: false)
    XCTAssertTrue(bracket.contains("/Users/me/Downloads/"))
    XCTAssertTrue(bracket.contains("a.pdf, b.png"))
    XCTAssertFalse(AskBolttyPrompt.bracket(region: region(), readOnly: false).contains("Finder folder"))
  }

  func testOverFinderWithNoFolderItIsToldToAskRatherThanGuess() {
    var unread = region()
    unread.isOverUnreadFinder = true
    XCTAssertTrue(AskBolttyPrompt.bracket(region: unread, readOnly: false).contains("rather than guess"))
    XCTAssertFalse(AskBolttyPrompt.bracket(region: region(), readOnly: false).contains("rather than guess"))
  }

  func testOnlyLookingItSaysWhereTheSwitchIs() {
    XCTAssertTrue(AskBolttyPrompt.bracket(region: region(), readOnly: true).contains("Can make changes"))
    XCTAssertFalse(AskBolttyPrompt.bracket(region: region(), readOnly: false).contains("Can make changes"))
  }

  @MainActor
  func testTheFaceAtRestNamesTheKeyThatGoesOn() {
    XCTAssertEqual(AskBolttyController.restHints(launchKey: "⌥Space").map(\.key), ["⌥Space", "esc"])
    XCTAssertEqual(AskBolttyController.restHints(launchKey: nil).map(\.key), ["esc"])
  }
}
