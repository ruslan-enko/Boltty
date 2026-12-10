import Foundation

struct ChatFind: Equatable {
  private(set) var query = ""
  private(set) var count = 0
  private(set) var current: Int?

  mutating func search(_ query: String, found count: Int) {
    let same = query == self.query
    self.query = query
    self.count = count
    current = count == 0 ? nil : same ? min(current ?? 0, count - 1) : 0
  }

  mutating func step(by step: Int) {
    guard count > 0 else { return }
    current = (((current ?? 0) + step) % count + count) % count
  }

  var words: String? {
    guard !query.isEmpty else { return nil }
    guard let current else { return String(localized: "No Matches") }
    return String(localized: "\(current + 1) of \(count)", comment: "Find in Chat: which match of how many")
  }

  static func ranges(of query: String, in text: String) -> [NSRange] {
    guard !query.isEmpty else { return [] }
    let string = text as NSString
    var found: [NSRange] = []
    var place = NSRange(location: 0, length: string.length)
    while place.length > 0 {
      let hit = string.range(
        of: query, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], range: place)
      guard hit.location != NSNotFound, hit.length > 0 else { break }
      found.append(hit)
      let next = NSMaxRange(hit)
      place = NSRange(location: next, length: string.length - next)
    }
    return found
  }

  static func mentions(_ query: String, in text: String) -> Bool {
    !query.isEmpty && text.range(
      of: query, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil
  }
}
