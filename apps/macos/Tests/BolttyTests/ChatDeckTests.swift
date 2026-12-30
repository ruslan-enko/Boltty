import XCTest
@testable import Boltty

final class ChatDeckTests: XCTestCase {

  private let steps = [
    PlanStep(text: "Read the rows", status: .completed),
    PlanStep(text: "Run the palette tests", status: .inProgress),
    PlanStep(text: "Edit the row view", status: .pending),
    PlanStep(text: "Run the tests again", status: .pending),
    PlanStep(text: "Update the snapshot tests", status: .pending),
    PlanStep(text: "Write a changelog line", status: .pending),
  ]

  @MainActor
  func testTheOpenedLineLeavesWhatIsDoneToItsLastStep() {
    let deck = PaletteDeckView(frame: NSRect(x: 0, y: 0, width: 400, height: 40))
    let work = [AgentActivity(id: "t1", name: "bash", summary: "npm test", state: .running, startedAt: Date())]
    deck.apply(work: work, hostsQuestion: false)
    XCTAssertTrue(deck.textForTesting.hasPrefix("Running npm test"), deck.textForTesting)
    deck.toggleDone()
    XCTAssertTrue(deck.textForTesting.hasPrefix("Working "), deck.textForTesting)
    deck.apply(work: work, hostsQuestion: false, said: "Retrying: the servers are busy")
    XCTAssertTrue(deck.textForTesting.hasPrefix("Retrying"), "no step says what the CLI says of the turn")
  }

  func testThePlanListsWhatIsNotStartedThreeAtATime() {
    let plan = DeckPlan(steps: steps)
    XCTAssertEqual(plan.shown, ["Edit the row view", "Run the tests again", "Update the snapshot tests"])
    XCTAssertEqual(plan.hiddenCount, 1)
  }

  func testDroppingAStepSaysSoInOnePlainMessage() {
    var plan = DeckPlan(steps: steps)
    XCTAssertEqual(plan.drop("Update the snapshot tests"), "Skip the step 'Update the snapshot tests'.")
    XCTAssertTrue(plan.shown.contains("Update the snapshot tests"), "it stays, struck, for a beat")
    plan.forget("Update the snapshot tests")
    XCTAssertFalse(plan.order.contains("Update the snapshot tests"))
    XCTAssertNil(plan.drop("Update the snapshot tests"))
  }

  func testMovingAStepSaysWhereItGoes() {
    var plan = DeckPlan(steps: steps)
    XCTAssertEqual(
      plan.move("Run the tests again", before: "Edit the row view"),
      "Do 'Run the tests again' before 'Edit the row view'.")
    XCTAssertEqual(plan.order.prefix(2), ["Run the tests again", "Edit the row view"])
    XCTAssertEqual(
      plan.move("Run the tests again", after: "Write a changelog line"),
      "Do 'Run the tests again' after 'Write a changelog line'.")
    XCTAssertEqual(plan.order.last, "Run the tests again")
  }

  func testAStepMovedByTheKeysSkipsWhatWasDropped() {
    var plan = DeckPlan(steps: steps)
    XCTAssertEqual(plan.neighbour(of: "Edit the row view", by: 1), "Run the tests again")
    XCTAssertNil(plan.neighbour(of: "Edit the row view", by: -1))
    _ = plan.drop("Run the tests again")
    XCTAssertEqual(plan.neighbour(of: "Edit the row view", by: 1), "Update the snapshot tests")
  }

  func testANoteSaysWhichStepItIsForAndWhetherItWent() {
    var plan = DeckPlan(steps: steps)
    XCTAssertEqual(
      plan.note("keep the 11 pt caption", on: "Edit the row view", delivered: true),
      "For the step 'Edit the row view': keep the 11 pt caption.")
    XCTAssertEqual(plan.notes["Edit the row view"], DeckPlan.Note(text: "keep the 11 pt caption", delivered: true))
    XCTAssertNil(plan.note("  ", on: "Edit the row view", delivered: false))
    XCTAssertNil(plan.note("words", on: "No such step", delivered: false))
  }

