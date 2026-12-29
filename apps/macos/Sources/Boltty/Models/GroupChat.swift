import Foundation

struct GroupChat: Codable, Equatable, Identifiable, Sendable {
  let id: UUID
  var members: [String]
  var helpers: [String: UUID] = [:]
  var run: GroupRun?
  var past: [GroupPart] = []
  private var given: [GroupJob]?

  init(id: UUID, members: [String]) {
    self.id = id
    self.members = members
  }

  var jobs: [GroupJob] {
    get { given ?? [] }
    set { given = newValue.isEmpty ? nil : newValue }
  }

  var liveJobs: [GroupJob] { jobs.filter { $0.state.isLive } }
  var isAtWork: Bool { run?.isLive == true || !liveJobs.isEmpty }

  /// The last errand that broke, until something is asked after it.
  var brokenJob: GroupJob? {
    guard !isAtWork, let job = jobs.last(where: { $0.state == .failed || $0.state == .interrupted }) else { return nil }
    let broke = job.endedAt ?? job.askedAt
    let isAnswered = jobs.contains { $0.askedAt > broke } || run.map { $0.startedAt > broke } == true
    return isAnswered ? nil : job
  }

  mutating func give(_ errands: [GroupMentions.Errand], pictures: [ConversationAttachment], now: Date = Date()) {
    let last = jobs.map(\.number).max() ?? 0
    jobs += errands.enumerated().map { index, errand in
      GroupJob(
        number: last + 1 + index, to: errand.to, words: errand.words, pictures: pictures,
        askedAt: now.addingTimeInterval(Double(index) / 1000))
    }
  }

  mutating func update(_ number: Int, _ body: (inout GroupJob) -> Void) {
    guard let index = jobs.firstIndex(where: { $0.number == number }) else { return }
    body(&jobs[index])
  }

  mutating func stopJobs(of member: String? = nil, now: Date = Date()) {
    for job in liveJobs where member == nil || job.to == member {
      update(job.number) { $0.state = .stopped; $0.endedAt = now }
    }
  }

  mutating func interrupt(now: Date = Date()) {
    run?.interrupt()
    for job in liveJobs { update(job.number) { $0.state = .interrupted; $0.endedAt = now } }
  }

  var lead: String { members.first ?? "" }
  var isGroup: Bool { members.count > 1 }
  var parts: [GroupPart] { past + (run?.parts ?? []) }

  mutating func begin(_ request: String, folder: String) {
    past = parts
    run = GroupRun(request: request, folder: folder)
  }

  mutating func passLead(to member: String) {
    members.removeAll { $0 == member }
    members.insert(member, at: 0)
  }
}

/// What the person gave one member by name, apart from what the lead divides.
struct GroupJob: Codable, Equatable, Identifiable, Sendable {
  enum State: String, Codable, Sendable {
    case waiting, working, done, failed, stopped, interrupted

    var isLive: Bool { self == .waiting || self == .working }
  }

  let number: Int
  let to: String
  let words: String
  var pictures: [ConversationAttachment] = []
  let askedAt: Date
  var state = State.waiting
  var chat: UUID?
  var why: String?
  var goesOn = false
  var startedAt: Date?
  var endedAt: Date?

  var id: String { "job-\(number)" }
}

struct GroupPart: Codable, Equatable, Identifiable, Sendable {
  enum State: String, Codable, Sendable {
    case waiting, working, done, failed, stopped, skipped, interrupted

    var isOver: Bool {
      switch self {
      case .done, .failed, .stopped, .skipped: true
      case .waiting, .working, .interrupted: false
      }
    }
  }

  var id: String
  var round = 1
  var to: String
  var title: String
  var files: [String] = []
  var after: [String] = []
  var brief: String
  var state = State.waiting
  var report = ""
  var strayed: [String] = []
  var tried: [String] = []
  var told: [String] = []
  var goesOn = false
  var startedAt: Date?
  var endedAt: Date?

  var key: String { "part-\(id)-\(round)-\(Int((startedAt?.timeIntervalSinceReferenceDate ?? 0) * 1000))" }
}
