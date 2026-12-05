import XCTest
@testable import Boltty

final class JSONRPCPeerTests: XCTestCase {
  private final class MemoryChannel: LineChannel, @unchecked Sendable {
    let lines: AsyncStream<String>
    private let feed: AsyncStream<String>.Continuation
    private let lock = NSLock()
    private var sent: [String] = []
    private var open = true

    init() { (lines, feed) = AsyncStream.makeStream(of: String.self) }

    var isRunning: Bool { lock.withLock { open } }
    var written: [JSONObject] { lock.withLock { sent }.compactMap { JSONObject(line: $0) } }

    func writeLine(_ line: String) throws {
      guard isRunning else { throw AgentClientError.processExited(0) }
      lock.withLock { sent.append(line) }
    }

    func close() {
      lock.withLock { open = false }
      feed.finish()
    }

    func say(_ line: String) { feed.yield(line) }
  }

  private func written(_ channel: MemoryChannel, count: Int) async {
    let end = Date().addingTimeInterval(5)
    while channel.written.count < count, Date() < end { try? await Task.sleep(for: .milliseconds(5)) }
  }

  func testACallIsAnsweredByItsID() async throws {
    let channel = MemoryChannel()
    let peer = JSONRPCPeer(channel, name: "Agent")
    peer.listen()
    async let answer = peer.call("session/new", params: ["cwd": "/tmp"])
    await written(channel, count: 1)
    let id = try XCTUnwrap(channel.written.first?.int("id"))
    channel.say(#"{"jsonrpc":"2.0","id":\#(id),"result":{"sessionId":"s1"}}"#)
    let result = try await answer
    XCTAssertEqual(result.string("sessionId"), "s1")
  }

  func testAnErrorAnswerKeepsItsCodeAndWords() async throws {
    let channel = MemoryChannel()
    let peer = JSONRPCPeer(channel, name: "Agent")
    peer.listen()
    async let answer = peer.call("thread/resume", params: [:])
    await written(channel, count: 1)
    let id = try XCTUnwrap(channel.written.first?.int("id"))
    channel.say(#"{"jsonrpc":"2.0","id":\#(id),"error":{"code":-32600,"message":"no rollout"}}"#)
    do {
      _ = try await answer
      XCTFail("an error answer throws")
    } catch let failure as JSONRPCPeer.Failure {
      XCTAssertEqual(failure, JSONRPCPeer.Failure(code: -32600, message: "no rollout"))
    }
  }

  func testACallWithADeadlineGivesUp() async {
    let peer = JSONRPCPeer(MemoryChannel(), name: "Agent")
    peer.listen()
    do {
      _ = try await peer.call("slow", params: [:], deadline: 0.05)
      XCTFail("nobody answered")
    } catch {
      XCTAssertEqual(error as? AgentClientError, .transport("Agent did not answer slow in time."))
    }
  }

  func testTheEndOfTheLinesFailsEveryCallAndSaysSo() async {
    let channel = MemoryChannel()
    let peer = JSONRPCPeer(channel, name: "Agent")
    let ended = expectation(description: "ended")
    peer.onEnd = { ended.fulfill() }
    peer.listen()
    async let first: JSONObject = peer.call("a", params: [:], deadline: nil)
    async let second: JSONObject = peer.call("b", params: [:], deadline: nil)
    await written(channel, count: 2)
    XCTAssertTrue(peer.isAwaitingAnswers)
    channel.close()
    do {
      _ = try await first
      XCTFail("the first call ends with the lines")
    } catch {}
    do {
      _ = try await second
      XCTFail("the second call ends with the lines")
    } catch {}
    await fulfillment(of: [ended], timeout: 1)
    XCTAssertFalse(peer.isAwaitingAnswers)
  }

  func testRequestsComeWithTheirIDsAsTheyWereSent() async throws {
    let channel = MemoryChannel()
    let peer = JSONRPCPeer(channel, name: "Agent")
    let asked = expectation(description: "asked")
    asked.expectedFulfillmentCount = 2
    let ids = Locked<[JSONRPCID]>([])
    peer.onRequest = { method, id, _ in
      XCTAssertEqual(method, "session/request_permission")
      ids.mutate { $0.append(id) }
      asked.fulfill()
    }
    peer.listen()
    channel.say(#"{"jsonrpc":"2.0","id":"1","method":"session/request_permission","params":{}}"#)
    channel.say(#"{"jsonrpc":"2.0","id":7,"method":"session/request_permission","params":{}}"#)
    await fulfillment(of: [asked], timeout: 1)
    XCTAssertEqual(ids.value, [.text("1"), .number(7)])

    try peer.respond(to: .text("1"), result: ["outcome": "allowed"])
    XCTAssertEqual(channel.written.last?.string("id"), "1")
  }

  func testAnIdleReaperFiresOnlyForTheLastArming() async {
    let reaper = IdleReaper()
    let fired = Locked(0)
    reaper.arm(after: 0.05) { fired.mutate { $0 += 1 } }
    reaper.arm(after: 0.05) { fired.mutate { $0 += 10 } }
    try? await Task.sleep(for: .milliseconds(200))
    XCTAssertEqual(fired.value, 10)

    reaper.arm(after: 0.05) { fired.mutate { $0 += 100 } }
    reaper.disarm()
    try? await Task.sleep(for: .milliseconds(200))
    XCTAssertEqual(fired.value, 10)
  }
}

private final class Locked<Value>: @unchecked Sendable {
  private let lock = NSLock()
  private var stored: Value
  init(_ value: Value) { stored = value }
  var value: Value { lock.withLock { stored } }
  func mutate(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}
