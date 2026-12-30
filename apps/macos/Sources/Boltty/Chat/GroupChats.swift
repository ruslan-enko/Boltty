import Combine
import Foundation

@MainActor
final class GroupChats: ObservableObject {
  @Published private(set) var groups: [GroupChat]

  var onNews: (_ id: UUID, _ event: Attention.Event, _ member: String) -> Void = { _, _, _ in }

  private let store: ConversationStore
  private let engine: ConversationEngine
  private let outbox: ChatOutbox
  private let settings: (_ providerID: String) -> ChatOutbox.ChatStart
  private var changes: AnyCancellable?
  private var isScheduled = false
  private var finished: [String: (messages: [ConversationMessage], step: AgentActivity)] = [:]
  private var isClosing = false
  private var delivering: Set<String> = []

  private enum Turn {
    case going
    case said([ConversationMessage])
    case broken(ConversationExecutionState, [ConversationMessage])
  }

  init(
    store: ConversationStore, engine: ConversationEngine, outbox: ChatOutbox,
    settings: @escaping (_ providerID: String) -> ChatOutbox.ChatStart
  ) {
    self.store = store
    self.engine = engine
    self.outbox = outbox
    self.settings = settings
    groups = store.storedGroups().filter { store.conversation(id: $0.id) != nil }
    for index in groups.indices {
      let isCutOff = groups[index].run?.isLive == true || groups[index].run?.phase == .interrupted
      groups[index].interrupt()
      if isCutOff { store.setExecutionState(.interrupted, for: groups[index].id) }
    }
    if !store.isReadOnly {
      let empty = groups.map(\.id).filter(isUntouched)
      empty.forEach(engine.forgetConversation)
      groups.removeAll { empty.contains($0.id) }
    }
    outbox.dress = { [unowned self] words, id in dress(words, for: id) }
    outbox.holds = { [unowned self] id in
      group(id).flatMap(\.run).map { $0.waitsForLead || $0.relay != nil } ?? false
    }
    store.groupState = { [weak self] id in self?.state(of: id) }
    changes = store.objectWillChange.sink { [weak self] _ in self?.schedule() }
  }

  func group(_ id: UUID) -> GroupChat? { groups.first { $0.id == id } }

  func start(
    _ words: String, pictures: [ConversationAttachment] = [], members: [String], id: UUID = UUID(),
    workingDirectory: String
  ) -> UUID? {
    let ready = engine.routing.ready
    guard !store.isReadOnly, let lead = members.first, members.count > 1, Set(members).count == members.count,
          members.allSatisfy(ready.contains)
    else { return nil }
    let title = ConversationEngine.title(from: words)
    makeChat(id: id, title: title, group: id, providerID: lead, workingDirectory: workingDirectory)
    groups.append(GroupChat(id: id, members: members))
    save()
    outbox.start(words, pictures: pictures, in: id, routedFrom: nil)
    return id
  }

  // MARK: A group made before anything is asked

  func open(workingDirectory: String) -> UUID? {
    let ready = engine.routing.ready
    guard !store.isReadOnly, ready.count > 1 else { return nil }
    let fit = engine.routing.order().filter { !engine.routing.isSpent($0) }
    let members = fit.count > 1 ? fit : engine.routing.order()
    guard let lead = members.first else { return nil }
    let id = UUID()
    let title = String(localized: "New Group")
    makeChat(id: id, title: title, group: id, providerID: lead, workingDirectory: workingDirectory, isNamed: false)
    groups.append(GroupChat(id: id, members: members))
    save()
    return id
  }

  func isNew(_ id: UUID) -> Bool {
    guard let group = group(id), group.jobs.isEmpty, group.run == nil, group.past.isEmpty,
          let chat = store.conversation(id: id)
    else { return false }
    return chat.remoteSessionID == nil && !outbox.isSending(id) && store.transcript(id: id).messages.isEmpty
  }

  func isUntouched(_ id: UUID) -> Bool {
    isNew(id) && store.conversation(id: id)?.panelDraft?.isEffectivelyEmpty != false
  }

  func letGoIfUntouched(_ id: UUID) {
    guard isUntouched(id), !store.isReadOnly else { return }
    engine.forgetConversation(id: id)
  }

  /// A face pressed before anything is asked. The last two stay, or it is no group.
  func toggle(_ member: String, in id: UUID) -> Bool {
    guard isNew(id), let group = group(id) else { return false }
    guard group.members.contains(member) else {
      guard engine.routing.ready.contains(member) else { return false }
      update(id) { $0.members.append(member) }
      return true
    }
    guard group.members.count > 2 else { return false }
    if member == group.lead, let next = group.members.dropFirst().first {
      let start = guarded(next)
      store.moveToProvider(
        next, model: start.model, effort: start.effort, permissionMode: start.permissionMode, for: id)
    }
    update(id) { $0.members.removeAll { $0 == member } }
    return true
  }

