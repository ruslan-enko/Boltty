import Combine
import Foundation
import os

@MainActor
final class ConversationEngine: ObservableObject {
  let store: ConversationStore
  let registry: AgentRegistry
  let installer = AgentInstaller()
  private(set) lazy var routing = NewChatRouting(engine: self)
  private let log = Logger(subsystem: "com.boltty", category: "conversation-engine")

  @Published private(set) var notices: [UUID: EngineNotice] = [:]
  @Published private(set) var notes: [UUID: AgentNote] = [:]
  @Published private(set) var backgroundWork: [UUID: [BackgroundTask]] = [:]
  @Published private(set) var modelsByProvider: [String: [AgentModelOption]] = [:]
  @Published private(set) var modelsByAccount: [String: [AgentModelOption]] = [:]
  @Published private(set) var usageByProvider: [String: AgentUsage] = [:]
  @Published private(set) var accountsByProvider: [String: [AgentAccount]] = [:]
  @Published private(set) var contextByConversation: [UUID: AgentContextUsage] = [:]
  @Published private(set) var usageAnswered: Set<String> = []
  @Published private(set) var usageReadAtByProvider: [String: Date] = [:]
  @Published private(set) var usageMissed: Set<String> = []
  private var usageStale: Set<String> = []
  private lazy var planRefusals = store.storedPlanRefusals()
  private var usageTriedAt: [String: Date] = [:]
  private var resetWatch: Task<Void, Never>?
  static let usageRefreshInterval: TimeInterval = 5 * 60
  static let usageReadDeadline: TimeInterval = 15
  @Published private(set) var hasProbed = false

  private var eventTasks: [Task<Void, Never>] = []
  private var listening: Set<String> = []
  private var hasStarted = false
  private var conversationLookupSubscription: AnyCancellable?
  private var attached: Set<String> = []
  private var creatingSessions: [UUID: Task<String, Error>] = [:]
  private var sending: Set<UUID> = []
  private var namingChats: Set<UUID> = []
  private var processesToRestart: Set<UUID> = []
  private var modelsReadAt: Date?
  private var modelRefresh: Task<Void, Never>?
  private var modelsReadAtByProvider: [String: Date] = [:]
  private var modelReads: [String: Task<Void, Never>] = [:]
  private var settingsInForce: [String: AgentSessionOptions] = [:]
  var onStopRequested: ((UUID) -> Void)?
  private var seenVersions: [String: String] = [:]
  nonisolated static let modelListLifetime: TimeInterval = 60 * 60
  private static let modelReadDelay: UInt64 = 1_000_000_000

  static let defaultModelListDeadline: TimeInterval = 30
  private let modelListDeadline: TimeInterval

  init(
    store: ConversationStore,
    registry: AgentRegistry,
    modelListDeadline: TimeInterval = ConversationEngine.defaultModelListDeadline
  ) {
    self.store = store
    self.registry = registry
    self.modelListDeadline = modelListDeadline
    // Called off the main actor: never read the store here.
    let lookup = ConversationSessionLookup()
    conversationLookupSubscription = store.$conversations.sink { conversations in
      lookup.replace(with: conversations)
    }
    for client in registry.clients {
      let providerID = client.providerID
      client.setConversationResolver { remoteID in
        lookup.conversationID(remoteID: remoteID, providerID: providerID)
      }
    }
  }

  convenience init(store: ConversationStore, client: AgentClient) {
    self.init(store: store, registry: AgentRegistry(clients: [client]))
  }

  func client(for conversationID: UUID) -> AgentClient? {
    guard let providerID = store.conversation(id: conversationID)?.providerID else { return nil }
    return registry.client(forProviderID: providerID)
  }

  func provider(for conversationID: UUID) -> AgentId? {
    AgentId(rawValue: store.conversation(id: conversationID)?.providerID ?? "")
  }

  func capabilities(for conversationID: UUID) -> AgentCapabilities {
    guard let conversation = store.conversation(id: conversationID) else { return [] }
    guard let other = clientOfAnotherAccount(for: conversation) else {
      return registry.capabilities(forProviderID: conversation.providerID)
    }
    return other.capabilities
  }

  func models(for conversationID: UUID) -> [AgentModelOption] {
    guard let conversation = store.conversation(id: conversationID) else { return [] }
    guard let session = conversation.remoteSessionID, clientOfAnotherAccount(for: conversation) != nil else {
      return modelsByProvider[conversation.providerID] ?? []
    }
    return modelsByAccount[accountKey(conversation.providerID, session: session)] ?? []
  }

  private func clientOfAnotherAccount(for conversation: Conversation) -> AgentClient? {
    guard let session = conversation.remoteSessionID,
          let client = registry.client(forProviderID: conversation.providerID),
          client.account(of: session) != client.account
    else { return nil }
    return client.serving(session)
  }

  func clientServing(_ conversationID: UUID) -> AgentClient? {
    guard let conversation = store.conversation(id: conversationID) else { return nil }
    return clientOfAnotherAccount(for: conversation) ?? registry.client(forProviderID: conversation.providerID)
  }

  func usage(for conversationID: UUID) -> AgentUsage? {
    guard let conversation = store.conversation(id: conversationID) else { return nil }
    guard let session = conversation.remoteSessionID, clientOfAnotherAccount(for: conversation) != nil else {
      return usageByProvider[conversation.providerID]
    }
    let own = registry.client(forProviderID: conversation.providerID)?.account(of: session)
    return accountsByProvider[conversation.providerID]?.first { $0.id == own }?.usage
  }

  private func hasOpenChatOnAnotherAccount(_ providerID: String) -> Bool {
    store.conversations.contains {
      $0.providerID == providerID && ($0.id == store.selectedConversationID || $0.lastKnownState.blocksSending)
        && clientOfAnotherAccount(for: $0) != nil
    }
  }

  func permissionModes(for conversationID: UUID) -> [PermissionMode] {
    guard let conversation = store.conversation(id: conversationID), !conversation.readOnly else { return [] }
    return PermissionMode.walk(
      for: AgentId(rawValue: conversation.providerID),
      plans: registry.capabilities(forProviderID: conversation.providerID).contains(.planMode)
    )
  }

  func permissionMode(for conversationID: UUID) -> PermissionMode? {
    guard let conversation = store.conversation(id: conversationID), !conversation.readOnly else { return nil }
    let walk = permissionModes(for: conversationID)
    if conversation.planMode, let plan = walk.first(where: { $0.id == PermissionMode.planID }) { return plan }
    return PermissionMode.resolved(conversation.permissionMode, for: AgentId(rawValue: conversation.providerID))
      ?? walk.first
  }

  func setPermissionMode(_ mode: String?, for conversationID: UUID) async {
    if mode == PermissionMode.planID {
      store.setPlanMode(true, for: conversationID)
      return
    }
    store.setPlanMode(false, for: conversationID)
    guard mode != PermissionMode.buildID else { return }
    store.setPermissionMode(mode, for: conversationID)
    guard let remote = store.conversation(id: conversationID)?.remoteSessionID,
          let client = client(for: conversationID)
    else { return }
    let resolved = permissionMode(for: conversationID)?.id
    do {
      try await client.setPermissionMode(resolved, sessionID: remote)
    } catch {
      notices[conversationID] = EngineNotice(
        text: String(localized: "\(agentName(for: conversationID)) didn't take that change. It will apply to the next chat."),
        isBlocking: false
      )
    }
  }

  func effortOptions(for conversationID: UUID) -> [AgentEffortOption] {
    guard let conversation = store.conversation(id: conversationID),
          capabilities(for: conversationID).contains(.reasoningEffort)
    else { return [] }
    let options = models(for: conversationID)
    return (options.option(for: conversation.model) ?? options.agentDefault)?.effortOptions ?? []
  }

