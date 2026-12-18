import Foundation

struct DictationTake {
  enum Change {
    case none
    case replaceTail(from: Int, with: String)
    case setDraft(PromptDraft)
  }

  let before: PromptDraft
  private(set) var prefixLength: Int
  private(set) var isInterrupted = false
  private var expected: String
  private var applied: String?

  init(draft: PromptDraft, fieldText: String) {
    before = draft
    prefixLength = (fieldText as NSString).length
    expected = fieldText
  }

  mutating func change(for transcript: String, fieldText: String) -> Change {
    guard !isInterrupted, fieldText == expected, transcript != applied else { return .none }
    applied = transcript
    let document = fieldText as NSString
    guard document.length >= prefixLength else {
      var draft = before
      draft.append(text: transcript)
      return .setDraft(draft)
    }
    let common = document.substring(from: prefixLength).commonPrefix(with: transcript)
    return .replaceTail(
      from: prefixLength + (common as NSString).length,
      with: String(transcript.dropFirst(common.count)))
  }

  mutating func settle(on fieldText: String) {
    expected = fieldText
  }

  mutating func interrupts(_ fieldText: String) -> Bool {
    guard !isInterrupted, fieldText != expected else { return false }
    isInterrupted = true
    return true
  }

  mutating func restart(fieldText: String) {
    applied = nil
    prefixLength = (fieldText as NSString).length
  }
}