  func testTheAgentsNextPlanReplacesTheListAndKeepsNotesOnStepsStillThere() {
    var plan = DeckPlan(steps: steps)
    _ = plan.note("keep it short", on: "Run the tests again", delivered: false)
    _ = plan.move("Write a changelog line", before: "Edit the row view")
    var next = steps
    next[2].status = .completed
    let carried = plan.carriedOver(to: DeckPlan(steps: next))
    XCTAssertEqual(carried.shown.first, "Run the tests again", "the agent's own order comes back")
    XCTAssertEqual(carried.notes["Run the tests again"]?.text, "keep it short")
  }

  func testClaudeCodesTodoListIsAPlan() throws {
    let block = try XCTUnwrap(JSONObject(line: """
      {"type":"tool_use","id":"toolu_1","name":"TodoWrite","input":{"todos":[
        {"content":"Read the rows","status":"completed","activeForm":"Reading the rows"},
        {"content":"Run the tests","status":"in_progress","activeForm":"Running the tests"},
        {"content":"Write a changelog line","status":"pending","activeForm":"Writing it"}]}}
      """))
    guard case let .activity(row)? = ClaudeCodeFrames.toolUse(block, state: .running, at: Date(), planAsText: false)
    else { return XCTFail("an activity") }
    XCTAssertEqual(row.plan?.map(\.status), [.completed, .inProgress, .pending])
    XCTAssertEqual(DeckPlan(steps: row.plan ?? []).shown, ["Write a changelog line"])
  }
}

