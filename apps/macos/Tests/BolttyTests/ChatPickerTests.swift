@testable import Boltty
import XCTest

final class ChatPickerTests: XCTestCase {
  private let still = CGPoint(x: 10, y: 10)

  private func picker(_ items: [BolttyAISessionItem], listed: [AgentId] = []) -> ChatPicker {
    var picker = ChatPicker()
    picker.setListed(listed)
    picker.update(items, transcripts: [:])
    return picker
  }

  private func current(_ item: BolttyAISessionItem) -> BolttyAISessionItem {
    BolttyAISessionItem(
      id: item.id, title: item.title, subtitle: item.subtitle, agent: item.agent,
      isCurrent: true, updatedAt: item.updatedAt)
  }

  func testOpeningSelectsTheCurrentChatElseTheFirst() {
    let newer = BolttyAISessionItem.row("newer")
    let older = BolttyAISessionItem.row("older")
    var plain = picker([newer, older])
    plain.open()
    XCTAssertEqual(plain.selectedID, newer.id)

    var withCurrent = picker([newer, current(older)])
    withCurrent.open()
    XCTAssertEqual(withCurrent.selectedID, older.id)
  }

  func testAnOpenListHoldsItsOrderAndANewChatComesFirst() {
    let a = BolttyAISessionItem.row("a")
    let b = BolttyAISessionItem.row("b")
    var picker = picker([a, b])
    picker.open()
    let fresh = BolttyAISessionItem.row("fresh")
    picker.update([fresh, b, a], transcripts: [:])
    XCTAssertEqual(picker.rows.map(\.id), [fresh.id, a.id, b.id])

    picker.close()
    picker.update([b, a], transcripts: [:])
    picker.open()
    XCTAssertEqual(picker.rows.map(\.id), [b.id, a.id])
  }

  func testTheSelectionStaysOnItsChatWhenTheListChanges() {
    let a = BolttyAISessionItem.row("a")
    let b = BolttyAISessionItem.row("b")
    var picker = picker([a, b])
    picker.open()
    _ = picker.move(by: 1, pointer: still)
    XCTAssertEqual(picker.selectedID, b.id)
    picker.update([BolttyAISessionItem.row("new"), a, b], transcripts: [:])
    XCTAssertEqual(picker.selectedID, b.id)
    picker.update([a], transcripts: [:])
    XCTAssertEqual(picker.selectedID, a.id)
  }

  func testMovingStopsAtTheEndsAndSaysWhatItReached() {
    let rows = (0..<4).map { BolttyAISessionItem.row("row \($0)") }
    var picker = picker(rows)
    picker.open()
    XCTAssertTrue(picker.isAtTop)
    XCTAssertNil(picker.move(by: -1, pointer: still))
    XCTAssertEqual(picker.move(by: 10, pointer: still)?.id, rows[3].id)
    XCTAssertNil(picker.move(by: 1, pointer: still))
    XCTAssertEqual(picker.highlight(at: 0, pointer: still)?.id, rows[0].id)
    XCTAssertTrue(picker.isAtTop)
  }

  func testTabsFilterByAgentAndWalkAllThenEachListedAgent() {
    let claude = BolttyAISessionItem.row("c", .claude)
    let codex = BolttyAISessionItem.row("x", .codex)
    var picker = picker([claude, codex], listed: [.claude, .codex])
    picker.open()
    XCTAssertNil(picker.tab)
    XCTAssertTrue(picker.showsFaces)
    XCTAssertEqual(picker.rows.count, 2)

    XCTAssertTrue(picker.stepTab(by: 1, pointer: still))
    XCTAssertEqual(picker.tab, .claude)
    XCTAssertEqual(picker.rows.map(\.id), [claude.id])
    XCTAssertTrue(picker.stepTab(by: 1, pointer: still))
    XCTAssertEqual(picker.tab, .codex)
    XCTAssertFalse(picker.stepTab(by: 1, pointer: still))
    XCTAssertEqual(picker.tabs.map(\.agent), [.claude, .codex])
  }

