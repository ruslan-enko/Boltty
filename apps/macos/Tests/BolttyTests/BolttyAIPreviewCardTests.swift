import AppKit
import XCTest
@testable import Boltty

@MainActor
final class BolttyAIRevealGateTests: XCTestCase {
  private func msg(
    _ id: String,
    _ role: ConversationMessage.Role,
    _ text: String,
    done: Bool = true,
    failure: MessageFailure? = nil
  ) -> ConversationMessage {
    ConversationMessage(
      id: id, role: role, createdAt: Date(), completedAt: done ? Date() : nil,
      parts: [.text(TextPart(id: id + "t", kind: .text, text: text))], failure: failure
    )
  }

  private func preview(
    state: AgentReportedState?,
    body: String = "",
    messages: [ConversationMessage] = [],
    question: AgentQuestion? = nil,
    notice: String? = nil,
    retryPrompt: String? = nil
  ) -> BolttyAISessionPreview {
    BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .codex, state: state, body: body,
      question: question, messages: messages, notice: notice, retryPrompt: retryPrompt
    )
  }

  func testARunningTurnStreamsTheParagraphItIsStillWriting() {
    let value = preview(state: .running, messages: [
      msg("u", .user, "Питання"),
      msg("a", .agent, "Пів від", done: false),
    ])

    XCTAssertTrue(value.withholdsAnswer)
    XCTAssertEqual(value.visibleMessages.map(\.id), ["u", "a"], "the unfinished reply grows in its own row")
    XCTAssertEqual(value.visibleMessages.last?.plainText, "Пів від")
  }

  func testAFinishedTurnWithholdsNothing() {
    let value = preview(state: .finished, messages: [
      msg("u", .user, "Питання"),
      msg("a", .agent, "Повна відповідь."),
    ])

    XCTAssertFalse(value.withholdsAnswer)
    XCTAssertEqual(value.visibleMessages.count, 2)
  }

  func testASecondTurnKeepsTheFinishedAnswerOnScreen() {
    let value = preview(state: .running, messages: [
      msg("u1", .user, "Перше питання"),
      msg("a1", .agent, "Перша відповідь."),
      msg("u2", .user, "Друге питання"),
      msg("a2", .agent, "Друга, ще пи", done: false),
    ])

    XCTAssertTrue(value.withholdsAnswer)
    XCTAssertEqual(value.visibleMessages.map(\.id), ["u1", "a1", "u2", "a2"])
  }

  func testAQuestionOpensTheCardEvenMidTurn() {
    let value = preview(
      state: .running,
      messages: [msg("a", .agent, "Мені треба дозвіл", done: false)],
      question: AgentQuestion(
        kind: .permission,
        requestID: "req_1",
        header: "Permission",
        prompt: "Дозволити?",
        options: [.init(label: "Так", detail: nil)],
        allowsMultiple: false,
        allowsCustom: false
      )
    )

    XCTAssertFalse(value.withholdsAnswer)
  }

  func testANoticeOrARetryPromptOpensTheCard() {
    XCTAssertFalse(preview(state: .running, notice: "Session expired").withholdsAnswer)
    XCTAssertFalse(preview(state: .running, retryPrompt: "Try again?").withholdsAnswer)
  }

  func testAFailureMidTurnStopsTheWithholding() {
    let value = preview(state: .running, messages: [
      msg("a", .agent, "Почав", done: false,
          failure: MessageFailure(name: "ProviderError", message: "Connection lost")),
    ])

    XCTAssertFalse(value.withholdsAnswer)
    XCTAssertEqual(value.visibleMessages.count, 1, "nothing is hidden once it has stopped")
  }

  func testOnlyARunningTurnWithholdsAnything() {
    for state: AgentReportedState? in [.finished, .failed, .blocked, nil] {
      XCTAssertFalse(preview(state: state, body: "Щось").withholdsAnswer, "\(String(describing: state))")
    }
  }

  func testAStreamIsCutAtItsLastBlankLineOutsideAFence() {
    func split(_ text: String) -> [String] {
      let cut = StreamingProse.split(text)
      return [cut.closed, cut.open]
    }
    XCTAssertEqual(split(""), ["", ""])
    XCTAssertEqual(split("Partial"), ["", "Partial"])
    XCTAssertEqual(split("One line\nnext line"), ["", "One line\nnext line"],
                   "a single newline does not end a paragraph")
    XCTAssertEqual(split("Перший абзац.\n\nДругий пи"), ["Перший абзац.", "Другий пи"])
    XCTAssertEqual(split("One.\n\nTwo.\n\n"), ["One.\n\nTwo.", ""])
    XCTAssertEqual(split("A.\r\n\r\nB"), ["A.", "B"], "CRLF")
    XCTAssertEqual(split("Intro:\n\n```\ncode\n\nmore"), ["Intro:", "```\ncode\n\nmore"],
                   "a blank line inside an open fence is code, not the end of it")
    XCTAssertEqual(split("```\ncode\n```\n\nNext"), ["```\ncode\n```", "Next"])
    XCTAssertEqual(split("~~~\na\n\nb\n~~~\n\n- item"), ["~~~\na\n\nb\n~~~", "- item"])
    XCTAssertEqual(split("Intro:\n```swift\nlet a = 1\n```\nAfter"), ["Intro:\n```swift\nlet a = 1\n```", "After"],
                   "a closed fence goes up whole, with no blank line after it")
    XCTAssertEqual(split("```\ncode\n```"), ["", "```\ncode\n```"], "the closing line may still be growing")
    XCTAssertEqual(split("```\ncode\n```swift\nmore"), ["", "```\ncode\n```swift\nmore"],
                   "a fence with an info string closes nothing")
  }

  func testTheGrowingParagraphHoldsBackWhatWouldChangeShape() {
    let steady = StreamingProse.steady
    XCTAssertEqual(steady("A [binary search tree](https://en.wiki"), "A ", "a link is shown once it is whole")
    XCTAssertEqual(steady("A [tree](https://x.org) is"), "A [tree](https://x.org) is")
    XCTAssertEqual(steady("![pic](http://a"), "")
    XCTAssertEqual(steady("See `a[i` here"), "See `a[i` here", "a bracket in code opens no link")
    XCTAssertEqual(steady("- [ ] task and f(a[0])"), "- [ ] task and f(a[0])")
    XCTAssertEqual(steady("Costs:\n| Op | Time |\n|---"), "Costs:", "a table waits for its rule")
    XCTAssertEqual(steady("| Op | Time |\n|---|---|\n| get | O(1) |\n| put | O("),
                   "| Op | Time |\n|---|---|\n| get | O(1) |", "then comes a row at a time")
    XCTAssertEqual(steady("Here:\n```swift\nlet a"), "Here:", "code is drawn only as its block")
    XCTAssertEqual(steady("Steps:\n1"), "Steps:")
    XCTAssertEqual(steady("Steps:\n1. Go"), "Steps:\n1. Go")
    XCTAssertEqual(steady("Key properties:\n-"), "Key properties:", "a lone dash would make the line above a heading")
    XCTAssertEqual(steady("##"), "")
    XCTAssertEqual(steady("## Title"), "## Title")
  }

  func testAGrowingReplyHoldsBackWhatIsNotWhole() {
    let shown = StreamingProse.shown
    XCTAssertEqual(shown("Перший абзац.\n\nДругий **пи"), "Перший абзац.\n\nДругий **пи**",
                   "an open bold is closed for the moment")
    XCTAssertEqual(shown("Кроки:\n\n1"), "Кроки:", "a lone marker waits for its words")
    XCTAssertEqual(shown("Код:\n\n```swift\nlet a"), "Код:", "code waits for its fence to close")
    XCTAssertEqual(shown("```\nlet a\n```\n\nДалі"), "```\nlet a\n```\n\nДалі")
  }

  func testOnlyTheTextAfterTheLastToolCallIsStillGrowing() {
    let reply = ConversationMessage(
      id: "a", role: .agent, createdAt: Date(), completedAt: nil,
      parts: [
        .text(TextPart(id: "t1", kind: .text, text: "Подивлюсь **так")),
        .activity(AgentActivity(id: "e", name: "Edit", state: .completed)),
        .text(TextPart(id: "t2", kind: .text, text: "Готово.\n\nЗараз **дру")),
      ])
    let shown = preview(state: .running, messages: [msg("u", .user, "?"), reply]).visibleMessages.last
    XCTAssertEqual(shown?.parts.map(\.id), ["t1", "e", "t2"])
    guard case let .text(first)? = shown?.parts.first, case let .text(last)? = shown?.parts.last
    else { return XCTFail("no text parts") }
    XCTAssertEqual(first.text, "Подивлюсь **так", "what came before the tool is left as it came")
    XCTAssertEqual(last.text, "Готово.\n\nЗараз **дру**")
  }

  func testTheGrowingReplyIsOneRowSetAsMarkdownThroughTheTurn() throws {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: AgentPaletteMetrics.promptSize.width, height: 520)
    let chat = UUID()
    func show(_ text: String, done: Bool = false) {
      card.apply(BolttyAISessionPreview(
        id: chat, title: "Chat", agent: .codex, state: done ? .finished : .running, body: "",
        messages: [msg("u", .user, "Питання"), msg("a", .agent, text, done: done)]))
      card.layoutSubtreeIfNeeded()
    }

    show("Це **готовий")
    let identity = card.messageIdentityForTesting("a")
    show("Це **готовий** абзац.\n\nА цей ще пи")
    let fields = try XCTUnwrap(card.messageRowForTesting("a")?.answerViewsForTesting)
    let text = fields.map(\.attributedStringValue.string).joined(separator: "|")
    XCTAssertTrue(text.contains("Це готовий абзац."), text)
    XCTAssertTrue(text.contains("А цей ще пи"), text)
    XCTAssertFalse(text.contains("**"), "set as markdown, not shown raw: \(text)")
    show("Це **готовий** абзац.\n\nА цей теж.", done: true)
    XCTAssertEqual(card.messageIdentityForTesting("a"), identity, "the row it grew in stays")
  }
}

@MainActor
final class PaletteAnswerTextTests: XCTestCase {
  private func render(_ markdown: String) -> NSAttributedString {
    PaletteAnswerText.attributed(markdown: markdown, color: .white)
  }

  private func font(_ string: NSAttributedString, at index: Int) -> NSFont? {
    string.attribute(.font, at: index, effectiveRange: nil) as? NSFont
  }

  private func style(_ string: NSAttributedString, at index: Int) -> NSParagraphStyle? {
    string.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle
  }

  private func index(_ string: NSAttributedString, of needle: String) throws -> Int {
    let range = (string.string as NSString).range(of: needle)
    XCTAssertNotEqual(range.location, NSNotFound, "no \(needle) in \(string.string)")
    return range.location
  }

  func testOneItemALineKeepsItsLines() {
    let out = render("7 — A lucky number.\n8 — Looks the same rotated.").string
    XCTAssertFalse(out.contains("number. 8"), out)
    XCTAssertTrue(out.contains("8 — Looks"), out)
  }

  func testListsAndHeadingsGetNoStrayBackslash() {
    let out = render("# Fruits\n1. Apple\n2. Banana\n- Kiwi").string
    XCTAssertFalse(out.contains("\\"), out)
    XCTAssertTrue(out.contains("Banana"), out)
  }

  func testCodeKeepsItsText() {
    let source = "```\nlet a = 1\nlet b = 2\n```"
    XCTAssertEqual(PaletteAnswerText.keepingLineBreaks(source), source)
  }

  private func textBlocks(_ string: NSAttributedString, at index: Int) -> [NSTextBlock] {
    style(string, at: index)?.textBlocks ?? []
  }

  private static let modelsTable = """
    | Model | Cost |
    |---|---|
    | opus | high |
    | haiku | low |
    """

  func testATableIsLaidOutAsAGridRatherThanAsAParagraph() throws {
    let out = render(Self.modelsTable)

    for cell in ["Model", "Cost", "opus", "high", "haiku", "low"] {
      let blocks = textBlocks(out, at: try index(out, of: cell))
      XCTAssertEqual(blocks.count, 1, "\(cell) is not in a table cell")
      XCTAssertTrue(blocks.first is NSTextTableBlock, "\(cell) is in the wrong kind of block")
    }
  }

  func testEveryCellOfOneTableSharesOneTable() throws {
    let out = render(Self.modelsTable)

    let tables = try ["Model", "Cost", "opus", "high", "haiku", "low"].map { cell -> NSTextTable in
      try XCTUnwrap(textBlocks(out, at: try index(out, of: cell)).first as? NSTextTableBlock).table
    }

    XCTAssertEqual(Set(tables.map(ObjectIdentifier.init)).count, 1)
    XCTAssertEqual(tables[0].numberOfColumns, 2)
  }

  func testTheColumnCountFollowsTheMarkdown() throws {
    for (markdown, expected) in [
      ("| a |\n|---|\n| 1 |", 1),
      ("| a | b | c |\n|---|---|---|\n| 1 | 2 | 3 |", 3)
    ] {
      let out = render(markdown)
      let block = try XCTUnwrap(
        textBlocks(out, at: try index(out, of: "1")).first as? NSTextTableBlock
      )
      XCTAssertEqual(block.table.numberOfColumns, expected, markdown)
    }
  }

  func testCellsLandInTheRowAndColumnTheMarkdownGaveThem() throws {
    let out = render(Self.modelsTable)

    func at(_ cell: String) throws -> (row: Int, column: Int) {
      let block = try XCTUnwrap(
        textBlocks(out, at: try index(out, of: cell)).first as? NSTextTableBlock
      )
      return (block.startingRow, block.startingColumn)
    }

    XCTAssertEqual(try at("Model").column, 0)
    XCTAssertEqual(try at("Cost").column, 1)
    XCTAssertEqual(try at("opus").row, 1)
    XCTAssertEqual(try at("opus").column, 0)
    XCTAssertEqual(try at("low").row, 2)
    XCTAssertEqual(try at("low").column, 1)
    XCTAssertLessThan(try at("Model").row, try at("opus").row, "the header is above the body")
  }

  func testTwoTablesInOneAnswerDoNotMerge() throws {
    let out = render("""
      | A |
      |---|
      | 1 |

      text between

      | B |
      |---|
      | 2 |
      """)

    let first = try XCTUnwrap(
      textBlocks(out, at: try index(out, of: "1")).first as? NSTextTableBlock
    ).table
    let second = try XCTUnwrap(
      textBlocks(out, at: try index(out, of: "2")).first as? NSTextTableBlock
    ).table
    XCTAssertNotIdentical(first, second)
  }

  func testProseAfterATableLeavesTheGrid() throws {
    let out = render(Self.modelsTable + "\n\nAfter the table.")

    XCTAssertTrue(textBlocks(out, at: try index(out, of: "After")).isEmpty)
  }