  func retry(_ job: GroupJob?) -> String? {
    job.map { $0.state == .interrupted ? AgentFailureReport.continueRequest : "@\(GroupMentions.name(of: $0.to)) \($0.words)" }
  }

  // MARK: Errands: what one member is given by name

  func errands(in words: String, for id: UUID) -> [GroupMentions.Errand] {
    let members = members(of: id)
    guard !members.isEmpty || !addable(to: id).isEmpty else { return [] }
    let known = members.isEmpty ? store.conversation(id: id).map { [$0.providerID] } ?? [] : members
    let found = GroupMentions(words, members: known + addable(to: id))
    guard !members.isEmpty || found.members.contains(where: { !known.contains($0) }) else { return [] }
    return found.errands
  }

  @discardableResult
  func give(_ errands: [GroupMentions.Errand], pictures: [ConversationAttachment] = [], in id: UUID) -> Bool {
    guard !store.isReadOnly, !errands.isEmpty, store.conversation(id: id) != nil else { return false }
    for errand in errands where !members(of: id).contains(errand.to) { add(errand.to, to: id) }
    guard let group = group(id), errands.allSatisfy({ group.members.contains($0.to) }) else { return false }
    if store.conversation(id: id)?.hasOwnName == false, store.transcript(id: id).messages.isEmpty, group.jobs.isEmpty {
      store.giveName(ConversationEngine.title(from: errands[0].words), to: id)
    }
    store.touchGroup(id)
    update(id) { $0.give(errands, pictures: pictures) }
    startJobs(id)
    schedule()
    return true
  }

  private func startJobs(_ id: UUID) {
    var seen: Set<String> = []
    for job in group(id)?.liveJobs ?? [] {
      guard seen.insert(job.to).inserted, job.state == .waiting, isFree(job.to, in: id),
            let chat = job.to == group(id)?.lead ? id : helper(job.to, in: id), let group = group(id)
      else { continue }
      let words = job.goesOn && job.chat == chat && store.conversation(id: chat)?.remoteSessionID != nil
        ? GroupProtocol.goOn
        : GroupProtocol.job(job, others: group.members.filter { $0 != job.to }.map(named), since: said(before: job, in: group))
      guard outbox.sendFollowUp(words, pictures: job.goesOn ? [] : job.pictures, to: chat) else { continue }
      update(id) {
        $0.update(job.number) {
          ($0.state, $0.chat, $0.goesOn, $0.startedAt) = (.working, chat, false, $0.startedAt ?? Date())
        }
      }
    }
  }

  private func isFree(_ member: String, in id: UUID) -> Bool {
    guard let group = group(id), !group.jobs.contains(where: { $0.to == member && $0.state == .working }) else { return false }
    guard let run = group.run, run.isLive else { return true }
    if member == group.lead { return run.phase == .working && run.relay == nil && !run.working.contains { $0.to == member } }
    return !run.working.contains { $0.to == member }
  }

  private func hearJobs(_ id: UUID) {
    for job in group(id)?.liveJobs ?? [] where job.state == .working {
      guard let chat = job.chat else { continue }
      let messages = store.transcript(id: chat).messages
      if let turn = GroupProtocol.turn(of: job, in: messages), turn.endIndex < messages.endIndex {
        end(job, as: .done, in: id)
        continue
      }
      switch turn(of: chat) {
      case .going: continue
      case .said: end(job, as: .done, in: id)
      case let .broken(state, messages):
        let failure = messages.last { $0.failure != nil }?.failure
        let why = failure?.message ?? engine.notices[chat]?.text
        outbox.forget(chat)
        if failure?.isAbort == true || state == .interrupted { end(job, as: .stopped, in: id); continue }
        if let hit = failure?.rateLimit { engine.routing.markSpent(job.to, in: chat, until: hit.resetsAt) }
        end(job, as: .failed, why: why, isLimit: state == .rateLimited, in: id)
      }
    }
  }

  private func end(_ job: GroupJob, as state: GroupJob.State, why: String? = nil, isLimit: Bool = false, in id: UUID) {
    update(id) {
      $0.update(job.number) { ($0.state, $0.why, $0.endedAt) = (state, why, Date()) }
    }
    store.touchGroup(id)
    if state != .stopped { onNews(id, state == .done ? .finished : isLimit ? .limited : .failed, job.to) }
  }

