import Foundation

struct AskBolttySteps: Equatable {
  struct Step: Equatable {
    var words: String
    var target: AskBolttyPoint
  }

  enum Next: Equatable {
    case ignore
    case wait
    case show(Int)
    case end
  }

  private(set) var steps: [Step] = []
  private(set) var shown = -1
  private(set) var isGuiding = false
  private(set) var waits = false

  mutating func add(_ words: String, target: AskBolttyPoint) -> Int? {
    steps.append(Step(words: words, target: target))
    if !isGuiding {
      isGuiding = true
      waits = true
    }
    return waits && !words.isEmpty && steps.count - 1 == shown + 1 ? steps.count - 1 : nil
  }

  mutating func fillLast(_ words: String) -> (took: Bool, show: Int?) {
    guard !words.isEmpty, let last = steps.indices.last, steps[last].words.isEmpty else {
      return (false, nil)
    }
    steps[last].words = words
    return (true, waits && last == shown + 1 ? last : nil)
  }

  mutating func next(turnIsWorking: Bool) -> Next {
    guard isGuiding, !waits else { return .ignore }
    let next = shown + 1
    guard next < steps.count else {
      guard !turnIsWorking else {
        waits = true
        return .wait
      }
      return .end
    }
    waits = true
    return .show(next)
  }

  mutating func show(_ index: Int) -> Step? {
    guard isGuiding, steps.indices.contains(index) else { return nil }
    guard !steps[index].words.isEmpty else {
      waits = true
      return nil
    }
    waits = false
    shown = index
    return steps[index]
  }

  mutating func turnEnded() -> Bool {
    guard isGuiding else { return true }
    guard waits, shown >= 0, shown + 1 >= steps.count else { return false }
    end()
    return true
  }

  func isShowing(_ index: Int) -> Bool { isGuiding && shown == index }

  mutating func end() {
    isGuiding = false
    waits = false
  }

  mutating func clear() {
    self = AskBolttySteps()
  }
}

struct AskBolttyAnswer: Equatable {
  var text: String
  var failure: MessageFailure?

  static func read(_ messages: ArraySlice<ConversationMessage>) -> AskBolttyAnswer {
    let text = messages
      .filter { $0.role == .agent }
      .map { message in
        message.parts.compactMap { part -> String? in
          if case let .text(text) = part { return text.text }
          return nil
        }
        .joined(separator: "\n\n")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      }
      .filter { !$0.isEmpty }
      .joined(separator: "\n\n")
    let failure = messages.last { $0.failure.map { !$0.isAbort } == true }?.failure
    return AskBolttyAnswer(text: text, failure: failure)
  }
}

struct AskBolttySpokenFeed {
  private var spoken = ""
  private var chunker = SentenceChunker()

  var hasBegun: Bool { !spoken.isEmpty }

  mutating func take(_ answer: String) -> [String] {
    let now = SpokenText.speakable(answer, keepingPoints: true)
    guard now.hasPrefix(spoken), now.count > spoken.count else { return [] }
    let pieces = chunker.append(String(now.dropFirst(spoken.count)))
    spoken = now
    return pieces
  }

  mutating func finish() -> [String] { chunker.finish() }
}
