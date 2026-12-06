import Foundation

extension ClaudeCodeClient {
  final class LiveSession: @unchecked Sendable {
    struct PendingPermission {
      let controlRequestID: String
      let toolName: String
      let input: [String: Any]
      var suggestions: [[String: Any]] = []
      var elicitation: PermissionPrompt?
      let askedAt = Date()

      var sessionRules: [[String: Any]] {
        ClaudeCodeClient.sessionRules(suggestions: suggestions, tool: toolName, input: input)
      }
    }

    let id: String
    let directory: String
    var model: ModelSelection?
    let options: AgentSessionOptions
    let process: JSONLineProcess
    var readerTask: Task<Void, Never>?

    private let lock = NSLock()
    private var storedMessageID: String?
    private var storedState: ConversationExecutionState = .idle
    private var storedRateLimit: RateLimitHit?
    private var sent: Set<String> = []
    private var permissions: [String: PendingPermission] = [:]
    private var toolHome: [String: String] = [:]
    private var subagents: [String: SubagentRun] = [:]
    private var endedSubagents: [String: AgentActivity.State] = [:]
    private var control: [String: CheckedContinuation<JSONObject, Error>] = [:]
    private var controlCounter = 0
    private var storedBackgroundTasks = 0
    private var idleRelease: Task<Void, Never>?

    init(id: String, options: AgentSessionOptions, process: JSONLineProcess) {
      self.id = id
      self.directory = options.directory
      self.model = options.model
      self.options = options
      self.process = process
    }

    var currentMessageID: String? {
      get { lock.withLock { storedMessageID } }
      set { lock.withLock { storedMessageID = newValue } }
    }

    var executionState: ConversationExecutionState {
      get { lock.withLock { storedState } }
      set { lock.withLock { storedState = newValue } }
    }

    var rateLimitHit: RateLimitHit? {
      get { lock.withLock { storedRateLimit } }
      set { lock.withLock { storedRateLimit = newValue } }
    }

    var sentMessageIDs: Set<String> { lock.withLock { sent } }

    var backgroundTaskCount: Int {
      get { lock.withLock { storedBackgroundTasks } }
      set { lock.withLock { storedBackgroundTasks = newValue } }
    }

    func replaceIdleRelease(with task: Task<Void, Never>?) {
      let old = lock.withLock { () -> Task<Void, Never>? in
        defer { idleRelease = task }
        return idleRelease
      }
      old?.cancel()
    }

    var isAtRest: Bool {
      lock.withLock { !storedState.blocksSending && permissions.isEmpty && storedBackgroundTasks == 0 }
    }

    func rememberOutgoing(messageID: String, text: String) {
      lock.withLock { _ = sent.insert(messageID) }
    }

    func rememberPermission(_ pending: PendingPermission) {
      lock.withLock { permissions[pending.controlRequestID] = pending }
    }

    func takePermission(_ requestID: String) -> PendingPermission? {
      lock.withLock {
        let taken = permissions.removeValue(forKey: requestID)
        if taken != nil, permissions.isEmpty, storedState == .waiting { storedState = .working }
        return taken
      }
    }

    func takeAllPermissions() -> [String] {
      lock.withLock {
        let ids = Array(permissions.keys)
        permissions.removeAll()
        return ids
      }
    }

    func rememberTool(_ toolID: String, in messageID: String) {
      lock.withLock { toolHome[toolID] = messageID }
    }

    func home(ofTool toolID: String) -> String? {
      lock.withLock { toolHome[toolID] }
    }

    func subagent(_ toolID: String, _ change: (inout SubagentRun) -> Void) -> SubagentRun {
      lock.withLock {
        var run = subagents[toolID] ?? SubagentRun()
        change(&run)
        subagents[toolID] = run
        return run
      }
    }

    func endSubagent(_ toolID: String, as state: AgentActivity.State) {
      lock.withLock { endedSubagents[toolID] = state }
    }