  func testTheLinesOfAFencedBlockAreNotSeparateParagraphs() {
    let out = render("```\nfirst\nsecond\nthird\n```")

    XCTAssertFalse(
      out.string.contains("first\nsecond"),
      "a real newline here starts a new paragraph, and pays for one"
    )
    XCTAssertTrue(out.string.contains("first\u{2028}second"), out.string.debugDescription)
  }

  func testProseKeepsItsParagraphBreaks() {
    let out = render("one\n\ntwo")

    XCTAssertFalse(out.string.contains("\u{2028}"))
  }

  func testARetractionIsStruckThroughRatherThanReadAsPlainText() throws {
    let out = render("~~Not this~~ but this.")

    XCTAssertFalse(out.string.contains("~"))
    let struck = out.attribute(
      .strikethroughStyle, at: try index(out, of: "Not"), effectiveRange: nil
    ) as? Int
    XCTAssertEqual(struck, NSUnderlineStyle.single.rawValue)
    XCTAssertNil(out.attribute(
      .strikethroughStyle, at: try index(out, of: "but"), effectiveRange: nil
    ))
  }

  func testAnOrderedListKeepsItsNumbers() {
    let out = render("1. Перше\n2. Друге")

    XCTAssertTrue(out.string.contains("1.\tПерше"), out.string)
    XCTAssertTrue(out.string.contains("2.\tДруге"), out.string)
  }

  func testALinkKeepsItsTextAndCarriesItsURL() throws {
    let out = render("Дивись [документацію](https://example.com/docs).")

    XCTAssertFalse(out.string.contains("https://"))
    let link = try index(out, of: "документацію")
    XCTAssertNotNil(out.attribute(.link, at: link, effectiveRange: nil))
  }

  func testPlainProseSurvivesUntouched() {
    XCTAssertEqual(render("Просто речення без розмітки.").string,
                   "Просто речення без розмітки.")
  }

  func testAMessageSetsItsProseAndLeavesItsToolCallsToTheRows() throws {
    let message = ConversationMessage(
      id: "m", role: .agent, createdAt: Date(), completedAt: Date(),
      parts: [
        .text(TextPart(id: "t", kind: .text, text: "## Заголовок\n\nТіло.")),
        .activity(AgentActivity(id: "a", name: "read", summary: "File.swift", state: .completed)),
        .reasoning(TextPart(id: "r", kind: .reasoning, text: "Міркую.")),
      ]
    )
    let out = PaletteAnswerText.attributed(message, color: .white)

    XCTAssertTrue(out.string.contains("Заголовок"))
    XCTAssertFalse(out.string.contains("File.swift"), "a tool call is a row, not a sentence")
    XCTAssertFalse(out.string.contains("Міркую."), "reasoning does not belong in an answer")
    XCTAssertEqual(font(out, at: try index(out, of: "Заголовок"))?.pointSize,
                   AgentPaletteMetrics.answerHeading2FontSize)
  }

  func testEmphasisIsItalicAndKeepsTheWeight() throws {
    let out = render("Звичайні *похилі* і ***важливі*** слова")
    let plain = try XCTUnwrap(font(out, at: try index(out, of: "Звичайні")))
    let leaning = try XCTUnwrap(font(out, at: try index(out, of: "похилі")))
    let both = try XCTUnwrap(font(out, at: try index(out, of: "важливі")))

    XCTAssertEqual(CTFontGetSlantAngle(plain), 0)
    XCTAssertGreaterThan(CTFontGetSlantAngle(leaning), 0)
    XCTAssertGreaterThan(CTFontGetSlantAngle(both), 0)
    XCTAssertTrue(both.fontDescriptor.symbolicTraits.contains(.bold), "bold italic keeps its weight")
  }
}

@MainActor
final class PaletteMessageBlockTests: XCTestCase {
  private func text(_ id: String, _ value: String) -> ConversationPart {
    .text(TextPart(id: id, kind: .text, text: value))
  }

  private func message(
    _ parts: [ConversationPart],
    failure: MessageFailure? = nil
  ) -> ConversationMessage {
    ConversationMessage(id: "m", role: .agent, createdAt: Date(), parts: parts, failure: failure)
  }

  func testAMessageKeepsEveryPartAsItsOwnBlock() {
    let activity = AgentActivity(id: "a1", name: "read", summary: "AgentPaletteView.swift", state: .completed)
    let attachment = ConversationAttachment(id: "f1", displayName: "shot.png")
    let value = message([
      text("t1", "Before."),
      .reasoning(TextPart(id: "r1", kind: .reasoning, text: "Considering.")),
      .activity(activity),
      .attachment(attachment),
      text("t2", "After."),
    ])

    XCTAssertEqual(value.paletteBlocks, [
      .prose("Before."),
      .reasoning("Considering."),
      .activity(activity),
      .attachment(attachment),
      .prose("After."),
    ])
  }

  func testReasoningIsCarriedAsABlockAndLeftOutOfTheFlatString() {
    let value = message([
      .reasoning(TextPart(id: "r1", kind: .reasoning, text: "Thinking out loud.")),
      text("t1", "The answer."),
    ])

    XCTAssertEqual(value.paletteBlocks.first, .reasoning("Thinking out loud."))
    XCTAssertEqual(value.paletteText, "The answer.")
  }

  func testAWhitespaceOnlyPartIsNotABlock() {
    let value = message([text("t1", "   \n  "), text("t2", "Real.")])

    XCTAssertEqual(value.paletteBlocks, [.prose("Real.")])
    XCTAssertEqual(value.paletteText, "Real.")
  }

  func testAnEmptyPartIsNotABlock() {
    XCTAssertEqual(message([text("t1", "")]).paletteBlocks, [])
    XCTAssertTrue(message([text("t1", "")]).paletteText.isEmpty)
  }

  func testAFailureLandsAsTheLastBlockAndAnAbortIsNotOne() {
    let failed = message(
      [text("t1", "Got this far.")],
      failure: MessageFailure(name: "ProviderError", message: "Connection lost")
    )
    XCTAssertEqual(failed.paletteBlocks.last, .failure("Connection lost"))
    XCTAssertEqual(failed.paletteText, "Got this far.\n\nConnection lost")

    let aborted = message([], failure: MessageFailure(name: "MessageAbortedError", message: "nope"))
    XCTAssertEqual(aborted.paletteBlocks, [.failure("Stopped")])
  }

  func testAFailureAloneCarriesNoLeadingSeparator() {
    let value = message([], failure: MessageFailure(name: "ProviderError", message: "Connection lost"))

    XCTAssertEqual(value.paletteText, "Connection lost")
  }

  func testTheFlatStringIsUnchangedForEverythingButReasoning() {
    let value = message([
      text("t1", "Before."),
      .activity(AgentActivity(id: "a1", name: "read", summary: nil, state: .completed, files: ["/x/Deep/File.swift"])),
      .attachment(ConversationAttachment(id: "f1", displayName: "shot.png")),
    ])

    XCTAssertEqual(value.paletteText, "Before.\n\nread File.swift\n\nshot.png")
  }

  func testResultFilesCollectActivityFilesInOrder() {
    let value = message([
      text("t1", "Done."),
      .activity(AgentActivity(id: "a1", name: "write", state: .completed, files: ["/tmp/out.mp4"])),
      .activity(AgentActivity(id: "a2", name: "edit", state: .completed, files: ["/tmp/out.mp4", "/tmp/src.mov"])),
    ])

    XCTAssertEqual(value.resultFiles, ["/tmp/out.mp4", "/tmp/src.mov"])
  }

  func testAReadOrASearchIsNotAResult() {
    let value = message([
      .activity(AgentActivity(id: "a1", name: "read", state: .completed, files: ["/Users/me"])),
      .activity(AgentActivity(id: "a2", name: "read", state: .completed, files: ["/tmp/README.md"])),
      .activity(AgentActivity(id: "a3", name: "grep", state: .completed, files: ["/tmp/hit.swift"])),
      .activity(AgentActivity(id: "a4", name: "write", state: .completed, files: ["/tmp/new.md"])),
    ])

    XCTAssertEqual(value.resultFiles, ["/tmp/new.md"])
  }

  func testResultFilesIncludeAttachmentsThatHaveACopy() {
    let value = message([
      .attachment(ConversationAttachment(id: "f1", displayName: "shot.png")),
      .attachment(ConversationAttachment(
        id: "f2",
        displayName: "clip.mov",
        url: URL(fileURLWithPath: "/tmp/clip.mov")
      )),
    ])

    XCTAssertEqual(value.resultFiles, ["/tmp/clip.mov"])
  }

  func testAToolOnlyMessageStillReportsItsFiles() {
    let value = message([
      .activity(AgentActivity(id: "a1", name: "bash", state: .completed, files: ["/tmp/out.mp4"])),
    ])

    XCTAssertTrue(value.paletteText.contains("bash"))
    XCTAssertEqual(value.resultFiles, ["/tmp/out.mp4"])
  }

  func testAMessageWithNoFilesReportsNone() {
    XCTAssertEqual(message([text("t1", "Just words.")]).resultFiles, [])
  }

  func testAnAnswerIsOneRunAndAFailureIsNotInIt() {
    let shown = PaletteAnswerRun.shown([.prose("A.\n\nB."), .failure("HTTP 529"), .reasoning("hm")])
    XCTAssertEqual(shown, [.prose("A.\n\nB.")])
  }

  func testAStopIsANoteAndAReplyThatOnlyFailedDrawsNothing() throws {
    let stopped = ConversationMessage(
      id: "s", role: .agent, createdAt: Date(), parts: [.text(TextPart(id: "t", kind: .text, text: "Half"))],
      failure: MessageFailure(name: "MessageAbortedError", message: "aborted"))
    XCTAssertTrue(PaletteChatMessageView.draws(stopped))
    XCTAssertTrue(try XCTUnwrap(MessageFailure(name: "MessageAbortedError", message: "aborted")).isAbort,
                  "the fixture has to be an abort for this to say anything")
    let onlyFailed = ConversationMessage(
      id: "f", role: .agent, createdAt: Date(), parts: [],
      failure: MessageFailure(name: "ProviderError", message: "HTTP 529"))
    XCTAssertFalse(PaletteChatMessageView.draws(onlyFailed),
                   "its words are the card's, and an empty row is a gap")
  }
}

@MainActor
final class BolttyAIPreviewCardTests: XCTestCase {
  func testAReplyBecomesARowWhenItLandsAndKeepsThatRow() {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: 520, height: 260)
    let user = ConversationMessage(id: "u", role: .user, createdAt: Date(), parts: [.text(TextPart(id: "ut", kind: .text, text: "Hello"))])
    var value = BolttyAISessionPreview(id: UUID(), title: "Chat", agent: .opencode, state: .running, body: "", messages: [user])
    card.apply(value)
    XCTAssertEqual(card.messageCountForTesting, 1, "the question stands while the first turn runs")
    XCTAssertFalse(card.deckForTesting.isHidden)

    var answer = ConversationMessage(id: "a", role: .agent, createdAt: Date(), parts: [.text(TextPart(id: "at", kind: .text, text: "Hello back"))])
    value.messages.append(answer)
    card.apply(value)
    XCTAssertTrue(value.withholdsAnswer)
    XCTAssertEqual(card.messageCountForTesting, 2, "a half-written reply grows in its row")

    answer.parts = [.text(TextPart(id: "at", kind: .text, text: "Hello back and more"))]
    answer.completedAt = Date()
    value.messages[1] = answer
    value = BolttyAISessionPreview(id: value.id, title: value.title, agent: value.agent,
                                    state: .finished, body: "", messages: value.messages)
    card.apply(value)
    XCTAssertEqual(card.messageCountForTesting, 2)