  func chooseModel(_ option: AgentModelOption, for conversationID: UUID) {
    guard let conversation = store.conversation(id: conversationID) else { return }
    let effort = conversation.reasoningEffort.flatMap { level in
      option.effortOptions.contains { $0.value == level } ? level : nil
    }
    store.setModel(option.selection, effort: effort, for: conversationID)
  }

  func chooseEffort(_ effort: String?, for conversationID: UUID) {
    guard let conversation = store.conversation(id: conversationID) else { return }
    if conversation.model == nil, let current = models(for: conversationID).agentDefault {
      store.setModel(current.selection, effort: effort, for: conversationID)
    } else {
      store.setReasoningEffort(effort, for: conversationID)
    }
  }

  func modelIsGone(for conversationID: UUID) -> Bool {
    guard let model = store.conversation(id: conversationID)?.model else { return false }
    let options = models(for: conversationID)
    return !options.isEmpty && options.option(for: model) == nil
  }

  func availability(for conversationID: UUID) -> AgentAvailability? {
    guard hasProbed, let providerID = store.conversation(id: conversationID)?.providerID else {
      return nil
    }
    return registry.installation(forProviderID: providerID)?.availability
  }

  private func requireClient(for conversationID: UUID) throws -> AgentClient {
    guard let client = client(for: conversationID) else { throw AgentClientError.notInstalled }
    return client
  }

  func start() {
    guard !hasStarted else { return }
    hasStarted = true
    Task { [weak self] in
      guard let self else { return }
      await refreshAvailability()
    }
  }

  private func listenToInstalledAgents() {
    for installation in registry.installations where installation.availability.isInstalled {
      guard let client = registry.client(for: installation.provider) else { continue }
      let providerID = client.providerID
      guard listening.insert(providerID).inserted else { continue }
      let events = client.events()
      eventTasks.append(Task { [weak self] in
        for await envelope in events {
          guard let self else { return }
          await handle(envelope.stamped(with: providerID))
        }
      })
    }
  }

  private func loadModels(only providers: Set<String>? = nil) async {
    let deadline = modelListDeadline
    await withTaskGroup(of: (String, AgentAccount.ID?, [AgentModelOption]?).self) { group in
      for installation in registry.ready {
        guard let client = registry.client(for: installation.provider),
              installation.capabilities.contains(.modelSelection),
              providers?.contains(client.providerID) != false
        else { continue }
        let account = client.account
        group.addTask {
          (client.providerID, account, await ConversationEngine.modelList(from: client, within: deadline))
        }
      }
      for await (providerID, account, options) in group {
        guard registry.client(forProviderID: providerID)?.account == account else { continue }
        if options == nil {
          log.notice("\(providerID, privacy: .public) did not list its models within \(deadline, privacy: .public) s")
        }
        if let options, !options.isEmpty {
          modelsByProvider[providerID] = options
        } else if modelsByProvider[providerID] == nil {
          modelsByProvider[providerID] = []
        }
        modelsReadAtByProvider[providerID] = Date()
      }
    }
    if providers == nil { modelsReadAt = Date() }
    await loadModelsOfOtherAccounts(only: providers)
  }

  private func loadModelsOfOtherAccounts(only providers: Set<String>?) async {
    let deadline = modelListDeadline
    var otherAccounts: [String: AgentClient] = [:]
    for conversation in store.conversations where providers?.contains(conversation.providerID) != false {
      guard let session = conversation.remoteSessionID, let client = clientOfAnotherAccount(for: conversation)
      else { continue }
      otherAccounts[accountKey(conversation.providerID, session: session)] = client
    }
    await withTaskGroup(of: (String, [AgentModelOption]?).self) { group in
      for (key, client) in otherAccounts {
        group.addTask { (key, await ConversationEngine.modelList(from: client, within: deadline)) }
      }
      for await (key, options) in group {
        if let options, !options.isEmpty { modelsByAccount[key] = options }
      }
    }
  }

  func refreshModelsIfStale(now: Date = Date()) {
    guard modelRefresh == nil, let modelsReadAt else { return }
    if now.timeIntervalSince(modelsReadAt) >= Self.modelListLifetime {
      modelRefresh = Task { [weak self] in
        await self?.refreshAvailability()
        self?.modelRefresh = nil
      }
      return
    }
    for client in registry.clients where client.modelListLifetime < Self.modelListLifetime {
      let readAt = modelsReadAtByProvider[client.providerID] ?? modelsReadAt
      if now.timeIntervalSince(readAt) >= client.modelListLifetime {
        readModels(of: client.providerID)
      }
    }
  }

  private func readModels(of providerID: String) {
    guard modelReads[providerID] == nil else { return }
    modelReads[providerID] = Task { [weak self] in
      try? await Task.sleep(nanoseconds: Self.modelReadDelay)
      await self?.loadModels(only: [providerID])
      self?.modelReads[providerID] = nil
    }
  }

  private func readModelsAfterFailure(of providerID: String?) {
    guard let providerID else { return }
    if let readAt = modelsReadAtByProvider[providerID], Date().timeIntervalSince(readAt) < 60 { return }
    readModels(of: providerID)
  }

  private func restartOutdatedProcesses() async {
    for installation in registry.installations {
      guard case let .available(version?) = installation.availability,
            let client = registry.client(for: installation.provider)
      else { continue }
      let providerID = client.providerID
      guard let seen = seenVersions[providerID], seen != version else {
        seenVersions[providerID] = version
        continue
      }
      let isBusy = store.conversations.contains {
        $0.providerID == providerID
          && ($0.lastKnownState.blocksSending || sending.contains($0.id) || creatingSessions[$0.id] != nil)
      }
      guard !isBusy else { continue }
      log.notice("\(providerID, privacy: .public) changed to \(version, privacy: .public): restarting its process")
      await client.restartIdleProcess()
      seenVersions[providerID] = version
    }
  }

  nonisolated static func modelList(
    from client: AgentClient,
    within deadline: TimeInterval
  ) async -> [AgentModelOption]? {
    let (answers, answer) = AsyncStream.makeStream(of: [AgentModelOption]?.self)
    let read = Task {
      let options = (try? await client.availableModels()) ?? []
      answer.yield(options)
    }
    let timer = Task {
      try? await Task.sleep(nanoseconds: UInt64(deadline * 1_000_000_000))
      answer.yield(nil)
    }
    var first = answers.makeAsyncIterator()
    let options = await first.next() ?? nil
    answer.finish()
    read.cancel()
    timer.cancel()
    return options
  }

  func refreshUsage(force: Bool = false, of only: String? = nil, besides read: Set<String> = []) async {
    let now = Date()
    var due = Set(registry.ready.map(\.provider.rawValue).filter(routing.isEnabled).filter { providerID in
      guard only == nil || providerID == only, !read.contains(providerID) else { return false }
      return force || usageStale.contains(providerID)
        || usageTriedAt[providerID].map { now.timeIntervalSince($0) >= Self.usageRefreshInterval } ?? true
    })
    guard !due.isEmpty else { return }
    usageStale.subtract(due)
    for providerID in due { usageTriedAt[providerID] = now }
    for installation in registry.installations
    where !installation.isReady && usageByProvider[installation.provider.rawValue] != nil {
      usageByProvider.removeValue(forKey: installation.provider.rawValue)
      usageReadAtByProvider.removeValue(forKey: installation.provider.rawValue)
      usageMissed.remove(installation.provider.rawValue)
    }
    for providerID in due where hasOpenChatOnAnotherAccount(providerID) {
      due.subtract(await refreshAccounts(of: providerID))
    }
    let asked = due
    await withTaskGroup(of: (String, AgentAccount.ID?, AgentUsage?).self) { group in
      for installation in registry.ready
      where installation.capabilities.contains(.usageLimits) && asked.contains(installation.provider.rawValue) {
        guard let client = registry.client(for: installation.provider) else { continue }
        let account = client.account
        group.addTask {
          (client.providerID, account, await Self.usageLimits(from: client, within: Self.usageReadDeadline))
        }
      }
      for await (providerID, account, usage) in group {
        guard registry.client(forProviderID: providerID)?.account == account else { continue }
        keep(usage.map { asRefused($0, under: accountKey(providerID)) }, of: providerID)
      }
    }
    clearPassedWindows()
    watchForResets()
  }

