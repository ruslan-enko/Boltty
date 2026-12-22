import Foundation
import SQLite3

enum AntigravityTranscript {
  enum StepType {
    static let userInput = 14
    static let reply = 15
    static let error = 17
    static let toolCall = 132
  }

  static let failedStatus = 7
  static let cancelledStatus = 6

  static var defaultRoot: URL {
    URL(fileURLWithPath: NSHomeDirectory())
      .appendingPathComponent(".gemini/antigravity-cli/conversations")
  }

  static func url(sessionID: String, in root: URL = defaultRoot) -> URL {
    root.appendingPathComponent("\(sessionID).db")
  }

  static func transcript(sessionID: String, in root: URL = defaultRoot) throws -> DiskTranscript? {
    let file = url(sessionID: sessionID, in: root)
    guard FileManager.default.fileExists(atPath: file.path) else { return nil }
    return DiskTranscript(messages: try read(at: file), directory: nil, title: nil)
  }

  struct Step {
    var index: Int
    var type: Int
    var status: Int
    var payload: Data
  }

  /// `mode=ro` cannot open the file once `agy` has exited; a read that loses that race is retried
  /// once.
  static func read(at file: URL) throws -> [ConversationMessage] {
    do {
      return messages(from: try steps(at: file))
    } catch {
      return messages(from: try steps(at: file))
    }
  }

  static func steps(at file: URL) throws -> [Step] {
    try rows(at: file, "SELECT idx, step_type, status, step_payload FROM steps ORDER BY idx") {
      Step(
        index: Int(sqlite3_column_int64($0, 0)),
        type: Int(sqlite3_column_int64($0, 1)),
        status: Int(sqlite3_column_int64($0, 2)),
        payload: blob($0, 3)
      )
    }
  }

  private static func rows<Row>(
    at file: URL, _ sql: String, _ make: (OpaquePointer) -> Row
  ) throws -> [Row] {
    var handle: OpaquePointer?
    let live = FileManager.default.fileExists(atPath: file.path + "-wal")
    let uri = "file:\(file.path)?" + (live ? "mode=ro" : "immutable=1")
    guard sqlite3_open_v2(uri, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK,
          let handle
    else {
      let reason = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "could not open"
      sqlite3_close(handle)
      throw NativeSessionStoreError.unreadable(path: file.path, reason: reason)
    }
    defer { sqlite3_close(handle) }

    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
      throw NativeSessionStoreError.unreadable(
        path: file.path, reason: String(cString: sqlite3_errmsg(handle))
      )
    }
    defer { sqlite3_finalize(statement) }

    var rows: [Row] = []
    while true {
      let result = sqlite3_step(statement)
      if result == SQLITE_DONE { break }
      guard result == SQLITE_ROW else {
        throw NativeSessionStoreError.unreadable(
          path: file.path, reason: String(cString: sqlite3_errmsg(handle))
        )
      }
      rows.append(make(statement))
    }
    return rows
  }

  private static func blob(_ statement: OpaquePointer, _ column: Int32) -> Data {
    let length = Int(sqlite3_column_bytes(statement, column))
    return sqlite3_column_blob(statement, column).map { Data(bytes: $0, count: length) } ?? Data()
  }

  struct Use: Equatable {
    var date: Date
    var model: String
    var tokens: Int
    var messages: Int
  }

  static func usage(of steps: [Step], models: [UInt64: String]) -> [Use] {
    steps.compactMap { step in
      let fields = ProtoFields(step.payload)
      let meta = fields.message(5)
      let date = meta?.message(1).flatMap(date(from:)) ?? Date(timeIntervalSince1970: 0)
      switch step.type {
      case StepType.userInput:
        guard let text = fields.message(19)?.string(2), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return Use(date: date, model: "", tokens: 0, messages: 1)
      case StepType.reply:
        guard let use = meta?.message(9) else { return nil }
        let tokens = [2, 3, 5].reduce(0) { $0 + Int(use.varint($1) ?? 0) }
        let model = use.varint(1).flatMap { models[$0] } ?? ""
        return Use(date: date, model: model, tokens: tokens, messages: 1)
      default:
        return nil
      }
    }
  }

