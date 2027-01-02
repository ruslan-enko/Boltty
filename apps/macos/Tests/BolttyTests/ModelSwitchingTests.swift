import XCTest
@testable import Boltty

@MainActor
final class ModelSwitchingTests: XCTestCase {
  private func option(_ provider: String, _ id: String, isDefault: Bool = false, efforts: [String] = []) -> AgentModelOption {
    AgentModelOption(
      selection: ModelSelection(providerID: provider, modelID: id),
      isDefault: isDefault,
      effortOptions: efforts.map { AgentEffortOption(value: $0) })
  }

  private func makeStore() -> ConversationStore {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("boltty-models-\(UUID().uuidString)")
    addTeardownBlock { try? FileManager.default.removeItem(at: root) }
    return ConversationStore(persistence: ConversationPersistence(root: root))
  }

  private func makeEngine() -> (ConversationStore, ConversationEngine, FakeAgentClient) {
    let client = FakeAgentClient()
    let store = makeStore()
    let engine = ConversationEngine(store: store, client: client)
    return (store, engine, client)
  }

  func testAStoredChoiceKnowsItsProviderAndAnOldOneStillReads() {
    let models = [option("zen", "shared"), option("strata", "shared"), option("strata", "other")]
    XCTAssertEqual(models.option(stored: "strata/shared")?.selection.providerID, "strata")
    XCTAssertEqual(models.option(stored: "other")?.selection.providerID, "strata", "stored before it said")
    XCTAssertNil(models.option(stored: "gone"))
    XCTAssertNil(models.option(stored: ""))
    XCTAssertNil(models.option(stored: nil))
  }

  func testAChatsModelIsFoundByProviderFirst() {
    let models = [option("zen", "shared"), option("strata", "shared")]
    let chat = ModelSelection(providerID: "strata", modelID: "shared")
    XCTAssertEqual(models.option(for: chat)?.selection.providerID, "strata")
    let namedByAgent = ModelSelection(providerID: "opencode", modelID: "shared")
    XCTAssertEqual(models.option(for: namedByAgent)?.selection.providerID, "zen")
  }

  func testAChoiceBeforeTheListHasComeKeepsItsProvider() {
    let (store, engine, _) = makeEngine()
    let coordinator = ChatWorkspaceCoordinator(store: store, engine: engine)
    coordinator.agentPreferences = { _ in AgentPreferences(model: "strata/qwen") }
    XCTAssertEqual(
      coordinator.resolvedDefaultModel(for: "opencode"),
      ModelSelection(providerID: "strata", modelID: "qwen"))
  }

  func testOpenCodeWithNoProviderToNameStartsOnItsDefault() {
    let (store, engine, _) = makeEngine()
    let coordinator = ChatWorkspaceCoordinator(store: store, engine: engine)
    coordinator.agentPreferences = { _ in AgentPreferences(model: "qwen") }
    XCTAssertNil(coordinator.resolvedDefaultModel(for: "opencode"), "`opencode/qwen` would not run")
    XCTAssertEqual(coordinator.resolvedDefaultModel(for: "claude")?.modelID, "qwen")
  }

  func testASessionStartedHereIsNotToldAgainUntilTheChatChanges() async throws {
    let (store, engine, client) = makeEngine()
    let chat = store.createConversation(title: "t", workingDirectory: "/tmp", providerID: client.providerID)
    await engine.send(text: "one", in: chat.id)
    XCTAssertTrue(client.preparedSessions.isEmpty, "made with what the chat asks for")

    store.setExecutionState(.idle, for: chat.id)
    await engine.send(text: "two", in: chat.id)
    XCTAssertTrue(client.preparedSessions.isEmpty)

    store.setExecutionState(.idle, for: chat.id)
    engine.chooseModel(option("anthropic", "opus"), for: chat.id)
    XCTAssertTrue(client.preparedSessions.isEmpty, "the choice waits for the next message")
    await engine.send(text: "three", in: chat.id)
    XCTAssertEqual(client.preparedSessions.map(\.options.model?.modelID), ["opus"])
  }

  func testASessionRestoredFromDiskIsToldWhatTheChatRunsOn() async throws {
    let (store, engine, client) = makeEngine()
    let chat = store.createConversation(
      title: "t", workingDirectory: "/tmp", providerID: client.providerID,
      model: ModelSelection(providerID: "anthropic", modelID: "opus"),
      reasoningEffort: "high", permissionMode: "auto")
    store.attachRemoteSession("saved", to: chat.id, model: nil)

    await engine.send(text: "hello", in: chat.id)

    let prepared = try XCTUnwrap(client.preparedSessions.first)
    XCTAssertEqual(prepared.id, "saved")
    XCTAssertEqual(prepared.options.model?.modelID, "opus")
    XCTAssertEqual(prepared.options.effort, "high")
    XCTAssertEqual(prepared.options.permissionMode, PermissionMode.resolved("auto", for: AgentId(rawValue: client.providerID))?.id)
    XCTAssertEqual(prepared.options.directory, "/tmp")
  }