    func subagentState(_ toolID: String) -> AgentActivity.State {
      lock.withLock { endedSubagents[toolID] ?? .running }
    }

    var openInteractions: [PendingInteraction] {
      lock.withLock { permissions.values }.map { pending in
        PendingInteraction(
          id: pending.controlRequestID,
          conversationID: UUID(),
          remoteSessionID: id,
          kind: kind(of: pending),
          askedAt: pending.askedAt
        )
      }
    }

    private func kind(of pending: PendingPermission) -> PendingInteraction.Kind {
      switch pending.toolName {
      case ClaudeCodeClient.questionTool where pending.elicitation == nil:
        .question(ClaudeCodeClient.questionPrompt(pending.input, toolCallID: nil))
      case ClaudeCodeClient.planTool where pending.elicitation == nil:
        .plan(PlanPrompt(
          markdown: pending.input["plan"] as? String ?? "", toolCallID: nil,
          answers: ClaudeCodeClient.planAnswers(launchedWith: options)))
      default:
        .permission(ClaudeCodeClient.prompt(for: pending, toolCallID: nil))
      }
    }

    func sendControl(_ request: [String: Any], timeout: TimeInterval) async throws -> JSONObject {
      let requestID: String = lock.withLock {
        controlCounter += 1
        return "boltty_\(controlCounter)"
      }
      guard let line = JSONObject.encode([
        "type": "control_request",
        "request_id": requestID,
        "request": request
      ]) else { throw AgentClientError.transport(String(localized: "That request could not be encoded.")) }

      let timeoutTask = Task { [weak self] in
        try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
        guard !Task.isCancelled else { return }
        self?.resume(requestID, with: .failure(AgentClientError.startupTimedOut))
      }
      defer { timeoutTask.cancel() }

      return try await withCheckedThrowingContinuation { continuation in
        lock.withLock { control[requestID] = continuation }
        do {
          try process.writeLine(line)
        } catch {
          resume(requestID, with: .failure(error))
        }
      }
    }

    func resolveControl(_ frame: JSONObject) {
      guard let response = frame.object("response"),
            let requestID = response.string("request_id")
      else { return }
      if response.string("subtype") == "error" {
        resume(requestID, with: .failure(
          AgentClientError.transport(response.string("error") ?? String(localized: "The agent refused that request."))
        ))
        return
      }
      resume(requestID, with: .success(response.object("response") ?? JSONObject([:])))
    }

    func failPending(_ error: Error) {
      let waiting: [CheckedContinuation<JSONObject, Error>] = lock.withLock {
        let values = Array(control.values)
        control.removeAll()
        return values
      }
      for continuation in waiting { continuation.resume(throwing: error) }
    }

    private func resume(_ requestID: String, with result: Result<JSONObject, Error>) {
      let continuation: CheckedContinuation<JSONObject, Error>? = lock.withLock {
        control.removeValue(forKey: requestID)
      }
      continuation?.resume(with: result)
    }
  }
}

enum ClaudeCodeTranscript {
  struct Located {
    let url: URL
    let directory: String
  }

  static var projectsDirectory: URL {
    URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/projects")
  }

  static func locate(sessionID: String) -> Located? {
    let fileManager = FileManager.default
    guard let projects = try? fileManager.contentsOfDirectory(
      at: projectsDirectory, includingPropertiesForKeys: nil
    ) else { return nil }
    for project in projects {
      let candidate = project.appendingPathComponent("\(sessionID).jsonl")
      guard fileManager.isReadableFile(atPath: candidate.path) else { continue }
      return Located(url: candidate, directory: workingDirectory(in: candidate) ?? NSHomeDirectory())
    }
    return nil
  }

  private static func workingDirectory(in url: URL) -> String? {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    let head = (try? handle.read(upToCount: 64 * 1024)) ?? Data()
    for line in String(decoding: head, as: UTF8.self).components(separatedBy: .newlines) {
      if let cwd = JSONObject(line: line)?.string("cwd") { return cwd }
    }
    return nil
  }

