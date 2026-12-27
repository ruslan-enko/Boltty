import AppKit

struct NotchCard: Equatable {
  struct ID: Hashable {
    var chat: UUID?
    var badge = NotchBadge.working
    var ask: String?
  }

  struct Gauge: Equatable {
    var left: Int
    var ink = RingInk.idle
    var share: Double
    var caption: String
  }

  struct Button: Equatable {
    var title: String
    var action: NotchAction
    var isMain = false
  }

  enum Shape: Equatable {
    case turn(gauges: [Gauge], figure: RowFigure?)
    case aside(command: String?, wait: String?, words: String, buttons: [Button])
    case group(count: Int, figure: RowFigure?)
  }

  var id: ID
  var name = ""
  var time = ""
  var title: String
  var detail = ""
  var shape: Shape

  var tone: RingTone {
    switch id.badge {
    case .working: .working
    case .approval, .answer, .limit: .waiting
    case .failed: .failed
    case .done: .done
    case .stopped: .idle
    }
  }

  static func of(_ chat: NotchChat, _ facts: NotchFacts, now: Date = Date()) -> NotchCard {
    switch chat.badge {
    case .working, .done, .stopped: turn(chat, facts, now: now)
    case .approval, .answer: ask(chat, facts, now: now)
    case .limit, .failed: failure(chat, facts, now: now)
    }
  }

  private static func turn(_ chat: NotchChat, _ facts: NotchFacts, now: Date) -> NotchCard {
    let turn = facts.turn, works = chat.badge == .working
    return NotchCard(
      id: ID(chat: chat.id, badge: chat.badge),
      name: works ? chat.agent?.shortDisplayName ?? "Boltty" : chat.words,
      time: turn.seconds(now: now).map(NotchClock.words) ?? "", title: chat.title,
      detail: works ? turn.doing.isEmpty ? chat.words : turn.doing
        : turn.answer.isEmpty ? chat.agent?.shortDisplayName ?? "" : turn.answer,
      shape: .turn(
        gauges: [facts.limitLeft.map(Gauge.limit), facts.contextLeft.map(Gauge.context)].compactMap { $0 },
        figure: works || turn.files == 0
          ? steps(of: turn) : .changed(added: turn.added, removed: turn.removed, files: turn.files)))
  }

  private static func steps(of turn: NotchTurn) -> RowFigure? {
    func words(_ count: Int) -> LiveWords {
      // The word alone, in the number's plural: the catalog refuses a plural that leaves its number out.
      .words(String(localized: "\(count) steps").filter { !$0.isNumber }.trimmingCharacters(in: .whitespaces))
    }
    if let plan = turn.plan {
      return RowFigure(String(localized: "\(plan.done) of \(plan.count)"), words(plan.count))
    }
    return nil
  }

  static func group(
    _ status: NotchStatus, _ facts: [UUID: NotchFacts], pointed: UUID?, now: Date = Date()
  ) -> NotchCard? {
    let rows = status.rows
    guard rows.count > 1, let chat = rows.first(where: { $0.id == pointed }) ?? rows.first else { return nil }
    let own = facts[chat.id] ?? NotchFacts()
    let says = chat.badge == .working && !own.turn.doing.isEmpty ? own.turn.doing
      : own.question.map { $0.prompt.isEmpty ? chat.words : $0.prompt } ?? chat.words
    return NotchCard(
      id: ID(), time: status.hiddenCount > 0 ? "+\(status.hiddenCount)" : "", title: chat.title,
      detail: says,
      shape: .group(count: rows.count, figure: figure(chat, own, now: now)))
  }

  private static func figure(_ chat: NotchChat, _ facts: NotchFacts, now: Date) -> RowFigure? {
    let turn = facts.turn, took = LiveWords.words(turn.seconds(now: now).map(LiveWords.clock) ?? "")
    let saysWhy = facts.question?.prompt.isEmpty == false
    switch chat.badge {
    case .working:
      guard let plan = turn.plan else { return RowFigure(took) }
      return RowFigure(String(localized: "\(plan.done) of \(plan.count)"), took)
    case .approval, .answer: return saysWhy ? nil : RowFigure(RowFigure.asks)
    case .limit: return .limit(until: facts.failure?.resets, now: now)
    case .failed: return RowFigure(RowFigure.failed)
    case .stopped: return RowFigure(RowFigure.stopped)
    case .done: return RowFigure(RowFigure.done)
    }
  }

  private static func ask(_ chat: NotchChat, _ facts: NotchFacts, now: Date) -> NotchCard {
    let open = Button(title: String(localized: "Open Chat"), action: .open, isMain: true)
    var card = NotchCard(
      id: ID(chat: chat.id, badge: chat.badge, ask: facts.question.map { $0.requestID + $0.prompt }),
      name: chat.agent?.shortDisplayName ?? "Boltty",
      time: facts.askedAt.map { NotchClock.words(max(0, Int(now.timeIntervalSince($0)))) } ?? "",
      title: chat.words, detail: chat.title,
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
          Button(title: String(localized: "Allow Once"), action: .answer(question, .permission(.once)), isMain: true),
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
    let wait = failure.resumes ? nil : resets.map { AgentUsageWindow.countdown(to: $0, now: now) }
    let saysWhen = buttons.contains { if case .resume = $0.action { true } else { false } }
    return NotchCard(
      id: ID(chat: chat.id, badge: chat.badge), name: chat.agent?.shortDisplayName ?? "Boltty",
      time: facts.turn.seconds(now: now).map(NotchClock.words) ?? "",
      title: chat.badge == .limit ? chat.words : failure.words?.title ?? chat.words, detail: chat.title,
      shape: .aside(
        command: nil, wait: wait,
        words: wait == nil ? failure.words?.hint ?? chat.title
          : saysWhen ? "" : String(localized: "until the limit resets"),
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
  static func limit(_ left: Int) -> Self {
    let ring = LimitRing(left: left)
    return Self(left: left, ink: ring.ink, share: ring.share, caption: String(
      localized: "notch.limit.left", defaultValue: "Limit left",
      comment: "Under a small ring in the notch island: how much of the agent's plan is left"))
  }

  static func context(_ left: Int) -> Self {
    Self(left: left, share: Double(left) / 100, caption: String(
      localized: "notch.context.left", defaultValue: "Context left",
      comment: "Under a small ring in the notch island: how much room the chat's context has left"))
  }
}
