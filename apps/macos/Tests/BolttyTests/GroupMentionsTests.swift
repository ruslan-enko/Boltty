import XCTest
@testable import Boltty

final class GroupMentionsTests: XCTestCase {
  private let members = ["claude", "codex", "antigravity", "opencode"]

  private func errands(_ text: String) -> [String] {
    GroupMentions(text, members: members).errands.map { "\($0.to): \($0.words)" }
  }

  func testEachNamedAgentGetsOnlyItsOwnWords() {
    XCTAssertEqual(
      errands("@Claude fix the login @Antigravity draw the pictures"),
      ["claude: fix the login", "antigravity: draw the pictures"])
    XCTAssertEqual(
      errands("@Claude полагодь вхід\n@Codex, напиши тести"), ["claude: полагодь вхід", "codex: напиши тести"])
  }

  func testWordsBeforeTheFirstNameAreForAllOfThem() {
    XCTAssertEqual(
      errands("The shop breaks on Safari.\n@Claude fix it @Codex test it"),
      ["claude: The shop breaks on Safari.\n\nfix it", "codex: The shop breaks on Safari.\n\ntest it"])
    XCTAssertEqual(errands("Fix this @Claude"), ["claude: Fix this"])
  }

  func testNamesSideBySideShareTheWords() {
    XCTAssertEqual(errands("@Claude @Codex review this"), ["claude: review this", "codex: review this"])
    XCTAssertEqual(errands("@Claude і @Codex перевірте це"), ["claude: перевірте це", "codex: перевірте це"])
  }

  func testAnAgentNamedTwiceGetsOneTask() {
    XCTAssertEqual(
      errands("@Claude fix it @Codex test it @Claude then commit"), ["claude: fix it\n\nthen commit", "codex: test it"])
  }

  func testOnlyAWholeNameAtAWordsStartIsAName() {
    for text in ["me@claude.ai", "@claudette hello", "@claude/readme.md", "@someone hello", "no names"] {
      XCTAssertEqual(errands(text), [], text)
    }
    XCTAssertEqual(errands("@claude code review"), ["claude: review"])
    XCTAssertEqual(errands("Ask @Codex."), ["codex: Ask"])
  }

  func testANameWithNothingToDoIsNoTask() {
    XCTAssertEqual(errands("@Claude"), [])
    XCTAssertEqual(errands("@Claude fix it @Codex"), ["claude: fix it"])
  }

  func testAChosenNameStartsALineOnceTheLineHasATask() {
    func placed(_ text: String, _ query: String) -> String {
      let at = (text as NSString).length
      let whole = text + query
      let place = GroupMentions.placing("codex", at: NSRange(location: at, length: (query as NSString).length), in: whole, members: members)
      return (whole as NSString).replacingCharacters(in: place.range, with: place.text)
    }
    XCTAssertEqual(placed("", "@co"), "@Codex ")
    XCTAssertEqual(placed("@Claude fix it ", "@"), "@Claude fix it\n@Codex ")
    XCTAssertEqual(placed("@Claude ", "@"), "@Claude @Codex ")
    XCTAssertEqual(placed("@Claude and ", "@"), "@Claude and @Codex ")
    XCTAssertEqual(placed("Fix this ", "@"), "Fix this @Codex ")
    XCTAssertEqual(placed("@Claude fix it\n", "@"), "@Claude fix it\n@Codex ")
  }

  func testTheCaretGoesBackToTheEndOfAnAgentsTask() {
    let text = "@Claude fix it\n@Codex test it"
    let mentions = GroupMentions(text, members: members)
    XCTAssertEqual(mentions.end(of: "claude"), 14)
    XCTAssertEqual(mentions.end(of: "codex"), (text as NSString).length)
    XCTAssertNil(mentions.end(of: "opencode"))
  }
}