  struct Parsed {
    var messages: [ConversationMessage] = []
    var title: String?
  }

  static func forkAnchor(sessionID: String, through messageID: String) -> String? {
    guard let url = locate(sessionID: sessionID)?.url else { return nil }
    var anchor: String?
    _ = try? FileTail.forEachLine(of: url, maxBytes: readLimit) { line in
      guard let record = JSONObject(line: line), let uuid = record.string("uuid") else { return true }
      switch record.string("type") {
      case "assistant":
        if anchor != nil || record.object("message")?.string("id") == messageID { anchor = uuid }
      case "user":
        if uuid == messageID {
          anchor = uuid
        } else if anchor != nil, record.bool("isMeta") != true, isQuestion(record.object("message")) {
          return false
        }
      default:
        break
      }
      return true
    }
    return anchor
  }

  static func questionRecord(sessionID: String, index: Int) -> String? {
    guard let url = locate(sessionID: sessionID)?.url else { return nil }
    var seen = 0
    var found: String?
    // Counted from the head: a tail would start counting mid-chat.
    try? FileHead.forEachLine(of: url, maxLines: .max, maxBytes: 256 << 20) { line in
      guard let record = JSONObject(line: line), record.string("type") == "user",
            record.bool("isMeta") != true, record.bool("isSidechain") != true,
            let uuid = record.string("uuid"), isQuestion(record.object("message"))
      else { return true }
      if seen == index { found = uuid }
      seen += 1
      return found == nil
    }
    return found
  }

  private static func isQuestion(_ message: JSONObject?) -> Bool {
    guard let message else { return false }
    let text: String
    if let words = message.string("content") {
      text = words
    } else {
      let blocks = message.array("content")
      guard !blocks.contains(where: { $0.string("type") == "tool_result" }) else { return false }
      text = blocks.compactMap { $0.string("text") }.joined()
    }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if InjectedText.claudeCommand(in: trimmed) != nil { return true }
    return !trimmed.isEmpty
      && !InjectedText.isScaffolding(trimmed, tags: InjectedText.claudeTags, prefixes: InjectedText.claudePrefixes)
  }

  static let readLimit = 24 << 20