  /// What the others were asked and answered since this one was last spoken to: one chat is one conversation.
  private func said(before job: GroupJob, in group: GroupChat) -> [GroupProtocol.Said] {
    let last = group.jobs.last { $0.to == job.to && $0.number < job.number }?.askedAt ?? .distantPast
    var said: [(at: Date, said: GroupProtocol.Said)] = []
    for other in group.jobs where other.to != job.to && other.number < job.number && (other.endedAt ?? .distantFuture) > last {
      guard !(job.askedAt.timeIntervalSince(other.askedAt) < 0.5 && other.endedAt == nil) else { continue }
      let answer = other.chat.flatMap { GroupProtocol.turn(of: other, in: store.transcript(id: $0).messages) }
        .map { Self.report(Array($0)) }
      said.append((other.askedAt, GroupProtocol.Said(
        to: Self.name(other.to), words: other.words, by: Self.name(other.to),
        answer: other.state.isLive ? nil : answer.flatMap { $0.isEmpty ? nil : $0 } ?? "(no answer)")))
    }
    if job.to != group.lead {
      let messages = GroupProtocol.shown(GroupProtocol.withoutJobs(store.transcript(id: group.id).messages))
      for (index, message) in messages.enumerated() where message.role == .user && message.createdAt > last {
        let answer = Self.report(Array(messages[(index + 1)...].prefix { $0.role == .agent }))
        said.append((message.createdAt, GroupProtocol.Said(
          to: nil, words: message.plainText, by: Self.name(group.lead), answer: answer.isEmpty ? nil : answer)))
      }
    }
    return said.sorted { $0.at < $1.at }.map(\.said)
  }

  private func named(_ member: String) -> GroupProtocol.Member {
    GroupProtocol.Member(id: member, name: Self.name(member), planLeft: planLeft(of: member))
  }

  func members(of id: UUID) -> [String] { group(id).flatMap { $0.isGroup ? $0.members : nil } ?? [] }

  func addable(to id: UUID) -> [String] {
    guard !store.isReadOnly, let chat = store.conversation(id: id), !chat.isAskBoltty, !chat.readOnly,
          chat.check == nil, !chat.isGroupHelper
    else { return [] }
    let known = members(of: id) + [chat.providerID]
    return engine.routing.ready.filter { !known.contains($0) }
  }

  @discardableResult
  func add(_ member: String, to id: UUID) -> Bool {
    guard addable(to: id).contains(member), let chat = store.conversation(id: id) else { return false }
    if group(id) == nil {
      groups.append(GroupChat(id: id, members: [chat.providerID]))
      store.setGroup(id, for: id)
    }
    update(id) { $0.members.append(member) }
    if let mode = guarded(chat.permissionMode, for: chat.providerID), mode != chat.permissionMode {
      store.setPermissionMode(mode, for: id)
      Task { [engine] in await engine.setPermissionMode(mode, for: id) }
    }
    return true
  }

  @discardableResult
  func remove(_ member: String, from id: UUID) -> Bool {
    guard let group = group(id), group.members.dropFirst().contains(member), group.run?.isLive != true
    else { return false }
    update(id) {
      $0.members.removeAll { $0 == member }
      if $0.run?.phase == .interrupted { $0.run?.stop() }
    }
    return true
  }

  func leadChanged(_ id: UUID, to member: String) {
    update(id) { $0.isGroup ? $0.passLead(to: member) : ($0.members = [member]) }
  }

  func steer(_ errands: [GroupMentions.Errand], pictures: [ConversationAttachment], in id: UUID) -> Bool {
    let left = errands.filter { errand in
      if pictures.isEmpty, tell(errand.words, to: errand.to, in: id) { return false }
      guard pictures.isEmpty, let job = group(id)?.jobs.first(where: { $0.to == errand.to && $0.state == .working }),
            let chat = job.chat, engine.canSteer(chat)
      else { return true }
      Task { [weak self, engine] in
        guard await !engine.steer(text: errand.words, in: chat) else { return }
        self?.give([errand], in: id)
      }
      return false
    }
    return left.isEmpty || give(left, pictures: pictures, in: id)
  }

  func tell(_ words: String, to member: String, in id: UUID) -> Bool {
    guard let group = group(id), let chat = group.helpers[member],
          let part = group.run?.working.first(where: { $0.to == member })
    else { return false }
    update(id) { $0.run?.tell(part.id, words) }
    outbox.steer(words, to: chat)
    return true
  }

  func shown(_ messages: [ConversationMessage], in id: UUID) -> [ConversationMessage] {
    guard let group = group(id) else { return GroupProtocol.shown(messages) }
    let steps = group.parts.filter { $0.state != .waiting }.map { ($0, step(of: $0, in: group)) }
    let lead = GroupProtocol.shown(GroupWork.placed(steps, in: GroupProtocol.withoutJobs(messages)))
    guard group.isGroup || !group.jobs.isEmpty else { return lead }
    return GroupTalk.merged(lead: lead, by: group.lead, jobs: group.jobs) { store.transcript(id: $0).messages }
  }