  private func keep(_ usage: AgentUsage?, of providerID: String) {
    if let usage {
      usageByProvider[providerID] = usage
      usageReadAtByProvider[providerID] = Date()
      usageMissed.remove(providerID)
    } else {
      usageMissed.insert(providerID)
    }
    usageAnswered.insert(providerID)
  }

  /// Reads the chosen account's limits with the others', and says whose it read.
  @discardableResult
  func refreshAccounts(of only: String? = nil) async -> Set<String> {
    var read: Set<String> = []
    for client in registry.clients
    where (only == nil || only == client.providerID) && routing.isEnabled(client.providerID) {
      let providerID = client.providerID
      var accounts = await client.accounts()
      for index in accounts.indices {
        if let chosen = client.account { accounts[index].isChosen = accounts[index].id == chosen }
        let key = accountKey(providerID, account: accounts[index].id)
        accounts[index].usage = accounts[index].usage.map { asRefused($0, under: key) }
      }
      if accountsByProvider[providerID] ?? [] != accounts { accountsByProvider[providerID] = accounts }
      guard let chosen = accounts.first(where: \.isChosen), chosen.state == .ready else { continue }
      usageStale.remove(providerID)
      usageTriedAt[providerID] = Date()
      keep(chosen.usage, of: providerID)
      read.insert(providerID)
    }
    if !read.isEmpty {
      clearPassedWindows()
      watchForResets()
    }
    return read
  }

  func install(_ account: AgentAccount, of agent: AgentId) async {
    guard case let .notInstalled(recipe) = account.state else { return }
    await installer.install(account.id, of: agent, by: recipe) {
      await refreshAccounts(of: agent.rawValue)
      let found = accountsByProvider[agent.rawValue]?.first { $0.id == account.id }
      if case .notInstalled? = found?.state { return false }
      return found != nil
    }
  }

  func choose(account id: AgentAccount.ID, for provider: AgentId) async {
    guard let client = registry.client(for: provider), client.account != id else { return }
    let providerID = client.providerID
    modelsByAccount[accountKey(providerID)] = modelsByProvider[providerID]
    client.choose(account: id)
    if let known = modelsByAccount[accountKey(providerID)] { modelsByProvider[providerID] = known }
    accountsByProvider[providerID] = accountsByProvider[providerID]?.map {
      var account = $0
      account.isChosen = account.id == id
      return account
    }
    usageByProvider[providerID] = accountsByProvider[providerID]?.first(where: \.isChosen)?.usage
    await registry.refresh(provider)
    if case let .available(version?) = registry.installation(for: provider)?.availability {
      seenVersions[providerID] = version
    }
    await loadModels(only: [providerID])
    await refreshAccounts(of: providerID)
  }

  func accountKey(_ providerID: String, account: AgentAccount.ID? = nil) -> String {
    guard let account = account ?? registry.client(forProviderID: providerID)?.account else { return providerID }
    return "\(providerID)/\(account.rawValue)"
  }

  func accountKey(_ providerID: String, session: String) -> String {
    accountKey(providerID, account: registry.client(forProviderID: providerID)?.account(of: session))
  }

  private func asRefused(_ usage: AgentUsage, under key: String) -> AgentUsage {
    guard let refusal = planRefusals[key] else { return usage }
    let applied = refusal.applied(to: usage)
    setPlanRefusal(applied?.refusal, under: key)
    return applied?.usage ?? usage
  }

  private func setPlanRefusal(_ refusal: PlanRefusal?, under key: String) {
    guard planRefusals[key] != refusal else { return }
    planRefusals[key] = refusal
    store.savePlanRefusals(planRefusals)
  }

  func awaitsUsage(providerID: String) -> Bool {
    guard routing.isEnabled(providerID),
          !usageAnswered.contains(providerID), usageByProvider[providerID] == nil,
          let installation = registry.installations.first(where: { $0.provider.rawValue == providerID })
    else { return false }
    return installation.isReady && installation.capabilities.contains(.usageLimits)
  }

  nonisolated static func usageLimits(from client: AgentClient, within deadline: TimeInterval) async -> AgentUsage? {
    let (answers, answer) = AsyncStream.makeStream(of: AgentUsage?.self)
    let read = Task { answer.yield(await client.usageLimits()) }
    let timer = Task {
      try? await Task.sleep(nanoseconds: UInt64(deadline * 1_000_000_000))
      answer.yield(nil)
    }
    var first = answers.makeAsyncIterator()
    let usage = await first.next() ?? nil
    answer.finish()
    read.cancel()
    timer.cancel()
    return usage
  }

  func clearPassedWindows(now: Date = Date()) {
    for (providerID, usage) in usageByProvider {
      let windows = usage.windows.map { window in
        guard let reset = window.resetsAt, reset <= now else { return window }
        var cleared = window
        cleared.usedPercent = 0
        cleared.resetsAt = nil
        return cleared
      }
      if windows != usage.windows { usageByProvider[providerID]?.windows = windows }
    }
  }

  private func watchForResets(now: Date = Date()) {
    resetWatch?.cancel()
    guard let next = usageByProvider.values.flatMap(\.windows).compactMap(\.resetsAt).filter({ $0 > now }).min()
    else { return }
    resetWatch = Task { [weak self] in
      try? await Task.sleep(for: .seconds(max(next.timeIntervalSinceNow, 0) + 1))
      guard !Task.isCancelled, let self else { return }
      self.clearPassedWindows()
      await self.refreshUsage(force: true)
    }
  }

  func refreshAvailability() async {
    await registry.probeAll()
    // Before a turn can start: an adapter drops what its CLI says while nobody listens.
    listenToInstalledAgents()
    hasProbed = true
    await restartOutdatedProcesses()
    await loadModels()
  }

  func shutdown() async {
    for task in eventTasks { task.cancel() }
    eventTasks.removeAll()
    listening.removeAll()
    hasStarted = false
    store.flush()
    for client in registry.clients {
      await client.shutdown()
    }
  }

  func requestStopForAll(timeout: TimeInterval = 3) async {
    let running = store.conversations.filter {
      $0.lastKnownState.blocksSending && $0.remoteSessionID != nil
    }
    guard !running.isEmpty else { return }
    // Before the stops: their cancellations would read as the person refusing,
    // and a question left waiting at a quit is still theirs to answer next time.
    for conversation in running { store.markQuestionsGone(in: conversation.id) }
    let stops = running.compactMap { conversation -> (AgentClient, String)? in
      guard let remote = conversation.remoteSessionID,
            let client = registry.client(forProviderID: conversation.providerID)
      else { return nil }
      return (client, remote)
    }
    let (finished, finish) = AsyncStream.makeStream(of: Void.self)
    let all = Task {
      await withTaskGroup(of: Void.self) { group in
        for (client, remote) in stops {
          group.addTask { try? await client.stop(sessionID: remote) }
        }
      }
      finish.yield()
    }
    let timer = Task {
      try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
      finish.yield()
    }
    var first = finished.makeAsyncIterator()
    _ = await first.next()
    finish.finish()
    all.cancel()
    timer.cancel()
  }