    let identity = card.messageIdentityForTesting("a")
    card.apply(value)
    XCTAssertEqual(card.messageIdentityForTesting("a"), identity)
  }

  func testResumingStartsTheTurnClockAnUnchangedPreviewLeavesStopped() {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: 520, height: 260)
    let user = ConversationMessage(id: "u", role: .user, createdAt: Date(), parts: [.text(TextPart(id: "ut", kind: .text, text: "Build it"))])
    let running = BolttyAISessionPreview(id: UUID(), title: "Chat", agent: .codex, state: .running, body: "", messages: [user])
    card.apply(running)
    XCTAssertTrue(card.turnClockIsRunningForTesting, "precondition: a running turn keeps time")

    card.suspendAnimations()
    card.apply(running)
    XCTAssertFalse(card.turnClockIsRunningForTesting, "the same preview starts nothing")
    card.resumeAnimations()
    XCTAssertTrue(card.turnClockIsRunningForTesting)

    let finished = BolttyAISessionPreview(id: running.id, title: "Chat", agent: .codex, state: .finished, body: "", messages: [user])
    card.apply(finished)
    card.resumeAnimations()
    XCTAssertFalse(card.turnClockIsRunningForTesting, "a turn that is over has no clock to start")
  }

  func testALongChatOpensOnItsLastPageAndBuildsTheRestWhenAskedFor() {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: 520, height: 400)
    let messages = (0..<60).flatMap { index in
      [ConversationMessage(
        id: "q\(index)", role: .user, createdAt: Date(), completedAt: Date(),
        parts: [.text(TextPart(id: "qt\(index)", kind: .text, text: "Question \(index)"))]),
       ConversationMessage(
        id: "a\(index)", role: .agent, createdAt: Date(), completedAt: Date(),
        parts: [.text(TextPart(id: "at\(index)", kind: .text, text: "Answer number \(index)"))])]
    }
    card.apply(BolttyAISessionPreview(
      id: UUID(), title: "Long", agent: .claude, state: nil, body: "", messages: messages))
    card.layoutSubtreeIfNeeded()

    let opened = card.messageCountForTesting
    XCTAssertLessThan(opened, 40)
    XCTAssertNotNil(card.messageRowForTesting("a59"))
    XCTAssertNil(card.messageRowForTesting("q0"))

    XCTAssertTrue(card.jumpToQuestion(earlier: true))
    XCTAssertGreaterThan(card.messageCountForTesting, opened)

    XCTAssertEqual(card.find("Answer number 0"), 1)
    XCTAssertEqual(card.messageCountForTesting, 120)
  }

  private func makeScrollableTranscript() -> BolttyAIPreviewCard {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: 520, height: 220)
    let answer = ConversationMessage(
      id: "a", role: .agent, createdAt: Date(), completedAt: Date(),
      parts: [.text(TextPart(
        id: "at", kind: .text,
        text: String(repeating: "A readable line of history.\n", count: 120)
      ))]
    )
    let preview = BolttyAISessionPreview(
      id: UUID(), title: "History", agent: .opencode, state: nil,
      body: "", messages: [answer]
    )
    card.apply(preview)
    card.layoutSubtreeIfNeeded()
    card.layoutSubtreeIfNeeded()
    XCTAssertTrue(
      card.isScrollableForTesting,
      "precondition: \(card.contentHeightForTesting)pt of transcript in a "
        + "\(card.viewportBoundsForTesting.height)pt viewport"
    )
    return card
  }

  private func scroll(_ card: BolttyAIPreviewCard, toDistanceFromFloor distance: CGFloat) {
    card.scrollForTesting(to: card.latestOriginForTesting - distance)
  }

  func testFollowingAndThePillAreTwoSeparateDecisions() {
    let card = makeScrollableTranscript()
    scroll(card, toDistanceFromFloor: 0)
    XCTAssertTrue(card.followsBottomForTesting)
    XCTAssertFalse(card.isLatestPillVisibleForTesting)

    scroll(card, toDistanceFromFloor: AgentPaletteMetrics.transcriptFollowSlack + 10)
    XCTAssertFalse(card.followsBottomForTesting, "one nudge is an answer")
    XCTAssertFalse(
      card.isLatestPillVisibleForTesting,
      "a pill covering the transcript for a 50pt scroll is noise"
    )

    scroll(card, toDistanceFromFloor: AgentPaletteMetrics.transcriptLatestPillSlack + 10)
    XCTAssertFalse(card.followsBottomForTesting)
    XCTAssertTrue(card.isLatestPillVisibleForTesting)
  }

  func testGoingBackToTheLatestResumesFollowing() {
    let card = makeScrollableTranscript()
    scroll(card, toDistanceFromFloor: AgentPaletteMetrics.transcriptLatestPillSlack + 10)
    XCTAssertTrue(card.isLatestPillVisibleForTesting, "precondition: the pill is up")

    card.scrollToLatestForTesting()

    XCTAssertTrue(card.followsBottomForTesting)
    XCTAssertFalse(card.isLatestPillVisibleForTesting)
  }

  func testPanelDraftRoundTripsWithAttachmentOrder() throws {
    let draft = PromptDraft(elements: [.text("Read "), .attachment(PromptAttachment(kind: .text, payload: .text("source"), label: "text1")), .text(" then explain")])
    var conversation = Conversation(title: "Test", workingDirectory: "/tmp")
    conversation.panelDraft = draft
    let decoded = try JSONDecoder().decode(Conversation.self, from: JSONEncoder().encode(conversation))
    XCTAssertEqual(decoded.panelDraft, draft)
  }

  private func makeCard(
    body: String,
    height: CGFloat,
    question: AgentQuestion? = nil
  ) -> BolttyAIPreviewCard {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: AgentPaletteMetrics.promptSize.width, height: height)
    card.apply(preview(body: body, question: question))
    card.layoutSubtreeIfNeeded()
    return card
  }

  private func preview(body: String, question: AgentQuestion? = nil) -> BolttyAISessionPreview {
    BolttyAISessionPreview(
      id: UUID(),
      title: "session",
      agent: .claude,
      state: nil,
      body: body,
      question: question
    )
  }

  func testTheChatsOneFaceStandsWhereItsNewsIs() {
    let id = UUID()
    func preview(_ state: AgentReportedState, _ question: AgentQuestion? = nil) -> BolttyAISessionPreview {
      BolttyAISessionPreview(
        id: id, title: "Chat", agent: .claude, state: state, body: "", question: question,
        messages: [ConversationMessage(
          id: "u", role: .user, createdAt: Date(), parts: [.text(TextPart(id: "t", kind: .text, text: "Go"))])])
    }
    let open = BolttyAIPreviewCard()
    open.frame = NSRect(x: 0, y: 0, width: 520, height: 320)
    open.apply(preview(.finished))
    XCTAssertEqual(open.facePlaceForTesting, .header)
    open.apply(preview(.running))
    XCTAssertEqual(open.facePlaceForTesting, .line)
    open.apply(preview(.blocked, question()))
    XCTAssertEqual(open.facePlaceForTesting, .card)
    open.apply(preview(.running))
    XCTAssertEqual(open.facePlaceForTesting, .line)
    open.apply(preview(.finished))
    XCTAssertEqual(open.facePlaceForTesting, .header)
  }

  private func question(
    multiple: Bool = false,
    labels: [String] = ["Upscayl", "Topaz", "Real-ESRGAN"]
  ) -> AgentQuestion {
    AgentQuestion(
      kind: .question,
      requestID: "qst_1",
      header: "Upscaler",
      prompt: "Which upscaler?",
      options: labels.map { .init(label: $0, detail: nil) },
      allowsMultiple: multiple,
      allowsCustom: true
    )
  }

  func testStreamingAnAnswerPreservesTheReadersScrollPosition() {
    let body = (1...100).map { "Line \($0) of the answer" }.joined(separator: "\n")
    let card = makeCard(body: body, height: 260)
    let first = preview(body: body)
    card.apply(first)
    card.layoutSubtreeIfNeeded()
    card.scrollForTesting(to: 120)
    XCTAssertGreaterThan(card.scrollOffsetForTesting, 0)
    card.apply(.init(id: first.id, title: first.title, agent: first.agent, state: nil,
                     body: body + "\nAnother streamed line"))
    XCTAssertGreaterThan(card.scrollOffsetForTesting, 0,
                         "streaming must not jump back to the start while reading")
  }

  func testTheQuestionIsVisibleEvenWhenThePreviousReplyHasNoQuestionText() {
    let card = makeCard(body: "Previous answer", height: 400, question: question())
    XCTAssertTrue(card.bodyForTesting.contains("Which upscaler?"))
  }

  func testAQuestionBecomesRowsWithTheFirstOneChosen() {
    let card = makeCard(body: "Pick one.", height: 400, question: question())

    XCTAssertTrue(card.isAnswering)
    XCTAssertEqual(card.optionLabelsForTesting, ["Upscayl", "Topaz", "Real-ESRGAN"])
    XCTAssertEqual(card.chosenRowsForTesting, [0])
  }

  func testAQuestionInTheSameWordsHasRoomForItsOwnOptions() throws {
    let more = question(labels: ["Upscayl", "Topaz", "Real-ESRGAN", "Waifu2x", "Gigapixel"])
    func height(_ card: BolttyAIPreviewCard) throws -> CGFloat {
      card.layoutSubtreeIfNeeded()
      return try XCTUnwrap(SceneViews.all(SignalCardView.self, in: card).first { !$0.isHiddenOrHasHiddenAncestor }).frame.height
    }
    let card = makeCard(body: "Pick one.", height: 400, question: question(labels: ["Upscayl", "Topaz"]))
    card.layoutSubtreeIfNeeded()
    card.apply(preview(body: "Pick one.", question: more))
    XCTAssertEqual(try height(card), try height(makeCard(body: "Pick one.", height: 400, question: more)))
  }

  func testNoQuestionMeansNoRows() {
    let card = makeCard(body: "Just an answer.", height: 400)

    XCTAssertFalse(card.isAnswering)
    XCTAssertTrue(card.optionLabelsForTesting.isEmpty)
  }

  func testAnotherTickOfTheSameQuestionKeepsTheChoice() {
    let asked = question()
    let card = makeCard(body: "Pick one.", height: 400, question: asked)

    card.moveOptionFocus(by: 1)
    card.apply(preview(body: "Pick one. Still thinking…", question: asked))

    XCTAssertEqual(card.chosenRowsForTesting, [1])
    XCTAssertEqual(card.focusedOptionIndex, 1)
  }

  func testAnAnsweredQuestionTakesItsRowsAway() {
    let card = makeCard(body: "Pick one.", height: 400, question: question())

    card.apply(preview(body: "Done — installed Upscayl."))

    XCTAssertFalse(card.isAnswering)
    XCTAssertTrue(card.optionLabelsForTesting.isEmpty)
  }

  func testTheTurnsLastChangeEasesToTheEnd() {
    var follow = TranscriptFollow()
    XCTAssertEqual(follow.contentChanged(
      follow: true, changedConversation: false, sent: false, isBusy: false, wasBusy: true, hasContent: true), .ease)
    XCTAssertEqual(follow.contentChanged(
      follow: true, changedConversation: false, sent: false, isBusy: false, wasBusy: false, hasContent: true), .jump)
    XCTAssertEqual(follow.contentChanged(
      follow: true, changedConversation: false, sent: false, isBusy: true, wasBusy: true, hasContent: true), .jump,
      "words still coming stand at the end at once")
    XCTAssertEqual(follow.contentChanged(
      follow: true, changedConversation: true, sent: false, isBusy: false, wasBusy: true, hasContent: true), .jump)
  }
}

@MainActor
final class BolttyAIFailureCardTests: XCTestCase {
  private func card(_ preview: BolttyAISessionPreview) -> BolttyAIPreviewCard {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: 520, height: 320)
    card.apply(preview)
    card.layoutSubtreeIfNeeded()
    return card
  }

  private func failedPreview(
    notice: String? = "opencode: SystemPrompt.environment — undefined is not an object",
    retryPrompt: String? = nil,
    messages: [ConversationMessage] = []
  ) -> BolttyAISessionPreview {
    BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .opencode, state: .failed, body: "",
      messages: messages, notice: notice, retryPrompt: retryPrompt
    )
  }

  func testAFailedTurnDrawsTheCardAndNotTheRawLine() {
    let card = card(failedPreview())

    XCTAssertTrue(card.isFailureCardVisibleForTesting)
    XCTAssertNil(card.statusTextForTesting, "the status line no longer carries failures")
    XCTAssertEqual(
      card.failureCardForTesting.visibleWordsForTesting,
      AgentFailureReport.unfinished
    )
  }

  func testAChatOpenedWithItsWorkCheckedShowsTheCheckAtOnce() throws {
    let card = BolttyAIPreviewCard()
    let window = KeyablePanel(
      contentRect: NSRect(x: 0, y: 0, width: 584, height: 680),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = card
    window.makeKeyAndOrderFront(nil)
    addTeardownBlock { MainActor.assumeIsolated { window.close() } }
    var preview = BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .claude, state: .finished, body: "", messages: SceneTurn.messages)
    preview.check = WorkCheckReport(
      check: UUID(), source: preview.id, checker: .codex, author: .claude, state: .problems(2))
    card.apply(preview)

    let check = try XCTUnwrap(SceneViews.first(PaletteWorkCheckView.self, in: card))
    XCTAssertFalse(check.isHiddenOrHasHiddenAncestor)
    XCTAssertEqual(check.alphaValue, 1)
    XCTAssertTrue(check.layer?.animationKeys()?.contains("opacity") != true, "nothing is left to run")
  }

  func testReturnMeantForTheFailedWordsDoesNotRetryAtOnce() {
    let card = card(failedPreview(retryPrompt: "Try this"))
    var retried = 0
    card.onAction = { if case .retry = $0 { retried += 1 } }
    XCTAssertTrue(card.failureTakesReturn)
    card.failureCardForTesting.pressLit()
    XCTAssertEqual(retried, 0, "it has only just come")
    card.failureCardForTesting.pressLit(now: Date().addingTimeInterval(1))
    XCTAssertEqual(retried, 1)
  }

  func testTheCLIsOwnWordsStandUnderTheSentence() {
    let failure = card(failedPreview()).failureCardForTesting

    XCTAssertFalse(
      failure.visibleWordsForTesting.contains("undefined is not an object"),
      "the CLI's own line must not be the sentence"
    )
    XCTAssertTrue(failure.isShowingDetailsForTesting)
    XCTAssertTrue(failure.detailsTextForTesting.contains("undefined is not an object"))
  }

  func testTheCLIsOwnWordsStandOnACardThatWaitsToo() {
    let words = SignalWords(), card = SignalCardView(frame: NSRect(x: 0, y: 0, width: 480, height: 240))
    words.show("You've hit your session limit")
    card.show(
      SignalCardView.Content(
        tone: .waiting, mark: .wait(from: Date(), until: Date().addingTimeInterval(3600)), title: "Limit used up"),
      body: SignalCardView.Body(view: words, height: { words.height(width: $0) }))
    card.layoutSubtreeIfNeeded()
    XCTAssertFalse(words.frame.isEmpty)
  }

  func testCopyPutsTheEvidenceOnThePasteboardVerbatim() {
    let raw = "opencode: SystemPrompt.environment — undefined is not an object"
    let card = card(failedPreview(notice: raw))
    NSPasteboard.general.clearContents()

    card.failureCardForTesting.copyDetailsForTesting()

    XCTAssertEqual(NSPasteboard.general.string(forType: .string), raw)
  }

  func testRetryIsOfferedOnlyWithAPromptAndSendsItOnce() {
    XCTAssertFalse(
      card(failedPreview()).failureCardForTesting.isRetryVisibleForTesting,
      "nothing to send again"
    )

    let card = card(failedPreview(retryPrompt: "Check my SSD"))
    var sent: [String] = []
    card.onAction = { if case let .retry(prompt) = $0 { sent.append(prompt) } }
    XCTAssertTrue(card.failureCardForTesting.isRetryVisibleForTesting)

    card.failureCardForTesting.retryForTesting()
    card.failureCardForTesting.retryForTesting()

    XCTAssertEqual(sent, ["Check my SSD"], "a second press is a duplicate turn, not a faster one")
  }

  func testRetryCanBePressedAgainAfterTheSameFailure() {
    let failed = failedPreview(retryPrompt: "Check my SSD")
    let card = card(failed)
    var sent: [String] = []
    card.onAction = { if case let .retry(prompt) = $0 { sent.append(prompt) } }

    card.failureCardForTesting.retryForTesting()
    card.apply(BolttyAISessionPreview(
      id: failed.id, title: "Chat", agent: .opencode, state: .running, body: "", messages: []))
    card.apply(failed)
    card.failureCardForTesting.retryForTesting()

    XCTAssertEqual(sent, ["Check my SSD", "Check my SSD"])
  }

  func testTheRestoreButtonStandsDownWhileTheCardIsUp() {
    XCTAssertFalse(
      card(failedPreview(retryPrompt: "Check my SSD")).isRecoverVisibleForTesting
    )
    XCTAssertTrue(
      card(BolttyAISessionPreview(
        id: UUID(), title: "Chat", agent: .opencode, state: .finished, body: "Done",
        messages: [], notice: nil, retryPrompt: "An unsent draft"
      )).isRecoverVisibleForTesting,
      "no failure — the draft can still be restored"
    )
  }

  func testAnEmptyButSuccessfulTurnKeepsItsOrdinaryStatusLine() {
    let user = ConversationMessage(
      id: "u", role: .user, createdAt: Date(), completedAt: Date(),
      parts: [.text(TextPart(id: "ut", kind: .text, text: "Hello"))]
    )
    let card = card(BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .opencode, state: .finished, body: "",
      messages: [user]
    ))

    XCTAssertFalse(card.isFailureCardVisibleForTesting)
    XCTAssertEqual(card.statusTextForTesting, "Finished without a text response.")
  }

  func testATurnThatSpokeAndThenWorkedSaysNothingAboutHavingNoAnswer() {
    let user = ConversationMessage(
      id: "u", role: .user, createdAt: Date(), completedAt: Date(),
      parts: [.text(TextPart(id: "ut", kind: .text, text: "Type 30 to 50"))]
    )
    let said = ConversationMessage(
      id: "a", role: .agent, createdAt: Date(), completedAt: Date(),
      parts: [.text(TextPart(id: "at", kind: .text, text: "Works. Continuing with 31–50."))]
    )
    let worked = ConversationMessage(
      id: "b", role: .agent, createdAt: Date(), completedAt: Date(),
      parts: [.activity(AgentActivity(id: "t", name: "type_text", state: .completed))]
    )
    let card = card(BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .claude, state: .finished, body: "",
      messages: [user, said, worked]
    ))

    XCTAssertNil(card.statusTextForTesting)
  }
}

