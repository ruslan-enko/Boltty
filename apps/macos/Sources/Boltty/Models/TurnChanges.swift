import Foundation
import Synchronization
import UniformTypeIdentifiers

struct TurnChanges: Equatable {
  struct File: Equatable {
    let path: String
    var diff: FileDiff?
    var added = 0
    var removed = 0
    var agent: String?

    var language: String { (path as NSString).pathExtension.lowercased() }
  }

  let id: String
  var files: [File]
  var added: Int
  var removed: Int
  var undoFrom: ConversationMessage?

  static let shownFiles = 4

  init?(id: String, messages: [ConversationMessage]) {
    var files: [File] = []
    var place: [String: Int] = [:]
    var added = 0
    var removed = 0
    for message in messages where message.role == .agent {
      for case let .activity(activity) in message.parts where activity.state == .completed || activity.subagent != nil {
        let paths = Self.changed(by: activity)
        guard !paths.isEmpty else { continue }
        let diffs = activity.diff.map { [$0] } ?? activity.subagentDiffs
        added += diffs.reduce(0) { $0 + $1.added }
        removed += diffs.reduce(0) { $0 + $1.removed }
        for path in paths {
          let index = place[path] ?? {
            files.append(File(path: path))
            place[path] = files.count - 1
            return files.count - 1
          }()
          files[index].agent = activity.subagent?.agent ?? files[index].agent
          guard let diff = activity.fileDiffs?[path] ?? (paths.count == 1 ? activity.diff : nil) else { continue }
          files[index].added += diff.added
          files[index].removed += diff.removed
          files[index].diff = files[index].diff.flatMap { FileDiff.joined([$0, diff]) } ?? diff
        }
      }
    }
    guard !files.isEmpty else { return nil }
    self.id = id
    self.files = files
    self.added = added
    self.removed = removed
  }

  func key(of file: File) -> String { "changes:\(id):\(file.path)" }

  var allKey: String { "changes:\(id)" }

  var diffKeys: [String] { files.filter { $0.diff != nil }.map(key(of:)) }

  func shown(expanded: Set<String>) -> [File] {
    guard files.count > Self.shownFiles, !expanded.contains(allKey) else { return files }
    return Array(files.prefix(Self.shownFiles - 1))
  }

  var hasMore: Bool { files.count > Self.shownFiles }

  static func changed(by activity: AgentActivity) -> [String] {
    switch AgentActivityGroup.kind(of: activity) {
    case .read, .search, .browse: return []
    case .edit, .command, .agent, .other: break
    }
    var seen = Set<String>()
    return activity.files.compactMap { raw in
      let path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !path.isEmpty, seen.insert(path).inserted, isChange(path, by: activity) else { return nil }
      return path
    }
  }

  static func isChange(_ path: String, by activity: AgentActivity) -> Bool {
    switch kind(of: (path as NSString).pathExtension.lowercased()) {
    case .picture: return false
    case .text: return true
    case .document: return activity.diff != nil || activity.fileDiffs?[path] != nil
    }
  }

  /// macOS takes these for an MPEG transport stream.
  static let typeScript: Set<String> = ["ts", "mts"]

  private enum FileKind { case picture, text, document }

  private static let kinds = Mutex<[String: FileKind]>([:])

  private static func kind(of pathExtension: String) -> FileKind {
    if let known = kinds.withLock({ $0[pathExtension] }) { return known }
    let kind: FileKind
    if typeScript.contains(pathExtension) {
      kind = .text
    } else if let type = UTType(filenameExtension: pathExtension), !type.isDynamic {
      kind = [UTType.image, .audiovisualContent, .pdf].contains(where: type.conforms(to:)) ? .picture
        : type.conforms(to: .text) ? .text : .document
    } else {
      kind = .text
    }
    kinds.withLock { $0[pathExtension] = kind }
    return kind
  }

  static func byRow(
    items: [PaletteTranscriptItem], messages: [ConversationMessage], isBusy: Bool, live: Set<String>? = nil
  ) -> [String: TurnChanges] {
    var work: [String: [ConversationMessage]] = [:]
    var request = ""
    for message in messages {
      if message.role == .user { request = message.id } else { work[request, default: []].append(message) }
    }
    let running = live ?? (isBusy ? [request] : [])
    var lastRow: [String: String] = [:]
    var order: [String] = []
    request = ""
    for item in items {
      guard case let .message(message, _) = item else { continue }
      if message.role == .user {
        request = message.id
      } else {
        if lastRow[request] == nil { order.append(request) }
        lastRow[request] = message.id
      }
    }
    var changes: [String: TurnChanges] = [:]
    for turn in order where !running.contains(turn) {
      guard let row = lastRow[turn], let made = TurnChanges(id: turn, messages: work[turn] ?? []) else { continue }
      changes[row] = made
    }
    return changes
  }

  static func place(of path: String, in folder: String?) -> (folder: String, name: String) {
    let name = (path as NSString).lastPathComponent
    var parent = (path as NSString).deletingLastPathComponent
    if let folder, !folder.isEmpty {
      let root = folder.hasSuffix("/") ? folder : folder + "/"
      if path.hasPrefix(root) {
        parent = String(parent.dropFirst(min(parent.count, root.count)))
        return (parent.isEmpty ? "" : parent + "/", name)
      }
    }
    let shown = (parent as NSString).abbreviatingWithTildeInPath
    return (shown.isEmpty || shown == "/" ? shown : shown + "/", name)
  }
}

extension FileDiff {
  static func perFile(_ pairs: [(path: String, diff: FileDiff?)]) -> [String: FileDiff]? {
    guard pairs.count > 1 else { return nil }
    var diffs: [String: FileDiff] = [:]
    for (path, diff) in pairs {
      guard let diff else { continue }
      diffs[path] = diffs[path].flatMap { joined([$0, diff]) } ?? diff
    }
    return diffs.isEmpty ? nil : diffs
  }

  static func patchSections(in patch: String) -> [(path: String, diff: FileDiff?)] {
    let heads = ["*** Update File: ", "*** Add File: ", "*** Delete File: "]
    var sections: [(path: String, isNew: Bool, lines: [Substring])] = []
    for line in patch.split(separator: "\n", omittingEmptySubsequences: false) {
      if let head = heads.first(where: { line.hasPrefix($0) }) {
        sections.append((String(line.dropFirst(head.count)), head == heads[1], []))
      } else if !sections.isEmpty {
        sections[sections.count - 1].lines.append(line)
      }
    }
    return sections.map { section in
      (section.path, unified(section.lines.joined(separator: "\n"), isNewFile: section.isNew))
    }
  }
}