final class FileDiffTests: XCTestCase {
  func testClaudeCodesPatchGivesTheEditItsPlaceInTheFile() throws {
    let block = try XCTUnwrap(JSONObject(line: Data(#"{"type":"tool_result","tool_use_id":"t1","content":"ok"}"#.utf8)))
    let meta = try XCTUnwrap(JSONObject(line: Data(#"""
    {"filePath":"/p/a.py","oldString":"b","newString":"c","structuredPatch":[
     {"oldStart":41,"oldLines":2,"newStart":41,"newLines":2,"lines":[" a","-b","+c"]},
     {"oldStart":80,"oldLines":1,"newStart":80,"newLines":2,"lines":[" x","+y","\\ No newline at end of file"]}]}
    """#.utf8)))
    let step = try XCTUnwrap(ClaudeCodeFrames.toolResult(block, meta: meta, at: Date()))

    XCTAssertEqual(step.diff?.lines, " a\n-b\n+c\n@@\n x\n+y")
    XCTAssertEqual(step.diff?.hunks, [FileDiff.Hunk(old: 41, new: 41), FileDiff.Hunk(old: 80, new: 80)])
    XCTAssertEqual(step.diff?.added, 2)
    XCTAssertEqual(step.diff?.isNewFile, false)
  }

  func testAFileClaudeCodeWroteForTheFirstTimeIsNew() throws {
    let block = try XCTUnwrap(JSONObject(line: Data(#"{"type":"tool_result","tool_use_id":"t1","content":"ok"}"#.utf8)))
    let meta = try XCTUnwrap(JSONObject(line: Data(
      #"{"type":"create","filePath":"/p/a.py","content":"x\ny\n","structuredPatch":[]}"#.utf8)))
    let diff = try XCTUnwrap(ClaudeCodeFrames.toolResult(block, meta: meta, at: Date())?.diff)

    XCTAssertTrue(diff.isNewFile)
    XCTAssertEqual(diff.lines, "+x\n+y")
  }

  func testAUnifiedPatchKeepsTheLinesItStartsAt() {
    let diff = FileDiff.unified("@@ -12,2 +14,3 @@ func a()\n x\n+y\n")
    XCTAssertEqual(diff?.hunks, [FileDiff.Hunk(old: 12, new: 14)])
    XCTAssertNil(FileDiff.unified("@@\n x\n+y\n")?.hunks, "a patch with no numbers claims none")
  }

  func testARemovedLineThatLooksLikeAFileHeaderIsStillALine() {
    let diff = FileDiff.unified(
      "Index: a.sql\n===\n--- a.sql\n+++ a.sql\n@@ -4,3 +4,2 @@\n select 1;\n--- old note\n select 2;\n@@ -9 +8 @@\n-a\n+b")
    XCTAssertEqual(diff?.lines, " select 1;\n--- old note\n select 2;\n@@\n-a\n+b")
    XCTAssertEqual(diff?.removed, 2)
    XCTAssertEqual(diff?.hunks, [.init(old: 4, new: 4), .init(old: 9, new: 8)])
  }

  func testAFileWithWindowsLineEndsIsReadLineByLine() {
    let diff = FileDiff.between("a\r\nb\r\nc\r\n", "a\r\nB\r\nc\r\n")
    XCTAssertEqual(diff?.lines, " a\n-b\n+B\n c")
  }

  func testOpenCodesPatchGivesTheEditItsPlaceInTheFile() throws {
    let metadata = try JSONDecoder().decode(JSONValue.self, from: Data(
      #"{"files":[{"file":"a.py","status":"modified","additions":1,"deletions":1,"patch":"Index: a.py\n===\n--- a.py\n+++ a.py\n@@ -389,3 +389,3 @@\n a\n-b\n+c\n d\n"}]}"#.utf8))
    let diff = OpenCodeMapper.diff(in: metadata)
    XCTAssertEqual(diff?.lines, " a\n-b\n+c\n d")
    XCTAssertEqual(diff?.hunks, [.init(old: 389, new: 389)])
    XCTAssertNil(OpenCodeMapper.diff(in: nil))
  }

  func testAntigravitysAnswerGivesTheEditItsPlaceInTheFile() {
    let input = JSONObject(["TargetFile": "/tmp/a.py", "TargetContent": "b", "ReplacementContent": "c", "StartLine": 1])
    let answer = "The following changes were made by the replace_file_content tool to: /tmp/a.py\n[diff_block_start]\n@@ -9,3 +9,3 @@\n a\n-b\n+c\n d\n[diff_block_end]\n\nPlease note"
    let placed = AntigravityTranscript.diff(ofTool: "replace_file_content", input: input, answer: answer)
    XCTAssertEqual(placed?.lines, " a\n-b\n+c\n d")
    XCTAssertEqual(placed?.hunks, [.init(old: 9, new: 9)])
    let bare = AntigravityTranscript.diff(ofTool: "replace_file_content", input: input, answer: nil)
    XCTAssertEqual(bare?.lines, "-b\n+c")
    XCTAssertNil(bare?.hunks, "with no patch the place is not known")
    let made = AntigravityTranscript.diff(
      ofTool: "write_to_file", input: JSONObject(["TargetFile": "/tmp/a.py", "CodeContent": "x\ny\n"]),
      answer: "Created file file:///tmp/a.py with requested content.")
    XCTAssertEqual(made?.added, 2)
    XCTAssertEqual(made?.isNewFile, true)
  }

  func testAntigravitysEditFileCallsNameTheirFileAndPlace() {
    let input = JSONObject(["Path": "/tmp/a.py", "Target": "a\nb\nc\nd\ne", "Replacement": "a\nb\nc\nd\nE"])
    XCTAssertEqual(AntigravityTranscript.described(input).files, ["/tmp/a.py"])
    let one = AntigravityTranscript.diff(
      ofTool: "edit_file", input: input,
      answer: "Made 1 replacement in /tmp/a.py starting at line 136 (+1/-1 lines).")
    XCTAssertEqual(one?.lines, " c\n d\n-e\n+E")
    XCTAssertEqual(one?.hunks, [.init(old: 138, new: 138)])
    let several = AntigravityTranscript.diff(
      ofTool: "edit_file",
      input: JSONObject(["Path": "/tmp/a.py", "Edits": [
        ["Target": "a", "Replacement": "b"], ["Target": "c", "Replacement": "d"],
      ]]),
      answer: "Applied 2 edits (2 replacements) in /tmp/a.py (+2/-2 lines).")
    XCTAssertEqual(several?.lines, "-a\n+b\n@@\n-c\n+d")
    XCTAssertNil(several?.hunks)
    let made = AntigravityTranscript.diff(
      ofTool: "write_file", input: JSONObject(["Path": "/tmp/b.py", "Content": "x\n"]), answer: "Created file.")
    XCTAssertEqual(made?.isNewFile, true)
  }

  func testGroksFinishedEditSaysWhereItStands() throws {
    let bare = JSONObject(["type": "diff", "path": "/tmp/a.py", "oldText": "a\nb", "newText": "a\nc"])
    XCTAssertNil(ACPToolCall.diff(of: bare)?.hunks, "while it runs the place is not known")
    let done = JSONObject(["type": "diff", "path": "/tmp/a.py", "oldText": "a\nb", "newText": "a\nc", "_meta": [
      "details": [["old_string": "a\nb", "old_line": 42, "new_string": "a\nc", "new_line": 44]],
    ]])
    XCTAssertEqual(ACPToolCall.diff(of: done)?.lines, " a\n-b\n+c")
    XCTAssertEqual(ACPToolCall.diff(of: done)?.hunks, [.init(old: 42, new: 44)])
    let made = JSONObject(["type": "diff", "path": "/tmp/b.py", "oldText": "", "newText": "x\ny", "_meta": [
      "details": [["old_string": "", "old_line": 1, "new_string": "x\ny", "new_line": 1]],
    ]])
    XCTAssertEqual(ACPToolCall.diff(of: made)?.isNewFile, true)
  }

  func testAReReadThatKnowsNoPlaceKeepsTheOneSeenLive() throws {
    func reply(_ id: String, _ step: String, at place: FileDiff.Hunk?, new: String = "c") -> ConversationMessage {
      ConversationMessage(id: id, role: .agent, createdAt: Date(), parts: [.activity(AgentActivity(
        id: step, name: "search_replace", state: .completed, diff: FileDiff.between("a\nb", "a\n" + new, at: place)))])
    }
    func hunks(_ messages: [ConversationMessage]) -> [FileDiff.Hunk]? {
      guard case let .activity(step)? = messages.first?.parts.first else { return nil }
      return step.diff?.hunks
    }
    let live = [reply("r1", "r1-call-7", at: .init(old: 42, new: 42))]
    XCTAssertEqual(
      hunks(ConversationMessage.keepingEditPlaces([reply("g3", "call-7", at: nil)], seenIn: live)), [.init(old: 42, new: 42)])
    XCTAssertNil(hunks(ConversationMessage.keepingEditPlaces([reply("g3", "call-8", at: nil)], seenIn: live)))
    XCTAssertNil(
      hunks(ConversationMessage.keepingEditPlaces([reply("g3", "call-7", at: nil, new: "d")], seenIn: live)),
      "another change is not that one")
  }

  func testEditsOfOneFileJoinedKeepEachPlace() {
    let first = FileDiff.unified("@@ -3 +3 @@\n-a\n+b\n")!
    let second = FileDiff.unified("@@ -30 +31 @@\n-c\n+d\n")!
    XCTAssertEqual(FileDiff.joined([first, second])?.hunks, [FileDiff.Hunk(old: 3, new: 3), FileDiff.Hunk(old: 30, new: 31)])
    XCTAssertNil(FileDiff.joined([first, FileDiff.between("x", "y")!])?.hunks)
  }
}
