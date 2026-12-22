import XCTest
@testable import Boltty

@MainActor
final class ChatListViewTests: XCTestCase {
  private func makeList(_ items: [BolttyAISessionItem]) -> ChatListView {
    let list = ChatListView()
    list.frame = NSRect(x: 0, y: 0, width: 500, height: 500)
    list.picker.update(items, transcripts: [:])
    list.picker.open()
    list.show(.pages(hasFoot: true, agent: nil))
    list.layoutSubtreeIfNeeded()
    return list
  }

  func testTheListSaysWhatHappenedAndLeavesItToThePanel() {
    let list = makeList([.row("first", .claude), .row("second", .codex)])
    var changed = 0
    var spoken: [String] = []
    list.onEvent = { event in
      switch event {
      case .changed: changed += 1
      case .announce(let words): spoken.append(words)
      default: break
      }
    }
    list.setAllFolders(collapsed: true)
    XCTAssertEqual(changed, 1)
    list.stepPage(by: 1)
    XCTAssertEqual(list.picker.page, .automations)
    XCTAssertEqual(changed, 2)
    XCTAssertEqual(spoken, [HistoryPage.automations.title])
  }

  func testARowKeepsItsViewAcrossUpdates() throws {
    let chat = BolttyAISessionItem.row("first", .claude)
    let list = makeList([chat])
    let row = try XCTUnwrap(list.rowViewsForTesting.first)
    list.picker.update([chat, .row("second", .codex)], transcripts: [:])
    list.show(.pages(hasFoot: true, agent: nil))
    XCTAssertTrue(list.rowViewsForTesting.contains { $0 === row })
  }

  func testClosingLetsTheRowsGo() {
    let list = makeList([.row("first", .claude)])
    list.close()
    XCTAssertFalse(list.picker.isOpen)
    XCTAssertTrue(list.stackForTesting.arrangedSubviews.isEmpty)
  }
}
