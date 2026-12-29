import Foundation

struct GroupMembers: Equatable, Sendable {
  var with: [AgentId] = []
  var addable: [AgentId] = []
  var isAtWork = false
}

/// Who is in a group, what each does now, and whose turn is under each request.
struct GroupRoom: Equatable, Sendable {
  enum Mood: Equatable, Sendable { case calm, asleep, atWork, asks, done, failed, stopped }

  struct Member: Equatable, Identifiable, Sendable {
    let agent: AgentId
    var mood = Mood.calm
    var line = ""
    var isIn = true
    var ask: Attention.Ask?
    var id: String { agent.rawValue }
  }

  struct Turn: Equatable, Sendable {
    enum State: Equatable, Sendable { case waits, works, over, broke, stopped }
    let agent: AgentId
    var state = State.over
    var doing = ""
    var isLive: Bool { state == .waits || state == .works }
  }

  var members: [Member] = []
  var turns: [String: Turn] = [:]
  /// Nothing has been asked yet, so a press on a face lets it in or out.
  var isNew = false
  var failing: AgentId?

  var asking: AgentId? { members.first { $0.mood == .asks }?.agent }
  var leadIsFree = true
  var live: Set<String> { Set(turns.filter(\.value.isLive).keys) }
}

extension GroupRoom.Member {
  init(_ part: GroupPart, in run: GroupRun, lead: String, agent: AgentId, steps: [AgentActivity]) {
    self.init(agent: agent)
    switch part.state {
    case .working:
      mood = .atWork
      line = run.relay?.part == part.id
        ? String(localized: "Asks \(GroupWork.name(lead))") : ChatTimeline.liveWords(steps)
    case .waiting:
      mood = .asleep
      let first = run.needs(of: part).first { $0.state != .done && $0.to != part.to }
      line = first.map { String(localized: "Waits for \(GroupWork.name($0.to))") } ?? String(localized: "Comes next")
    case .done: (mood, line) = (.done, String(localized: "Done"))
    case .failed: (mood, line) = (.failed, String(localized: "Failed"))
    case .stopped, .interrupted: (mood, line) = (.stopped, String(localized: "Stopped"))
    case .skipped: (mood, line) = (.stopped, String(localized: "Not started"))
    }
  }

  init(_ job: GroupJob, agent: AgentId, steps: [AgentActivity]) {
    self.init(agent: agent)
    switch job.state {
    case .working: (mood, line) = (.atWork, ChatTimeline.liveWords(steps))
    case .waiting: (mood, line) = (.asleep, String(localized: "Comes next"))
    case .done: (mood, line) = (.done, String(localized: "Done"))
    case .failed: (mood, line) = (.failed, String(localized: "Failed"))
    case .stopped, .interrupted: (mood, line) = (.stopped, String(localized: "Stopped"))
    }
  }
}

extension GroupRoom.Turn {
  init(_ job: GroupJob, agent: AgentId, steps: [AgentActivity]) {
    let state: State = switch job.state {
    case .waiting: .waits
    case .working: .works
    case .done: .over
    case .failed: .broke
    case .stopped, .interrupted: .stopped
    }
    self.init(agent: agent, state: state, doing: job.state == .working ? ChatTimeline.liveWords(steps) : "")
  }
}

extension BolttyAISessionItem {
  func gathering(_ members: [GroupRoom.Member]) -> BolttyAISessionItem {
    var item = self
    item.members = members
    let given = members.filter { $0.mood != .calm }
    if item.isLive, given.count > 1 {
      (item.progress.done, item.progress.steps) = (given.count { $0.mood == .done }, given.count)
    }
    if let asks = members.first(where: { $0.mood == .asks }) {
      item.progress.ask = asks.ask ?? item.progress.ask
      item.subtitle = String(localized: "\(asks.agent.shortDisplayName) asks you")
    } else if state == .running, let works = members.first(where: { $0.mood == .atWork }) {
      item.subtitle = String(
        localized: "group.member.doing", defaultValue: "\(works.agent.shortDisplayName): \(works.line)",
        comment: "A group's row in the chat list: one agent's name and what it does now, as in 'Codex: Editing index.css'")
    }
    return item
  }
}
