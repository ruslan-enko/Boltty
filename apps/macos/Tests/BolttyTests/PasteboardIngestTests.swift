import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import Boltty

final class PasteboardIngestTests: XCTestCase {
  private var pasteboard: NSPasteboard!

  override func setUp() {
    super.setUp()
    pasteboard = NSPasteboard(name: NSPasteboard.Name("boltty-ingest-\(UUID().uuidString)"))
    pasteboard.clearContents()
  }

  override func tearDown() {
    pasteboard.releaseGlobally()
    super.tearDown()
  }

  func testCopyingSeveralFilesYieldsOneCardEach() {
    pasteboard.writeObjects([
      URL(fileURLWithPath: "/x/clip.mov") as NSURL,
      URL(fileURLWithPath: "/x/shot.png") as NSURL,
      URL(fileURLWithPath: "/x/report.pdf") as NSURL,
    ])

    guard case let .attachments(cards) = PasteboardIngest.read(pasteboard, into: PromptDraft())
    else { return XCTFail("expected cards") }

    XCTAssertEqual(cards.map(\.kind), [.file, .image, .file])
    XCTAssertEqual(cards.map(\.label), ["file1", "image1", "file2"])
  }

  func testTooManyFilesAreRefusedRatherThanTruncated() {
    let urls = (1...PasteboardIngest.maxFileCount + 1).map {
      URL(fileURLWithPath: "/x/file\($0).txt") as NSURL
    }
    pasteboard.writeObjects(urls)

    XCTAssertEqual(
      PasteboardIngest.read(pasteboard, into: PromptDraft()),
      .tooManyFiles(limit: PasteboardIngest.maxFileCount)
    )
  }

  func testExactlyTheLimitIsAccepted() {
    let urls = (1...PasteboardIngest.maxFileCount).map {
      URL(fileURLWithPath: "/x/file\($0).txt") as NSURL
    }
    pasteboard.writeObjects(urls)

    guard case let .attachments(cards) = PasteboardIngest.read(pasteboard, into: PromptDraft())
    else { return XCTFail("expected cards") }
    XCTAssertEqual(cards.count, PasteboardIngest.maxFileCount)
  }

  func testAPastedImageFileStaysAFileInsteadOfBecomingAScreenshot() {
    pasteboard.writeObjects([URL(fileURLWithPath: "/x/diagram.png") as NSURL])
    pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)

    guard case let .attachments(cards) = PasteboardIngest.read(pasteboard, into: PromptDraft())
    else { return XCTFail("expected cards") }
    XCTAssertEqual(cards.first?.payload, .file(URL(fileURLWithPath: "/x/diagram.png")))
    XCTAssertEqual(cards.first?.label, "image1")
  }

  func testAScreenshotBecomesOneImageCard() {
    pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)

    guard case let .attachments(cards) = PasteboardIngest.read(pasteboard, into: PromptDraft())
    else { return XCTFail("expected cards") }
    XCTAssertEqual(cards.count, 1)
    XCTAssertEqual(cards[0].kind, .image)
    XCTAssertEqual(cards[0].label, "image1")
  }

  func testGeneratedNamesContinueFromWhatTheDraftAlreadyHolds() {
    var draft = PromptDraft()
    draft.append(
      PromptAttachment(kind: .image, payload: .imageData(Data(), type: .png), label: "image1")
    )
    pasteboard.setData(Data([0x89]), forType: .png)

    guard case let .attachments(cards) = PasteboardIngest.read(pasteboard, into: draft)
    else { return XCTFail("expected cards") }
    XCTAssertEqual(cards[0].label, "image2")
  }

  func testAShortWordIsTypedNotMadeACard() {
    pasteboard.setString("mp4", forType: .string)
    XCTAssertEqual(PasteboardIngest.read(pasteboard, into: PromptDraft()), .plainText("mp4"))
  }

  func testTheThresholdIsCheckedFromBothSides() {
    let atThreshold = String(repeating: "a", count: PasteboardIngest.textCardThreshold)
    XCTAssertFalse(PasteboardIngest.isCardWorthy(atThreshold))
    XCTAssertTrue(PasteboardIngest.isCardWorthy(atThreshold + "a"))
  }

  func testMultilineTextIsACardAtAnyLength() {
    pasteboard.setString("line one\nline two", forType: .string)

    guard case let .attachments(cards) = PasteboardIngest.read(pasteboard, into: PromptDraft())
    else { return XCTFail("expected cards") }
    XCTAssertEqual(cards[0].kind, .text)
    XCTAssertEqual(cards[0].label, "text1")
    XCTAssertEqual(cards[0].payload, .text("line one\nline two"))
  }

  func testAURLIsWordsNotACard() {
    pasteboard.setString("https://example.com", forType: .string)
    XCTAssertEqual(
      PasteboardIngest.read(pasteboard, into: PromptDraft()),
      .plainText("https://example.com"))

    pasteboard.setString("https://example.com\n", forType: .string)
    XCTAssertEqual(
      PasteboardIngest.read(pasteboard, into: PromptDraft()),
      .plainText("https://example.com"), "a copied address brings its newline, which is not a text card")
  }

  func testASentenceContainingAURLIsNotALink() {
    pasteboard.setString("see https://example.com", forType: .string)
    XCTAssertEqual(
      PasteboardIngest.read(pasteboard, into: PromptDraft()),
      .plainText("see https://example.com")
    )
  }

  func testForcePlainTextSkipsTheLinkRuleToo() {
    pasteboard.setString("https://example.com", forType: .string)
    XCTAssertEqual(
      PasteboardIngest.read(pasteboard, into: PromptDraft(), forcePlainText: true),
      .plainText("https://example.com")
    )
  }

  func testForcePlainTextSkipsEveryRule() {
    pasteboard.setString("line one\nline two", forType: .string)
    XCTAssertEqual(
      PasteboardIngest.read(pasteboard, into: PromptDraft(), forcePlainText: true),
      .plainText("line one\nline two")
    )
  }

  func testForcePlainTextOnAFileFallsBackToItsStringForm() {
    pasteboard.writeObjects([URL(fileURLWithPath: "/x/clip.mov") as NSURL])
    guard case let .plainText(text) = PasteboardIngest.read(
      pasteboard,
      into: PromptDraft(),
      forcePlainText: true
    ) else { return XCTFail("expected plain text") }
    XCTAssertTrue(text.contains("clip.mov"))
  }

  func testAnEmptyPasteboardProducesNothing() {
    XCTAssertEqual(PasteboardIngest.read(pasteboard, into: PromptDraft()), .nothing)
  }
}