  static func read(at url: URL) -> Parsed {
    var byID: [String: ConversationMessage] = [:]
    var order: [String] = []
    var toolHome: [String: String] = [:]
    let blocks = ClaudeCodeBlockIndex()
    var parsed = Parsed()

    let complete = (try? FileTail.forEachLine(of: url, maxBytes: readLimit) { rawLine in
      guard let record = JSONObject(line: rawLine) else { return true }
      let timestamp = record.string("timestamp").flatMap(ISO8601Stamp.date(from:)) ?? Date()
      switch record.string("type") {
      case "user":
        guard let message = record.object("message") else { return true }
        let blocks = message.array("content")
        if blocks.contains(where: { $0.string("type") == "tool_result" }) {
          let meta = record.object("toolUseResult")
          for block in blocks where block.string("type") == "tool_result" {
            guard let result = ClaudeCodeFrames.toolResult(block, meta: meta, at: timestamp),
                  let home = toolHome[result.id],
                  var existing = byID[home]
            else { continue }
            var settled = result
            if let agentID = meta?.string("agentId"),
               let found = ClaudeCodeFrames.subagent(agentID, of: url) {
              settled.subagent = found.run
              if result.state == .running, found.finished {
                settled.state = .completed
                settled.endedAt = timestamp
              }
            }
            existing.upsert(.activity(settled))
            byID[home] = existing
          }
          return true
        }
        let filed = plainText(of: message)
        let text = InjectedText.claudeCommand(in: filed) ?? filed
        if Self.isImageBookkeeping(text) { return true }
        if InjectedText.isScaffolding(
          text, tags: InjectedText.claudeTags, prefixes: InjectedText.claudePrefixes
        ) { return true }
        let id = record.string("uuid") ?? UUID().uuidString
        guard byID[id] == nil else { return true }
        var built = ConversationMessage(
          id: id, role: .user, createdAt: timestamp, completedAt: timestamp
        )
        if !text.isEmpty {
          built.parts.append(.text(TextPart(id: "\(id)-text", kind: .text, text: text)))
          if parsed.title == nil { parsed.title = String(text.prefix(60)) }
        }
        byID[id] = built
        order.append(id)

      case "attachment":
        guard let attachment = record.object("attachment"),
              attachment.string("type") == "queued_command"
        else { return true }
        let blocks = attachment.array("prompt")
        let text = blocks.isEmpty
          ? attachment.string("prompt") ?? ""
          : blocks.compactMap { $0.string("type") == "text" ? $0.string("text") : nil }
            .joined(separator: "\n")
        guard !text.isEmpty,
              !InjectedText.isScaffolding(
                text, tags: InjectedText.claudeTags, prefixes: InjectedText.claudePrefixes)
        else { return true }
        let id = record.string("uuid") ?? UUID().uuidString
        guard byID[id] == nil else { return true }
        var built = ConversationMessage(id: id, role: .user, createdAt: timestamp, completedAt: timestamp)
        built.parts.append(.text(TextPart(id: "\(id)-text", kind: .text, text: text)))
        byID[id] = built
        order.append(id)

      case "assistant":
        guard record.bool("isSidechain") != true,
              let message = record.object("message"),
              let id = message.string("id")
        else { return true }
        var built = byID[id] ?? ConversationMessage(
          id: id, role: .agent, createdAt: timestamp, completedAt: timestamp
        )
        built.completedAt = timestamp
        for block in message.array("content") {
          switch block.string("type") {
          case "text":
            built.upsert(.text(TextPart(
              id: "\(id)#\(blocks.next(in: id))", kind: .text, text: block.string("text") ?? ""
            )))
          case "thinking":
            built.upsert(.reasoning(TextPart(
              id: "\(id)#\(blocks.next(in: id))", kind: .reasoning, text: block.string("thinking") ?? ""
            )))
          case "tool_use":
            _ = blocks.next(in: id)
            guard let part = ClaudeCodeFrames.toolUse(block, state: .completed, at: timestamp, planAsText: true)
            else { continue }
            if let toolID = block.string("id") { toolHome[toolID] = id }
            built.upsert(part)
          default:
            _ = blocks.next(in: id)
          }
        }
        if byID[id] == nil { order.append(id) }
        byID[id] = built

      default:
        break
      }
      return true
    }) ?? false

    parsed.messages = order.compactMap { byID[$0] }.filter { !$0.parts.isEmpty }
    if !complete { parsed.title = firstUserText(at: url) }
    return parsed
  }

  private static func firstUserText(at url: URL) -> String? {
    var title: String?
    try? FileHead.forEachLine(of: url, maxLines: 400) { rawLine in
      guard let record = JSONObject(line: rawLine),
            record.string("type") == "user",
            let message = record.object("message")
      else { return true }
      let text = plainText(of: message)
      guard !text.isEmpty else { return true }
      title = String(text.prefix(60))
      return false
    }
    return title
  }

  static func isImageBookkeeping(_ text: String) -> Bool {
    let lines = text.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
    guard !lines.isEmpty else { return false }
    return lines.allSatisfy {
      ($0.hasPrefix("[Image: source: ") || $0.hasPrefix("[Image: original "))
        && $0.hasSuffix("]")
    }
  }

  private static func plainText(of message: JSONObject) -> String {
    if let text = message.string("content") { return text }
    return message.array("content")
      .filter { $0.string("type") == "text" }
      .compactMap { $0.string("text") }
      .joined(separator: "\n\n")
  }
}