  func transcript(of id: UUID) -> ConversationTranscript? {
    guard let group = group(id), group.isGroup || !group.jobs.isEmpty else { return nil }
    var transcript = store.transcript(id: id)
    transcript.messages = shown(transcript.messages, in: id)
    return transcript
  }

  private func step(of part: GroupPart, in group: GroupChat) -> AgentActivity {
    let key = "\(group.id)/\(part.key)/\(part.state)"
    let messages = part.startedAt == nil ? [] : group.helpers[part.to].map { store.transcript(id: $0).messages } ?? []
    if let known = finished[key], known.messages == messages { return known.step }
    let step = GroupWork.step(part, messages: GroupProtocol.turn(of: part, in: messages))
    if part.state.isOver { finished[key] = (messages, step) }
    return step
  }

  func room(of id: UUID, messages: [ConversationMessage]) -> GroupRoom? {
    guard let group = group(id), group.isGroup || !group.jobs.isEmpty else { return nil }
    let asking = Set(asking(in: id))
    var room = GroupRoom(isNew: isNew(id), failing: group.brokenJob.flatMap { AgentId(rawValue: $0.to) })
    var steps: [Int: [AgentActivity]] = [:]
    let leadAsks = store.conversation(id: id)?.lastKnownState == .waiting
    for job in group.jobs {
      guard let agent = AgentId(rawValue: job.to) else { continue }
      if job.state == .working {
        steps[job.number] = job.chat.flatMap { GroupProtocol.turn(of: job, in: store.transcript(id: $0).messages) }
          .map { PaletteTurnWork.steps(of: Array($0)) } ?? []
      }
      var turn = GroupRoom.Turn(job, agent: agent, steps: steps[job.number] ?? [])
      if job.state == .working, job.chat.map({ asking.contains($0) || $0 == id && leadAsks }) == true {
        turn.doing = String(localized: "Asks you")
      }
      room.turns[job.id] = turn
    }
    let leadHasJob = group.jobs.contains { $0.to == group.lead && $0.state == .working }
    let leadIsAtWork = outbox.isSending(id) || store.conversation(id: id)?.lastKnownState.blocksSending == true
    room.leadIsFree = !leadIsAtWork && group.run?.waitsForLead != true
    let leads = leadIsAtWork && !leadHasJob || group.run?.waitsForLead == true
    var leadSteps: [AgentActivity] = []
    if let agent = AgentId(rawValue: group.lead) {
      let asked = messages.lastIndex { $0.role == .user && $0.member == nil }
      let work = asked.map { messages[($0 + 1)...].prefix { $0.role == .agent } }
      leadSteps = PaletteTurnWork.steps(of: Array(work ?? [])).filter { $0.subagent?.agent == nil }
      for message in messages where message.role == .user && message.member == nil {
        room.turns[message.id] = GroupRoom.Turn(agent: message.carriedFrom.flatMap(AgentId.init(rawValue:)) ?? agent)
      }
      if let asked, leads || group.run?.isLive == true {
        room.turns[messages[asked].id] = GroupRoom.Turn(
          agent: agent, state: .works,
          doing: leads ? ChatTimeline.liveWords(leadSteps) : String(localized: "Waiting for the others"))
      }
    }
    room.members = group.members.compactMap { id in
      member(id, of: group, asks: { asking.contains($0) }, steps: steps, leadSteps: leads ? leadSteps : nil)
    }
    if room.isNew {
      room.members += engine.routing.ready.filter { !group.members.contains($0) }.compactMap(AgentId.init(rawValue:))
        .map { GroupRoom.Member(agent: $0, mood: .asleep, isIn: false) }
    }
    return room
  }

  func crowd(of id: UUID) -> [GroupRoom.Member] {
    guard let group = group(id), group.isGroup else { return [] }
    let calm = group.members.compactMap(AgentId.init(rawValue:)).map { GroupRoom.Member(agent: $0) }
    guard group.isAtWork || group.brokenJob != nil || !asking(in: id).isEmpty
      || store.conversation(id: id)?.lastKnownState.blocksSending == true
    else { return calm }
    return room(of: id, messages: transcript(of: id)?.messages ?? [])?.members.filter(\.isIn) ?? calm
  }

