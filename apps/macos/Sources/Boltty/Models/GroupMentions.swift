import Foundation

struct GroupMentions: Equatable, Sendable {
  struct Mention: Equatable, Sendable {
    let member: String
    let range: NSRange
  }

  struct Errand: Equatable, Sendable {
    let to: String
    var words: String
  }

  let mentions: [Mention]
  private let text: String

  init(_ text: String, members: [String]) {
    self.text = text
    let string = text as NSString
    let names = members.flatMap { member in Self.names(of: member).map { (member: member, name: $0) } }
      .sorted { $0.name.count > $1.name.count }
    var found: [Mention] = []
    var at = 0
    while at < string.length {
      let sign = string.range(of: "@", range: NSRange(location: at, length: string.length - at))
      guard sign.location != NSNotFound else { break }
      at = NSMaxRange(sign)
      guard sign.location == 0 || Self.isSpace(string.character(at: sign.location - 1)),
            let known = names.first(where: { Self.stands($0.name, at: at, in: string) })
      else { continue }
      let end = at + (known.name as NSString).length
      found.append(Mention(member: known.member, range: NSRange(location: sign.location, length: end - sign.location)))
      at = end
    }
    mentions = found
  }

  static func name(of member: String) -> String { AgentId(rawValue: member)?.shortDisplayName ?? member }

  var members: [String] {
    mentions.reduce(into: []) { members, mention in
      if !members.contains(mention.member) { members.append(mention.member) }
    }
  }

  /// Every mention opens an errand; what stands before the first is said to all of them.
  var errands: [Errand] {
    guard let first = mentions.first else { return [] }
    let string = text as NSString
    let shared = string.substring(to: first.range.location).trimmingCharacters(in: .whitespacesAndNewlines)
    var given: [(to: [String], words: String)] = []
    var together: [String] = []
    for (index, mention) in mentions.enumerated() {
      let start = NSMaxRange(mention.range)
      let end = index + 1 < mentions.count ? mentions[index + 1].range.location : string.length
      let words = string.substring(with: NSRange(location: start, length: end - start)).trimmingCharacters(in: Self.edges)
      together.append(mention.member)
      guard Self.isTask(words) else { continue }
      given.append((together, words))
      together = []
    }
    if !together.isEmpty { given.append((together, "")) }
    var errands: [Errand] = []
    for (members, words) in given {
      for member in members {
        if let known = errands.firstIndex(where: { $0.to == member }) {
          errands[known].words = Self.joined([errands[known].words, words])
        } else {
          errands.append(Errand(to: member, words: words))
        }
      }
    }
    return errands.map { Errand(to: $0.to, words: Self.joined([shared, $0.words])) }.filter { !$0.words.isEmpty }
  }

  /// Where a name chosen at `range` goes: on a line of its own once the line before it has somebody's task.
  static func placing(_ member: String, at range: NSRange, in text: String, members: [String]) -> (range: NSRange, text: String) {
    let string = text as NSString
    let before = string.substring(to: range.location)
    let name = "@\(name(of: member))"
    let next = NSMaxRange(range) < string.length ? string.character(at: NSMaxRange(range)) : 0
    let tail = next == 32 ? "" : " "
    let known = GroupMentions(before, members: members)
    let line = (before as NSString).range(of: "\n", options: .backwards)
    let start = line.location == NSNotFound ? 0 : NSMaxRange(line)
    guard let last = known.mentions.last, last.range.location >= start else { return (range, name + tail) }
    let words = (before as NSString).substring(from: NSMaxRange(last.range)).trimmingCharacters(in: edges)
    guard isTask(words) else { return (range, name + tail) }
    var from = range.location
    while from > start, string.character(at: from - 1) == 32 { from -= 1 }
    return (NSRange(location: from, length: NSMaxRange(range) - from), "\n" + name + tail)
  }

  /// The end of what a member is told, where its words go on.
  func end(of member: String) -> Int? {
    guard let index = mentions.lastIndex(where: { $0.member == member }) else { return nil }
    let string = text as NSString
    var end = index + 1 < mentions.count ? mentions[index + 1].range.location : string.length
    while end > NSMaxRange(mentions[index].range), Self.isSpace(string.character(at: end - 1)) { end -= 1 }
    return end
  }

  private static func joined(_ words: [String]) -> String { words.filter { !$0.isEmpty }.joined(separator: "\n\n") }

  private static func names(of member: String) -> [String] {
    guard let agent = AgentId(rawValue: member) else { return [member] }
    return [agent.displayName, agent.shortDisplayName, member]
  }

  private static func stands(_ name: String, at index: Int, in string: NSString) -> Bool {
    let length = (name as NSString).length
    guard index + length <= string.length,
          string.substring(with: NSRange(location: index, length: length)).caseInsensitiveCompare(name) == .orderedSame
    else { return false }
    let end = index + length
    guard end < string.length, let next = UnicodeScalar(string.character(at: end)) else { return true }
    if CharacterSet.alphanumerics.contains(next) || "_-/@".unicodeScalars.contains(next) { return false }
    guard next == ".", end + 1 < string.length else { return true }
    return isSpace(string.character(at: end + 1))
  }

  private static func isTask(_ words: String) -> Bool {
    words.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) && !joiners.contains(words.lowercased())
  }

  private static func isSpace(_ unit: unichar) -> Bool {
    UnicodeScalar(unit).map(CharacterSet.whitespacesAndNewlines.contains) ?? false
  }

  private static let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",:;–—"))
  private static let joiners: Set<String> = ["and", "&", "+", "і", "й", "та", "und", "et", "y", "e", "と", "和", "와", "과"]
}
