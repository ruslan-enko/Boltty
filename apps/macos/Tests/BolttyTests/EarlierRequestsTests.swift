import XCTest
@testable import Boltty

final class EarlierRequestsTests: XCTestCase {
  private func message(_ text: String, at minute: Double, _ role: ConversationMessage.Role = .user) -> ConversationMessage {
    ConversationMessage(
      id: UUID().uuidString, role: role, createdAt: Date(timeIntervalSince1970: minute * 60),
      parts: [.text(TextPart(id: "text", kind: .text, text: text))])
  }

  private func chat(
    updated: Double, _ requests: [(String, Double)], onRead: @escaping () -> Void = {}
  ) -> EarlierRequests.Chat {
    EarlierRequests.Chat(updatedAt: Date(timeIntervalSince1970: updated * 60)) {
      onRead()
      return requests.map { EarlierRequests.Request(text: $0.0, at: Date(timeIntervalSince1970: $0.1 * 60)) }
    }
  }

  func testAChatsRequestsComeNewestFirstOnceEachWithoutReplies() {
    let messages = [
      message("fix the build", at: 1), message("Fixed.", at: 2, .agent), message("  ", at: 3),
      message("again", at: 4), message("fix the build", at: 5), message("again", at: 6),
    ]
    XCTAssertEqual(
      EarlierRequests.newestFirst(EarlierRequests.requests(in: messages)), ["again", "fix the build"])
  }

  func testRequestsAcrossChatsFollowTheirTimesNotTheirChats() {
    let chats = [
      chat(updated: 60, [("long ago", 1), ("just now", 60)]),
      chat(updated: 30, [("half an hour ago", 30)]),
    ]
    XCTAssertEqual(
      EarlierRequests.newestFirst(across: chats, limit: 10), ["just now", "half an hour ago", "long ago"])
  }

  func testAnOlderChatIsReadOnlyOnceTheWalkReachesIt() {
    var read = false
    let chats = [
      chat(updated: 60, [("older", 50), ("newest", 60)]),
      chat(updated: 30, [("oldest", 30)], onRead: { read = true }),
    ]
    XCTAssertEqual(EarlierRequests.newestFirst(across: chats, limit: 2), ["newest", "older"])
    XCTAssertFalse(read)
    XCTAssertEqual(EarlierRequests.newestFirst(across: chats, limit: 3), ["newest", "older", "oldest"])
    XCTAssertTrue(read)
  }

  func testTheSameWordsInTwoChatsComeOnce() {
    let chats = [chat(updated: 20, [("status?", 20)]), chat(updated: 10, [("deploy", 5), ("status?", 10)])]
    XCTAssertEqual(EarlierRequests.newestFirst(across: chats, limit: 10), ["status?", "deploy"])
  }
}
