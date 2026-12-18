import XCTest
@testable import Boltty

final class DictationTakeTests: XCTestCase {
  func testHeardWordsFollowWhatWasTyped() {
    var take = DictationTake(draft: PromptDraft("Fix "), fieldText: "Fix ")
    guard case .replaceTail(let start, let tail) = take.change(for: "the bug", fieldText: "Fix ") else {
      return XCTFail("the words go after what was typed")
    }
    XCTAssertEqual(start, 4)
    XCTAssertEqual(tail, "the bug")
  }

  func testARevisedResultChangesOnlyItsTail() {
    var take = DictationTake(draft: PromptDraft(), fieldText: "")
    _ = take.change(for: "the bag", fieldText: "")
    take.settle(on: "the bag")
    guard case .replaceTail(let start, let tail) = take.change(for: "the bug", fieldText: "the bag") else {
      return XCTFail("a revision replaces the tail")
    }
    XCTAssertEqual(start, 5)
    XCTAssertEqual(tail, "ug")
  }

  func testARepeatedResultChangesNothing() {
    var take = DictationTake(draft: PromptDraft(), fieldText: "")
    _ = take.change(for: "hello", fieldText: "")
    take.settle(on: "hello")
    guard case .none = take.change(for: "hello", fieldText: "hello") else {
      return XCTFail("the same words are not set again")
    }
  }

  func testTypingOverHeardWordsEndsTheTake() {
    var take = DictationTake(draft: PromptDraft(), fieldText: "")
    _ = take.change(for: "hello", fieldText: "")
    take.settle(on: "hello")
    XCTAssertFalse(take.interrupts("hello"))
    XCTAssertTrue(take.interrupts("hello!"))
    XCTAssertFalse(take.interrupts("hello!!"), "it ends once")
    guard case .none = take.change(for: "hello there", fieldText: "hello!") else {
      return XCTFail("an interrupted take writes nothing more")
    }
  }
}