  private func handle(_ envelope: AgentEventEnvelope) async {
    if case .modelsChanged = envelope.event {
      if let providerID = envelope.providerID { readModels(of: providerID) }
      return
    }
    if case let .connection(state) = envelope.event {
      store.apply(envelope)
      if case .connected = state {
        if let providerID = envelope.providerID,
           let client = registry.client(forProviderID: providerID),
           client.modelListLifetime < Self.modelListLifetime {
          readModels(of: providerID)
        }
        // Off the event loop: a re-read per chat held every event behind it.
        Task { [weak self] in await self?.resyncAll() }
      }
      return
    }
    if case let .backgroundWork(sessionID, tasks) = envelope.event {
      if let id = store.conversation(remoteSessionID: sessionID, providerID: envelope.providerID)?.id,
         backgroundWork[id] ?? [] != tasks {
        backgroundWork[id] = tasks.isEmpty ? nil : tasks
      }
      return
    }
    if case let .note(sessionID, note) = envelope.event {
      if let id = store.conversation(remoteSessionID: sessionID, providerID: envelope.providerID)?.id,
         notes[id] != note {
        notes[id] = note
      }
      return
    }
    var envelope = envelope
    if case let .sessionFailed(_, failure) = envelope.event, failure.rateLimit == nil, !failure.isAbort {
      readModelsAfterFailure(of: envelope.providerID)
    }
    if case let .sessionFailed(sessionID, failure) = envelope.event, var hit = failure.rateLimit {
      if hit.usesUpPlan == true, let providerID = envelope.providerID {
        let key = accountKey(providerID, session: sessionID)
        setPlanRefusal(PlanRefusal(at: Date()), under: key)
        if key == accountKey(providerID), let usage = usageByProvider[providerID] {
          usageByProvider[providerID] = asRefused(usage, under: key)
        }
      }
      if hit.resetsAt == nil, let providerID = envelope.providerID,
         let failed = store.conversation(remoteSessionID: sessionID, providerID: providerID) {
        hit.resetsAt = usage(for: failed.id)?.windows
          .filter { $0.severity == .exhausted }.compactMap(\.resetsAt).max()
        var filled = failure
        filled.rateLimit = hit
        envelope = AgentEventEnvelope(
          providerID: providerID, id: envelope.id, sequence: envelope.sequence,
          event: .sessionFailed(sessionID: sessionID, failure: filled))
      }
      Task { await refreshUsage(force: true) }
    }
    store.apply(envelope)
    if case let .interactionAsked(interaction) = envelope.event,
       case .permission = interaction.kind,
       let conversation = store.conversation(
         remoteSessionID: interaction.remoteSessionID, providerID: envelope.providerID),
       conversation.readOnly {
      Task {
        await reply(
          permissionID: interaction.id, in: conversation.id, decision: .reject,
          message: Self.readOnlyRefusal)
      }
    }
    if case let .executionStateChanged(sessionID, state) = envelope.event,
       !state.blocksSending,
       let conversation = store.conversation(
         remoteSessionID: sessionID, providerID: envelope.providerID) {
      if notes[conversation.id] != nil { notes[conversation.id] = nil }
      if state == .idle { nameIfDue(conversation.id) }
      usageStale.insert(conversation.providerID)
      let key = accountKey(conversation.providerID, session: sessionID)
      if state == .idle, planRefusals[key]?.isOver(after: store.transcript(id: conversation.id).messages) == true {
        setPlanRefusal(nil, under: key)
        let providerID = conversation.providerID
        Task { [weak self] in await self?.refreshUsage(force: true, of: providerID) }
      }
      let id = conversation.id
      Task { [weak self] in await self?.refreshContext(conversationID: id) }
    }
  }

  private func nameIfDue(_ id: UUID) {
    guard !store.isReadOnly, !namingChats.contains(id),
          let conversation = store.conversation(id: id),
          !conversation.hasOwnName, !conversation.isAskBoltty,
          let session = conversation.remoteSessionID,
          let client = registry.client(forProviderID: conversation.providerID),
          let material = ChatTitle.namingMaterial(conversation, transcript: store.transcript(id: id))
    else { return }
    namingChats.insert(id)
    Task { [weak self] in
      let answer = await client.chatTitle(sessionID: session, material: material)
      guard let self else { return }
      self.namingChats.remove(id)
      guard let name = ChatNaming.name(from: answer) else { return }
      self.store.giveName(name, to: id)
    }
  }

  func refreshContext(conversationID: UUID) async {
    guard let conversation = store.conversation(id: conversationID),
          let remote = conversation.remoteSessionID,
          registry.capabilities(forProviderID: conversation.providerID).contains(.contextUsage),
          let client = registry.client(forProviderID: conversation.providerID),
          let usage = await client.contextUsage(sessionID: remote),
          store.conversation(id: conversationID)?.remoteSessionID == remote
    else { return }
    contextByConversation[conversationID] = usage
  }

