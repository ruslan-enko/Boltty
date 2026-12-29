import Foundation

struct GroupRun: Codable, Equatable, Sendable {
  enum Phase: String, Codable, Sendable {
    case dividing, working, finishing
    case done, stopped, failed, interrupted
  }

  struct Relay: Codable, Equatable, Sendable {
    let part: String
    let question: String
  }

  static let mostRounds = 3

  let request: String
  var folder = ""
  var phase = Phase.dividing
  private(set) var round = 0
  private(set) var parts: [GroupPart] = []
  private(set) var askedToMend = false
  private(set) var cutOffIn: Phase?
  private(set) var relay: Relay?
  private(set) var forPerson: Set<String> = []
  var leadsTried: [String] = []
  var startedAt = Date()
  var endedAt: Date?

  init(request: String, folder: String = "") {
    self.request = request
    self.folder = folder
  }

  var isLive: Bool { phase == .dividing || phase == .working || phase == .finishing }
  var waitsForLead: Bool { phase == .dividing || phase == .finishing }
  var current: [GroupPart] { parts.filter { $0.round == round } }
  var working: [GroupPart] { current.filter { $0.state == .working } }
  var isReadyToReport: Bool { phase == .working && current.allSatisfy(\.state.isOver) }

  var ready: [GroupPart] {
    guard phase == .working else { return [] }
    let done = Set(current.filter { $0.state == .done }.map(\.id))
    var taken = working
    var ready: [GroupPart] = []
    for part in current where part.state == .waiting && done.isSuperset(of: part.after) {
      guard !taken.contains(where: { $0.to == part.to || GroupProtocol.meet($0.files, part.files, folder: folder) })
      else { continue }
      taken.append(part)
      ready.append(part)
    }
    return ready
  }

  var results: String { GroupProtocol.results(current, isLast: round >= Self.mostRounds) }

  func needs(of part: GroupPart) -> [GroupPart] { current.filter { part.after.contains($0.id) } }

  mutating func leadSaid(_ text: String, members: [String], now: Date = Date()) -> String? {
    let read = GroupProtocol.read(text, members: members)
    if !read.faults.isEmpty, !askedToMend, round < Self.mostRounds {
      askedToMend = true
      return GroupProtocol.mend(read.faults)
    }
    guard read.faults.isEmpty, !read.parts.isEmpty, round < Self.mostRounds else {
      end(as: .done, now: now)
      return nil
    }
    round += 1
    askedToMend = false
    parts += read.parts.map { part in
      var part = part
      part.round = round
      return part
    }
    phase = .working
    return nil
  }

  mutating func start(_ id: String, now: Date = Date()) {
    update(id) {
      $0.state = .working
      $0.goesOn = false
      $0.startedAt = $0.startedAt ?? now
    }
  }

  mutating func end(_ id: String, report: String, strayed: [String] = [], now: Date = Date()) {
    settle(id, as: .done, report: report, strayed: strayed, now: now)
  }

  mutating func fail(_ id: String, because report: String, strayed: [String] = [], now: Date = Date()) {
    settle(id, as: .failed, report: report, strayed: strayed, now: now)
  }

  mutating func stop(_ id: String, now: Date = Date()) {
    settle(id, as: .stopped, report: GroupProtocol.stoppedReport, strayed: [], now: now)
  }

  mutating func tell(_ id: String, _ words: String) { update(id) { $0.told.append(words) } }

  mutating func ask(lead question: String, of part: String) { relay = Relay(part: part, question: question) }

  mutating func leadAnswered(for person: Bool) {
    if person, let relay { forPerson.insert(relay.question) }
    relay = nil
  }

  mutating func pass(_ id: String, to member: String) {
    update(id) {
      $0.tried.append($0.to)
      $0.to = member
      $0.state = .waiting
      $0.startedAt = nil
    }
  }

  mutating func stop(now: Date = Date()) {
    for part in current where !part.state.isOver { update(part.id) { $0.state = .stopped; $0.endedAt = now } }
    end(as: .stopped, now: now)
  }

  mutating func end(as phase: Phase, now: Date = Date()) {
    self.phase = phase
    relay = nil
    endedAt = now
  }

  mutating func interrupt() {
    guard isLive else { return }
    cutOffIn = phase
    phase = .interrupted
    relay = nil
    for part in working { update(part.id) { $0.state = .interrupted } }
  }

  mutating func resume() {
    guard phase == .interrupted, let cutOffIn else { return }
    phase = cutOffIn
    self.cutOffIn = nil
    for part in current where part.state == .interrupted {
      update(part.id) { $0.state = .waiting; $0.goesOn = true }
    }
  }

  private mutating func settle(
    _ id: String, as state: GroupPart.State, report: String, strayed: [String], now: Date
  ) {
    update(id) {
      $0.state = state
      $0.report = report
      $0.strayed = strayed
      $0.endedAt = now
    }
    guard state != .done else { return }
    for part in current where part.state == .waiting && part.after.contains(id) {
      settle(part.id, as: .skipped, report: GroupProtocol.skippedReport(waitingFor: id), strayed: [], now: now)
    }
  }

  private mutating func update(_ id: String, _ body: (inout GroupPart) -> Void) {
    guard let index = parts.lastIndex(where: { $0.id == id && $0.round == round }) else { return }
    body(&parts[index])
  }
}