@MainActor
final class PaletteFileRowViewTests: XCTestCase {
  private func temporaryFile(named name: String, contents: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
    try contents.write(to: url, atomically: true, encoding: .utf8)
    return url
  }

  func testAnExistingFileShowsItsNameAndSize() throws {
    let url = try temporaryFile(named: "boltty-row-test.mp4", contents: "eleven bytes")
    defer { try? FileManager.default.removeItem(at: url) }
    let row = PaletteFileRowView(path: url.path)

    XCTAssertEqual(row.displayedNameForTesting, "boltty-row-test.mp4")
    XCTAssertFalse(row.displayedSizeForTesting.isEmpty)
    XCTAssertFalse(row.isDimmedForTesting)
    XCTAssertFalse(row.useButtonForTesting.isHidden, "the composer exists, so Use always has somewhere to go")
  }

  func testAMissingFileDimsInsteadOfVanishing() {
    let row = PaletteFileRowView(path: "/tmp/boltty-definitely-not-here.mov")

    XCTAssertEqual(row.displayedNameForTesting, "boltty-definitely-not-here.mov")
    XCTAssertEqual(row.displayedSizeForTesting, "No longer on disk")
    XCTAssertTrue(row.isDimmedForTesting)
    XCTAssertFalse(row.previewButtonForTesting.isEnabled)
    XCTAssertFalse(row.revealButtonForTesting.isEnabled)
    XCTAssertTrue(row.useButtonForTesting.isHidden, "nothing to attach when the file is gone")
  }

  func testButtonsFireWithTheRowsURL() throws {
    let url = try temporaryFile(named: "boltty-row-action.mp4", contents: "x")
    defer { try? FileManager.default.removeItem(at: url) }
    let row = PaletteFileRowView(path: url.path)
    var previewed: [URL] = []
    var revealed: [URL] = []
    var used: [URL] = []
    row.onPreview = { previewed.append($0) }
    row.onReveal = { revealed.append($0) }
    row.onUse = { used.append($0) }

    row.previewButtonForTesting.performClick(nil)
    row.revealButtonForTesting.performClick(nil)
    row.useButtonForTesting.performClick(nil)

    XCTAssertEqual(previewed, [url])
    XCTAssertEqual(revealed, [url])
    XCTAssertEqual(used, [url])
  }

  func testTheUseButtonHidesWhenNothingHandlesIt() throws {
    let url = try temporaryFile(named: "boltty-row-nouse.mp4", contents: "x")
    defer { try? FileManager.default.removeItem(at: url) }
    let row = PaletteFileRowView(path: url.path)
    row.onUse = nil

    XCTAssertTrue(row.useButtonForTesting.isHidden)
  }

  func testAPictureWearsItsThumbnailAndIsAskedForOnce() throws {
    let url = try temporaryFile(named: "boltty-row-thumb-\(UUID().uuidString).png", contents: "x")
    defer { try? FileManager.default.removeItem(at: url) }
    let thumbnails = FileThumbnails.shared
    let real = thumbnails.generate
    defer { thumbnails.generate = real }
    var asked = 0
    var answer: (@Sendable (CGImage?) -> Void)?
    thumbnails.generate = { _, _, _, done in
      asked += 1
      answer = done
    }

    let card = PaletteFileRowView(path: url.path)
    let copy = PaletteFileRowView(path: url.path)
    XCTAssertEqual(asked, 1, "one question for both")
    XCTAssertFalse(card.showsThumbnailForTesting, "the icon stands until the picture comes")

    let context = try XCTUnwrap(CGContext(
      data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    answer?(context.makeImage())
    let deadline = Date().addingTimeInterval(2)
    while !(card.showsThumbnailForTesting && copy.showsThumbnailForTesting), Date() < deadline {
      RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    XCTAssertTrue(card.showsThumbnailForTesting)
    XCTAssertTrue(copy.showsThumbnailForTesting)

    XCTAssertTrue(FileThumbnails.wantsThumbnail(URL(fileURLWithPath: "/x/a.pdf")))
    XCTAssertTrue(FileThumbnails.wantsThumbnail(URL(fileURLWithPath: "/x/a.mov")))
    XCTAssertFalse(FileThumbnails.wantsThumbnail(URL(fileURLWithPath: "/x/a.swift")),
                   "a page of grey lines says less than the icon")
  }

  func testRowsAreLabelledForAssistiveTechnology() throws {
    let url = try temporaryFile(named: "boltty-row-a11y.mp4", contents: "x")
    defer { try? FileManager.default.removeItem(at: url) }
    let row = PaletteFileRowView(path: url.path)

    XCTAssertEqual(row.previewButtonForTesting.accessibilityIdentifier(), "boltty.ask.chat.file.preview")
    XCTAssertEqual(row.revealButtonForTesting.accessibilityIdentifier(), "boltty.ask.chat.file.reveal")
    XCTAssertEqual(row.useButtonForTesting.accessibilityIdentifier(), "boltty.ask.chat.file.use")
  }
}

@MainActor
final class PaletteFileRowIntegrationTests: XCTestCase {
  private func card(_ preview: BolttyAISessionPreview) -> BolttyAIPreviewCard {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: 520, height: 320)
    card.apply(preview)
    card.layoutSubtreeIfNeeded()
    return card
  }

  private func answerWithFiles(_ paths: [String]) -> ConversationMessage {
    ConversationMessage(
      id: "a", role: .agent, createdAt: Date(), completedAt: Date(),
      parts: [
        .text(TextPart(id: "t", kind: .text, text: "Done.")),
        .activity(AgentActivity(id: "act", name: "write", state: .completed, files: paths)),
      ]
    )
  }

  private func preview(_ messages: [ConversationMessage]) -> BolttyAISessionPreview {
    BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .opencode, state: .finished, body: "",
      messages: messages
    )
  }

  func testAMessageWithTouchedFilesDrawsFileRows() {
    let card = card(preview([answerWithFiles(["/tmp/out.mp4", "/tmp/src.mov"])]))

    XCTAssertEqual(card.filePathsForTesting["a"], ["/tmp/out.mp4", "/tmp/src.mov"])
  }

  func testAMessageWithoutFilesDrawsNoRows() {
    let plain = ConversationMessage(
      id: "a", role: .agent, createdAt: Date(), completedAt: Date(),
      parts: [.text(TextPart(id: "t", kind: .text, text: "Just words."))]
    )
    let card = card(preview([plain]))

    XCTAssertEqual(card.filePathsForTesting["a"], [])
  }

  func testUseButtonReachesTheCardsCallback() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("boltty-card-use.mp4")
    try "x".write(to: url, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: url) }

    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: 520, height: 320)
    var used: [URL] = []
    card.onUseFile = { used.append($0) }
    card.apply(preview([answerWithFiles([url.path])]))
    card.layoutSubtreeIfNeeded()

    let rows = card.messageFileRowsForTesting["a"] ?? []
    XCTAssertEqual(rows.count, 1)
    XCTAssertFalse(rows[0].useButtonForTesting.isHidden)
    rows[0].useButtonForTesting.performClick(nil)

    XCTAssertEqual(used, [url])
  }

  func testFileRowsSurviveATextUpdate() {
    let id = UUID()
    func preview(id: UUID, _ messages: [ConversationMessage]) -> BolttyAISessionPreview {
      BolttyAISessionPreview(
        id: id, title: "Chat", agent: .opencode, state: .finished, body: "",
        messages: messages
      )
    }
    let card = card(preview(id: id, [answerWithFiles(["/tmp/out.mp4"])]))
    let messageRow = card.messageFileRowsForTesting["a"]?.first
    XCTAssertNotNil(messageRow)

    var updated = answerWithFiles(["/tmp/out.mp4"])
    updated.parts = [
      .text(TextPart(id: "t", kind: .text, text: "Done, with more detail.")),
      .activity(AgentActivity(id: "act", name: "write", state: .completed, files: ["/tmp/out.mp4"])),
    ]
    card.apply(preview(id: id, [updated]))
    card.layoutSubtreeIfNeeded()

    XCTAssertTrue(
      card.messageFileRowsForTesting["a"]?.first === messageRow,
      "new words must not rebuild the file rows mid-turn"
    )
  }
}

@MainActor
final class PaletteSentFilesTests: XCTestCase {
  private let path = "/tmp/boltty-sent-report.pdf"

  private func request(id: String = "u", _ text: String?, files: [String]) -> ConversationMessage {
    var parts: [ConversationPart] = text.map { [.text(TextPart(id: "t", kind: .text, text: $0))] } ?? []
    parts += files.map { path in
      .attachment(ConversationAttachment(
        id: "sent-\(path)", displayName: "Report.pdf", url: URL(fileURLWithPath: path)))
    }
    return ConversationMessage(id: id, role: .user, createdAt: Date(), completedAt: Date(), parts: parts)
  }

  private func preview(_ id: UUID, _ messages: [ConversationMessage]) -> BolttyAISessionPreview {
    BolttyAISessionPreview(
      id: id, title: "Chat", agent: .opencode, state: .finished, body: "", messages: messages)
  }

  private func card(_ messages: [ConversationMessage]) -> BolttyAIPreviewCard {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: 520, height: 420)
    card.apply(preview(UUID(), messages))
    card.layoutSubtreeIfNeeded()
    return card
  }

  func testWhatTheAgentMadeStaysARow() {
    let answer = ConversationMessage(
      id: "a", role: .agent, createdAt: Date(), completedAt: Date(),
      parts: [.attachment(ConversationAttachment(
        id: "x", displayName: "out.mp4", url: URL(fileURLWithPath: "/tmp/out.mp4")))])
    let card = card([answer])

    XCTAssertEqual(card.messageFileRowsForTesting["a"]?.count, 1)
    XCTAssertEqual(card.messageSentCardsForTesting["a"]?.count, 0)
  }

  func testASentFileFliesFromTheStripToItsCard() throws {
    try XCTSkipIf(MotionPreferences.reduceMotion, "Reduce Motion lands everything in place")
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: 520, height: 420)
    card.wantsLayer = true
    let window = NSWindow(
      contentRect: card.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = card
    window.setFrame(NSRect(x: -20_000, y: -20_000, width: 520, height: 420), display: false)
    window.orderFrontRegardless()
    addTeardownBlock { MainActor.assumeIsolated { window.close() } }

    let id = UUID()
    let first = request(id: "q1", "First", files: [])
    let answer = ConversationMessage(
      id: "a1", role: .agent, createdAt: Date(), completedAt: Date(),
      parts: [.text(TextPart(id: "t", kind: .text, text: "Answer."))])
    card.apply(preview(id, [first, answer]))
    card.layoutSubtreeIfNeeded()

    let other = "/tmp/boltty-sent-notes.txt"
    let chip = NSRect(x: 60, y: 30, width: 100, height: 100)
    let picture = NSImage(size: chip.size, flipped: false) { rect in
      NSColor.systemGreen.setFill()
      rect.fill()
      return true
    }
    card.prepareFileFlights([path: .init(frameInWindow: chip, image: picture)])
    card.apply(preview(id, [first, answer, request(id: "q2", "Compare", files: [path, other])]))

    let flights = card.fileFlightsForTesting
    XCTAssertEqual(flights.map(\.path), [path, other])
    let row = try XCTUnwrap(card.messageRowForTesting("q2"))
    let cards = try XCTUnwrap(card.messageSentCardsForTesting["q2"])
    XCTAssertEqual(flights[0].start, card.convert(chip, from: nil), "from where the card stood")
    XCTAssertEqual(flights[0].start.size, flights[0].landing.size, "and it keeps its shape")
    XCTAssertEqual(card.fileFlightGrowsForTesting.first, true)
    if PaletteEffects.shared != nil {
      XCTAssertEqual(card.fileFlightWhipsForTesting, 1, "the card flies on the GPU, bending")
    }
    XCTAssertEqual(flights[1].start.minX, flights[1].landing.minX, accuracy: 0.5,
                   "a file scrolled out of the strip rises straight up")
    XCTAssertEqual(flights[1].start.size, flights[1].landing.size)
    XCTAssertEqual(row.alphaValue, 0, "the row waits for its flights to land")

    let deadline = Date().addingTimeInterval(AgentPaletteMetrics.previewSendFlightDuration + 3)
    while row.alphaValue < 1, Date() < deadline {
      RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    XCTAssertEqual(row.alphaValue, 1)
    for (flight, file) in zip(flights, cards) {
      let frame = card.convert(file.bounds, from: file)
      XCTAssertEqual(flight.landing.minX, frame.minX, accuracy: 0.5)
      XCTAssertEqual(flight.landing.midY, frame.midY, accuracy: 0.5, "onto its card")
    }
  }
}

@MainActor
final class SentFilePreviewTests: XCTestCase {
  private var root: URL!

  override func setUp() async throws {
    try await super.setUp()
    root = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("boltty-sent-preview-\(UUID().uuidString)")
  }

  override func tearDown() async throws {
    try? FileManager.default.removeItem(at: root)
    try await super.tearDown()
  }

  func testARebuiltPreviewIsWhatLiftingEveryRequestAgainGives() throws {
    let store = ConversationStore(persistence: ConversationPersistence(root: root))
    defer { store.close() }
    let panel: any BolttyAIConversations = ChatWorkspaceCoordinator(
      store: store, engine: ConversationEngine(store: store, client: FakeAgentClient()))
    let chat = store.createConversation(title: "Files", workingDirectory: "/tmp")
    let report = SentFile(path: "/tmp/report.pdf", label: "file1", name: "report.pdf")
    let notes = SentFile(path: "/tmp/notes.txt", label: "file2", name: "notes.txt")
    store.recordSentFiles([report], for: chat.id)
    store.appendUserMessage(
      id: "q1", text: "Summarise /tmp/report.pdf", attachments: [], to: chat.id)

    func requests() -> [String] {
      let messages = panel.preview(for: chat.id)?.messages ?? []
      let files = store.conversation(id: chat.id)?.sentFiles ?? []
      XCTAssertEqual(
        messages, store.transcript(id: chat.id).messages.map { SentFile.lift($0, files: files) })
      return messages.filter { $0.role == .user }.map(\.plainText)
    }

    XCTAssertEqual(requests(), ["Summarise file1"])
    XCTAssertEqual(requests(), ["Summarise file1"], "built again, the same")

    store.appendUserMessage(
      id: "q2", text: "Compare /tmp/report.pdf with /tmp/notes.txt", attachments: [], to: chat.id)
    XCTAssertEqual(requests(), ["Summarise file1", "Compare file1 with /tmp/notes.txt"],
                   "a new request is lifted")

    store.recordSentFiles([notes], for: chat.id)
    XCTAssertEqual(requests(), ["Summarise file1", "Compare file1 with file2"],
                   "a file remembered later lifts the requests already drawn")

    var rewritten = store.transcript(id: chat.id).messages
    let first = try XCTUnwrap(rewritten.firstIndex { $0.id == "q1" })
    rewritten[first].parts = [.text(TextPart(id: "q1-text", kind: .text, text: "Read /tmp/notes.txt"))]
    store.replaceMessages(rewritten, in: chat.id, openInteractions: [])
    XCTAssertEqual(requests(), ["Read file2", "Compare file1 with file2"],
                   "words rewritten under the same id are read again, not remembered")
  }
}