  func testAModelTheAgentRefusesSendsNothingAndKeepsTheWords() async {
    let (store, engine, client) = makeEngine()
    let chat = store.createConversation(title: "t", workingDirectory: "/tmp", providerID: client.providerID)
    store.attachRemoteSession("saved", to: chat.id, model: nil)
    client.prepareError = .transport("no such model")

    let sent = await engine.send(text: "hello", in: chat.id)

    XCTAssertFalse(sent)
    XCTAssertTrue(store.transcript(id: chat.id).messages.isEmpty)
    XCTAssertEqual(store.conversation(id: chat.id)?.lastKnownState, .idle)
    XCTAssertEqual(engine.notices[chat.id]?.text, "no such model")
  }

  func testEffortGoesWithTheModelOnlyWhereTheModelHasIt() {
    let (store, engine, client) = makeEngine()
    let chat = store.createConversation(
      title: "t", workingDirectory: "/tmp", providerID: client.providerID, reasoningEffort: "max")
    engine.chooseModel(option("a", "keeps", efforts: ["max", "low"]), for: chat.id)
    XCTAssertEqual(store.conversation(id: chat.id)?.reasoningEffort, "max")
    engine.chooseModel(option("a", "lacks", efforts: ["low"]), for: chat.id)
    XCTAssertNil(store.conversation(id: chat.id)?.reasoningEffort)
  }

  func testAnAgentThatCannotGoBackOffersNoDefaultEffort() {
    let high = AgentEffortOption(value: "high")
    func titles(effort: String?, canReset: Bool) -> [String] {
      ModelMenu(
        BolttyAIModelMenu(
          agent: .codex, models: [], current: nil, goneName: nil, efforts: [high],
          effort: effort, canResetEffort: canReset),
        chooseModel: { _ in }, chooseEffort: { _ in }, setPermissionMode: { _ in }
      ).effort?.menu.items.map(\.title) ?? []
    }
    XCTAssertFalse(titles(effort: "high", canReset: false).contains("Default"))
    XCTAssertTrue(titles(effort: nil, canReset: false).contains("Default"), "it is where the chat stands")
    XCTAssertTrue(titles(effort: "high", canReset: true).contains("Default"))
  }

  func testEachRowOfTheModelMenuSaysWhatIsChosenAndOpensItsList() throws {
    let menu = modelMenu(models: 3, effort: "high", agents: [.codex, .grok]).menu()
    XCTAssertEqual(menu.items.prefix(3).map { $0.accessibilityLabel() }, ["Model, Model 0", "Effort, High", "Mode, Ask"])
    XCTAssertEqual(menu.items.count, 5)
    XCTAssertEqual(menu.items[4].title, "Continue In")
    XCTAssertEqual(menu.items[0].submenu?.items.map(\.title), ["Model 0", "Model 1", "Model 2"])
    XCTAssertEqual(menu.items[1].submenu?.items.map(\.title), ["Default", "Low", "High"])
    XCTAssertEqual(menu.items[2].submenu?.items.map(\.title), PermissionMode.ladder(for: .claude).map(\.title))
    XCTAssertEqual(menu.items[4].submenu?.items.map(\.title), ["Codex", "Grok"])
  }

  func testTheChosenModelsProviderComesFirstAndTheOthersOpenAtTheSide() throws {
    var chosen: [String] = []
    let models = [("openai", "gpt-6.3-astra"), ("opencode", "flint"), ("strata", "qwen3.8-flash"), ("opencode", "iceman")]
      .map { AgentModelOption(selection: ModelSelection(providerID: $0.0, modelID: $0.1), isDefault: false) }
    let built = ModelMenu(
      BolttyAIModelMenu(agent: .opencode, models: models, current: models[3], goneName: nil, efforts: [], effort: nil),
      chooseModel: { chosen.append($0.id) }, chooseEffort: { _ in }, setPermissionMode: { _ in })
    let list = try XCTUnwrap(built.menu().items.first?.submenu)

    XCTAssertEqual(list.items.map(\.title), ["OpenCode", "Flint", "Iceman", "", "OpenAI", "Strata"])
    XCTAssertEqual(list.items.filter { $0.state == .on }.map(\.title), ["Iceman"])
    let other = try XCTUnwrap(list.items[4].submenu?.items.first)
    _ = other.target?.perform(other.action)
    XCTAssertEqual(chosen, ["openai/gpt-6.3-astra"])

    let found = built.searchable.flatMap { MenuActions.actions(from: $0.menu, section: $0.title, icon: { _ in .brain }) }
    XCTAssertEqual(found.filter { $0.page == nil }.count, models.count, "⌘K finds a model of any provider by its name")
  }

