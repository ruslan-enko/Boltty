import Foundation

protocol LineChannel: AnyObject, Sendable {
  var lines: AsyncStream<String> { get }
  var isRunning: Bool { get }
  func writeLine(_ line: String) throws
  func close()
}

extension JSONLineProcess: LineChannel {
  func close() {
    closeInput()
    terminate()
  }
}

final class JSONRPCPeer: @unchecked Sendable {
  struct Failure: Error, Equatable {
    let code: Int?
    let message: String
    var reason: String? = nil
    var detail: String? = nil
  }

  static let deadline: TimeInterval = 120

  let channel: LineChannel
  private let name: String
  private let lock = NSLock()
  private var counter = 0
  private var calls: [Int: CheckedContinuation<JSONObject, Error>] = [:]
  private var reader: Task<Void, Never>?

  var onRequest: (@Sendable (_ method: String, _ id: JSONRPCID, _ params: JSONObject) -> Void)?
  var onNotification: (@Sendable (_ method: String, _ params: JSONObject) -> Void)?
  var onEnd: (@Sendable () -> Void)?

  init(_ channel: LineChannel, name: String) {
    self.channel = channel
    self.name = name
  }

  var isRunning: Bool { channel.isRunning }
  var isAwaitingAnswers: Bool { lock.withLock { !calls.isEmpty } }

  func listen() {
    // Holds the peer until its lines end, so frames written just before an exit are still read.
    let task = Task { [self, lines = channel.lines] in
      for await line in lines { receive(line) }
      failCalls(with: AgentClientError.transport("\(name) stopped responding."))
      onEnd?()
    }
    lock.withLock { reader = task }
  }

  func close() {
    channel.close()
  }

  func stopListening() {
    lock.withLock { reader }?.cancel()
  }

  func call(
    _ method: String, params: [String: Any], deadline: TimeInterval? = JSONRPCPeer.deadline
  ) async throws -> JSONObject {
    let id: Int = lock.withLock {
      counter += 1
      return counter
    }
    guard let line = JSONObject.encode(["jsonrpc": "2.0", "id": id, "method": method, "params": params]) else {
      throw AgentClientError.transport(String(localized: "That request couldn't be sent. Try again."))
    }
    return try await withCheckedThrowingContinuation { continuation in
      lock.withLock { calls[id] = continuation }
      do {
        try channel.writeLine(line)
      } catch {
        lock.withLock { calls.removeValue(forKey: id) }?.resume(throwing: error)
        return
      }
      guard let deadline else { return }
      let name = name
      DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + deadline) { [weak self] in
        self?.lock.withLock { self?.calls.removeValue(forKey: id) }?
          .resume(throwing: AgentClientError.transport("\(name) did not answer \(method) in time."))
      }
    }
  }

  func notify(_ method: String, params: [String: Any]) {
    guard let line = JSONObject.encode(["jsonrpc": "2.0", "method": method, "params": params]) else { return }
    try? channel.writeLine(line)
  }

  func respond(to id: JSONRPCID, result: [String: Any]) throws {
    guard let line = JSONObject.encode(["jsonrpc": "2.0", "id": id.json, "result": result]) else {
      throw AgentClientError.transport(String(localized: "That answer couldn't be sent. Try again."))
    }
    try channel.writeLine(line)
  }

  func respond(to id: JSONRPCID, errorCode: Int, message: String) {
    guard let line = JSONObject.encode([
      "jsonrpc": "2.0", "id": id.json, "error": ["code": errorCode, "message": message],
    ]) else { return }
    try? channel.writeLine(line)
  }

  func failCalls(with error: Error) {
    let waiting = lock.withLock { () -> [CheckedContinuation<JSONObject, Error>] in
      defer { calls.removeAll() }
      return Array(calls.values)
    }
    for continuation in waiting { continuation.resume(throwing: error) }
  }

  private func receive(_ line: String) {
    guard let frame = JSONObject(line: line) else { return }
    if let id = frame.int("id"), frame["method"] == nil {
      let continuation = lock.withLock { calls.removeValue(forKey: id) }
      if let error = frame.object("error") {
        let data = error.object("data")
        continuation?.resume(throwing: Failure(
          code: error.int("code"), message: error.string("message") ?? "\(name) refused that request.",
          reason: data?.string("failure"), detail: data?.string("message")))
      } else {
        continuation?.resume(returning: frame.object("result") ?? JSONObject([:]))
      }
      return
    }
    guard let method = frame.string("method") else { return }
    let params = frame.object("params") ?? JSONObject([:])
    if let id = JSONRPCID(frame["id"]) {
      onRequest?(method, id, params)
    } else {
      onNotification?(method, params)
    }
  }
}

final class IdleReaper: @unchecked Sendable {
  private let lock = NSLock()
  private var token: UUID?

  func arm(after delay: TimeInterval, _ rest: @escaping @Sendable () async -> Void) {
    let token = UUID()
    lock.withLock { self.token = token }
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(delay))
      guard let self, self.lock.withLock({ self.token == token }) else { return }
      await rest()
    }
  }

  func disarm() {
    lock.withLock { token = nil }
  }
}