@MainActor
final class PaletteAnswerCopyTests: XCTestCase {
  private func message(
    _ id: String,
    role: ConversationMessage.Role,
    parts: [ConversationPart]
  ) -> ConversationMessage {
    ConversationMessage(
      id: id, role: role, createdAt: Date(), completedAt: Date(), parts: parts
    )
  }

  private func prose(_ id: String, _ text: String) -> ConversationPart {
    .text(TextPart(id: id, kind: .text, text: text))
  }

  func testCopyingTakesTheWordsAndLeavesTheToolLog() {
    let value = message("a", role: .agent, parts: [
      .activity(AgentActivity(id: "1", name: "read", summary: nil, state: .completed,
                              files: ["/x/Thing.swift"])),
      prose("t", "Run `ffmpeg -i in.mov out.mp4`."),
    ])

    XCTAssertEqual(value.copyableText, "Run `ffmpeg -i in.mov out.mp4`.")
    XCTAssertTrue(value.paletteText.contains("read"), "the log still belongs on screen")
  }

  func testATurnWithNoProseHasNothingToCopy() {
    let value = message("a", role: .agent, parts: [
      .activity(AgentActivity(id: "1", name: "bash", summary: "swift build",
                              state: .completed, files: [])),
    ])

    XCTAssertTrue(value.copyableText.isEmpty)
  }

  func testTheButtonStandsUnderTheAnswerAndCopiesIt() throws {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: AgentPaletteMetrics.promptSize.width, height: 320)
    let answer = message("a", role: .agent, parts: [prose("t", "## Done\n\nTwo files changed.")])
    card.apply(BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .opencode, state: .finished, body: "",
      messages: [message("u", role: .user, parts: [prose("ut", "Питання")]), answer]
    ))
    card.layoutSubtreeIfNeeded()

    let row = try XCTUnwrap(card.messageRowForTesting("a"))
    XCTAssertTrue(row.isCopyVisibleForTesting, "there without the pointer")

    NSPasteboard.general.clearContents()
    row.pressCopyForTesting()
    XCTAssertEqual(NSPasteboard.general.string(forType: .string), "## Done\n\nTwo files changed.")
  }

  func testReadAloudSitsBesideCopyAndStaysUpWhileItSpeaks() throws {
    SpeechOutput.setLanguagesForTesting(["en"])
    addTeardownBlock { await MainActor.run { SpeechOutput.setLanguagesForTesting([]) } }
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: AgentPaletteMetrics.promptSize.width, height: 320)
    var spoken: [String] = []
    card.onAction = { action in
      if case let .message(.speak(message)) = action { spoken.append(message.id) }
    }
    let answer = message("a", role: .agent, parts: [prose("t", "Two files changed.")])
    card.apply(BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .opencode, state: .finished, body: "",
      messages: [message("u", role: .user, parts: [prose("ut", "Питання")]), answer]
    ))
    card.layoutSubtreeIfNeeded()

    let row = try XCTUnwrap(card.messageRowForTesting("a"))
    XCTAssertTrue(row.isSpeakVisibleForTesting, "there without the pointer")
    row.pressSpeakForTesting()
    XCTAssertEqual(spoken, ["a"])

    card.speakingMessageID = "a"
    XCTAssertTrue(row.isSpeakVisibleForTesting, "the stop stays under the answer while it is read")
    XCTAssertTrue(row.isCopyVisibleForTesting)

    card.speakingMessageID = nil
    XCTAssertTrue(row.isSpeakVisibleForTesting)
  }

  func testASentStandInHandsItsRowToTheStoredMessage() throws {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: AgentPaletteMetrics.promptSize.width, height: 420)
    let id = UUID()
    let first = message("u0", role: .user, parts: [prose("u0t", "Rename them")])
    let answer = message("a0", role: .agent, parts: [prose("a0t", "Done.")])
    func preview(_ last: ConversationMessage) -> BolttyAISessionPreview {
      BolttyAISessionPreview(id: id, title: "Chat", agent: .claude, state: .running, body: "",
                              messages: [first, answer, last])
    }
    card.apply(BolttyAISessionPreview(id: id, title: "Chat", agent: .claude, state: .finished,
                                       body: "", messages: [first, answer]))
    card.apply(preview(message("pending-\(id)", role: .user, parts: [prose("p", "And the subtitles")])))
    let standIn = try XCTUnwrap(card.messageIdentityForTesting("pending-\(id)"))

    card.apply(preview(message("u1", role: .user, parts: [prose("u1t", "And the subtitles")])))

    XCTAssertEqual(card.messageIdentityForTesting("u1"), standIn)
    XCTAssertNil(card.messageIdentityForTesting("pending-\(id)"))
  }

  func testARenamedReplyKeepsTheRowItWasShownIn() throws {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: AgentPaletteMetrics.promptSize.width, height: 420)
    let id = UUID()
    let question = message("u0", role: .user, parts: [prose("u0t", "Rename them")])
    func show(_ state: AgentReportedState, _ messages: [ConversationMessage]) {
      card.apply(BolttyAISessionPreview(id: id, title: "Chat", agent: .grok, state: state, body: "", messages: messages))
    }
    show(.running, [question, ConversationMessage(id: "live", role: .agent, createdAt: Date(), parts: [prose("l", "Done.")])])
    let row = try XCTUnwrap(card.messageRowForTesting("live"))

    show(.finished, [question, message("stored", role: .agent, parts: [prose("s", "Done.")])])

    XCTAssertTrue(card.messageRowForTesting("stored") === row)
    XCTAssertNil(card.messageRowForTesting("live"))
  }

  func testAReplyFoldedAwayIsNotHandedToTheTurnsLastAnswer() throws {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: AgentPaletteMetrics.promptSize.width, height: 420)
    let id = UUID()
    let question = message("u0", role: .user, parts: [prose("u0t", "Check the build")])
    let looking = ConversationMessage(id: "m1", role: .agent, createdAt: Date(), parts: [
      prose("m1t", "Looking."),
      .activity(AgentActivity(id: "a1", name: "bash", summary: "make", state: .completed)),
    ])
    func show(_ state: AgentReportedState, _ messages: [ConversationMessage]) {
      card.apply(BolttyAISessionPreview(id: id, title: "Chat", agent: .claude, state: state, body: "", messages: messages))
    }
    show(.running, [question, looking])
    let row = try XCTUnwrap(card.messageRowForTesting("m1"))

    show(.finished, [question, looking, message("m3", role: .agent, parts: [prose("m3t", "It builds.")])])

    let answer = try XCTUnwrap(card.messageRowForTesting("m3"))
    XCTAssertFalse(answer === row)
  }

  func testARenamedReplyTakesItsOwnTurnsRowNotAnOlderStreamedOne() throws {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: AgentPaletteMetrics.promptSize.width, height: 420)
    let id = UUID()
    let first = message("u1", role: .user, parts: [prose("u1t", "One")])
    let second = message("u2", role: .user, parts: [prose("u2t", "Two")])
    func show(_ state: AgentReportedState, _ messages: [ConversationMessage]) {
      card.apply(BolttyAISessionPreview(id: id, title: "Chat", agent: .grok, state: state, body: "", messages: messages))
    }
    show(.running, [first, ConversationMessage(id: "x", role: .agent, createdAt: Date(), parts: [prose("x", "First.")])])
    let x = message("x", role: .agent, parts: [prose("x", "First.")])
    show(.finished, [first, x])
    let older = try XCTUnwrap(card.messageRowForTesting("x"))
    show(.finished, [first, x, second, message("y", role: .agent, parts: [prose("y", "Second.")])])
    let latest = try XCTUnwrap(card.messageRowForTesting("y"))

    show(.finished, [
      first, message("r1", role: .agent, parts: [prose("r1", "First.")]),
      second, message("r2", role: .agent, parts: [prose("r2", "Second.")]),
    ])

    XCTAssertTrue(card.messageRowForTesting("r2") === latest)
    XCTAssertFalse(card.messageRowForTesting("r1") === older)
  }

  func testARequestOffersItsCopyOnlyUnderThePointer() throws {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: AgentPaletteMetrics.promptSize.width, height: 320)
    card.apply(BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .opencode, state: .finished, body: "",
      messages: [message("u", role: .user, parts: [prose("ut", "Питання")])]
    ))
    card.layoutSubtreeIfNeeded()

    let row = try XCTUnwrap(card.messageRowForTesting("u"))
    XCTAssertFalse(row.isCopyVisibleForTesting)
    row.hoverForTesting(true)
    XCTAssertTrue(row.isCopyVisibleForTesting)
    row.hoverForTesting(false)
    XCTAssertFalse(row.isCopyVisibleForTesting)
  }
}

@MainActor
final class PaletteThinkingVocabularyTests: XCTestCase {
  private func card(_ preview: BolttyAISessionPreview) -> BolttyAIPreviewCard {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: AgentPaletteMetrics.promptSize.width, height: 320)
    card.apply(preview)
    card.layoutSubtreeIfNeeded()
    return card
  }

  private func running(_ parts: [ConversationPart]) -> BolttyAISessionPreview {
    BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .opencode, state: .running, body: "",
      messages: [
        ConversationMessage(id: "u", role: .user, createdAt: Date(), completedAt: Date(),
                            parts: [.text(TextPart(id: "ut", kind: .text, text: "Стисни це"))]),
        ConversationMessage(id: "a", role: .agent, createdAt: Date(), parts: parts),
      ]
    )
  }

  func testTheWorkingLineStandsUnderARunningTurn() {
    let card = card(
      BolttyAISessionPreview(
        id: UUID(), title: "Chat", agent: .opencode, state: .running, body: "",
        messages: [
          ConversationMessage(
            id: "u", role: .user, createdAt: Date(), completedAt: Date(),
            parts: [.text(TextPart(id: "ut", kind: .text, text: "Питання"))]
          ),
          ConversationMessage(
            id: "a", role: .agent, createdAt: Date(), completedAt: Date(),
            parts: [.text(TextPart(id: "at", kind: .text, text: "An answer already landed."))]
          ),
        ]
      )
    )

    let line = card.deckForTesting
    XCTAssertFalse(line.isHidden, "the deck stands under the running turn")
  }
}

@MainActor
final class PaletteActivityRowTests: XCTestCase {
  private func activity(
    _ id: String,
    _ name: String,
    state: AgentActivity.State = .completed,
    summary: String? = nil,
    detail: String? = nil,
    files: [String] = []
  ) -> ConversationPart {
    .activity(AgentActivity(
      id: id, name: name, summary: summary, state: state, detail: detail, files: files
    ))
  }

  private func answer(_ parts: [ConversationPart]) -> ConversationMessage {
    ConversationMessage(
      id: "a", role: .agent, createdAt: Date(), completedAt: Date(), parts: parts
    )
  }