  private func member(
    _ member: String, of group: GroupChat, asks: (UUID) -> Bool, steps: [Int: [AgentActivity]], leadSteps: [AgentActivity]?
  ) -> GroupRoom.Member? {
    guard let agent = AgentId(rawValue: member) else { return nil }
    let calm = GroupRoom.Member(agent: agent)
    let leadAsks = member == group.lead && store.conversation(id: group.id)?.lastKnownState == .waiting
    if let asking = leadAsks ? group.id : group.helpers[member].flatMap({ asks($0) ? $0 : nil }) {
      let ask = store.transcript(id: asking).openInteraction.map { Attention.ask(for: $0.kind) }
      return GroupRoom.Member(agent: agent, mood: .asks, line: String(localized: "Asks you"), ask: ask)
    }
    let jobs = group.jobs.filter { $0.to == member }
    if let job = jobs.first(where: { $0.state == .working }) {
      return GroupRoom.Member(job, agent: agent, steps: steps[job.number] ?? [])
    }
    if member == group.lead, let leadSteps {
      return GroupRoom.Member(agent: agent, mood: .atWork, line: ChatTimeline.liveWords(leadSteps))
    }
    let parts = group.run?.isLive == true ? group.run?.current.filter { $0.to == member } ?? [] : []
    if let run = group.run, let part = parts.first(where: { $0.state == .working })
      ?? parts.first(where: { $0.state == .waiting }) ?? parts.last {
      let messages = part.startedAt == nil ? [] : group.helpers[member].map { store.transcript(id: $0).messages } ?? []
      let work = GroupProtocol.turn(of: part, in: messages).filter { $0.role == .agent }
      return GroupRoom.Member(part, in: run, lead: group.lead, agent: agent, steps: PaletteTurnWork.steps(of: work))
    }
    if let job = jobs.last, job.state == .waiting || job == group.brokenJob || group.isAtWork && isRecent(job, in: group) {
      return GroupRoom.Member(job, agent: agent, steps: [])
    }
    return calm
  }

  /// Over while others given work with it still go on.
  private func isRecent(_ job: GroupJob, in group: GroupChat) -> Bool {
    guard let ended = job.endedAt else { return false }
    let began = group.liveJobs.map(\.askedAt) + (group.run?.isLive == true ? [group.run!.startedAt] : [])
    return began.contains { $0 < ended }
  }

  func stop(_ id: UUID) {
    guard let group = group(id) else {
      if let (group, part) = working(in: id) { update(group) { $0.run?.stop(part.id) } }
      return
    }
    guard group.isAtWork else { return }
    let busy = (group.run?.isLive == true ? group.run?.working ?? [] : []).compactMap { group.helpers[$0.to] }
      + group.liveJobs.filter { $0.state == .working }.compactMap(\.chat)
    update(id) {
      if $0.run?.isLive == true { $0.run?.stop() }
      $0.stopJobs()
    }
    for chat in Set(busy) where chat != id { stopChat(chat) }
  }

  func stop(member: String, in id: UUID) {
    guard let group = group(id) else { return }
    let part = group.run?.isLive == true ? group.run?.working.first { $0.to == member } : nil
    let chat = part == nil && member == group.lead ? id : group.helpers[member]
    let works = part != nil || group.liveJobs.contains { $0.to == member }
    guard works, let chat else { return }
    update(id) {
      if let part { $0.run?.stop(part.id) }
      $0.stopJobs(of: member)
    }
    stopChat(chat)
  }

  func stopPart(_ partID: String, in id: UUID) {
    guard let group = group(id), let part = group.run?.working.first(where: { $0.id == partID }) else { return }
    update(id) { $0.run?.stop(partID) }
    if let chat = group.helpers[part.to] { stopChat(chat) }
  }

  func resume(_ id: UUID) -> Bool {
    guard !store.isReadOnly else { return false }
    let cutOff = group(id)?.jobs.filter { $0.state == .interrupted } ?? []
    if !cutOff.isEmpty {
      update(id) { group in
        for job in cutOff {
          group.update(job.number) { ($0.state, $0.goesOn, $0.endedAt) = (.waiting, $0.chat != nil, nil) }
        }
      }
      schedule()
    }
    guard let run = group(id)?.run, run.phase == .interrupted else { return !cutOff.isEmpty }
    update(id) { $0.run?.resume() }
    store.setExecutionState(.idle, for: id)
    guard group(id)?.run?.waitsForLead == true else {
      schedule()
      return true
    }
    let hasSession = store.conversation(id: id)?.remoteSessionID != nil
    return outbox.sendFollowUp(hasSession ? GroupProtocol.goOn : run.request, to: id)
  }

  func asking(in id: UUID) -> [UUID] {
    guard let group = group(id) else { return [] }
    let run = group.run
    let order = group.members
    return group.helpers
      .filter { _, chat in
        store.conversation(id: chat)?.lastKnownState == .waiting && questionForLead(of: chat, in: run) == nil
      }
      .sorted { (order.firstIndex(of: $0.key) ?? .max) < (order.firstIndex(of: $1.key) ?? .max) }
      .map(\.value)
  }

