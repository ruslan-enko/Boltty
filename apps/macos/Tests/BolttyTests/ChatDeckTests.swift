import XCTest
@testable import Boltty

final class ChatDeckTests: XCTestCase {
  private let start = Date(timeIntervalSince1970: 1_000)

  private func read(_ id: String, _ file: String) -> AgentActivity {
    AgentActivity(id: id, name: "Read", state: .completed, files: [file], kind: .read)
  }

  private func thought(_ id: String, seconds: TimeInterval? = nil) -> AgentActivity {
    var made = AgentActivityGroup.thought(id: id, text: "Where rows get their size")
    if let seconds {
      made.startedAt = start
      made.endedAt = start.addingTimeInterval(seconds)
    }
    return made
  }

  func testSameKindStepsMergeIntoOneEdgeWithACount() {
    let deck = ChatDeck(work: [read("a", "/x/A.swift"), read("b", "/x/B.swift"), read("c", "/x/C.swift")])
    XCTAssertEqual(deck.edges.map(\.text), ["Read 3 files"])
    XCTAssertEqual(deck.edges.first?.kind, .read)
  }

  func testTheOldestFoldIntoTheBackEdgePastTwo() {
    let search = AgentActivity(
      id: "s", name: "Grep", summary: "Searched previewActivity", state: .completed, kind: .search)
    let edit = AgentActivity(
      id: "e", name: "Edit", summary: "Edited PaletteActivityRowView.swift", state: .completed,
      diff: FileDiff(lines: "-a\n+b", added: 12, removed: 4), kind: .edit)
    let deck = ChatDeck(work: [thought("t", seconds: 6), read("a", "/A"), read("b", "/B"), search, edit])
    XCTAssertEqual(deck.edges.count, 2)
    XCTAssertEqual(deck.edges[0].text, "Thought 6s · Read 2 files · Searched previewActivity")
    XCTAssertTrue(deck.edges[0].leadsWithThought)
    XCTAssertEqual(deck.edges[1].text, "Edited PaletteActivityRowView.swift +12 \u{2212}4")
  }

  func testTheRunningStepIsNowAndNotAnEdge() {
    let command = AgentActivity(
      id: "c", name: "Bash", summary: "Running the palette tests", state: .running, kind: .command,
      input: "swift test --filter Palette")
    let deck = ChatDeck(work: [read("a", "/A"), command])
    XCTAssertEqual(deck.now, .working(command))
    XCTAssertEqual(deck.past.map(\.id), ["a"])
    XCTAssertEqual(deck.edges.map(\.text), ["Read A"])
  }

  func testAThoughtLastIsThinkingUnderItsTitle() {
    let deck = ChatDeck(work: [read("a", "/A"), thought("t")])
    guard case let .thinking(_, title, _) = deck.now else { return XCTFail("thinking") }
    XCTAssertEqual(title, "Where rows get their size")
    XCTAssertEqual(deck.past.map(\.id), ["a"])
  }

  func testAFailedLastStepIsNow() {
    let failed = AgentActivity(id: "f", name: "Bash", summary: "Ran the palette tests", state: .failed, kind: .command)
    XCTAssertEqual(ChatDeck(work: [failed]).now, .failed(failed))
  }

  func testWorkThatEndedLeavesTheAgentThinking() {
    let deck = ChatDeck(work: [read("a", "/A")])
    XCTAssertEqual(deck.now, .thinking(id: nil, title: nil, prose: nil))
    XCTAssertEqual(deck.past.count, 1)
  }

  func testAPlanIsNoStep() {
    let plan = AgentPlan.activity(id: "p", steps: [PlanStep(text: "Run the tests", status: .pending)])
    XCTAssertTrue(ChatDeck(work: [read("a", "/A"), plan]).past.allSatisfy { $0.plan == nil })
  }
}