  static func messages(from steps: [Step]) -> [ConversationMessage] {
    var failedCalls: Set<String> = []
    var cancelledCalls: Set<String> = []
    for step in steps where step.status == failedStatus || step.status == cancelledStatus {
      let fields = ProtoFields(step.payload)
      guard let call = fields.message(5)?.message(4)?.string(1) else { continue }
      if step.status == failedStatus { failedCalls.insert(call) } else { cancelledCalls.insert(call) }
    }

    let retried = retriedErrors(in: steps)
    let runs = Dictionary(steps.filter { $0.type == StepType.toolCall }.compactMap(run(of:)).map { ($0.call, $0) },
                          uniquingKeysWith: { $1 })

    var messages: [ConversationMessage] = []
    for step in steps {
      let fields = ProtoFields(step.payload)
      let created = fields.message(5)?.message(1).flatMap(date(from:)) ?? Date(timeIntervalSince1970: 0)
      let id = "agy-\(step.index)"
      switch step.type {
      case StepType.userInput:
        guard let text = fields.message(19)?.string(2)?
          .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { continue }
        messages.append(ConversationMessage(
          id: id, role: .user, createdAt: created, completedAt: created,
          parts: [.text(TextPart(id: "\(id)-text", kind: .text, text: text))]
        ))

      case StepType.reply:
        guard let reply = fields.message(20) else { continue }
        var parts: [ConversationPart] = []
        if let text = reply.string(1)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
          parts.append(.text(TextPart(id: "\(id)-text", kind: .text, text: text)))
        }
        for (offset, call) in reply.messages(7).enumerated() {
          guard let name = call.string(2) else { continue }
          let callID = call.string(1) ?? "\(id)-call-\(offset)"
          let input = call.string(3).flatMap { JSONObject(line: $0) }
          if let steps = input.flatMap({ AgentPlan.todos($0.raw) }) {
            parts.append(.activity(AgentPlan.activity(id: callID, steps: steps, at: created)))
            continue
          }
          let call = input.map { described($0) }
          let run = runs[callID]
          parts.append(.activity(AgentActivity(
            id: callID,
            name: name,
            summary: call?.summary,
            state: failedCalls.contains(callID) ? .failed
              : cancelledCalls.contains(callID) ? .interrupted : .completed,
            detail: run?.output,
            files: call?.files ?? [],
            startedAt: run?.started,
            endedAt: run?.ended,
            diff: diff(ofTool: name, input: input, answer: run?.output),
            kind: kind(ofTool: name) ?? (call?.input == nil ? nil : .command),
            input: call?.input,
            exitCode: run?.exit
          )))
        }
        guard !parts.isEmpty else { continue }
        messages.append(ConversationMessage(
          id: id, role: .agent, createdAt: created, completedAt: created, parts: parts
        ))

      case StepType.error:
        guard !retried.contains(step.index), let failure = failure(fields, at: created) else { continue }
        messages.append(ConversationMessage(
          id: id, role: .agent, createdAt: created, completedAt: created, failure: failure
        ))

      default:
        continue
      }
    }
    return messages
  }

  static func failure(_ fields: ProtoFields, at created: Date) -> MessageFailure? {
    let detail = fields.message(24)?.message(3)
    guard let detail, let words = detail.string(1) ?? detail.string(2) else { return nil }
    return MessageFailure(name: "AntigravityError", message: words, rateLimit: RateLimitHit.antigravityRecord(
      status: detail.varint(7), infos: detail.strings(10), at: created))
  }

  static func lastTurnLimit(sessionID: String, in root: URL = defaultRoot) -> MessageFailure? {
    guard let steps = try? steps(at: url(sessionID: sessionID, in: root)),
          let asked = steps.lastIndex(where: { $0.type == StepType.userInput })
    else { return nil }
    let turn = steps[(asked + 1)...]
    guard let last = turn.lastIndex(where: { $0.type == StepType.error }),
          !turn[(last + 1)...].contains(where: { $0.type == StepType.reply || $0.type == StepType.toolCall })
    else { return nil }
    let fields = ProtoFields(steps[last].payload)
    let created = fields.message(5)?.message(1).flatMap(date(from:)) ?? Date()
    guard let failure = failure(fields, at: created), failure.rateLimit != nil else { return nil }
    return failure
  }

  /// An error the turn went on from was a retry ("API error (attempt 1): … 503", 1.5.25), never shown live.
  static func retriedErrors(in steps: [Step]) -> Set<Int> {
    var retried: Set<Int> = []
    var waiting: [Int] = []
    for step in steps {
      switch step.type {
      case StepType.userInput: waiting = []
      case StepType.error: waiting.append(step.index)
      case StepType.reply, StepType.toolCall:
        retried.formUnion(waiting)
        waiting = []
      default: break
      }
    }
    return retried
  }

  struct Run {
    var call: String
    var output: String?
    var exit: Int?
    var started: Date?
    var ended: Date?
  }

  /// A call's run (step 132, 1.5.25): what the model read at 140.2.1, a command's own output at
  /// 140.2.3.10.3.4 and its exit code at .3, the whole output's file at 140.2.7; started 5.6, ended 5.8.
  static func run(of step: Step) -> Run? {
    let fields = ProtoFields(step.payload)
    guard let call = fields.message(5)?.message(4)?.string(1) else { return nil }
    let result = fields.message(140)?.message(2)
    let command = result?.message(3)?.message(10)?.message(3)
    let failure = fields.message(31)?.string(2)
    return Run(
      call: call,
      output: command?.string(4) ?? result?.string(1) ?? failure,
      exit: command?.varint(3).map { Int(truncatingIfNeeded: $0) },
      started: fields.message(5)?.message(6).flatMap(date(from:)),
      ended: fields.message(5)?.message(8).flatMap(date(from:))
    )
  }


  static func diff(ofTool name: String, input: JSONObject?, answer: String?) -> FileDiff? {
    if let answer, let start = answer.range(of: "[diff_block_start]"),
       let end = answer.range(of: "[diff_block_end]", range: start.upperBound..<answer.endIndex) {
      let patch = answer[start.upperBound..<end.lowerBound].drop(while: \.isNewline)
      if let diff = FileDiff.unified(String(patch)) { return diff }
    }
    guard let input else { return nil }
    if answer?.contains(#/(^|\n)Created file[ .]/#) == true, let content = input.string("CodeContent") ?? input.string("Content") {
      return FileDiff.between(nil, content, isNewFile: true)
    }
    if let old = input.string("Target"), let new = input.string("Replacement"),
       let line = answer?.firstMatch(of: #/Made 1 replacement in .* starting at line (\d+)/#).flatMap({ Int($0.1) }) {
      return FileDiff.between(old, new, at: .init(old: line, new: line))
    }
    return FileDiff.forTool(name, input: input.raw)
  }

  static func kind(ofTool name: String) -> AgentActivity.Kind? {
    switch name {
    case "run_command", "send_command_input", "command_status": .command
    case "read_file", "view_file", "list_dir", "view_file_outline": .read
    case "write_file", "write_to_file", "edit_file", "replace_file_content", "multi_replace_file_content": .edit
    case "grep_search", "find_by_name", "codebase_search": .search
    case "search_web", "read_url_content": .browse
    case "manage_task", "update_steps", "ask_question": .other
    default: nil
    }
  }

  static func described(
    _ arguments: JSONObject
  ) -> (summary: String?, input: String?, files: [String]) {
    let command = arguments.string("CommandLine")
    let file = arguments.string("TargetFile") ?? arguments.string("AbsolutePath")
      ?? arguments.string("Path") ?? arguments.string("DirectoryPath") ?? arguments.string("SearchPath")
    let summary = arguments.string("toolAction") ?? arguments.string("toolSummary")
      ?? command.map { $0.split(whereSeparator: \.isNewline).first.map(String.init) ?? $0 }
    return (summary, command, file.flatMap { AntigravityClient.isPlanFile($0) ? nil : [$0] } ?? [])
  }

  private static func date(from timestamp: ProtoFields) -> Date? {
    guard let seconds = timestamp.varint(1) else { return nil }
    let nanos = timestamp.varint(2) ?? 0
    return Date(timeIntervalSince1970: TimeInterval(seconds) + TimeInterval(nanos) / 1e9)
  }
}