  func steer(text: String, in conversationID: UUID) async -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
          !store.isReadOnly,
          canSteer(conversationID),
          let conversation = store.conversation(id: conversationID),
          let remote = conversation.remoteSessionID,
          let client = registry.client(forProviderID: conversation.providerID)
    else { return false }
    let messageID = Self.makeMessageID()
    store.appendUserMessage(id: messageID, text: trimmed, attachments: [], to: conversationID)
    do {
      try await client.steer(messageID: messageID, text: trimmed, to: remote)
      return true
    } catch {
      store.apply(AgentEventEnvelope(
        providerID: conversation.providerID,
        event: .messageRemoved(sessionID: remote, messageID: messageID)))
      return false
    }
  }

  func canSteer(_ conversationID: UUID) -> Bool {
    guard let conversation = store.conversation(id: conversationID),
          conversation.lastKnownState == .working,
          conversation.remoteSessionID != nil
    else { return false }
    return registry.capabilities(forProviderID: conversation.providerID).contains(.steering)
  }

  func compact(conversationID: UUID) async {
    guard let conversation = store.conversation(id: conversationID),
          !conversation.lastKnownState.blocksSending,
          let remote = conversation.remoteSessionID,
          registry.capabilities(forProviderID: conversation.providerID).contains(.compaction),
          let client = registry.client(forProviderID: conversation.providerID)
    else { return }
    do {
      try await client.compact(sessionID: remote)
    } catch {
      notices[conversationID] = EngineNotice(
        text: String(localized: "\(agentName(for: conversationID)) couldn't compact this chat: \(error.localizedDescription)"),
        isBlocking: false
      )
    }
  }

  private func resyncAll() async {
    for conversation in store.conversations {
      guard let remote = conversation.remoteSessionID, attached.contains(remote) else { continue }
      await refresh(conversationID: conversation.id)
    }
  }

  @discardableResult
  func refresh(conversationID: UUID) async -> Bool {
    guard let conversation = store.conversation(id: conversationID),
          let remote = conversation.remoteSessionID,
          let client = registry.client(forProviderID: conversation.providerID)
    else { return false }
    do {
      let snapshot = try await client.loadSession(id: remote)
      attached.insert(remote)
      var interactions = snapshot.openInteractions
      for index in interactions.indices {
        interactions[index] = PendingInteraction(
          id: interactions[index].id,
          conversationID: conversationID,
          remoteSessionID: remote,
          kind: interactions[index].kind,
          askedAt: interactions[index].askedAt
        )
      }
      if snapshot.state != .working {
        store.markQuestionsGone(in: conversationID, except: Set(interactions.map(\.id)))
      }
      // An adapter answering from what is live, before the CLI has written its
      // record, has no messages: that is not a chat emptied.
      let known = store.transcript(id: conversationID).messages
      store.replaceMessages(
        snapshot.messages.isEmpty ? known : snapshot.messages,
        in: conversationID,
        openInteractions: interactions
      )
      store.setExecutionState(snapshot.state, for: conversationID)
      if let model = snapshot.info.model, conversation.model == nil {
        store.setModel(model, effort: conversation.reasoningEffort, for: conversationID)
      }
      notices[conversationID] = nil
      return true
    } catch AgentClientError.sessionNotFound where !attached.contains(remote) {
      log.debug("session \(remote, privacy: .public) is not one this adapter can re-read")
      return false
    } catch AgentClientError.sessionNotFound {
      attached.remove(remote)
      store.apply(
        AgentEventEnvelope(
          providerID: conversation.providerID,
          event: .sessionDeleted(sessionID: remote)
        )
      )
      notices[conversationID] = EngineNotice(
        text: String(localized: "This chat is no longer on \(agentName(for: conversationID)). Its history is kept, but sending will start a new session."),
        isBlocking: false
      )
      return true
    } catch {
      log.debug("refresh failed: \(String(describing: error), privacy: .public)")
      return false
    }
  }

  @discardableResult
  func send(
    text: String,
    attachments: [ConversationAttachment] = [],
    in conversationID: UUID
  ) async -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty || !attachments.isEmpty else { return false }
    guard let conversation = store.conversation(id: conversationID) else { return false }
    guard !store.isReadOnly else {
      notices[conversationID] = EngineNotice(text: Self.secondCopyRefusal, isBlocking: true)
      return false
    }
    guard !conversation.lastKnownState.blocksSending else { return false }
    guard !sending.contains(conversationID) else { return false }
    sending.insert(conversationID)
    defer { sending.remove(conversationID) }

    if processesToRestart.remove(conversationID) != nil, let remote = conversation.remoteSessionID {
      settingsInForce[remote] = nil
      await registry.client(forProviderID: conversation.providerID)?.release(sessionID: remote)
    }
    notices[conversationID] = nil
    let delivered = await deliver(
      text: trimmed,
      attachments: attachments,
      in: conversationID,
      mayStartNewSession: true
    )
    if delivered {
      store.letGoOfQuestions(in: conversationID)
      store.setCarriesHistory(false, for: conversationID)
    }
    return delivered
  }

  func handOver(
    conversationID: UUID, to providerID: String, model: ModelSelection?, effort: String?,
    permissionMode: String?
  ) {
    guard let conversation = store.conversation(id: conversationID) else { return }
    letGoOfSession(of: conversation)
    store.moveToProvider(
      providerID, model: model, effort: effort, permissionMode: permissionMode, for: conversationID)
  }

  private func forgetSession(_ remote: String?, of id: UUID, chatStays: Bool = false) {
    if let remote {
      attached.remove(remote)
      settingsInForce[remote] = nil
    }
    if backgroundWork[id] != nil { backgroundWork[id] = nil }
    if notes[id] != nil { notes[id] = nil }
    guard !chatStays else { return }
    if notices[id] != nil { notices[id] = nil }
    if contextByConversation[id] != nil { contextByConversation[id] = nil }
    processesToRestart.remove(id)
  }

  @discardableResult
  private func letGoOfSession(
    of conversation: Conversation, stopping: Bool = false, chatStays: Bool = false
  ) -> Task<Void, Never>? {
    forgetSession(conversation.remoteSessionID, of: conversation.id, chatStays: chatStays)
    guard let remote = conversation.remoteSessionID,
          let client = registry.client(forProviderID: conversation.providerID)
    else { return nil }
    return Task {
      if stopping { try? await client.stop(sessionID: remote) }
      await client.release(sessionID: remote)
    }
  }

  func canSwitchAgent(_ conversationID: UUID, to providerID: String) -> Bool {
    guard let conversation = store.conversation(id: conversationID),
          !conversation.isAskBoltty, !store.isReadOnly, !conversation.lastKnownState.blocksSending,
          providerID != conversation.providerID
    else { return false }
    return registry.client(forProviderID: providerID) != nil
  }

  func switchAgent(
    _ conversationID: UUID, to providerID: String, model: ModelSelection?, effort: String?,
    permissionMode: String?
  ) -> ConversationMessage? {
    guard canSwitchAgent(conversationID, to: providerID),
          let conversation = store.conversation(id: conversationID)
    else { return nil }
    var messages = store.transcript(id: conversationID).messages
    var dropped: Set<String> = []
    while let last = messages.last, last.role == .agent, last.parts.isEmpty {
      dropped.insert(last.id)
      messages.removeLast()
    }
    var request: ConversationMessage?
    if let last = messages.last, last.role == .user, last.carriedFrom == nil {
      request = last
      dropped.insert(last.id)
    } else if Self.cutOff(messages, state: conversation.lastKnownState) || !dropped.isEmpty {
      request = messages.last { $0.role == .user }
    }
    letGoOfSession(of: conversation)
    store.switchProvider(
      providerID, model: model, effort: effort, permissionMode: permissionMode,
      dropping: dropped, for: conversationID)
    return request
  }

  func keepAskBolttyChat(id: UUID) {
    guard let conversation = store.conversation(id: id), conversation.isAskBoltty else { return }
    store.keepAskBolttyChat(id: id)
    if conversation.readOnly { processesToRestart.insert(id) }
  }

  private func deliver(
    text trimmed: String,
    attachments: [ConversationAttachment],
    in conversationID: UUID,
    mayStartNewSession: Bool
  ) async -> Bool {
    guard let conversation = store.conversation(id: conversationID) else { return false }
    guard !Self.folderIsGone(conversation.workingDirectory) else {
      notices[conversationID] = EngineNotice(
        text: String(localized: "\(Self.abbreviated(conversation.workingDirectory)) isn't on this Mac any more."),
        isBlocking: false,
        folderIsGone: true
      )
      return false
    }
    let messageID = Self.makeMessageID()

    let client: AgentClient
    let remote: String
    do {
      client = try requireClient(for: conversationID)
      remote = try await ensureRemoteSession(for: conversationID)
    } catch {
      notices[conversationID] = EngineNotice(
        text: reason(error, for: conversationID),
        isBlocking: true
      )
      return false
    }

    store.appendUserMessage(
      id: messageID,
      text: trimmed,
      attachments: attachments,
      to: conversationID
    )
    store.setExecutionState(.working, for: conversationID)

    let outgoing = attachments.compactMap { attachment -> OutgoingAttachment? in
      guard let url = attachment.url else { return nil }
      return OutgoingAttachment(
        url: url,
        displayName: attachment.displayName,
        mimeType: attachment.mimeType
      )
    }

    do {
      if let wanted = store.conversation(id: conversationID).map(sessionOptions(for:)),
         settingsInForce[remote] != wanted {
        try await client.prepareSession(remote, options: wanted)
        settingsInForce[remote] = wanted
      }
      try await client.send(
        messageID: messageID,
        text: await request(trimmed, in: conversationID, carryingInto: remote, of: client),
        attachments: outgoing,
        to: remote
      )
      if conversation.title == Self.untitled || conversation.title.isEmpty {
        store.rename(id: conversationID, to: Self.title(from: trimmed))
      }
      return true
    } catch AgentClientError.indeterminate {
      return await resolveIndeterminateSend(
        messageID: messageID,
        text: trimmed,
        attachments: attachments,
        remote: remote,
        client: client,
        conversationID: conversationID
      )
    } catch AgentClientError.sessionNotFound where mayStartNewSession {
      store.revertUserMessage(
        id: messageID,
        restoringDraft: trimmed,
        attachments: attachments,
        in: conversationID
      )
      store.apply(
        AgentEventEnvelope(
          providerID: conversation.providerID,
          event: .sessionDeleted(sessionID: remote)
        )
      )
      forgetSession(remote, of: conversationID)
      let sent = await deliver(
        text: trimmed,
        attachments: attachments,
        in: conversationID,
        mayStartNewSession: false
      )
      if sent {
        notices[conversationID] = EngineNotice(
          text: String(localized: "\(agentName(for: conversationID)) had no record of this chat, so Boltty started a new session and gave it the history above."),
          isBlocking: false
        )
      }
      return sent
    } catch {
      store.revertUserMessage(
        id: messageID,
        restoringDraft: trimmed,
        attachments: attachments,
        in: conversationID
      )
      store.setExecutionState(.idle, for: conversationID)
      notices[conversationID] = EngineNotice(
        text: (error as? LocalizedError)?.errorDescription ?? String(localized: "That message wasn't sent."),
        isBlocking: false
      )
      return false
    }
  }

  private func request(
    _ words: String, in conversationID: UUID, carryingInto remote: String, of client: AgentClient
  ) async -> String {
    guard let conversation = store.conversation(id: conversationID), conversation.carriesHistory else { return words }
    let known = store.transcript(id: conversationID).messages.filter { $0.carriedFrom != nil }
    let carried = conversation.groupID == nil ? known : GroupProtocol.shown(known)
    let turns = CarriedHistory.turns(
      of: carried, asksAgain: CarriedHistory.asksAgain(words, carrying: carried))
    if (try? await client.carry(turns, into: remote)) == true {
      store.setCarriesHistory(false, for: conversationID)
      return words
    }
    return CarriedHistory.request(words, carrying: carried)
  }

  static func folderIsGone(_ path: String) -> Bool {
    var isDirectory: ObjCBool = false
    return !FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
      || !isDirectory.boolValue
  }

  private static func abbreviated(_ path: String) -> String {
    (path as NSString).abbreviatingWithTildeInPath
  }

  private func agentName(for conversationID: UUID) -> String {
    provider(for: conversationID)?.displayName ?? String(localized: "that agent")
  }

  private func reason(_ error: Error, for conversationID: UUID) -> String {
    let name = agentName(for: conversationID)
    if case AgentClientError.notInstalled = error {
      return String(localized: "\(name) isn't installed.")
    }
    guard let described = (error as? LocalizedError)?.errorDescription else {
      return String(localized: "\(name) couldn't be started.")
    }
    return "\(name): \(described)"
  }

  private func resolveIndeterminateSend(
    messageID: String,
    text: String,
    attachments: [ConversationAttachment],
    remote: String,
    client: AgentClient,
    conversationID: UUID
  ) async -> Bool {
    do {
      if try await client.messageExists(id: messageID, in: remote) {
        return true
      }
      store.revertUserMessage(
        id: messageID,
        restoringDraft: text,
        attachments: attachments,
        in: conversationID
      )
      store.setExecutionState(.idle, for: conversationID)
      notices[conversationID] = EngineNotice(
        text: String(localized: "That message didn't reach \(agentName(for: conversationID)). It's back in the composer — send it again when you're ready."),
        isBlocking: false
      )
      return false
    } catch {
      // It may be running: idle would invite a second send into a live turn.
      if await !refresh(conversationID: conversationID) {
        store.setExecutionState(.idle, for: conversationID)
      }
      notices[conversationID] = EngineNotice(
        text: String(localized: "Boltty couldn't confirm whether that message was sent. Check the chat before sending it again."),
        isBlocking: false
      )
      return true
    }
  }

  func ensureRemoteSession(for conversationID: UUID) async throws -> String {
    guard let conversation = store.conversation(id: conversationID) else {
      throw AgentClientError.sessionNotFound
    }
    if let remote = conversation.remoteSessionID { return remote }
    guard !store.isReadOnly else { throw AgentClientError.serverStartFailed(Self.secondCopyRefusal) }
    if let pending = creatingSessions[conversationID] { return try await pending.value }
    let task = Task { try await self.createRemoteSession(for: conversationID) }
    creatingSessions[conversationID] = task
    defer { creatingSessions[conversationID] = nil }
    return try await task.value
  }

  private func createRemoteSession(for conversationID: UUID) async throws -> String {
    guard let conversation = store.conversation(id: conversationID) else {
      throw AgentClientError.sessionNotFound
    }
    if let remote = conversation.remoteSessionID { return remote }
    let client = try requireClient(for: conversationID)

    let sessionID = client.makeSessionID()
    var options = sessionOptions(for: conversation)
    options.forkFrom = conversation.forkedFrom
    let info = try await client.createSession(id: sessionID, options: options)
    // A chat forgotten while its session started (Ask Boltty let go before the
    // warm-up finished) must not keep the process it just got.
    guard store.conversation(id: conversationID) != nil else {
      await client.release(sessionID: info.id)
      throw AgentClientError.sessionNotFound
    }
    store.attachRemoteSession(info.id, to: conversationID, model: info.model)
    store.setForkedFrom(nil, for: conversationID)
    options.forkFrom = nil
    attached.insert(info.id)
    settingsInForce[info.id] = options
    return info.id
  }

  private func sessionOptions(for conversation: Conversation) -> AgentSessionOptions {
    return AgentSessionOptions(
      directory: conversation.workingDirectory,
      model: conversation.model,
      effort: conversation.reasoningEffort,
      permissionMode: conversation.readOnly
        ? nil
        : PermissionMode.resolved(conversation.permissionMode, for: AgentId(rawValue: conversation.providerID))?.id,
      readOnly: conversation.readOnly,
      planMode: conversation.planMode && !conversation.readOnly
    )
  }

  func canStopBackgroundWork(_ conversationID: UUID) -> Bool {
    guard let conversation = store.conversation(id: conversationID), !store.isReadOnly,
          conversation.remoteSessionID != nil, backgroundWork[conversationID]?.isEmpty == false
    else { return false }
    return registry.capabilities(forProviderID: conversation.providerID).contains(.backgroundStop)
  }

  func stopBackgroundWork(_ conversationID: UUID, tasks chosen: [String]) async -> Bool {
    guard canStopBackgroundWork(conversationID),
          let conversation = store.conversation(id: conversationID),
          let session = conversation.remoteSessionID,
          let client = registry.client(forProviderID: conversation.providerID),
          case let tasks = (backgroundWork[conversationID] ?? []).filter({ chosen.contains($0.id) }),
          !tasks.isEmpty
    else { return false }
    do {
      try await client.stopBackgroundWork(tasks.map(\.id), sessionID: session)
      return true
    } catch {
      return false
    }
  }

  func canUndoChanges(_ conversationID: UUID) -> Bool {
    guard let conversation = store.conversation(id: conversationID),
          !conversation.isAskBoltty, !store.isReadOnly, conversation.remoteSessionID != nil,
          !conversation.lastKnownState.blocksSending
    else { return false }
    return registry.capabilities(forProviderID: conversation.providerID).contains(.fileUndo)
  }

  private func questionIndex(of questionID: String, in conversationID: UUID) -> Int? {
    store.transcript(id: conversationID).messages
      .filter { $0.role == .user && $0.carriedFrom == nil }
      .firstIndex { $0.id == questionID }
  }


  func previewUndo(_ conversationID: UUID, from questionID: String) async -> Result<FileUndo, Error> {
    guard canUndoChanges(conversationID),
          let conversation = store.conversation(id: conversationID),
          let remote = conversation.remoteSessionID, let client = client(for: conversationID),
          let index = questionIndex(of: questionID, in: conversationID)
    else { return .failure(AgentClientError.sessionNotFound) }
    do {
      return .success(try await client.previewUndo(
        sessionID: remote, question: index, directory: conversation.workingDirectory))
    } catch {
      return .failure(error)
    }
  }

  func undoChanges(_ conversationID: UUID, from questionID: String) async -> String? {
    guard canUndoChanges(conversationID),
          let conversation = store.conversation(id: conversationID),
          let remote = conversation.remoteSessionID, let client = client(for: conversationID),
          let index = questionIndex(of: questionID, in: conversationID)
    else { return nil }
    let words = store.transcript(id: conversationID).messages
      .first { $0.id == questionID }?.plainText ?? ""
    do {
      let done = try await client.undo(
        sessionID: remote, question: index, directory: conversation.workingDirectory)
      if done.cutsHistory {
        await refresh(conversationID: conversationID)
        notices[conversationID] = nil
        return words
      }
      notices[conversationID] = EngineNotice(
        text: String(localized: "Files are back as they were before “\(Self.title(from: words))”."), isBlocking: false)
    } catch {
      notices[conversationID] = EngineNotice(
        text: String(localized: "\(agentName(for: conversationID)) couldn't undo its changes."), isBlocking: false)
    }
    return nil
  }

  func canFork(_ conversationID: UUID) -> Bool {
    guard let conversation = store.conversation(id: conversationID),
          !conversation.isAskBoltty, !store.isReadOnly,
          conversation.remoteSessionID != nil || conversation.forkedFrom != nil
    else { return false }
    return !registry.capabilities(forProviderID: conversation.providerID).isDisjoint(with: [.forking, .forkingAtEnd])
  }

  func fork(_ conversationID: UUID, after messageID: String?) -> UUID? {
    guard canFork(conversationID), let source = store.conversation(id: conversationID) else { return nil }
    let transcript = store.transcript(id: conversationID).messages
    if let messageID, transcript.first(where: { $0.id == messageID })?.carriedFrom != nil {
      return carry(conversationID, after: messageID)
    }
    let forksAnywhere = registry.capabilities(forProviderID: source.providerID).contains(.forking)
    if !forksAnywhere, let messageID, transcript.last(where: { $0.role == .agent })?.id != messageID {
      return carry(conversationID, after: messageID)
    }
    let point = source.remoteSessionID.map { ForkPoint(sessionID: $0, messageID: messageID) }
      ?? source.forkedFrom.map { ForkPoint(sessionID: $0.sessionID, messageID: messageID ?? $0.messageID) }
    guard let point else { return nil }
    let messages = Self.messages(store.transcript(id: conversationID).messages, throughTurnOf: messageID)
      .map { message in
        var settled = message
        settled.parts = Self.settled(message.parts)
        return settled
      }
    let copy = store.createConversation(
      title: source.title,
      workingDirectory: source.workingDirectory,
      providerID: source.providerID,
      model: source.model,
      reasoningEffort: source.reasoningEffort,
      permissionMode: source.permissionMode
    )
    if source.groupID != nil { store.setGroup(copy.id, for: copy.id) }
    store.setForkedFrom(point, for: copy.id)
    store.setCarriesHistory(source.carriesHistory, for: copy.id)
    store.recordSentFiles(source.sentFiles, for: copy.id)
    store.replaceMessages(messages, in: copy.id, openInteractions: [])
    if !forksAnywhere {
      Task { _ = try? await self.ensureRemoteSession(for: copy.id) }
    }
    return copy.id
  }

  func canBranch(_ conversationID: UUID) -> Bool {
    guard let conversation = store.conversation(id: conversationID),
          !conversation.isAskBoltty, !store.isReadOnly
    else { return false }
    return canFork(conversationID) || canCarry(conversationID)
  }

  func branch(_ conversationID: UUID, before questionID: String) -> UUID? {
    guard canBranch(conversationID), let source = store.conversation(id: conversationID) else { return nil }
    let messages = store.transcript(id: conversationID).messages
    guard let index = messages.firstIndex(where: { $0.id == questionID }), messages[index].role == .user
    else { return nil }
    if let answer = messages[..<index].last(where: { $0.role == .agent }) {
      return canFork(conversationID) ? fork(conversationID, after: answer.id) : carry(conversationID, after: answer.id)
    }
    return store.createConversation(
      workingDirectory: source.workingDirectory,
      providerID: source.providerID,
      model: source.model,
      reasoningEffort: source.reasoningEffort,
      permissionMode: source.permissionMode
    ).id
  }

  func canCarry(_ conversationID: UUID) -> Bool {
    guard let conversation = store.conversation(id: conversationID),
          !conversation.isAskBoltty, !store.isReadOnly
    else { return false }
    return store.transcript(id: conversationID).messages.contains { !$0.parts.isEmpty }
  }

  func carry(_ conversationID: UUID, after messageID: String?) -> UUID? {
    guard let source = store.conversation(id: conversationID) else { return nil }
    return fork(
      conversationID, after: messageID, into: source.providerID, model: source.model,
      effort: source.reasoningEffort, permissionMode: source.permissionMode)?.id
  }

  func fork(
    _ conversationID: UUID, after messageID: String?, into providerID: String,
    model: ModelSelection?, effort: String?, permissionMode: String?
  ) -> (id: UUID, request: ConversationMessage?)? {
    guard canCarry(conversationID), registry.client(forProviderID: providerID) != nil,
          let source = store.conversation(id: conversationID)
    else { return nil }
    let all = store.transcript(id: conversationID).messages
    let through = Self.messages(all, throughTurnOf: messageID)
    let shown = source.groupID == nil ? through : GroupProtocol.shown(through)
    var messages = shown.compactMap { Self.carried($0, from: source) }
    let state = through.count == all.count ? source.lastKnownState : .idle
    let request = messages.last?.role == .user
      ? messages.removeLast()
      : Self.cutOff(through, state: state) ? messages.last { $0.role == .user } : nil
    guard !messages.isEmpty || request != nil else { return nil }
    let copy = store.createConversation(
      title: source.title,
      workingDirectory: source.workingDirectory,
      providerID: providerID,
      model: model,
      reasoningEffort: effort,
      permissionMode: permissionMode
    )
    store.recordSentFiles(source.sentFiles, for: copy.id)
    if !messages.isEmpty {
      store.replaceMessages(messages, in: copy.id, openInteractions: [])
      store.setCarriesHistory(true, for: copy.id)
    }
    return (copy.id, request)
  }

  static func cutOff(_ messages: [ConversationMessage], state: ConversationExecutionState) -> Bool {
    guard let last = messages.last, last.role == .agent else { return false }
    if let failure = last.failure { return !failure.isAbort }
    return state == .failed || state == .rateLimited
  }

  private static func settled(_ parts: [ConversationPart]) -> [ConversationPart] {
    parts.map { part in
      guard case var .activity(activity) = part, activity.state == .running || activity.state == .pending
      else { return part }
      activity.state = .interrupted
      return .activity(activity)
    }
  }

  private static func carried(_ message: ConversationMessage, from source: Conversation) -> ConversationMessage? {
    let parts = settled(message.parts)
    guard !parts.isEmpty else { return nil }
    let isCarried = message.carriedFrom != nil
    var carried = ConversationMessage(
      id: isCarried ? message.id : "\(source.id.uuidString)/\(message.id)",
      role: message.role,
      createdAt: message.createdAt,
      completedAt: message.completedAt ?? message.createdAt,
      parts: parts
    )
    carried.carriedFrom = message.carriedFrom ?? source.providerID
    return carried
  }

  static func messages(
    _ messages: [ConversationMessage], throughTurnOf messageID: String?
  ) -> [ConversationMessage] {
    guard let messageID, let index = messages.firstIndex(where: { $0.id == messageID }) else {
      return messages
    }
    let next = messages[(index + 1)...].firstIndex { $0.role == .user } ?? messages.endIndex
    return Array(messages[..<next])
  }

  func stop(conversationID: UUID) async {
    onStopRequested?(conversationID)
    guard let remote = store.conversation(id: conversationID)?.remoteSessionID,
          let client = client(for: conversationID)
    else { return }
    do {
      try await client.stop(sessionID: remote)
      store.letGoOfQuestions(in: conversationID, includingOpen: true)
      await refresh(conversationID: conversationID)
    } catch {
      notices[conversationID] = EngineNotice(
        text: String(localized: "Boltty couldn't reach \(agentName(for: conversationID)) to stop that."),
        isBlocking: false
      )
    }
  }

  func moveToFolder(_ path: String, conversationID: UUID) {
    guard store.setWorkingDirectory(path, for: conversationID, movingSession: true) else { return }
    if notices[conversationID]?.folderIsGone == true { notices[conversationID] = nil }
  }

  func forgetConversation(id: UUID) {
    guard let conversation = store.conversation(id: id) else { return }
    store.deleteConversation(id: id)
    letGoOfSession(of: conversation, stopping: conversation.lastKnownState.blocksSending)
  }

  @discardableResult
  func deleteAllConversations() -> Int {
    let conversations = store.conversations
    let cleared = store.deleteAllConversations()
    for conversation in conversations {
      letGoOfSession(of: conversation, stopping: conversation.lastKnownState.blocksSending)
    }
    return cleared
  }

  func releaseSession(of id: UUID) {
    guard let conversation = store.conversation(id: id),
          !conversation.lastKnownState.blocksSending,
          let remote = conversation.remoteSessionID, attached.contains(remote)
    else { return }
    letGoOfSession(of: conversation, chatStays: true)
  }

  func deleteConversation(id: UUID) async {
    for helper in store.helpers(of: id) {
      letGoOfSession(of: helper, stopping: helper.lastKnownState.blocksSending)
    }
    if let conversation = store.conversation(id: id) {
      await letGoOfSession(of: conversation, stopping: conversation.lastKnownState.blocksSending)?.value
      forgetSession(conversation.remoteSessionID, of: id)
    }
    store.trashConversation(id: id)
  }

  @discardableResult
  func answer(
    interactionID: String,
    in conversationID: UUID,
    answers: [[String]]
  ) async -> Bool {
    guard let remote = store.conversation(id: conversationID)?.remoteSessionID,
          let client = client(for: conversationID),
          store.beginSubmitting(interactionID: interactionID, in: conversationID)
    else { return false }
    do {
      try await client.answerQuestion(
        requestID: interactionID,
        sessionID: remote,
        answers: answers
      )
      store.resolveInteraction(id: interactionID, in: conversationID, with: .answered(answers))
      notices[conversationID] = nil
      return true
    } catch AgentClientError.requestGone {
      await putAway(interactionID: interactionID, in: conversationID)
      return false
    } catch {
      store.cancelSubmitting(interactionID: interactionID, in: conversationID)
      notices[conversationID] = EngineNotice(
        text: String(localized: "That answer wasn't delivered. Try again."),
        isBlocking: false
      )
      return false
    }
  }

  func rejectQuestion(interactionID: String, in conversationID: UUID) async {
    guard let remote = store.conversation(id: conversationID)?.remoteSessionID,
          let client = client(for: conversationID),
          store.beginSubmitting(interactionID: interactionID, in: conversationID)
    else { return }
    do {
      try await client.rejectQuestion(requestID: interactionID, sessionID: remote)
      store.resolveInteraction(id: interactionID, in: conversationID, with: .rejected)
    } catch AgentClientError.requestGone {
      store.resolveInteraction(id: interactionID, in: conversationID, with: .rejected)
      await putAway(interactionID: interactionID, in: conversationID)
    } catch {
      store.cancelSubmitting(interactionID: interactionID, in: conversationID)
    }
  }

  @discardableResult
  func reply(
    permissionID: String,
    in conversationID: UUID,
    decision: PermissionDecision,
    message: String? = nil
  ) async -> Bool {
    guard let remote = store.conversation(id: conversationID)?.remoteSessionID,
          let client = client(for: conversationID),
          store.beginSubmitting(interactionID: permissionID, in: conversationID)
    else { return false }
    do {
      try await client.answerPermission(
        requestID: permissionID,
        sessionID: remote,
        decision: decision,
        message: registry.capabilities(forProviderID: client.provider.rawValue)
          .contains(.permissionMessage) ? message : nil
      )
      store.resolveInteraction(
        id: permissionID,
        in: conversationID,
        with: .permission(decision)
      )
      notices[conversationID] = nil
      return true
    } catch AgentClientError.requestGone {
      await putAway(interactionID: permissionID, in: conversationID)
      return false
    } catch {
      store.cancelSubmitting(interactionID: permissionID, in: conversationID)
      notices[conversationID] = EngineNotice(
        text: String(localized: "That reply wasn't delivered. Try again."),
        isBlocking: false
      )
      return false
    }
  }

  @discardableResult
  func reply(
    planID: String,
    in conversationID: UUID,
    answer: PlanAnswer,
    feedback: String? = nil
  ) async -> Bool {
    guard let remote = store.conversation(id: conversationID)?.remoteSessionID,
          let client = client(for: conversationID),
          store.beginSubmitting(interactionID: planID, in: conversationID)
    else { return false }
    let words = answer.takesWords ? feedback?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" : ""
    let plan = store.transcript(id: conversationID).interactions
      .first { $0.id == planID }
      .flatMap { interaction -> PlanPrompt? in
        if case let .plan(plan) = interaction.kind { return plan }
        return nil
      }
    do {
      if let mode = answer.mode {
        store.setPermissionMode(mode, for: conversationID)
        try? await client.setPermissionMode(mode, sessionID: remote)
      }
      if plan?.isAnsweredByMessage != true {
        try await client.answerPlan(
          requestID: planID,
          sessionID: remote,
          decision: answer.decision,
          feedback: words.isEmpty ? nil : words
        )
      }
      store.resolveInteraction(id: planID, in: conversationID, with: .plan(answer.decision))
      notices[conversationID] = nil
      if answer.decision == .approved { store.setPlanMode(false, for: conversationID) }
      if plan?.isAnsweredByMessage == true {
        if let message = answer.message {
          await send(text: message, in: conversationID)
        } else if !words.isEmpty {
          await send(text: words, in: conversationID)
        }
      }
      return true
    } catch AgentClientError.requestGone {
      await putAway(interactionID: planID, in: conversationID)
      return false
    } catch {
      store.cancelSubmitting(interactionID: planID, in: conversationID)
      notices[conversationID] = EngineNotice(
        text: String(localized: "That reply wasn't delivered. Try again."),
        isBlocking: false
      )
      return false
    }
  }

  private func putAway(interactionID: String, in conversationID: UUID) async {
    store.expireInteraction(id: interactionID, in: conversationID)
    notices[conversationID] = nil
    await refresh(conversationID: conversationID)
    if store.transcript(id: conversationID).openInteraction == nil,
       store.conversation(id: conversationID)?.lastKnownState == .waiting {
      store.setExecutionState(.idle, for: conversationID)
    }
  }

  nonisolated static let untitled = "New conversation"
  static let secondCopyRefusal =
    String(localized: "Another Boltty is already running and holds your chats. Send from that one.")

  static let readOnlyRefusal =
    "This chat is read-only: answer from what you can see, without changing files or running commands."

  static func makeMessageID() -> String { "msg_" + randomSuffix() }

  private static func randomSuffix() -> String {
    let alphabet = "abcdefghijklmnopqrstuvwxyz0123456789"
    return String((0..<24).map { _ in alphabet.randomElement()! })
  }

  static func title(from prompt: String) -> String {
    let cleaned = ChatTitle.clean(prompt)
    guard !cleaned.isEmpty else { return untitled }
    let words = cleaned.split(separator: " ")
    var title = ""
    for word in words {
      if title.count + word.count + 1 > 40 { break }
      title += title.isEmpty ? String(word) : " " + word
    }
    if title.isEmpty { title = String(cleaned.prefix(40)) }
    return title.count < cleaned.count ? title + "…" : title
  }
}

struct EngineNotice: Equatable, Sendable {
  var text: String
  var isBlocking: Bool
  var folderIsGone = false
}

private final class ConversationSessionLookup: @unchecked Sendable {
  private struct Key: Hashable {
    let providerID: String
    let remoteID: String
  }
  private let lock = NSLock()
  private var conversations: [Key: UUID] = [:]

  func replace(with rows: [Conversation]) {
    var snapshot: [Key: UUID] = [:]
    for row in rows {
      guard let remoteID = row.remoteSessionID else { continue }
      let key = Key(providerID: row.providerID, remoteID: remoteID)
      if snapshot[key] == nil { snapshot[key] = row.id }
    }
    lock.withLock { conversations = snapshot }
  }

  func conversationID(remoteID: String, providerID: String) -> UUID? {
    lock.withLock { conversations[Key(providerID: providerID, remoteID: remoteID)] }
  }
}
