import Foundation

enum AgentReportedState: Equatable, Sendable {
  case blocked
  case running
  case finished
  case failed
}

struct AgentQuestion: Equatable, Sendable {
  enum Kind: String, Equatable, Sendable {
    case question
    case permission
    case plan
  }

  struct Option: Equatable, Sendable {
    let label: String
    let detail: String?
    var value: String

    init(label: String, detail: String?, value: String? = nil) {
      self.label = label
      self.detail = detail
      self.value = value ?? label
    }
  }

  let kind: Kind
  let requestID: String
  let header: String?
  let prompt: String
  var detail: String? = nil
  let options: [Option]
  let allowsMultiple: Bool
  let allowsCustom: Bool
  var copyText: String? = nil
  var isLate: Bool = false

  struct KeyHint: Equatable, Sendable {
    var keys: [String]
    var words: String
  }

  var keyHints: [KeyHint] {
    let move = KeyHint(keys: ["↑", "↓"], words: String(localized: "keyHint.move", defaultValue: "Move"))
    let choose = KeyHint(keys: ["Space"], words: String(localized: "keyHint.choose", defaultValue: "Choose"))
    let send = KeyHint(keys: ["↵"], words: String(localized: "keyHint.send", defaultValue: "Send"))
    let confirm = KeyHint(keys: ["↵"], words: String(localized: "keyHint.confirm", defaultValue: "Confirm"))
    if takesWordsAsAnswer {
      let typed = KeyHint(keys: [], words: String(localized: "keyHint.orType", defaultValue: "or type your own answer"))
      return allowsMultiple ? [move, choose, send, typed] : [move, confirm, typed]
    }
    let numbers = answersByNumber ? (options.count == 1 ? "1" : "1–\(options.count)") : nil
    if allowsMultiple {
      var chooseKeys = choose
      if let numbers { chooseKeys.keys.append(numbers) }
      return [move, chooseKeys, send]
    }
    guard let numbers else { return [move, confirm] }
    return [move, confirm, KeyHint(keys: [numbers], words: String(localized: "keyHint.pick", defaultValue: "Pick by Number"))]
  }

  var keyboardFooter: String { Self.plain(keyHints) }

  static let typedAnswerHints = [
    KeyHint(keys: ["↵"], words: String(localized: "keyHint.sendAnswer", defaultValue: "Send Your Answer"))
  ]

  static var typedAnswerFooter: String { plain(typedAnswerHints) }

  static func plain(_ hints: [KeyHint]) -> String {
    hints.map { ($0.keys + [$0.words]).joined(separator: " ") }.joined(separator: " · ")
  }

  var answersByNumber: Bool {
    !allowsCustom && !takesWordsAsRefusal && (1...9).contains(options.count)
  }

  var takesWordsAsRefusal: Bool { kind == .permission || planWordsOption != nil }

  var planWordsOption: Option? {
    guard kind == .plan else { return nil }
    return options.first { PlanAnswer(rawValue: $0.value)?.takesWords == true }
  }

  func refusing(with words: String) -> CardAnswer {
    if let option = planWordsOption, let answer = PlanAnswer(rawValue: option.value) {
      return .plan(answer, words: words)
    }
    return Self.refusal(saying: words)
  }

  var refusalWords: String { planWordsOption?.label ?? String(localized: "Deny and send") }

  var returnReachableCount: Int {
    guard kind == .plan else { return options.count }
    return max(options.filter { PlanAnswer(rawValue: $0.value)?.decision != .abandoned }.count, 1)
  }

  var takesWordsAsAnswer: Bool { kind == .question && allowsCustom }

  var answersAtAGlance: Bool {
    kind == .question && detail == nil && !allowsMultiple && !allowsCustom && (1...3).contains(options.count)
  }

  static func refusal(saying words: String) -> CardAnswer {
    .permission(.reject, words: words)
  }

  func answer(choosing values: [String]) -> CardAnswer? {
    switch kind {
    case .question:
      return .choices(values)
    case .permission:
      return values.first.flatMap(PermissionDecision.init(rawValue:)).map { .permission($0) }
    case .plan:
      return values.first.flatMap(PlanAnswer.init(rawValue:)).map { .plan($0) }
    }
  }

  static func alwaysAllowScope(savePatterns: [String]) -> String {
    let patterns = savePatterns
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    guard !patterns.isEmpty else { return String(localized: "to this session") }
    return patterns.count == 1
      ? String(localized: "to \(patterns[0]) in this chat")
      : String(localized: "to \(patterns.count) rules in this chat")
  }
}

enum CardAnswer: Equatable, Sendable {
  case choices([String])
  case permission(PermissionDecision, words: String = "")
  case plan(PlanAnswer, words: String? = nil)

  func carries(_ typed: String) -> Bool {
    let words = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !words.isEmpty else { return false }
    let said: [String]
    switch self {
    case let .choices(values): said = values
    case let .permission(_, words): said = [words]
    case let .plan(_, words): said = words.map { [$0] } ?? []
    }
    return said.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines) == words }
  }
}