  private func questionForLead(of chat: UUID, in run: GroupRun?) -> (id: String, prompt: QuestionPrompt)? {
    guard let run, run.phase == .working, !groups.contains(where: { group in
      group.jobs.contains { $0.state == .working && $0.chat == chat }
    }), let open = store.transcript(id: chat).openInteraction,
          case let .question(prompt) = open.kind, !run.forPerson.contains(open.id)
    else { return nil }
    return (open.id, prompt)
  }

  func state(of id: UUID) -> ConversationExecutionState? {
    guard let group = group(id), group.isGroup else { return nil }
    let own = store.conversation(id: id)?.lastKnownState
    if own == .waiting || !asking(in: id).isEmpty { return .waiting }
    if group.isAtWork { return .working }
    guard own?.blocksSending != true, let job = group.brokenJob else { return nil }
    let isLimit = job.chat.flatMap { store.conversation(id: $0) }?.lastKnownState == .rateLimited
    return job.state == .interrupted ? .interrupted : isLimit ? .rateLimited : .failed
  }

  func speaker(for conversation: Conversation, _ event: Attention.Event) -> UUID? {
    guard let room = conversation.groupID, let group = group(room), group.isGroup || conversation.isGroupHelper
    else { return Attention.counts(conversation) && !conversation.isGroupHelper ? conversation.id : nil }
    switch event {
    case .needsApproval: return room
    case .needsAnswer: return questionForLead(of: conversation.id, in: group.run) == nil ? room : nil
    case .finished, .failed, .limited:
      guard conversation.id == room, group.run?.isLive != true else { return nil }
      let asked = store.transcript(id: room).messages.last { $0.role == .user }
      return asked.map { GroupProtocol.opensNoRun($0.plainText) } ?? true ? room : nil
    }
  }

  func keepOnly(_ ids: Set<UUID>) {
    guard groups.contains(where: { !ids.contains($0.id) }) else { return }
    groups.removeAll { !ids.contains($0.id) }
    save()
  }

  func close() {
    isClosing = true
    for index in groups.indices { groups[index].interrupt() }
    save()
  }

  // MARK: Carrying a run on

