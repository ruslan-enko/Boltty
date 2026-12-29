import Foundation

@MainActor
final class NewChatRouting {
  var isEnabled: (String) -> Bool = { _ in true }
  var preferred: () -> String? = { nil }
  var isAutomatic: () -> Bool = { false }

  private unowned let engine: ConversationEngine
  private var spentUntil: [String: Date] = [:]
  static let spentWithoutReset: TimeInterval = 15 * 60

  init(engine: ConversationEngine) {
    self.engine = engine
  }

  func follow(_ appModel: AppModel) {
    isEnabled = { [weak appModel] in appModel?.settings.isProviderEnabled($0) ?? true }
    preferred = { [weak appModel] in appModel?.settings.agentPreset?.rawValue }
    isAutomatic = { [weak appModel] in appModel?.settings.routesAutomatically ?? true }
  }

  var ready: [String] {
    let ready = Set(engine.registry.ready.map(\.provider.rawValue)).filter(isEnabled)
    return AgentHistory.tabOrder.map(\.rawValue).filter(ready.contains)
  }

  var readyForPictures: [String] { ready.filter(takesPictures) }

  private func takesPictures(_ providerID: String) -> Bool {
    AskBolttyConfiguration.canAnswer(engine.registry.capabilities(forProviderID: providerID))
  }

  func next(forPictures: Bool = false) -> String? {
    if isAutomatic() { return order(forPictures: forPictures).first }
    let ready = engine.registry.ready.map(\.provider.rawValue).filter(isEnabled)
    if let preferred = preferred(), ready.contains(preferred) { return preferred }
    return ready.first
  }

  func nextWithPlanLeft(
    among agents: [String]? = nil, forPictures: Bool = false, excluding tried: Set<String> = [],
    now: Date = Date()
  ) -> String? {
    order(among: agents, forPictures: forPictures, now: now)
      .first { !tried.contains($0) && !isSpent($0, now: now) }
  }

  func order(
    among agents: [String]? = nil, forPictures: Bool = false, now: Date = Date()
  ) -> [String] {
    var candidates = agents ?? ready
    if forPictures {
      let seeing = candidates.filter(takesPictures)
      if !seeing.isEmpty { candidates = seeing }
    }
    return AgentRouting.ranked(
      candidates: candidates,
      usage: engine.usageByProvider,
      spentUntil: Dictionary(uniqueKeysWithValues: Set(candidates).compactMap { id in heldBack(id).map { (id, $0) } }),
      sticky: engine.store.orderedConversations.first { !$0.isAskBoltty && $0.check == nil }?.providerID,
      preferred: preferred(),
      now: now)
  }

  func markSpent(_ providerID: String, in chat: UUID? = nil, until reset: Date?, now: Date = Date()) {
    engine.objectWillChange.send()
    let session = chat.flatMap { engine.store.conversation(id: $0) }
      .flatMap { $0.providerID == providerID ? $0.remoteSessionID : nil }
    let key = session.map { engine.accountKey(providerID, session: $0) } ?? engine.accountKey(providerID)
    spentUntil[key] = reset.flatMap { $0 > now ? $0 : nil }
      ?? now.addingTimeInterval(Self.spentWithoutReset)
  }

  private func heldBack(_ providerID: String) -> Date? { spentUntil[engine.accountKey(providerID)] }

  func isSpent(_ providerID: String, now: Date = Date()) -> Bool {
    AgentRouting.standing(
      of: providerID, usage: engine.usageByProvider[providerID],
      spentUntil: heldBack(providerID), now: now
    ).isSpent
  }

  func comesBack(_ providerID: String?, now: Date = Date()) -> Date? {
    (providerID.map { [$0] } ?? ready).compactMap {
      AgentRouting.standing(
        of: $0, usage: engine.usageByProvider[$0], spentUntil: heldBack($0), now: now
      ).comesBack
    }.min()
  }

  var fallback: AgentRoutingFallback? {
    guard !isAutomatic(), let preferredID = preferred(),
          let preferred = AgentId(rawValue: preferredID),
          isEnabled(preferredID),
          let used = next().flatMap(AgentId.init(rawValue:)), used != preferred,
          let installation = engine.registry.installation(for: preferred)
    else { return nil }
    return AgentRoutingFallback(preferred: preferred, used: used, reason: installation.statusText)
  }
}
