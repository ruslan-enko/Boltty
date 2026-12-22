import Foundation

struct CardAnswering: Equatable {
  enum Step: Equatable {
    case answer(CardAnswer)
    case message
    case refuse(String)
    case wait
  }

  let question: AgentQuestion
  private(set) var focused = 0
  private(set) var chosen: Set<Int>
  private(set) var sent: Int?
  var typed: String

  init(_ question: AgentQuestion, typed: String = "") {
    self.question = question
    self.typed = typed
    chosen = question.allowsMultiple ? [] : [0]
  }

  var words: String { typed.trimmingCharacters(in: .whitespacesAndNewlines) }
  var wordsAreTheAnswer: Bool { !words.isEmpty && question.takesWordsAsAnswer }
  var wordsRefuse: Bool { !words.isEmpty && question.takesWordsAsRefusal }

  var litOption: Int? { wordsAreTheAnswer ? nil : focused }
  var shownChosen: Set<Int> { wordsAreTheAnswer ? [] : chosen }
  var keyHints: [AgentQuestion.KeyHint] {
    wordsAreTheAnswer ? AgentQuestion.typedAnswerHints : question.keyHints
  }

  private var reach: Int { min(question.returnReachableCount, question.options.count) }

  mutating func walkOptions(by delta: Int) -> Bool {
    guard !question.options.isEmpty else { return false }
    focus(min(max(focused + delta, 0), reach - 1))
    return true
  }

  mutating func walkButtons(by delta: Int) -> Bool {
    guard question.kind != .question, words.isEmpty, !question.options.isEmpty else { return false }
    if focused >= reach {
      focus(0)
    } else if (0..<reach).contains(focused + delta) {
      focus(focused + delta)
    }
    return true
  }

  private mutating func focus(_ index: Int) {
    focused = index
    if !question.allowsMultiple { chosen = [index] }
  }

  mutating func toggle() -> Bool {
    guard question.allowsMultiple, !question.options.isEmpty else { return false }
    if chosen.remove(focused) == nil { chosen.insert(focused) }
    return true
  }

  mutating func press(_ index: Int) -> Step {
    guard question.options.indices.contains(index) else { return .wait }
    focus(index)
    if question.allowsMultiple {
      _ = toggle()
      return .wait
    }
    return sendChosen()
  }

  mutating func confirm(hasAttachments: Bool = false) -> Step {
    guard !hasAttachments else {
      return .refuse(String(localized: "Answer this question with text or one of its options."))
    }
    guard words.isEmpty else {
      if question.allowsCustom { return .answer(.choices([words])) }
      if question.takesWordsAsRefusal { return .answer(question.refusing(with: words)) }
      return question.kind == .plan
        ? .message : .refuse(String(localized: "Choose one of the offered options."))
    }
    guard !chosen.isEmpty, !question.options.isEmpty else {
      return .refuse(String(localized: "Choose at least one option."))
    }
    return sendChosen()
  }

  private mutating func sendChosen() -> Step {
    guard sent == nil else { return .wait }
    let values = chosen.sorted().map { question.options[$0].value }
    let answer = !words.isEmpty && values == [question.planWordsOption?.value]
      ? question.refusing(with: words) : question.answer(choosing: values)
    guard let answer else { return .wait }
    if question.kind != .question { sent = chosen.min() }
    return .answer(answer)
  }

  mutating func settle() { sent = nil }
}
