import Foundation
import SQLite3

enum GrokSessionRecord {
  static var defaultRoot: URL {
    URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".grok/agent-host/sessions")
  }

  static func folder(sessionID: String, in root: URL) -> URL? {
    let folder = root.appendingPathComponent(sessionID)
    let store = folder.appendingPathComponent("session.sqlite")
    return FileManager.default.fileExists(atPath: store.path) ? folder : nil
  }

  static func transcript(sessionID: String, in root: URL = defaultRoot) throws -> DiskTranscript? {
    guard let folder = folder(sessionID: sessionID, in: root) else { return nil }
    let meta = meta(in: folder)
    let messages = self.messages(from: try records(in: folder))
    return DiskTranscript(messages: messages, directory: meta.directory, title: meta.title)
  }

  static func recordedName(sessionID: String, in root: URL = defaultRoot) -> String? {
    guard let folder = folder(sessionID: sessionID, in: root) else { return nil }
    return meta(in: folder).title
  }

  static func output(sessionID: String, toolID: String, in root: URL = defaultRoot) -> String? {
    guard let folder = folder(sessionID: sessionID, in: root),
          let records = try? records(in: folder)
    else { return nil }
    for record in records where record["role"] as? String == "tool" {
      for part in record["content"] as? [[String: Any]] ?? [] {
        guard let callID = part["toolCallId"] as? String,
              toolID == callID || toolID.hasSuffix("-" + callID)
        else { continue }
        if let digest = success(of: record),
           let whole = (digest["interleavedOutput"] ?? digest["stdout"]) as? String {
          return whole
        }
        return GrokChatHistoryTranscript.exitLine(resultText(part)).rest
      }
    }
    return nil
  }

  static func messages(from records: [[String: Any]]) -> [ConversationMessage] {
    var messages: [ConversationMessage] = []
    var calls: [String: Int] = [:]
    var asked = Date()
    for (index, record) in records.enumerated() {
      let id = "grok-\(index)"
      switch record["role"] as? String {
      case "user":
        let spoken = text(in: record["content"])
        if let stamp = InjectedText.inside(spoken, tag: "timestamp").flatMap(date(fromStamp:)) { asked = stamp }
        let typed = InjectedText.inside(spoken, tag: "user_query") ?? spoken
        guard !typed.isEmpty, !InjectedText.isScaffolding(typed, tags: InjectedText.grokTags) else { continue }
        var message = ConversationMessage(id: id, role: .user, createdAt: asked, completedAt: asked)
        message.parts.append(.text(TextPart(id: "\(id)-text", kind: .text, text: typed)))
        messages.append(message)

      case "assistant":
        var message = ConversationMessage(id: id, role: .agent, createdAt: asked, completedAt: asked)
        for (number, part) in (record["content"] as? [[String: Any]] ?? []).enumerated() {
          switch part["type"] as? String {
          case "text":
            let words = (part["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { continue }
            message.parts.append(.text(TextPart(id: "\(id)-text-\(number)", kind: .text, text: words)))
          case "reasoning":
            let thought = (part["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !thought.isEmpty else { continue }
            message.parts.append(.reasoning(TextPart(id: "\(id)-reasoning-\(number)", kind: .reasoning, text: thought)))
          case "tool-call":
            guard let callID = part["toolCallId"] as? String else { continue }
            message.parts.append(.activity(activity(id: callID, call: part)))
            calls[callID] = messages.count
          default:
            continue
          }
        }
        guard !message.parts.isEmpty else { continue }
        messages.append(message)

      case "tool":
        for part in record["content"] as? [[String: Any]] ?? [] {
          guard let callID = part["toolCallId"] as? String,
                let at = calls.removeValue(forKey: callID),
                messages.indices.contains(at)
          else { continue }
          let (exit, detail) = GrokChatHistoryTranscript.exitLine(
            resultText(part).trimmingCharacters(in: .whitespacesAndNewlines))
          let failed = (cursor(of: record)?["highLevelToolCallResult"] as? [String: Any])?["isError"] as? Bool == true
          messages[at].parts = messages[at].parts.map { piece in
            guard case var .activity(activity) = piece, activity.id == callID else { return piece }
            if !detail.isEmpty { activity.detail = String(detail.prefix(4000)) }
            activity.exitCode = exit
            if failed { activity.state = .failed }
            return .activity(activity)
          }
        }

      default:
        continue
      }
    }
    return messages
  }

  static func liveName(of tool: String, arguments: [String: Any]) -> String {
    if tool == "CallDynamicTool", let inner = arguments["toolName"] as? String { return snakeCased(inner) }
    switch tool {
    case "Shell": return "run_terminal_command"
    case "Read": return "read_file"
    case "StrReplace": return "search_replace"
    case "GetDynamicTools": return "search_tool"
    case "GenerateImage": return "image_gen"
    default: return snakeCased(tool)
    }
  }

  private static func activity(id: String, call: [String: Any]) -> AgentActivity {
    let tool = call["toolName"] as? String ?? "tool"
    let arguments = call["args"] as? [String: Any] ?? [:]
    if let steps = AgentPlan.todos(arguments) { return AgentPlan.activity(id: id, steps: steps) }
    let name = liveName(of: tool, arguments: arguments)
    let input = tool == "CallDynamicTool" ? arguments["arguments"] as? [String: Any] ?? [:] : arguments
    let diff = FileDiff.forTool(name, input: input)
    let file = (input["file_path"] ?? input["path"]) as? String
    return AgentActivity(
      id: id,
      name: name,
      state: .completed,
      files: diff == nil ? [] : [file].compactMap { $0 },
      diff: diff,
      kind: GrokChatHistoryTranscript.kind(ofTool: name),
      input: ACPToolCall.input(JSONObject(input))
    )
  }

  private static func snakeCased(_ name: String) -> String {
    var out = ""
    for (index, character) in name.enumerated() {
      if character.isUppercase, index > 0 { out += "_" }
      out += character.lowercased()
    }
    return out
  }

  private static func cursor(of record: [String: Any]) -> [String: Any]? {
    (record["providerOptions"] as? [String: Any])?["cursor"] as? [String: Any]
  }

  private static func success(of record: [String: Any]) -> [String: Any]? {
    let result = cursor(of: record)?["highLevelToolCallResult"] as? [String: Any]
    return (result?["outputDigest"] as? [String: Any])?["success"] as? [String: Any]
  }

  private static func resultText(_ part: [String: Any]) -> String {
    if let result = part["result"] as? String { return result }
    return text(in: part["experimental_content"])
  }

  private static func text(in value: Any?) -> String {
    if let text = value as? String { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
    guard let parts = value as? [[String: Any]] else { return "" }
    return parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func date(fromStamp stamp: String) -> Date? {
    guard let open = stamp.range(of: " (UTC"), stamp.hasSuffix(")") else { return nil }
    let offset = stamp[open.upperBound..<stamp.index(before: stamp.endIndex)]
    var seconds = 0
    if let sign = offset.first, sign == "+" || sign == "-" {
      let pieces = offset.dropFirst().split(separator: ":")
      guard let hours = pieces.first.flatMap({ Int($0) }) else { return nil }
      let minutes = pieces.count > 1 ? Int(pieces[1]) ?? 0 : 0
      seconds = (hours * 3600 + minutes * 60) * (sign == "-" ? -1 : 1)
    }
    let parts = stamp[..<open.lowerBound].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    guard parts.count == 4 else { return nil }
    let monthAndDay = parts[1].split(separator: " ")
    let clockAndHalf = parts[3].split(separator: " ")
    guard monthAndDay.count == 2, clockAndHalf.count == 2,
          let month = months.firstIndex(of: monthAndDay[0].prefix(3).lowercased()),
          let day = Int(monthAndDay[1]), let year = Int(parts[2]) else { return nil }
    let clock = clockAndHalf[0].split(separator: ":")
    guard clock.count == 2, let hour = Int(clock[0]), let minute = Int(clock[1]), (1...12).contains(hour)
    else { return nil }
    let half = clockAndHalf[1].uppercased()
    guard half == "AM" || half == "PM" else { return nil }
    let components = DateComponents(
      year: year, month: month + 1, day: day,
      hour: hour % 12 + (half == "PM" ? 12 : 0), minute: minute)
    return utc.date(from: components)?.addingTimeInterval(TimeInterval(-seconds))
  }

  private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

  private static let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
  }()

  private static func meta(in folder: URL) -> (title: String?, directory: String?) {
    guard let data = try? Data(contentsOf: folder.appendingPathComponent("meta.json")),
          let meta = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    else { return (nil, nil) }
    let title = (meta["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    return (title?.isEmpty == false ? title : nil, (meta["workspacePaths"] as? [String])?.first)
  }

  static func records(in folder: URL) throws -> [[String: Any]] {
    let store = try Store(folder.appendingPathComponent("session.sqlite"))
    guard let manifest = try store.value(of: "agentHost:sessionManifest", table: "ItemTable"),
          let fields = (try? JSONSerialization.jsonObject(with: manifest)) as? [String: Any],
          let root = fields["latestRootBlobIdHex"] as? String,
          let tree = try store.value(of: "agentKv:blob:" + root, table: "cursorDiskKV")
    else { return [] }
    return try (ProtoFields(tree).bytes[1] ?? []).compactMap { hash in
      guard hash.count == 32,
            let blob = try store.value(of: "agentKv:blob:" + hash.hexString, table: "cursorDiskKV")
      else { return nil }
      return (try? JSONSerialization.jsonObject(with: blob)) as? [String: Any]
    }
  }

  private final class Store {
    private let handle: OpaquePointer
    private let path: String

    init(_ file: URL) throws {
      path = file.path
      var opened: OpaquePointer?
      let live = FileManager.default.fileExists(atPath: file.path + "-wal")
      let uri = "file:\(file.path)?" + (live ? "mode=ro" : "immutable=1")
      guard sqlite3_open_v2(uri, &opened, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK,
            let opened
      else {
        let reason = opened.map { String(cString: sqlite3_errmsg($0)) } ?? "could not open"
        sqlite3_close(opened)
        throw NativeSessionStoreError.unreadable(path: file.path, reason: reason)
      }
      handle = opened
    }

    deinit { sqlite3_close(handle) }

    func value(of key: String, table: String) throws -> Data? {
      var statement: OpaquePointer?
      guard sqlite3_prepare_v2(handle, "SELECT value FROM \(table) WHERE key = ?1", -1, &statement, nil) == SQLITE_OK,
            let statement
      else {
        throw NativeSessionStoreError.unreadable(path: path, reason: String(cString: sqlite3_errmsg(handle)))
      }
      defer { sqlite3_finalize(statement) }
      let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
      sqlite3_bind_text(statement, 1, key, -1, transient)
      switch sqlite3_step(statement) {
      case SQLITE_ROW:
        let length = Int(sqlite3_column_bytes(statement, 0))
        return sqlite3_column_blob(statement, 0).map { Data(bytes: $0, count: length) } ?? Data()
      case SQLITE_DONE:
        return nil
      default:
        throw NativeSessionStoreError.unreadable(path: path, reason: String(cString: sqlite3_errmsg(handle)))
      }
    }
  }
}

private extension Data {
  var hexString: String { map { String(format: "%02x", $0) }.joined() }
}
