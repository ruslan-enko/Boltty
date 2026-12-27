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

  func testAChoiceIsThePersonsOnceWalkedToOrPointedAt() {
    let a = BolttyAISessionItem.row("a")
    let b = BolttyAISessionItem.row("b")
    var picker = picker([a, b])
    picker.open()
    XCTAssertTrue(picker.isFirstChoice)
    XCTAssertNotNil(picker.move(by: 1, pointer: still))
    XCTAssertFalse(picker.isFirstChoice)

    picker.close()
    picker.open()
    XCTAssertTrue(picker.isFirstChoice)
    XCTAssertTrue(picker.hover(.chat(a.id), pointer: CGPoint(x: 40, y: 40)))
    XCTAssertFalse(picker.isFirstChoice)
    XCTAssertFalse(picker.hover(.chat(a.id), pointer: CGPoint(x: 41, y: 40)))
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
    XCTAssertFalse(picker.isAtTop, "the folder's heading stands over the first chat")
    XCTAssertEqual(picker.move(by: -1, pointer: still), .folder(AgentHistory.folderID("")))
    XCTAssertTrue(picker.isAtTop)
    XCTAssertNil(picker.move(by: -1, pointer: still))
    XCTAssertEqual(picker.move(by: 10, pointer: still), .chat(rows[3].id))
    XCTAssertNil(picker.move(by: 1, pointer: still))
    XCTAssertEqual(picker.moveToEnd(last: false, pointer: still), .chat(rows[0].id))
    XCTAssertEqual(picker.moveToEnd(last: true, pointer: still), .chat(rows[3].id))
    XCTAssertNil(picker.selectedFolder)
  }

  func testTheKeysWalkFoldersAsTheyWalkChats() {
    var work = BolttyAISessionItem.row("work")
    work.workingDirectory = "/p/work"
    var home = BolttyAISessionItem.row("home")
    home.workingDirectory = "/p/home"
    var picker = picker([work, home])
    picker.open()
    let workFolder = AgentHistory.folderID("/p/work")
    let homeFolder = AgentHistory.folderID("/p/home")
    XCTAssertEqual(picker.stops, [.folder(workFolder), .chat(work.id), .folder(homeFolder), .chat(home.id)])
    XCTAssertEqual(picker.move(by: 1, pointer: still), .folder(homeFolder))
    XCTAssertNil(picker.selectedID, "a chosen folder holds the selection alone")
    picker.toggleFolder(homeFolder)
    XCTAssertEqual(picker.selectedFolder, homeFolder, "folding keeps its heading chosen")
    XCTAssertEqual(picker.stops.last, .folder(homeFolder))
    XCTAssertTrue(picker.hover(.chat(work.id), pointer: CGPoint(x: 40, y: 40)))
    XCTAssertNil(picker.selectedFolder)
    XCTAssertTrue(picker.hover(.folder(workFolder), pointer: CGPoint(x: 50, y: 50)))
    XCTAssertEqual(picker.selectedStop, .folder(workFolder))
  }

  func testTheListSortsFoldersAndChatsAsChosen() {
    var b = BolttyAISessionItem.row("Beta")
    b.workingDirectory = "/p/zeta"
    var a = BolttyAISessionItem.row("Alpha")
    a.workingDirectory = "/p/zeta"
    var c = BolttyAISessionItem.row("Gamma")
    c.workingDirectory = "/p/alpha"
    var picker = picker([b, c, a])
    picker.open()
    XCTAssertEqual(picker.sections.map(\.title), ["zeta", "alpha"], "most chats first")
    picker.sort(folders: .name, chats: .name)
    XCTAssertEqual(picker.sections.map(\.title), ["alpha", "zeta"])
    XCTAssertEqual(picker.sections.last?.items.map(\.title), ["Alpha", "Beta"])
    picker.sort(folders: .recent, chats: .recent)
    XCTAssertEqual(picker.sections.map(\.title), ["zeta", "alpha"])
    XCTAssertEqual(picker.sections.first?.items.map(\.title), ["Beta", "Alpha"])
  }

  func testAnAgentNotListedHidesItsChats() {
    let claude = BolttyAISessionItem.row("c", .claude)
    let codex = BolttyAISessionItem.row("x", .codex)
    var picker = picker([claude, codex], listed: [.claude])
    picker.open()
    XCTAssertEqual(picker.rows.map(\.id), [claude.id])
  }

  func testSearchingDropsTheDaysAndFindsByTitle() {
    let report = BolttyAISessionItem.row("Quarterly report")
    let login = current(BolttyAISessionItem.row("Fix login"))
    var picker = picker([report, login])
    picker.open()
    XCTAssertFalse(picker.sections.isEmpty)
    picker.search("report", keepingSelection: false)
    XCTAssertTrue(picker.sections.isEmpty)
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
    XCTAssertFalse(picker.hover(.chat(a.id), pointer: still))
    XCTAssertEqual(picker.selectedID, b.id)

    XCTAssertTrue(picker.hover(.chat(a.id), pointer: CGPoint(x: 40, y: 10)))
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