  private func card(_ message: ConversationMessage) -> BolttyAIPreviewCard {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: AgentPaletteMetrics.promptSize.width, height: 520)
    card.apply(BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .opencode, state: .finished, body: "",
      messages: [message]
    ))
    card.layoutSubtreeIfNeeded()
    return card
  }

  func testTheBodyKeepsTheOrderTheTurnHappenedIn() {
    let segments = answer([
      .text(TextPart(id: "t1", kind: .text, text: "Looking.")),
      activity("1", "read", files: ["/x/File.swift"]),
      .text(TextPart(id: "t2", kind: .text, text: "Found it.")),
    ]).paletteSegments

    guard case let .text(first) = segments.first,
          case let .group(work) = segments[1],
          case let .text(last) = segments[2]
    else { return XCTFail("expected text, pill, text — got \(segments)") }
    XCTAssertEqual(segments.count, 3)
    XCTAssertEqual(first, [.prose("Looking.")])
    XCTAssertEqual(work.map(\.id), ["1"])
    XCTAssertEqual(last, [.prose("Found it.")])
  }

  func testARunOfToolCallsIsOneGroup() {
    let segments = answer([
      activity("1", "read"), activity("2", "write"), activity("3", "bash"),
    ]).paletteSegments

    guard segments.count == 1, case let .group(run) = segments[0]
    else { return XCTFail("expected one group — got \(segments)") }
    XCTAssertEqual(run.map(\.id), ["1", "2", "3"])
  }

  func testASingleToolCallIsAPillInItsOwnWords() {
    let segments = answer([
      .text(TextPart(id: "t", kind: .text, text: "Looking.")),
      activity("1", "read", summary: "Read README.md"),
    ]).paletteSegments

    guard case let .group(work)? = segments.last else { return XCTFail("expected a pill — got \(segments)") }
    XCTAssertEqual(AgentActivityGroup.summary(of: work), "Read README.md")
  }

  func testACompactionBreaksARunAndStandsAlone() {
    let segments = answer([
      activity("1", "read"), activity("2", "bash"),
      .activity(AgentCompaction.activity(id: "c")),
      activity("3", "read"), activity("4", "bash"),
    ]).paletteSegments

    XCTAssertEqual(segments.count, 3)
    guard case .group = segments[0], case let .activity(middle) = segments[1], case .group = segments[2]
    else { return XCTFail("expected group, compaction, group — got \(segments)") }
    XCTAssertEqual(middle.id, "c")
  }

  func testReasoningBesideACallIsAThoughtInItsPill() {
    let segments = answer([
      .reasoning(TextPart(id: "r", kind: .reasoning, text: "Міркую.")),
      activity("1", "read"),
    ]).paletteSegments

    XCTAssertEqual(segments.count, 1)
    guard case let .group(work) = segments[0] else { return XCTFail("expected the pill alone") }
    XCTAssertEqual(work.map(\.isThought), [true, false])
  }

  func testTheCardDrawsAGroupAndNotAWordOfItInTheProse() throws {
    let card = card(answer([
      .text(TextPart(id: "t", kind: .text, text: "Done.")),
      activity("1", "read", summary: "AgentPaletteView.swift"),
      activity("2", "bash", state: .failed, summary: "swift build"),
    ]))

    let row = try XCTUnwrap(card.messageRowForTesting("a"))
    let group = try XCTUnwrap(row.activityGroupsForTesting.first)
    XCTAssertEqual(group.headlineForTesting, "Read 1 file, ran 1 command")
    XCTAssertFalse(group.isOpenForTesting, "a run is one line until it is pressed")
    group.pressForTesting()
    card.layoutSubtreeIfNeeded()
    XCTAssertTrue(group.isOpenForTesting)
    XCTAssertEqual(group.rows.map(\.headlineForTesting),
                   ["Read AgentPaletteView.swift", "Ran swift build"])
    XCTAssertEqual(row.answerViewsForTesting.count, 1)
    let prose = try XCTUnwrap(row.answerViewsForTesting.first).attributedStringValue.string
    XCTAssertEqual(prose, "Done.", "the headline is a row, so it is not also a sentence")
  }

  func testOnlyARowWithOutputOffersToOpen() throws {
    let card = card(answer([
      activity("1", "read", state: .running),
      activity("2", "bash", detail: "3 warnings"),
    ]))

    let group = try XCTUnwrap(card.messageRowForTesting("a")?.activityGroupsForTesting.first)
    group.pressForTesting()
    XCTAssertEqual(group.rows.map(\.hasDisclosureForTesting), [false, true])
  }

  func testARunOfOneStepIsThatStepsLine() throws {
    let card = card(answer([
      .reasoning(TextPart(id: "r", kind: .reasoning, text: "**Building**")),
      activity("1", "bash", summary: "swift build", detail: "ok"),
    ]))
    let group = try XCTUnwrap(card.messageRowForTesting("a")?.activityGroupsForTesting.first)
    XCTAssertTrue(group.isOpenForTesting, "a heading over one step says the step twice")
    XCTAssertEqual(group.rows.last?.headlineForTesting, "Ran swift build")
  }

  func testAPressOpensACommandAndFoldsItAgain() throws {
    let card = card(answer([activity("1", "bash", summary: "swift build",
                                     detail: "warning: unused result")]))
    let row = try XCTUnwrap(card.messageRowForTesting("a"))
    let tool = try XCTUnwrap(row.activityGroupsForTesting.first?.rows.first)

    XCTAssertFalse(tool.isDetailVisibleForTesting)
    tool.pressForTesting()
    card.layoutSubtreeIfNeeded()
    XCTAssertTrue(tool.isDetailVisibleForTesting)
    XCTAssertEqual(tool.detailForTesting, "warning: unused result")
    XCTAssertEqual(card.expandedActivitiesForTesting, ["1"])

    tool.pressForTesting()
    card.layoutSubtreeIfNeeded()
    XCTAssertFalse(tool.isDetailVisibleForTesting)
    XCTAssertTrue(card.expandedActivitiesForTesting.isEmpty)
  }

  func testAFinishedStepWearsItsKind() {
    XCTAssertEqual(PaletteActivityRowView.icon(for: AgentActivity(id: "r", name: "read", state: .completed)), .doc)
    XCTAssertEqual(PaletteActivityRowView.icon(for: AgentActivity(id: "c", name: "bash", state: .completed)), .terminal)
    XCTAssertEqual(PaletteActivityRowView.icon(for: AgentActivity(id: "f", name: "bash", state: .failed)), .warning)
    XCTAssertEqual(PaletteActivityRowView.icon(for: AgentActivityGroup.thought(id: "t", text: "Hm")), .brain)
  }

  func testARowWithNoOutputDoesNotRespondToBeingPressed() throws {
    let card = card(answer([activity("1", "read", state: .running)]))
    let tool = try XCTUnwrap(card.messageRowForTesting("a")?.activityGroupsForTesting.first?.rows.first)

    tool.pressForTesting()

    XCTAssertTrue(card.expandedActivitiesForTesting.isEmpty)
  }

  func testOutputIsCutInLinesAndSaysHowManyItKeptBack() {
    let long = (1...60).map { "line \($0)" }.joined(separator: "\n")

    let shown = StepWords.shown(long)

    let lines = shown.split(separator: "\n")
    XCTAssertEqual(lines.count, AgentPaletteMetrics.stepOutputLineCap + 1)
    XCTAssertEqual(lines.first, "line 1")
    XCTAssertEqual(lines.last, "… \(60 - AgentPaletteMetrics.stepOutputLineCap) more lines")
  }

  func testShortOutputIsShownWhole() {
    XCTAssertEqual(StepWords.shown("  two\nlines  "), "two\nlines")
  }

  func testAnOpenRowSurvivesTheNextTickOfTheSameTurn() throws {
    let card = card(answer([activity("1", "bash", state: .running, detail: "building")]))
    let row = try XCTUnwrap(card.messageRowForTesting("a"))
    try XCTUnwrap(row.activityGroupsForTesting.first?.rows.first).pressForTesting()
    card.layoutSubtreeIfNeeded()

    row.apply(answer([activity("1", "bash", state: .completed, detail: "building\ndone")]))
    card.layoutSubtreeIfNeeded()

    let tool = try XCTUnwrap(row.activityGroupsForTesting.first?.rows.first)
    XCTAssertTrue(tool.isDetailVisibleForTesting, "the row stayed open")
    XCTAssertEqual(tool.detailForTesting, "building\ndone", "and caught up with the tool")
  }
}

@MainActor
final class PaletteTranscriptTests: XCTestCase {
  private let start = Date(timeIntervalSince1970: 1_000_000)

  private func user(_ id: String, at offset: TimeInterval = 0) -> ConversationMessage {
    ConversationMessage(
      id: id, role: .user, createdAt: start.addingTimeInterval(offset),
      completedAt: start.addingTimeInterval(offset),
      parts: [.text(TextPart(id: id + "t", kind: .text, text: "Зроби"))])
  }

  private func work(_ id: String, done: TimeInterval? = 483) -> ConversationMessage {
    ConversationMessage(
      id: id, role: .agent, createdAt: start.addingTimeInterval(1),
      completedAt: done.map { start.addingTimeInterval($0) },
      parts: [
        .text(TextPart(id: id + "1", kind: .text, text: "Приберу капс.")),
        .activity(AgentActivity(id: id + "e", name: "Edit", state: .completed)),
        .activity(AgentActivity(id: id + "r", name: "Read", state: .completed)),
        .text(TextPart(id: id + "2", kind: .text, text: "Скоротив вступи.")),
      ])
  }

  private func answerOnly(_ id: String) -> ConversationMessage {
    ConversationMessage(
      id: id, role: .agent, createdAt: start, completedAt: start.addingTimeInterval(2),
      parts: [.text(TextPart(id: id + "t", kind: .text, text: "Так."))])
  }

  private func wordsOnly(_ message: ConversationMessage) -> ConversationMessage {
    var kept = message
    kept.parts = message.parts.filter { if case .text = $0 { return true }; return false }
    return kept
  }

  func testAFinishedTurnFoldsToOneRowOverItsAnswer() {
    let items = PaletteTranscript.items(for: [user("u"), work("a")], isBusy: false)

    XCTAssertEqual(items.count, 3)
    guard case let .turnWork(row) = items[1], case let .message(words, _) = items[2]
    else { return XCTFail("got \(items)") }
    XCTAssertEqual(words.copyableText, "Скоротив вступи.", "what was said on the way folds with the work")
    XCTAssertFalse(row.isOpen)
    XCTAssertEqual(row.text, "Worked for 8m 3s")
    XCTAssertEqual(row.steps.map(\.id), ["ae", "ar"])
  }

  func testWhatTheTurnMadeStaysUnderItsWordsWhenTheWorkFolds() {
    var made = work("a")
    var activity = AgentActivity(id: "am", name: "bash", state: .completed, kind: .command)
    activity.made = ["/tmp/report.pdf"]
    made.parts.append(.activity(activity))
    let items = PaletteTranscript.items(for: [user("u"), made], isBusy: false)

    guard case let .message(words, _) = items.last else { return XCTFail("got \(items)") }
    XCTAssertEqual(words.fileCards, ["/tmp/report.pdf"])
  }

  func testOpeningTheRowShowsTheTurnAsItHappened() {
    let items = PaletteTranscript.items(for: [user("u"), work("a")], isBusy: false, openTurns: ["u"])

    guard case let .turnWork(row) = items[1], case let .message(whole, _) = items[2]
    else { return XCTFail("got \(items)") }
    XCTAssertTrue(row.isOpen)
    XCTAssertEqual(whole, work("a"), "the words and the work between them, in order")
  }

  func testAFoldedTurnKeepsTheAnswersRowAndWhatWasMadeOnTheWay() throws {
    var made = work("a")
    var activity = AgentActivity(id: "am", name: "bash", state: .completed, kind: .command)
    activity.made = ["/tmp/report.pdf"]
    made.parts.append(.activity(activity))
    let items = PaletteTranscript.items(for: [user("u"), made, answerOnly("b")], isBusy: false)

    XCTAssertEqual(items.count, 3)
    guard case let .message(answer, _) = items.last else { return XCTFail("got \(items)") }
    XCTAssertEqual(answer.id, "b")
    XCTAssertEqual(answer.copyableText, "Так.")
    XCTAssertEqual(answer.fileCards, ["/tmp/report.pdf"])
  }

