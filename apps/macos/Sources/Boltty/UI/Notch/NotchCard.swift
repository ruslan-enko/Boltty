import AppKit

struct NotchCard: Equatable {
  struct ID: Hashable {
    var chat: UUID?
    var badge = NotchBadge.working
    var ask: String?
  }

  struct Gauge: Equatable {
    enum Tint: Equatable { case limit, context, lines }
    var tint: Tint
    var parts: [NotchRing.Part]
    var value: String
    var unit = ""
    var caption: String
  }

  struct Chip: Equatable {
    var icon: BolttyIcon
    var kind: NotchStep.Kind
    var caption: String
  }

  struct Side: Equatable {
    var gauge: Gauge?
    var chip: Chip?
  }

  struct Button: Equatable {
    var title: String
    var action: NotchAction
    var isMain = false
  }

  enum Shape: Equatable {
    case turn(left: Side, right: Side, beat: Beat)
    case aside(command: String?, wait: String?, words: String, buttons: [Button])
    case group(count: Int, beat: Beat)
  }

  struct Beat: Equatable {
    var steps: [NotchStep] = []
    var made = 0

    init(_ turn: NotchTurn, length: Int = NotchCard.beatLength) {
      (steps, made) = (Array(turn.steps.suffix(length)), turn.steps.count)
    }
  }

  var id: ID
  var name = ""
  var time = ""
  var tint = NotchRing.Tint.agent
  var title: String
  var detail = ""
  var shape: Shape

  static let beatLength = 10

  static func of(_ chat: NotchChat, _ facts: NotchFacts, now: Date = Date()) -> NotchCard {
    switch chat.badge {
    case .working, .done, .stopped: turn(chat, facts, now: now)
    case .approval, .answer: ask(chat, facts, now: now)
    case .limit, .failed: failure(chat, facts, now: now)
    }
  }

  private static func turn(_ chat: NotchChat, _ facts: NotchFacts, now: Date) -> NotchCard {
    let turn = facts.turn, works = chat.badge == .working
    let limit = facts.limit.map(Gauge.limit), context = facts.context.map(Gauge.context)
    let first = works ? limit ?? context : turn.added + turn.removed > 0 ? Gauge.lines(turn) : context
    let second = works ? (limit == nil ? nil : context) : limit
    let reads = Chip.some(.magnifier, .read, turn.count(.read)) { String(localized: "\($0) reads") }
    let edits = Chip.some(.pencil, .edit, turn.files) { String(localized: "\($0) files") }
    return NotchCard(
      id: ID(chat: chat.id, badge: chat.badge),
      name: works ? chat.agent?.shortDisplayName ?? "Boltty" : chat.words,
      time: turn.seconds(now: now).map(NotchClock.words) ?? "",
      tint: NotchRing.of(chat, facts, now: now).tint, title: chat.title,
      detail: works ? turn.doing.isEmpty ? chat.words : turn.doing
        : turn.answer.isEmpty ? chat.agent?.shortDisplayName ?? "" : turn.answer,
      shape: .turn(
        left: Side(gauge: first, chip: works ? edits ?? reads : reads),
        right: Side(gauge: second, chip: .some(.terminal, .run, turn.count(.run)) { String(localized: "\($0) runs") }),
        beat: Beat(turn)))
  }

  static func group(_ status: NotchStatus, _ facts: [UUID: NotchFacts], pointed: UUID?) -> NotchCard? {
    let rows = status.rows
    guard rows.count > 1, let chat = rows.first(where: { $0.id == pointed }) ?? rows.first else { return nil }
    let turn = facts[chat.id]?.turn ?? NotchTurn()
    let says = chat.badge == .working && !turn.doing.isEmpty ? turn.doing : chat.words
    return NotchCard(
      id: ID(), time: status.hiddenCount > 0 ? "+\(status.hiddenCount)" : "", title: chat.title,
      detail: Attention.statusLine(says, name: chat.agent?.shortDisplayName),
      shape: .group(count: rows.count, beat: Beat(turn, length: 8)))
  }

  private static func ask(_ chat: NotchChat, _ facts: NotchFacts, now: Date) -> NotchCard {
    let open = Button(title: String(localized: "Open Chat"), action: .open, isMain: true)
    var card = NotchCard(
      id: ID(chat: chat.id, badge: chat.badge, ask: facts.question.map { $0.requestID + $0.prompt }),
      name: chat.agent?.shortDisplayName ?? "Boltty",
      time: facts.askedAt.map { NotchClock.words(max(0, Int(now.timeIntervalSince($0)))) } ?? "",
      tint: .waiting, title: chat.words, detail: chat.title,
      shape: .aside(command: nil, wait: nil, words: chat.title, buttons: [open]))
    guard let question = facts.question else { return card }
    switch question.kind {
    case .permission:
      card.title = question.prompt
      let command = subject(of: question)
      card.shape = .aside(
        command: command.isEmpty ? nil : command, wait: nil, words: command.isEmpty ? chat.title : "",
        buttons: !command.isEmpty && NotchCardLayout.showsWhole(command: command) ? [
          Button(title: String(localized: "Deny"), action: .answer(question, .permission(.reject))),
          Button(title: String(localized: "Allow"), action: .answer(question, .permission(.once)), isMain: true),
        ] : [open])
    case .question:
      card.title = question.prompt
      card.shape = .aside(command: nil, wait: nil, words: chat.title, buttons: answers(to: question) ?? [
        Button(title: String(
          localized: "history.now.answerInChat", defaultValue: "Answer in Chat…",
          comment: "Opens the chat to answer a question that can't be answered from the list"), action: .open, isMain: true),
      ])
    case .plan:
      let plan = question.copyText.map { BolttyAISessionList.plainPreview($0, limit: 160) } ?? ""
      card.title = question.header ?? chat.words
      card.shape = .aside(command: nil, wait: nil, words: plan.isEmpty ? chat.title : plan, buttons: [
        Button(title: String(
          localized: "history.now.reviewPlan", defaultValue: "Review Plan",
          comment: "Opens the chat to review an agent's plan"), action: .open, isMain: true),
      ])
    }
    return card
  }