  func testAModelWearsTheMarkOfWhoMadeIt() {
    func maker(_ provider: String, _ id: String, _ name: String? = nil) -> ModelMaker? {
      ModelMaker(ModelSelection(providerID: provider, modelID: id, displayName: name))
    }
    XCTAssertEqual(maker("opencode", "deepseek-v4.1-flash-free"), .deepseek)
    XCTAssertEqual(maker("opencode", "muse-ember-1.1-free"), .meta)
    XCTAssertEqual(maker("opencode", "hy4-flash-free"), .hunyuan)
    XCTAssertEqual(maker("opencode", "mimo-v2.6-flash-free"), .xiaomi)
    XCTAssertEqual(maker("strata", "qwen3.8-flash-next-gyro-gyro-m"), .qwen)
    XCTAssertEqual(maker("openrouter", "anthropic/claude-opus-5.6"), .claude)
    XCTAssertEqual(maker("openrouter", "nvidia/unheard-of"), .nvidia)
    XCTAssertEqual(maker("antigravity", "gpt-oss-120b-medium"), .openai)
    XCTAssertEqual(maker("openai", "o4-mini"), .openai)
    XCTAssertEqual(maker("claude", "default", "Default (recommended)"), .claude)
    XCTAssertEqual(maker("opencode", "flint-v1.1-free"), .opencode, "whoever serves it, where its maker is not known")
    XCTAssertNil(maker("strata", "flint"))
    for maker in ModelMaker.allCases { XCTAssertNotNil(maker.image(size: 16), maker.rawValue) }
  }

  func testTheOnlyOtherAgentIsOnePressAway() throws {
    var went: [AgentId] = []
    let row = try XCTUnwrap(modelMenu(models: 1, agents: [.codex]) { went.append($0) }.menu().items.last)
    XCTAssertEqual(row.title, "Continue in Codex")
    XCTAssertNil(row.submenu)
    _ = row.target?.perform(row.action)
    XCTAssertEqual(went, [.codex])
  }

  private func modelMenu(
    models count: Int, effort: String? = nil, agents: [AgentId] = [], choose: @escaping (AgentId) -> Void = { _ in }
  ) -> ModelMenu {
    let models = (0..<count).map { index in
      AgentModelOption(
        selection: ModelSelection(providerID: "claude", modelID: "m\(index)", displayName: "Model \(index)"),
        isDefault: index == 0)
    }
    return ModelMenu(
      BolttyAIModelMenu(
        agent: .claude, models: models, current: models.first, goneName: nil,
        efforts: [AgentEffortOption(value: "low"), AgentEffortOption(value: "high")], effort: effort,
        permissionModes: PermissionMode.ladder(for: .claude), permissionMode: PermissionMode.ladder(for: .claude).first),
      chooseModel: { _ in }, chooseEffort: { _ in }, setPermissionMode: { _ in }, continueIn: agents, choose: choose)
  }

  func testAModelChosenWhileTheSessionStartsStands() {
    let store = makeStore()
    let chosen = ModelSelection(providerID: "a", modelID: "chosen")
    let chat = store.createConversation(title: "t", workingDirectory: "/tmp", providerID: "claude", model: chosen)
    store.attachRemoteSession("s", to: chat.id, model: ModelSelection(providerID: "a", modelID: "asked"))
    XCTAssertEqual(store.conversation(id: chat.id)?.model, chosen)
  }

  func testATurnThatFailedBeforeAnyReplyKeepsItsWords() {
    let store = makeStore()
    let chat = store.createConversation(title: "t", workingDirectory: "/tmp", providerID: "opencode")
    store.attachRemoteSession("s", to: chat.id, model: nil)
    store.apply(AgentEventEnvelope(providerID: "opencode", event: .sessionFailed(
      sessionID: "s",
      failure: MessageFailure(name: "provider.no-route", message: "Model unavailable: strata/gone"))))

    XCTAssertEqual(store.conversation(id: chat.id)?.lastKnownState, .failed)
    XCTAssertEqual(store.transcript(id: chat.id).messages.last?.failure?.message, "Model unavailable: strata/gone")
  }

  func testTheCardSaysItWasTheModelAndOffersAnother() throws {
    var message = ConversationMessage(id: "m", role: .agent, createdAt: Date(), completedAt: Date())
    message.failure = MessageFailure(name: "provider.no-route", message: "Model unavailable: strata/gone")
    let report = try XCTUnwrap(AgentFailureReport.make(from: BolttyAISessionPreview(
      id: UUID(), title: "t", agent: .opencode, state: .failed, body: "", messages: [message],
      modelChip: BolttyAIModelChip(name: "gone", help: ""))))
    XCTAssertEqual(report.words.title, "This model isn't available any more")
    XCTAssertTrue(report.offersModelChoice)
    XCTAssertTrue(report.details.contains("strata/gone"))
  }