  func testFindingOpensTheTurnsThatHoldTheWords() {
    let timeline = ChatTimeline(BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .codex, state: .finished, body: "",
      messages: [user("u"), work("a"), user("u2", at: 600), answerOnly("b")]))
    XCTAssertEqual(timeline.turns(mentioning: "капс"), ["u"])
    XCTAssertEqual(timeline.turns(mentioning: "Зроби"), [], "a question is never folded")
    XCTAssertEqual(timeline.turns(mentioning: ""), [])
  }

  func testATurnOfOneRunOpensWithItsStepsInSight() {
    let timeline = ChatTimeline(BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .codex, state: .finished, body: "",
      messages: [user("u"), work("a"), user("u2", at: 600), work("b"), work("c")]))
    XCTAssertEqual(timeline.onlyRun(in: "u"), "group:ae")
    XCTAssertNil(timeline.onlyRun(in: "u2"))
  }

  func testARunningTurnHasNoRowAndItsWorkGoesToTheDeck() {
    let items = PaletteTranscript.items(for: [user("u"), work("a", done: nil)], isBusy: true)

    XCTAssertEqual(items, [.message(user("u"), folded: false), .message(wordsOnly(work("a", done: nil)), folded: false)])
  }

  func testATurnThatHasOnlyJustStartedIsHeaded() {
    let items = PaletteTranscript.items(for: [user("u")], isBusy: true)

    XCTAssertEqual(items, [.message(user("u"), folded: false)])
  }

  func testAnAnswerWithNoWorkHasNoHeader() {
    let items = PaletteTranscript.items(for: [user("u"), answerOnly("a")], isBusy: false)

    XCTAssertEqual(items, [.message(user("u"), folded: false), .message(answerOnly("a"), folded: false)])
  }

  func testEachTurnIsHeadedAndOnlyTheLastRuns() {
    let items = PaletteTranscript.items(
      for: [user("u1"), work("a1"), user("u2", at: 600), work("a2", done: nil)],
      isBusy: true)

    let rows = items.compactMap { item -> PaletteTurnWork? in
      if case let .turnWork(row) = item { return row }
      return nil
    }
    XCTAssertEqual(rows.map(\.id), ["u1"])
  }

  func testDurationsReadTheWayAPersonSaysThem() {
    XCTAssertEqual(PaletteTurnWork.duration(12), "12s")
    XCTAssertEqual(PaletteTurnWork.duration(483), "8m 3s")
    XCTAssertEqual(PaletteTurnWork.duration(3_840), "1h 4m")
  }

  func testThePillSaysTheWorkInTheOrderItWasDone() {
    func call(_ name: String, _ summary: String? = nil) -> AgentActivity {
      AgentActivity(id: name + (summary ?? ""), name: name, summary: summary)
    }
    XCTAssertEqual(
      AgentActivityGroup.summary(of: [
        AgentActivityGroup.thought(id: "th"), call("shell", "ls -la"), call("shell", "git status"),
        call("Read", "a.swift"), call("Read", "b.swift"), call("shell", "cat /workspace/home/x"),
      ]),
      "Ran 3 commands, read 2 files")
    XCTAssertEqual(AgentActivityGroup.summary(of: [call("Bash", "List files in current directory")]),
                   "List files in current directory", "a call the CLI put in a sentence keeps it")
    XCTAssertEqual(AgentActivityGroup.summary(of: [call("Edit"), call("Edit"), call("Grep")]),
                   "Edited 2 files, ran 1 search")
  }

  func testARunCountsEachFileOnceAndLeavesItsThoughtsOut() {
    func step(_ name: String, _ file: String) -> [AgentActivity] {
      [AgentActivityGroup.thought(id: "t" + name + file),
       AgentActivity(id: name + file, name: name, state: .completed, files: ["/x/" + file])]
    }
    XCTAssertEqual(
      AgentActivityGroup.summary(of: step("read", "App.tsx") + step("read", "App.tsx")
        + step("read", "config.ts") + step("edit", "config.ts")),
      "Read 2 files, edited 1 file")
    XCTAssertEqual(
      AgentActivityGroup.summary(of: [AgentActivity(id: "c", name: "bash", summary: "ls", state: .completed)]),
      "Ran ls")
  }

  private func step(_ id: String, _ tool: String, _ file: String) -> ConversationMessage {
    ConversationMessage(
      id: id, role: .agent, createdAt: start.addingTimeInterval(1), completedAt: start.addingTimeInterval(2),
      parts: [
        .reasoning(TextPart(id: id + "r", kind: .reasoning, text: "hm")),
        .activity(AgentActivity(id: id + "c", name: tool, state: .completed, files: ["/x/" + file])),
      ])
  }

  func testWordlessStepsJoinTheMessageAfterThemAsOnePill() throws {
    let answer = ConversationMessage(
      id: "a", role: .agent, createdAt: start.addingTimeInterval(3), completedAt: nil,
      parts: [.text(TextPart(id: "at", kind: .text, text: "Готово."))])
    let messages = [user("u"), step("s1", "read", "App.tsx"), step("s2", "read", "config.ts"),
                    step("s3", "edit", "config.ts"), answer]

    let running = PaletteTranscript.items(for: messages, isBusy: true)
    XCTAssertEqual(running.count, 2, "the request, and one row for the whole stretch")
    guard case let .message(joined, folded) = running[1] else { return XCTFail("got \(running)") }
    XCTAssertEqual(joined.id, "s1", "the stretch keeps its first message's id")
    XCTAssertFalse(folded)
    XCTAssertEqual(joined.paletteSegments.count, 1, "the words alone: the work is the deck's")

    XCTAssertEqual(PaletteTranscript.rowID(of: "a", in: messages), "s1")
    XCTAssertEqual(PaletteTranscript.rowID(of: "s2", in: messages), "s1")
    XCTAssertEqual(PaletteTranscript.rowID(of: "u", in: messages), "u")

    var done = messages
    done[4].completedAt = start.addingTimeInterval(9)
    let finished = PaletteTranscript.items(for: done, isBusy: false)
    guard case let .turnWork(row) = finished[1], case let .message(words, _) = finished[2]
    else { return XCTFail("got \(finished)") }
    XCTAssertEqual(row.text, "Worked for 9s")
    XCTAssertEqual(words.id, "s1")
  }

  func testWordsAndFailuresEndAStretch() {
    var stopped = step("s2", "read", "b.swift")
    stopped.failure = MessageFailure(name: "aborted", message: "Step interrupted")
    let joined = PaletteTranscript.joined([
      step("s1", "read", "a.swift"), stopped, step("s3", "read", "c.swift"), answerOnly("a"),
    ])
    XCTAssertEqual(joined.map(\.id), ["s1", "s3"])
    XCTAssertEqual(joined[0].failure?.isAbort, true, "the stop ends the first stretch")
  }

  func testAThoughtJoinsTheWorkBesideItOrStandsAloneWhereItCame() {
    let reply = ConversationMessage(
      id: "a", role: .agent, createdAt: Date(), completedAt: Date(),
      parts: [
        .text(TextPart(id: "p1", kind: .text, text: "I'll look.")),
        .reasoning(TextPart(id: "r1", kind: .reasoning, text: "hm")),
        .activity(AgentActivity(id: "c1", name: "shell", summary: "ls", state: .completed)),
        .text(TextPart(id: "p2", kind: .text, text: "Found it.")),
        .reasoning(TextPart(id: "r2", kind: .reasoning, text: "and")),
        .text(TextPart(id: "p3", kind: .text, text: "Done.")),
      ])
    let segments = reply.paletteSegments
    XCTAssertEqual(segments.count, 5)
    guard case let .group(work) = segments[1] else { return XCTFail("the work is one pill") }
    XCTAssertEqual(work.map(\.isThought), [true, false])
    XCTAssertEqual(AgentActivityGroup.id(of: work), "group:c1", "known by its call, not its thought")
    guard case let .text(found) = segments[2], case let .group(alone) = segments[3],
          case let .text(done) = segments[4]
    else { return XCTFail("a thought with no work beside it stands where it came — got \(segments)") }
    XCTAssertEqual(found, [.prose("Found it.")])
    XCTAssertEqual(alone.map(\.headline), ["and"])
    XCTAssertEqual(done, [.prose("Done.")])
  }

  func testAThoughtIsTitledByItsHeadingElseItsFirstLine() {
    let summary = AgentActivityGroup.reasoning("**Reading the dock**\n\nThe buttons are **too** small.")
    XCTAssertEqual(summary?.title, "Reading the dock")
    XCTAssertEqual(summary?.rest, "The buttons are too small.")

    let plain = AgentActivityGroup.reasoning("- Check the tests.\nThen the build.")
    XCTAssertEqual(plain?.title, "Check the tests.")
    XCTAssertEqual(plain?.rest, "- Check the tests.\nThen the build.", "opened, it reads whole")
    XCTAssertNil(AgentActivityGroup.reasoning("Short and whole.")?.rest)

    XCTAssertNil(AgentActivityGroup.reasoning(" \n "))
    XCTAssertEqual(AgentActivityGroup.thought(id: "t", text: " ").headline, "Thought")
  }

  func testWhileItThinksTheWorkingLineSaysWhatAbout() {
    let thought = AgentActivityGroup.thought(id: "t", text: "**Planning the fix**\n\nThe test first.")
    XCTAssertEqual(ChatTimeline.liveWords([thought]), "Planning the fix")
    let running = AgentActivity(id: "c", name: "shell", summary: "ls", state: .running)
    XCTAssertNotEqual(ChatTimeline.liveWords([thought, running]), "Planning the fix",
                      "a tool since the thought says what it does")
    XCTAssertEqual(ChatTimeline.liveWords([]), "Thinking")
  }

  func testAStepSaysWhatWasDoneToWhat() {
    func words(_ step: AgentActivity, open: Bool = false) -> String { ChatDeck.words(of: step, isOpen: open) }
    let created = AgentActivity(
      id: "w", name: "write", state: .completed, files: ["/tmp/a.py"],
      diff: FileDiff.between(nil, "x = 1", isNewFile: true), kind: .edit)
    XCTAssertEqual(words(created), "Created a.py")
    XCTAssertEqual(words(created, open: true), "Created file", "the card under it names the file")
    let edited = AgentActivity(
      id: "e", name: "edit", state: .completed, files: ["/tmp/a.py"], diff: FileDiff.between("x", "y"), kind: .edit)
    XCTAssertEqual(words(edited), "Edited a.py")
    let ran = AgentActivity(id: "c", name: "bash", summary: "ls", state: .completed, kind: .command, input: "ls")
    XCTAssertEqual(words(ran), "Ran ls")
    let looked = AgentActivity(
      id: "n", name: "shell", summary: "nl -ba a.css", state: .completed, kind: .read, input: "nl -ba a.css")
    XCTAssertEqual(words(looked), "Ran nl -ba a.css", "a file read by a command line is still that line")
    let page = AgentActivity(
      id: "p", name: "fetch", summary: "Visited", state: .completed, kind: .browse, input: "https://www.example.com/a/")
    XCTAssertEqual(words(page), "Visited example.com/a")
  }

  func testAWebSearchIsASearchAndOpensNothingItAlreadySaid() {
    let search = AgentActivity(
      id: "s", name: "webSearch", summary: "Visited OrcaSlicer flow ratio", state: .completed,
      kind: .browse, input: "OrcaSlicer flow ratio")
    XCTAssertEqual(ChatDeck.words(of: search), "Searched OrcaSlicer flow ratio")
    XCTAssertFalse(PaletteActivityRowView.opens(search))
  }

  func testACallOverSeveralFilesIsAStepAFile() {
    var call = AgentActivity(id: "p", name: "apply_patch", state: .completed, files: ["/p/a", "/p/b"], kind: .edit)
    call.fileDiffs = ["/p/a": FileDiff.between("1", "2")!, "/p/b": FileDiff.between("3", "4\n5")!]
    XCTAssertEqual(call.perFile.map(\.files), [["/p/a"], ["/p/b"]])
    XCTAssertEqual(call.perFile.map { $0.diff?.added }, [1, 2])
    XCTAssertEqual(AgentActivityGroup.summary(of: call.perFile), "Edited 2 files")
  }

  func testAPictureTheAgentLookedAtStandsInItsStep() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("shot.png")
    let image = NSImage(size: NSSize(width: 40, height: 20))
    image.lockFocus()
    NSColor.red.setFill()
    NSRect(x: 0, y: 0, width: 40, height: 20).fill()
    image.unlockFocus()
    let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: file)

    let viewed = AgentActivity(id: "v", name: "view_image", state: .completed, files: [file.path], kind: .read)
    XCTAssertEqual(PaletteActivityRowView.picture(of: viewed), file)
    XCTAssertTrue(PaletteActivityRowView.opensByItself(viewed), "a picture shows without a press")
    let edited = AgentActivity(id: "e", name: "edit", state: .completed, files: [file.path], kind: .edit)
    XCTAssertNil(PaletteActivityRowView.picture(of: edited), "a changed file is the summary's")
    let gone = AgentActivity(id: "g", name: "view_image", state: .completed, files: [folder.path + "/gone.png"], kind: .read)
    XCTAssertNil(PaletteActivityRowView.picture(of: gone))
  }

  func testADateInOutputIsNotAFileWithItsLine() {
    let date = CodeHighlighting.outputSpans(in: "Screenshot 2026-10-24 at 18.02.11.png" as NSString)
    XCTAssertTrue(date.isEmpty)
    let grep = CodeHighlighting.outputSpans(in: "assets/js/work-reel.js:32:  tile" as NSString)
    XCTAssertEqual(grep.first?.0, NSRange(location: 0, length: 26))
    let file = CodeHighlighting.outputSpans(in: "main.swift:4:2: note" as NSString)
    XCTAssertEqual(file.first?.0, NSRange(location: 0, length: 15))
  }

  func testARunningReplyShowsItsWorkAndItsGrowingWords() {
    let preview = BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .codex, state: .running, body: "",
      messages: [user("u"), work("a", done: nil)])

    let shown = preview.visibleMessages.last
    XCTAssertEqual(shown?.id, "a")
    XCTAssertEqual(shown?.parts.map(\.id), ["a1", "ae", "ar", "a2"], "the growing words stand from the first")
  }

  func testEveryControlOfATurnsWorkAnswersAClick() async throws {
    let card = BolttyAIPreviewCard()
    let window = KeyablePanel(
      contentRect: NSRect(x: 0, y: 0, width: 584, height: 680),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = card
    window.makeKeyAndOrderFront(nil)
    addTeardownBlock { MainActor.assumeIsolated { window.close() } }
    var asked: [String] = []
    var actions: [String] = []
    card.onQuoteStep = { asked.append($0) }
    card.onAction = { actions.append("\($0)") }
    var preview = BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .codex, state: .finished, body: "", messages: SceneTurn.messages)
    preview.canUndo = true
    card.apply(preview)
    func settle() async throws {
      try await Task.sleep(for: .milliseconds(450))
      card.layoutSubtreeIfNeeded()
    }
    func rows() -> [PaletteActivityRowView] { SceneViews.all(PaletteActivityRowView.self, in: card) }
    func files() -> [PaletteChangeRowView] {
      SceneViews.all(PaletteChangeRowView.self, in: card).filter { !$0.isHidden }
    }
    func button(_ title: String) throws -> NSButton {
      try XCTUnwrap(SceneViews.all(GlassPillLabelButton.self, in: card).first { $0.title == title && !$0.isHiddenOrHasHiddenAncestor }, title)
    }
    try await settle()

    XCTAssertTrue(rows().isEmpty, "a finished turn shows its answer, not its steps")
    func answer() -> PaletteAnswerTextView? {
      SceneViews.all(PaletteAnswerTextView.self, in: card).first { $0.string.contains("flat back, with no supports") }
    }
    let answered = try XCTUnwrap(answer())
    XCTAssertTrue(ScenePointer.click(try XCTUnwrap(SceneViews.first(PaletteTurnWorkView.self, in: card))))
    try await settle()
    XCTAssertTrue(answer() === answered, "the answer stays the view it was, so it does not blink")
    let run = try XCTUnwrap(SceneViews.all(PaletteActivityGroupView.self, in: card).first { run in
      run.activities.contains { $0.id == "x1" }
    })
    XCTAssertFalse(run.isOpenForTesting)
    XCTAssertTrue(ScenePointer.click(try XCTUnwrap(SceneViews.first(PaletteWorkLine.self, in: run))))
    try await settle()
    XCTAssertTrue(run.isOpenForTesting)

    let step = try XCTUnwrap(rows().first { $0.activity.id == "x1" })
    let line = try XCTUnwrap(SceneViews.first(PaletteWorkLine.self, in: step))
    XCTAssertTrue(ScenePointer.click(line))
    try await settle()
    let shell = try XCTUnwrap(SceneViews.first(PaletteStepCardView.self, in: step))
    let ask = try XCTUnwrap(SceneViews.all(PaletteIconButton.self, in: shell).first {
      $0.accessibilityLabel() == "Ask About This Step"
    })
    XCTAssertTrue(ScenePointer.click(ask))
    XCTAssertEqual(asked.count, 1)
    XCTAssertTrue(asked.first?.contains("analyze_mesh.py") == true, "\(asked)")
    let kept = NSPasteboard.general.string(forType: .string)
    addTeardownBlock {
      NSPasteboard.general.clearContents()
      if let kept { NSPasteboard.general.setString(kept, forType: .string) }
    }
    let copy = try XCTUnwrap(SceneViews.all(PaletteIconButton.self, in: shell).first { $0 !== ask && !$0.isHidden })
    XCTAssertTrue(ScenePointer.click(copy))
    XCTAssertTrue(
      NSPasteboard.general.string(forType: .string)?.contains("overhang 118 212.4") == true, "Copy takes the output")
    XCTAssertTrue(ScenePointer.click(line))
    try await settle()
    XCTAssertNil(SceneViews.first(PaletteStepCardView.self, in: step), "a second press folds the step")

    XCTAssertEqual(files().count, 3)
    let changes = try XCTUnwrap(SceneViews.first(PaletteChangeSummaryView.self, in: card))
    let foot = try XCTUnwrap(SceneViews.first(PaletteWorkLine.self, in: changes))
    XCTAssertTrue(ScenePointer.click(foot))
    try await settle()
    XCTAssertEqual(files().count, 5, "Show 2 More Files")
    XCTAssertTrue(ScenePointer.click(foot))
    try await settle()
    XCTAssertEqual(files().count, 3, "Show Fewer Files")
    XCTAssertTrue(ScenePointer.click(try button("View Changes")))
    try await settle()
    XCTAssertEqual(files().count, 5)
    XCTAssertTrue(files().allSatisfy(\.isOpen))
    let lines = try XCTUnwrap(SceneViews.all(PaletteDiffView.self, in: card).first {
      SceneViews.first(PaletteMoreLinesButton.self, in: $0)?.isHidden == false
    })
    let cut = lines.frame.height
    XCTAssertTrue(ScenePointer.click(try XCTUnwrap(SceneViews.first(PaletteMoreLinesButton.self, in: lines))))
    try await settle()
    XCTAssertGreaterThan(lines.frame.height, cut, "Show More Lines uncovers the rest")
    XCTAssertTrue(ScenePointer.click(try button("Hide Changes")))
    try await settle()
    XCTAssertFalse(files().contains(where: \.isOpen))
    let first = try XCTUnwrap(files().first)
    XCTAssertTrue(ScenePointer.click(first))
    try await settle()
    XCTAssertEqual(files().filter(\.isOpen).count, 1)
    XCTAssertTrue(ScenePointer.click(try button("Undo")))
    XCTAssertEqual(actions.count, 1)
    XCTAssertTrue(actions.first?.contains("undo") == true, "\(actions)")
  }

  func testATurnEndingWhileItIsReadStaysOpenUntilTheReaderIsBackAtItsEnd() async throws {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: AgentPaletteMetrics.promptSize.width, height: 420)
    var reply = work("a", done: nil)
    reply.parts[0] = .text(TextPart(
      id: "a1", kind: .text, text: String(repeating: "A line said on the way.\n", count: 80)))
    let id = UUID()
    func show(_ state: AgentReportedState) {
      card.apply(BolttyAISessionPreview(
        id: id, title: "Chat", agent: .codex, state: state, body: "", messages: [user("u"), reply]))
      card.layoutSubtreeIfNeeded()
      card.layoutSubtreeIfNeeded()
    }
    show(.running)
    card.scrollToLatestForTesting()
    card.scrollForTesting(to: card.latestOriginForTesting - 400)
    XCTAssertFalse(card.followsBottomForTesting)

    reply.completedAt = start.addingTimeInterval(60)
    show(.finished)
    XCTAssertEqual(card.turnWorkForTesting("u")?.work?.isOpen, true, "the words being read stay")

    card.scrollToLatestForTesting()
    for _ in 0..<100 where card.turnWorkForTesting("u")?.work?.isOpen == true {
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTAssertEqual(card.turnWorkForTesting("u")?.work?.isOpen, false)
  }

  func testPressingTheWorkRowOfAFinishedTurnOpensItsSteps() throws {
    let card = BolttyAIPreviewCard()
    card.frame = NSRect(x: 0, y: 0, width: AgentPaletteMetrics.promptSize.width, height: 520)
    card.apply(BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .codex, state: .finished, body: "",
      messages: [user("u"), work("a")]))
    card.layoutSubtreeIfNeeded()

    XCTAssertEqual(card.transcriptOrderForTesting, ["u", "turn:u", "a"])
    XCTAssertEqual(card.turnWorkTextsForTesting, ["Worked for 8m 3s"])
    let row = try XCTUnwrap(card.turnWorkForTesting("u"))
    XCTAssertEqual(row.work?.isOpen, false)
    XCTAssertEqual(card.messageRowForTesting("a")?.activityGroupsForTesting.count, 0)

    row.pressForTesting()
    card.layoutSubtreeIfNeeded()

    XCTAssertEqual(card.turnWorkForTesting("u")?.work?.isOpen, true)
    let run = try XCTUnwrap(card.messageRowForTesting("a")?.activityGroupsForTesting.first)
    XCTAssertTrue(run.isOpenForTesting, "the turn's only run opens with it")
  }
}

