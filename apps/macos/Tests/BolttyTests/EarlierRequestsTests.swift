import XCTest
@testable import Boltty

final class EarlierRequestsTests: XCTestCase {
  private func message(_ text: String, at minute: Double, _ role: ConversationMessage.Role = .user) -> ConversationMessage {
    ConversationMessage(
      id: UUID().uuidString, role: role, createdAt: Date(timeIntervalSince1970: minute * 60),
      parts: [.text(TextPart(id: "text", kind: .text, text: text))])
  }

  func testAChatsRequestsComeNewestFirstOnceEachWithoutReplies() {
    let messages = [
      message("fix the build", at: 1), message("Fixed.", at: 2, .agent), message("  ", at: 3),
      message("again", at: 4), message("fix the build", at: 5), message("again", at: 6),
    ]
    XCTAssertEqual(
      EarlierRequests.newestFirst(EarlierRequests.requests(in: messages)), ["again", "fix the build"])
  }
}