  func testOneListedAgentIsItsOwnTabAndHidesTheOthersChats() {
    let claude = BolttyAISessionItem.row("c", .claude)
    let codex = BolttyAISessionItem.row("x", .codex)
    var picker = picker([claude, codex], listed: [.claude])
    picker.open()
    XCTAssertEqual(picker.tab, .claude)
    XCTAssertEqual(picker.rows.map(\.id), [claude.id])
    XCTAssertFalse(picker.stepTab(by: -1, pointer: still))
  }

  func testTheListOpensOnAllAndAChosenTabHoldsThroughUpdates() {
    let claude = BolttyAISessionItem.row("c", .claude)
    let codex = BolttyAISessionItem.row("x", .codex)
    var picker = picker([codex])
    picker.open()
    XCTAssertNil(picker.tab)
    picker.update([codex, claude], transcripts: [:])
    XCTAssertEqual(picker.rows.count, 2, "All is every agent")

    XCTAssertTrue(picker.choose(tab: .codex))
    XCTAssertFalse(picker.choose(tab: .codex), "radio, not a toggle")
    picker.update([codex, claude, BolttyAISessionItem.row("c2", .claude)], transcripts: [:])
    XCTAssertEqual(picker.tab, .codex)
    XCTAssertEqual(picker.rows.map(\.id), [codex.id])
  }

  func testTheTabOutlivesClosingTheList() {
    var picker = picker([BolttyAISessionItem.row("c", .claude)], listed: [.claude, .codex])
    picker.open()
    _ = picker.stepTab(by: 1, pointer: still)
    picker.close()
    picker.open()
    XCTAssertEqual(picker.tab, .claude)
  }

  func testSearchingDropsTheDaysAndFindsByTitle() {
    let report = BolttyAISessionItem.row("Quarterly report")
    let login = current(BolttyAISessionItem.row("Fix login"))
    var picker = picker([report, login])
    picker.open()
    XCTAssertFalse(picker.sections.isEmpty)
    picker.search("report", keepingSelection: false)
    XCTAssertTrue(picker.sections.isEmpty)
    XCTAssertFalse(picker.showsFaces)
    XCTAssertEqual(picker.rows.map(\.id), [report.id])
    picker.search("", keepingSelection: false)
    XCTAssertEqual(picker.selectedID, report.id, "a search starts at the top, not at the current chat")
  }

  func testAStillPointerDoesNotTakeTheSelectionFromTheKeyboard() {
    let a = BolttyAISessionItem.row("a")
    let b = BolttyAISessionItem.row("b")
    var picker = picker([a, b])
    picker.open()
    _ = picker.move(by: 1, pointer: still)
    XCTAssertTrue(picker.hoverIsQuiet)
    XCTAssertFalse(picker.hover(a.id, pointer: still))
    XCTAssertEqual(picker.selectedID, b.id)

    XCTAssertTrue(picker.hover(a.id, pointer: CGPoint(x: 40, y: 10)))
    XCTAssertFalse(picker.hoverIsQuiet)
    XCTAssertEqual(picker.selectedID, a.id)
  }

  func testLeavingAChatReturnsToItsRowOnce() {
    let a = BolttyAISessionItem.row("a")
    let b = BolttyAISessionItem.row("b")
    var picker = picker([a, b])
    picker.enteredChat(b.id)
    XCTAssertNil(picker.returnTo, "a chat opened with the list shut has no row to return to")
    picker.open()
    picker.enteredChat(b.id)
    picker.close()
    XCTAssertEqual(picker.takeReturn(), b.id)
    XCTAssertNil(picker.takeReturn())
    picker.open()
    XCTAssertTrue(picker.reselect(b.id))
    XCTAssertEqual(picker.selectedID, b.id)
  }

  func testClosingForgetsTheSelection() {
    var picker = picker([BolttyAISessionItem.row("a")])
    picker.open()
    picker.close()
    XCTAssertNil(picker.selectedID)
    XCTAssertTrue(picker.rows.isEmpty)
  }
}
