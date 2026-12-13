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

  var keyboardFooter: String {
    if takesWordsAsAnswer {
      return allowsMultiple
        ? String(localized: "↑↓ move · Space chooses · ↵ sends · or type your own answer below")
        : String(localized: "↑↓ move · ↵ confirms · click a row, or type your own answer below")
    }
    let numbers = answersByNumber ? (options.count == 1 ? "1" : "1–\(options.count)") : nil
    if allowsMultiple {
      return numbers.map { String(localized: "↑↓ move · Space or \($0) chooses · ↵ sends · click a row to choose it") }
        ?? String(localized: "↑↓ move · Space chooses · ↵ sends · click a row to choose it")
    }
    return numbers.map { String(localized: "↑↓ move · ↵ confirms · \($0) or click a row to confirm it") }
      ?? String(localized: "↑↓ move · ↵ confirms · click a row to confirm it")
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

  static let typedAnswerFooter = String(localized: "↵ sends what you typed as the answer")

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