  func testAFreeModelsSpentAllowanceOffersAnotherModelAndSaysSoOnce() throws {
    let failure = MessageFailure(
      name: "provider.free-limit",
      message: "Free usage limit reached. Connect a provider or subscribe to OpenCode Go to keep going, or switch models.")
    var first = ConversationMessage(id: "a", role: .agent, createdAt: Date(), completedAt: Date())
    first.failure = failure
    var second = ConversationMessage(id: "b", role: .agent, createdAt: Date(), completedAt: Date())
    second.failure = failure
    let report = try XCTUnwrap(AgentFailureReport.make(from: BolttyAISessionPreview(
      id: UUID(), title: "t", agent: .opencode, state: .failed, body: "", messages: [first, second],
      modelChip: BolttyAIModelChip(name: "DeepSeek V4.1 Flash Free", help: ""))))
    XCTAssertEqual(report.words.title, "This free model's limit is used up")
    XCTAssertTrue(report.offersModelChoice)
    XCTAssertEqual(report.details.components(separatedBy: "provider.free-limit").count, 2,
                   "the same failure twice is said once")
  }

  func testOtherFailuresKeepTheOneSentence() throws {
    var message = ConversationMessage(id: "m", role: .agent, createdAt: Date(), completedAt: Date())
    message.failure = MessageFailure(name: "APIError", message: "Unexpected token in stream")
    let report = try XCTUnwrap(AgentFailureReport.make(from: BolttyAISessionPreview(
      id: UUID(), title: "t", agent: .claude, state: .failed, body: "", messages: [message],
      modelChip: BolttyAIModelChip(name: "Opus", help: ""))))
    XCTAssertEqual(report.words.title, AgentFailureReport.unfinished, "a cause the evidence does not name")
    XCTAssertFalse(report.offersModelChoice)
  }

  private func events(_ json: String) throws -> [AgentEvent] {
    let frame = try JSONDecoder().decode(OpenCodeDTO.EventFrame.self, from: Data(json.utf8))
    return OpenCodeClient.domainEvents(from: frame, resolver: nil)
  }

  func testOpenCodeSaysWhenItsCatalogueChanges() throws {
    XCTAssertEqual(try events(#"{"id":"e","type":"model.updated","data":{}}"#), [.modelsChanged])
    XCTAssertEqual(try events(#"{"id":"e","type":"provider.updated","data":{}}"#), [.modelsChanged])
  }

  func testAnExecutionThatFailedIsAFailureAndNotAChatLeftWorking() throws {
    let found = try events(#"""
      {"id":"e","type":"session.execution.failed","data":{"sessionID":"ses_1",\#
      "error":{"type":"provider.no-route","message":"Model unavailable: strata/gone"}}}
      """#)
    guard case let .sessionFailed(sessionID, failure) = found.first else {
      return XCTFail("read as \(found)")
    }
    XCTAssertEqual(sessionID, "ses_1")
    XCTAssertEqual(failure.name, "provider.no-route")
    XCTAssertTrue(AgentFailureReport.saysModelIsGone(failure))
  }

  func testModelIdsAreReadAsNames() {
    XCTAssertEqual(ModelSelection.readable("claude-opus-4-6-thinking"), "Claude Opus 4.6 Thinking")
    XCTAssertEqual(ModelSelection.readable("claude-3-5-haiku-20241022"), "Claude 3.5 Haiku")
    XCTAssertEqual(ModelSelection.readable("gpt-5-2025-08-07"), "GPT 5")
    XCTAssertEqual(ModelSelection.readable("openai/gpt-oss-120b"), "GPT OSS 120b")
    XCTAssertEqual(ModelSelection.readable("Claude Sonnet 4.5"), "Claude Sonnet 4.5")
    XCTAssertEqual(ModelSelection.readable("moonshotai/kimi-k2"), "Kimi K2")
    XCTAssertEqual(ModelSelection.readable("deepseek-r1"), "DeepSeek R1")
    XCTAssertEqual(ModelSelection.readable("o3-mini"), "o3 Mini")
  }

  func testStoredModelWithItsIdAsNameIsReadAsAName() throws {
    let stored = Data(#"{"providerID":"anthropic","modelID":"claude-opus-4-6","displayName":"claude-opus-4-6"}"#.utf8)
    let model = try JSONDecoder().decode(ModelSelection.self, from: stored)
    XCTAssertEqual(model.displayName, "Claude Opus 4.6")
  }
}