struct ProtoFields {
  private(set) var varints: [Int: [UInt64]] = [:]
  private(set) var bytes: [Int: [Data]] = [:]
  private(set) var isWellFormed = true

  init(_ data: Data) {
    let buffer = [UInt8](data)
    var index = 0
    func varint() -> UInt64? {
      var result: UInt64 = 0
      var shift: UInt64 = 0
      while index < buffer.count, shift < 64 {
        let byte = buffer[index]
        index += 1
        result |= UInt64(byte & 0x7F) << shift
        if byte < 0x80 { return result }
        shift += 7
      }
      return nil
    }
    while index < buffer.count {
      guard let key = varint() else { isWellFormed = false; return }
      let field = Int(key >> 3)
      guard field > 0 else { isWellFormed = false; return }
      switch key & 7 {
      case 0:
        guard let value = varint() else { isWellFormed = false; return }
        varints[field, default: []].append(value)
      case 1:
        index += 8
      case 2:
        guard let length = varint(), length <= UInt64(buffer.count - index) else {
          isWellFormed = false
          return
        }
        bytes[field, default: []].append(Data(buffer[index..<index + Int(length)]))
        index += Int(length)
      case 5:
        index += 4
      default:
        isWellFormed = false
        return
      }
      if index > buffer.count { isWellFormed = false; return }
    }
  }

  func varint(_ field: Int) -> UInt64? { varints[field]?.first }

  func string(_ field: Int) -> String? {
    bytes[field]?.first.flatMap { String(data: $0, encoding: .utf8) }
  }

  func strings(_ field: Int) -> [String] {
    (bytes[field] ?? []).compactMap { String(data: $0, encoding: .utf8) }
  }

  func message(_ field: Int) -> ProtoFields? {
    guard let data = bytes[field]?.first else { return nil }
    let fields = ProtoFields(data)
    return fields.isWellFormed ? fields : nil
  }

  func messages(_ field: Int) -> [ProtoFields] {
    (bytes[field] ?? []).map(ProtoFields.init).filter(\.isWellFormed)
  }
}