@MainActor
final class TurnChangesTests: XCTestCase {
  private let start = Date(timeIntervalSince1970: 1_800_000_000)

  private func user(_ id: String) -> ConversationMessage {
    ConversationMessage(
      id: id, role: .user, createdAt: start, completedAt: start,
      parts: [.text(TextPart(id: id + "t", kind: .text, text: "Fix the card."))])
  }

  private func edit(_ id: String, _ path: String, old: String? = "a\n", new: String = "b\nc\n") -> ConversationPart {
    .activity(AgentActivity(
      id: id, name: "Edit", state: .completed, files: [path], diff: FileDiff.between(old, new), kind: .edit))
  }

  private func agent(_ id: String, _ parts: [ConversationPart], words: String? = "Done.") -> ConversationMessage {
    ConversationMessage(
      id: id, role: .agent, createdAt: start.addingTimeInterval(1), completedAt: start.addingTimeInterval(9),
      parts: parts + (words.map { [.text(TextPart(id: id + "w", kind: .text, text: $0))] } ?? []))
  }

  func testATypeScriptFileIsAChangeNotAVideo() throws {
    let changes = try XCTUnwrap(TurnChanges(id: "u", messages: [user("u"), agent("a", [edit("e", "/p/cart.ts")])]))
    XCTAssertEqual(changes.files.map(\.path), ["/p/cart.ts"])
    XCTAssertEqual(agent("a", [edit("e", "/p/cart.ts")]).fileCards, [])
  }

  func testATurnSumsEachFileItChangedAndLeavesOutReads() throws {
    let read = ConversationPart.activity(AgentActivity(
      id: "r", name: "Read", state: .completed, files: ["/p/notes.md"], kind: .read))
    let failed = ConversationPart.activity(AgentActivity(
      id: "f", name: "Edit", state: .failed, files: ["/p/broken.js"], diff: FileDiff.between("x\n", "y\n"), kind: .edit))
    let changes = try XCTUnwrap(TurnChanges(id: "u", messages: [
      agent("a", [read, edit("e1", "/p/card.js"), failed], words: nil),
      agent("b", [edit("e2", "/p/card.js", old: "q\n", new: "r\n"), edit("e3", "/p/index.html", old: nil, new: "<p>\n")]),
    ]))

    XCTAssertEqual(changes.files.map(\.path), ["/p/card.js", "/p/index.html"])
    XCTAssertEqual(changes.files.map(\.added), [3, 1])
    XCTAssertEqual(changes.files.map(\.removed), [2, 0])
    XCTAssertEqual(changes.added, 4)
    XCTAssertEqual(changes.removed, 2)
    XCTAssertNotNil(changes.files[0].diff, "every edit of the file, joined")
  }

  func testAPictureOrAVideoStaysACardAndTextGoesInTheSummary() {
    let made = agent("a", [
      .activity(AgentActivity(id: "i", name: "image_gen", state: .completed, files: ["/p/poster.png"], kind: .other)),
      .activity(AgentActivity(id: "v", name: "bash", state: .completed, files: ["/p/out.mp4"], kind: .command)),
      edit("e", "/p/app.swift"),
      .activity(AgentActivity(id: "w", name: "write", state: .completed, files: ["/p/notes.md"])),
    ])

    XCTAssertEqual(made.fileCards, ["/p/poster.png", "/p/out.mp4"])
    XCTAssertEqual(TurnChanges(id: "u", messages: [made])?.files.map(\.path), ["/p/app.swift", "/p/notes.md"])
  }

  func testACallOverSeveralFilesCountsEachOnItsOwn() throws {
    let patch = """
    *** Begin Patch
    *** Update File: /p/a.js
    @@
    -one
    +two
    +three
    *** Add File: /p/b.js
    +new
    *** End Patch
    """
    var call = AgentActivity(
      id: "p", name: "apply_patch", state: .completed, files: FileDiff.patchedFiles(in: patch),
      diff: FileDiff.unified(patch), kind: .edit)
    call.fileDiffs = FileDiff.perFile(FileDiff.patchSections(in: patch))
    let changes = try XCTUnwrap(TurnChanges(id: "u", messages: [agent("a", [.activity(call)])]))

    XCTAssertEqual(changes.files.map(\.path), ["/p/a.js", "/p/b.js"])
    XCTAssertEqual(changes.files.map(\.added), [2, 1])
    XCTAssertEqual(changes.files.map(\.removed), [1, 0])
    XCTAssertEqual(changes.added, 3)
  }

  func testTheSummaryStandsUnderTheTurnsLastRowFoldedOrNot() {
    let messages = [user("u1"), agent("a", [edit("e1", "/p/a.js")], words: nil), agent("b", []),
                    user("u2"), agent("c", [])]
    let folded = PaletteTranscript.items(for: messages, isBusy: false)
    let open = PaletteTranscript.items(for: messages, isBusy: false, openTurns: ["u1"])

    XCTAssertEqual(TurnChanges.byRow(items: folded, messages: messages, isBusy: false).keys.sorted(), ["a"])
    XCTAssertEqual(TurnChanges.byRow(items: open, messages: messages, isBusy: false).keys.sorted(), ["a"])
    XCTAssertEqual(TurnChanges.byRow(items: open, messages: messages, isBusy: false)["a"]?.id, "u1")
  }

  func testARunningTurnHasNoSummaryYet() {
    let messages = [user("u"), agent("a", [edit("e", "/p/a.js")])]
    let items = PaletteTranscript.items(for: messages, isBusy: true)

    XCTAssertTrue(TurnChanges.byRow(items: items, messages: messages, isBusy: true).isEmpty)
  }

  func testUndoIsOfferedOnlyOnTheLatestTurnFromItsQuestion() {
    let messages = [user("u1"), agent("a", [edit("e1", "/p/a.js")]), user("u2"), agent("b", [edit("e2", "/p/b.js")])]
    let timeline = ChatTimeline(BolttyAISessionPreview(
      id: UUID(), title: "Chat", agent: .claude, state: .finished, body: "", messages: messages))
    let items = timeline.items()
    let changes = timeline.changes(in: items, undoes: true)

    XCTAssertNil(changes["a"]?.undoFrom)
    XCTAssertEqual(changes["b"]?.undoFrom?.id, "u2")
    XCTAssertNil(timeline.changes(in: items, undoes: false)["b"]?.undoFrom)
  }

  func testAFilesPlaceIsReadFromTheChatsFolder() {
    XCTAssertEqual(TurnChanges.place(of: "/p/site/card.js", in: "/p").folder, "site/")
    XCTAssertEqual(TurnChanges.place(of: "/p/card.js", in: "/p/").folder, "")
    XCTAssertEqual(TurnChanges.place(of: "/elsewhere/x.js", in: "/p").folder, "/elsewhere/")
  }

  func testPastFourFilesThreeShowUntilAllAreAskedFor() throws {
    let changes = try XCTUnwrap(TurnChanges(id: "u", messages: [
      agent("a", (1...7).map { edit("e\($0)", "/p/f\($0).js") }),
    ]))

    XCTAssertEqual(changes.shown(expanded: []).count, 3)
    XCTAssertEqual(changes.shown(expanded: [changes.allKey]).count, 7)
  }
}

@MainActor
final class OpenChatAdditionsTests: XCTestCase {
  private let start = Date(timeIntervalSince1970: 1_800_000_000)

  private func message(_ id: String, _ role: ConversationMessage.Role, at offset: TimeInterval) -> ConversationMessage {
    ConversationMessage(
      id: id, role: role, createdAt: start.addingTimeInterval(offset), completedAt: start.addingTimeInterval(offset),
      parts: [.text(TextPart(id: "\(id)-t", kind: .text, text: "words \(id)"))])
  }

  func testTimeCaptionStandsOnlyAfterAnHourOrAnotherDay() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let noon = Date(timeIntervalSince1970: 1_800_000_000 - 1_800_000_000.truncatingRemainder(dividingBy: 86_400) + 43_200)
    XCTAssertFalse(PaletteTimeCaption.shows(noon, after: nil, calendar: calendar))
    XCTAssertFalse(PaletteTimeCaption.shows(noon, after: noon.addingTimeInterval(-59 * 60), calendar: calendar))
    XCTAssertTrue(PaletteTimeCaption.shows(noon, after: noon.addingTimeInterval(-60 * 60), calendar: calendar))
    let afterMidnight = noon.addingTimeInterval(12 * 3600 + 600)
    XCTAssertTrue(PaletteTimeCaption.shows(afterMidnight, after: afterMidnight.addingTimeInterval(-1200), calendar: calendar))
  }

  func testTimeCaptionGoesOverTheQuestionAfterAPause() {
    let messages = [
      message("q1", .user, at: 0), message("a1", .agent, at: 5),
      message("q2", .user, at: 60), message("a2", .agent, at: 65),
      message("q3", .user, at: 2 * 3600), message("a3", .agent, at: 2 * 3600 + 5),
    ]
    let times = PaletteTranscript.items(for: messages, isBusy: false).compactMap { item in
      if case let .time(caption) = item { return caption.id }
      return nil
    }
    XCTAssertEqual(times, ["time-q3"])
  }

  func testFindWrapsAndStartsAgainOnANewQuery() {
    var find = ChatFind()
    find.search("run", found: 3)
    XCTAssertEqual(find.current, 0)
    find.step(by: -1)
    XCTAssertEqual(find.current, 2)
    find.step(by: 1)
    XCTAssertEqual(find.current, 0)
    find.step(by: 1)
    find.search("run", found: 2)
    XCTAssertEqual(find.current, 1)
    find.search("runs", found: 2)
    XCTAssertEqual(find.current, 0)
    XCTAssertEqual(ChatFind.ranges(of: "cafe", in: "Café and CAFE").count, 2)
  }

  func testChatMentionNeedsTwoLettersAndLeavesTheOpenChatOut() {
    let open = UUID()
    func chat(_ title: String, _ age: TimeInterval, id: UUID = UUID()) -> BolttyAISessionItem {
      BolttyAISessionItem(
        id: id, title: title, subtitle: "", agent: .claude, isCurrent: false, updatedAt: start.addingTimeInterval(-age))
    }
    let chats = [chat("Release notes", 30), chat("Release script", 10), chat("Notes app", 20), chat("Release", 0, id: open)]
    XCTAssertTrue(ChatMention.matching("r", in: chats, leaving: nil).isEmpty)
    XCTAssertEqual(ChatMention.matching("rel", in: chats, leaving: open).map(\.title), ["Release script", "Release notes"])
  }

  func testAChatCardGoesAsAReferenceTheTranscriptKeeps() {
    let reference = CarriedHistory.reference(
      to: [message("q", .user, at: 0), message("a", .agent, at: 1)], titled: "Release notes")
    XCTAssertNotNil(reference)
    XCTAssertTrue(CarriedHistory.isReference(reference ?? ""))
    XCTAssertFalse(CarriedHistory.isIn(reference ?? ""))
    XCTAssertNil(CarriedHistory.reference(to: [], titled: "Empty"))
  }

  func testEditorLinkOpensAtTheFirstAddedLine() {
    let diff = FileDiff(lines: " let a = 1\n-let b = 2\n+let b = 3\n", added: 1, removed: 1)
    XCTAssertEqual(EditorLink.firstChangedLine(of: diff, in: "import X\nlet a = 1\nlet b = 3\n"), 3)
    XCTAssertEqual(
      EditorLink.url(scheme: "cursor", path: "/tmp/a b.swift", line: 3)?.absoluteString, "cursor://file/tmp/a%20b.swift:3")
  }

  func testClaudeCodeBackgroundTasksAreReadByKind() {
    let command = JSONObject(["task_id": "b1", "task_type": "local_bash", "description": "Run the server"])
    let agent = JSONObject(["task_id": "a1", "task_type": "local_agent"])
    XCTAssertEqual(ClaudeCodeClient.backgroundTask(command), BackgroundTask(id: "b1", kind: .command, summary: "Run the server"))
    XCTAssertEqual(ClaudeCodeClient.backgroundTask(agent)?.kind, .agent)
    XCTAssertNil(ClaudeCodeClient.backgroundTask(JSONObject(["task_type": "local_bash"])))
  }

  func testCodexAndOpenCodeBackgroundWorkIsReadAsMeasured() throws {
    let terminal = JSONObject(["itemId": "exec-1", "processId": "5383", "command": "sleep 45; echo two", "cwd": "/tmp"])
    XCTAssertEqual(
      CodexClient.backgroundTerminal(terminal), BackgroundTask(id: "5383", kind: .command, summary: "sleep 45; echo two"))
    XCTAssertNil(CodexClient.backgroundTerminal(JSONObject(["command": "sleep 1"])))
    func job(_ json: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)) }
    let shell = try job(
      #"{"kind":"shell","id":"sh_1","sessionID":"ses_1","status":"running","title":"sleep 77; echo finished","shellID":"sh_1","command":"sleep 77; echo finished","time":{"started":1}}"#)
    XCTAssertEqual(
      OpenCodeClient.backgroundTask(shell), BackgroundTask(id: "sh_1", kind: .command, summary: "sleep 77; echo finished"))
    let agent = try job(
      #"{"kind":"subagent","id":"job_2","sessionID":"ses_1","status":"running","title":"Review","childSessionID":"ses_2","agent":"general","description":"Review the diff","time":{"started":1}}"#)
    XCTAssertEqual(OpenCodeClient.backgroundTask(agent), BackgroundTask(id: "job_2", kind: .agent, summary: "Review the diff"))
  }
}