  private func schedule() {
    guard !isScheduled, !isClosing, groups.contains(where: \.isAtWork) else { return }
    isScheduled = true
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated {
        self?.isScheduled = false
        self?.carryOn()
      }
    }
  }

  private func carryOn() {
    guard !isClosing else { return }
    for id in groups.filter(\.isAtWork).map(\.id) where store.conversation(id: id) != nil {
      hearJobs(id)
      hearLead(id)
      hearParts(id)
      startJobs(id)
      relayQuestions(id)
      startParts(id)
      report(id)
    }
    outbox.flush()
  }

  private func hearLead(_ id: UUID) {
    guard let group = group(id), group.run?.waitsForLead == true else { return }
    switch turn(of: id) {
    case .going: return
    case let .said(messages):
      let text = messages.filter { $0.role == .agent }.map(\.plainText).joined(separator: "\n\n")
      var mend: String?
      update(id) { mend = $0.run?.leadSaid(text, members: $0.members) }
      if let mend { _ = outbox.sendFollowUp(mend, to: id) }
      if self.group(id)?.run?.phase == .done { onNews(id, .finished, group.lead) }
    case let .broken(state, messages): leadBroke(id, state: state, messages: messages)
    }
  }

  private func leadBroke(_ id: UUID, state: ConversationExecutionState, messages: [ConversationMessage]) {
    guard let group = group(id), let run = group.run else { return }
    let failure = messages.last { $0.failure != nil }?.failure
    guard failure?.isAbort != true, state != .interrupted else {
      return update(id) { $0.run?.stop() }
    }
    let tried = Set(run.leadsTried + [group.lead])
    if let hit = failure?.rateLimit { engine.routing.markSpent(group.lead, in: id, until: hit.resetsAt) }
    guard engine.notices[id]?.folderIsGone != true,
          let next = engine.routing.nextWithPlanLeft(among: group.members, excluding: tried),
          engine.canSwitchAgent(id, to: next)
    else {
      update(id) { $0.run?.end(as: .failed) }
      return onNews(id, state == .rateLimited ? .limited : .failed, group.lead)
    }
    outbox.forget(id)
    let start = guarded(next)
    _ = engine.switchAgent(id, to: next, model: start.model, effort: start.effort, permissionMode: start.permissionMode)
    update(id) {
      $0.run?.leadsTried = Array(tried)
      $0.passLead(to: next)
    }
    _ = outbox.sendFollowUp(run.phase == .finishing ? run.results : run.request, to: id)
  }

  private func hearParts(_ id: UUID) {
    guard let run = group(id)?.run else { return }
    for part in run.working {
      guard let chat = group(id)?.helpers[part.to] else { continue }
      switch turn(of: chat) {
      case .going: continue
      case let .said(messages):
        update(id) { $0.run?.end(part.id, report: Self.report(messages), strayed: strays(messages, of: part, in: id)) }
      case let .broken(state, messages):
        partBroke(part, in: id, state: state, messages: messages)
      }
    }
  }

  private func partBroke(
    _ part: GroupPart, in id: UUID, state: ConversationExecutionState, messages: [ConversationMessage]
  ) {
    guard let group = group(id), let chat = group.helpers[part.to] else { return }
    let failure = messages.last { $0.failure != nil }?.failure
    if failure?.isAbort == true || state == .interrupted { return update(id) { $0.run?.stop(part.id) } }
    let decision = AgentHandOver.decide(
      state: state, failure: failure, turn: messages, readOnly: false,
      markSpent: { engine.routing.markSpent(part.to, in: chat, until: $0) },
      next: { engine.routing.nextWithPlanLeft(among: group.members, excluding: Set(part.tried + [part.to])) })
    outbox.forget(chat)
    if case let .moves(next, _) = decision { return update(id) { $0.run?.pass(part.id, to: next) } }
    let why = failure?.message ?? engine.notices[chat]?.text ?? "It ended with no word of why."
    let words = [Self.report(messages), "Not finished: \(why)"].filter { !$0.isEmpty }.joined(separator: "\n\n")
    update(id) { $0.run?.fail(part.id, because: words, strayed: strays(messages, of: part, in: id)) }
  }

  private func relayQuestions(_ id: UUID) {
    guard let group = group(id), let run = group.run, run.phase == .working else { return }
    if let relay = run.relay {
      guard !delivering.contains(relay.question) else { return }
      guard let part = run.current.first(where: { $0.id == relay.part }), let chat = group.helpers[part.to],
            let question = questionForLead(of: chat, in: run), question.id == relay.question
      else { return update(id) { $0.run?.leadAnswered(for: false) } }
      let messages: [ConversationMessage]
      switch turn(of: id) {
      case .going: return
      case .said: messages = store.transcript(id: id).messages
      case .broken:
        messages = []
        outbox.forget(id)
      }
      let asked = messages.lastIndex { $0.role == .user && GroupProtocol.isQuestion($0.plainText) }
      let said = asked.map { messages[($0 + 1)...].prefix { $0.role != .user }.map(\.plainText).joined(separator: "\n") }
      guard let answers = said.flatMap({ GroupProtocol.answers($0, to: question.prompt) }) else {
        update(id) { $0.run?.leadAnswered(for: true) }
        return onNews(id, .needsAnswer, part.to)
      }
      delivering.insert(question.id)
      Task { [weak self, engine] in
        let delivered = await engine.answer(interactionID: question.id, in: chat, answers: answers)
        self?.delivering.remove(question.id)
        guard let self, self.group(id)?.run?.relay == relay else { return }
        update(id) { $0.run?.leadAnswered(for: !delivered) }
        if !delivered, self.asking(in: id).contains(chat) { onNews(id, .needsAnswer, part.to) }
      }
      return
    }
    for part in run.working {
      guard let chat = group.helpers[part.to], store.conversation(id: chat)?.lastKnownState == .waiting,
            let question = questionForLead(of: chat, in: run)
      else { continue }
      guard outbox.queuedPrompt(id) == nil,
            outbox.sendFollowUp(GroupProtocol.question(question.prompt, from: part), to: id)
      else { return }
      return update(id) { $0.run?.ask(lead: question.id, of: part.id) }
    }
  }

  private func startParts(_ id: UUID) {
    guard let run = group(id)?.run else { return }
    for part in run.ready {
      guard let chat = helper(part.to, in: id), let group = group(id) else { continue }
      let words = part.goesOn && store.conversation(id: chat)?.remoteSessionID != nil
        ? GroupProtocol.goOn
        : GroupProtocol.part(part, request: run.request, lead: Self.name(group.lead), needs: run.needs(of: part))
      guard outbox.sendFollowUp(words, to: chat) else { continue }
      update(id) { $0.run?.start(part.id) }
    }
  }

  private func report(_ id: UUID) {
    guard let run = group(id)?.run, run.isReadyToReport, outbox.queuedPrompt(id) == nil,
          outbox.sendFollowUp(run.results, to: id)
    else { return }
    update(id) { $0.run?.phase = .finishing }
  }

  private func dress(_ words: String, for id: UUID) -> String {
    guard let group = group(id), group.isGroup, !GroupProtocol.isJob(words) else { return words }
    if GroupProtocol.isOwn(words) {
      if group.run?.phase == .failed { update(id) { $0.run?.phase = .finishing } }
      return words
    }
    let words = GroupProtocol.personsWords(words)
    if group.run?.phase == .working { return GroupProtocol.aside(words, parts: group.run?.current ?? []) }
    if group.run?.isLive != true {
      update(id) {
        $0.begin(words, folder: store.conversation(id: id)?.workingDirectory ?? "")
      }
    }
    return GroupProtocol.lead(words, me: group.lead, others: group.members.dropFirst().map(named))
  }

  // MARK: Chats

  private func turn(of id: UUID) -> Turn {
    guard let conversation = store.conversation(id: id) else { return .broken(.failed, []) }
    guard !outbox.isSending(id), !conversation.lastKnownState.blocksSending else { return .going }
    let messages = store.transcript(id: id).messages
    let asked = messages.lastIndex { $0.role == .user }.map { messages.index(after: $0) } ?? messages.startIndex
    if outbox.failedPrompt(id) != nil { return .broken(.failed, []) }
    switch conversation.lastKnownState {
    case .idle: return outbox.queuedPrompt(id) != nil && conversation.groupID != id ? .going : .said(Array(messages[asked...]))
    case .working, .waiting: return .going
    case .failed, .rateLimited, .interrupted: return .broken(conversation.lastKnownState, Array(messages[asked...]))
    }
  }

  private func helper(_ member: String, in id: UUID) -> UUID? {
    guard let group = group(id), let room = store.conversation(id: id) else { return nil }
    if let known = group.helpers[member], let chat = store.conversation(id: known),
       chat.workingDirectory == room.workingDirectory {
      return known
    }
    let chat = UUID()
    makeChat(id: chat, title: room.title, group: id, providerID: member, workingDirectory: room.workingDirectory)
    update(id) { $0.helpers[member] = chat }
    return chat
  }

  private func makeChat(
    id: UUID, title: String, group: UUID, providerID: String, workingDirectory: String, isNamed: Bool = true
  ) {
    let start = guarded(providerID)
    store.createConversation(
      id: id, title: title, workingDirectory: workingDirectory, providerID: providerID,
      model: start.model, reasoningEffort: start.effort, permissionMode: start.permissionMode)
    if isNamed { store.giveName(title, to: id) }
    store.setGroup(group, for: id)
  }

  private func guarded(_ providerID: String) -> ChatOutbox.ChatStart {
    var start = settings(providerID)
    start.permissionMode = guarded(start.permissionMode, for: providerID)
    return start
  }

  private func guarded(_ mode: String?, for providerID: String) -> String? {
    let agent = AgentId(rawValue: providerID)
    guard PermissionMode.resolved(mode, for: agent)?.asksNothing == true else { return mode }
    return PermissionMode.ladder(for: agent).last { !$0.asksNothing }?.id
  }

  private func stopChat(_ chat: UUID) {
    outbox.stop(chat)
    outbox.forget(chat)
    Task { [engine] in await engine.stop(conversationID: chat) }
  }

  private func working(in chat: UUID) -> (UUID, GroupPart)? {
    for group in groups {
      if let member = group.helpers.first(where: { $0.value == chat })?.key,
         let part = group.run?.working.first(where: { $0.to == member }) {
        return (group.id, part)
      }
    }
    return nil
  }

  private func strays(_ messages: [ConversationMessage], of part: GroupPart, in id: UUID) -> [String] {
    let known = group(id)?.helpers[part.to].map { store.transcript(id: $0).messages } ?? messages
    let changed = TurnChanges(id: part.id, messages: Array(GroupProtocol.turn(of: part, in: known)))?.files.map(\.path) ?? []
    return GroupProtocol.strays(changed, named: part.files, folder: group(id)?.run?.folder ?? "")
  }

  private func planLeft(of member: String) -> Int? {
    AgentRouting.standing(of: member, usage: engine.usageByProvider[member]).used.map { max(0, 100 - $0) }
  }

  private static func report(_ messages: [ConversationMessage]) -> String {
    messages.last { $0.role == .agent && !$0.plainText.isEmpty }?.plainText ?? ""
  }

  private static func name(_ member: String) -> String {
    AgentId(rawValue: member)?.displayName ?? member
  }

  private func update(_ id: UUID, _ body: (inout GroupChat) -> Void) {
    guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
    var group = groups[index]
    body(&group)
    guard group != groups[index] else { return }
    groups[index] = group
    save()
    store.objectWillChange.send()
  }

  private func save() { store.saveGroups(groups) }
}