  static func subject(of question: AgentQuestion) -> String {
    let detail = (question.detail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let rest = detail.split(separator: "\n", omittingEmptySubsequences: false).dropFirst().joined(separator: "\n")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return rest.isEmpty ? detail : rest
  }

  private static func answers(to question: AgentQuestion) -> [Button]? {
    guard !question.allowsMultiple, (1...3).contains(question.options.count),
          question.options.allSatisfy({ $0.detail?.isEmpty != false }),
          NotchCardLayout.showsWhole(title: question.prompt) else { return nil }
    var buttons = question.options.compactMap { option in
      question.answer(choosing: [option.value]).map { Button(title: option.label, action: .answer(question, $0)) }
    }
    if question.allowsCustom { buttons.append(Button(title: String(localized: "Reply…", comment: "The open chat's empty composer"), action: .open)) }
    return NotchCardLayout.showsWhole(buttons: buttons) ? buttons : nil
  }

  private static func failure(_ chat: NotchChat, _ facts: NotchFacts, now: Date) -> NotchCard {
    let failure = facts.failure ?? NotchFacts.Failure()
    let resets = failure.resets.flatMap { $0 > now ? $0 : nil }
    var buttons: [Button] = []
    if let next = failure.next {
      buttons.append(Button(title: String(localized: "Ask \(next.shortDisplayName)"), action: .ask(next)))
    }
    if failure.resumes {
      buttons.append(Button(title: String(localized: "Don't Continue"), action: .resume(nil)))
    } else if let at = failure.resumesAt, at > now {
      buttons.append(Button(
        title: String(localized: "Continue at \(AgentUsageWindow.resetPhrase(at, now: now))"),
        action: .resume(at), isMain: true))
    } else if let words = failure.retry {
      buttons.append(Button(title: String(localized: "Retry"), action: .retry(words), isMain: true))
    }
    if buttons.isEmpty || !NotchCardLayout.showsWhole(buttons: buttons) {
      buttons = [Button(title: String(localized: "Open Chat"), action: .open, isMain: true)]
    }
    let says = failure.sentence.isEmpty || failure.sentence == AgentFailureReport.universalSentence
    let wait = failure.resumes ? nil : resets.map { AgentUsageWindow.countdown(to: $0, now: now) }
    return NotchCard(
      id: ID(chat: chat.id, badge: chat.badge), name: chat.agent?.shortDisplayName ?? "Boltty",
      tint: chat.badge == .limit ? .waiting : .failed, title: chat.words, detail: chat.title,
      shape: .aside(
        command: nil, wait: wait,
        words: wait != nil ? String(localized: "until the limit resets") : says ? chat.title : failure.sentence,
        buttons: buttons))
  }

  var spoken: String {
    var words = [name, title]
    switch shape {
    case .turn, .group: words.append(detail)
    case let .aside(command, wait, said, _): words += [command, wait, said].compactMap { $0 }
    }
    return words.filter { !$0.isEmpty }.joined(separator: ", ")
  }
}

extension NotchCard.Gauge {
  static func limit(_ limit: NotchFacts.Limit) -> Self {
    let used = Double(min(100, max(0, limit.used))) / 100, grew = min(used, Double(max(0, limit.grew)) / 100)
    return Self(
      tint: .limit, parts: [.init(share: 1, fill: used), .init(share: 1, fill: grew)],
      value: "\(limit.used)", unit: "%",
      caption: limit.grew > 0 ? "+\(limit.grew)%" : String(localized: "notch.limit", defaultValue: "Limit",
        comment: "Under a small ring in the notch island: how much of the agent's plan is used"))
  }

  static func context(_ percent: Int) -> Self {
    Self(
      tint: .context, parts: [.init(share: 1, fill: Double(min(100, max(0, percent))) / 100)],
      value: "\(percent)", unit: "%",
      caption: String(localized: "notch.context", defaultValue: "Context",
        comment: "Under a small ring in the notch island: how full the chat's context is"))
  }

  static func lines(_ turn: NotchTurn) -> Self {
    let all = Double(max(1, turn.added + turn.removed))
    return Self(
      tint: .lines, parts: [.init(share: Double(turn.added) / all, fill: 1), .init(share: Double(turn.removed) / all, fill: 1)],
      value: turn.added > 0 ? "+\(turn.added)" : "−\(turn.removed)",
      caption: String(localized: "\(turn.files) files"))
  }
}

extension NotchCard.Chip {
  static func some(_ icon: BolttyIcon, _ kind: NotchStep.Kind, _ count: Int, _ caption: (Int) -> String) -> Self? {
    count > 0 ? Self(icon: icon, kind: kind, caption: caption(count)) : nil
  }
}
