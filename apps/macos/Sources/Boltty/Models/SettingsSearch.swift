import Foundation

struct SettingsSearchWords {
  let title: [String]
  let also: [String]
  let within: [String]

  init(_ title: String, also: [String] = [], within: [String] = []) {
    self.title = SettingsSearch.words(in: title)
    self.also = also.flatMap(SettingsSearch.words(in:))
    self.within = within.flatMap(SettingsSearch.words(in:))
  }
}

struct SettingsSearchEntry: Identifiable {
  let id: String
  let location: SettingsLocation
  let title: String
  let words: SettingsSearchWords
  var spot: String?
  var place: ShortcutPlace?

  var isPage: Bool { spot == nil }
}

struct SettingsSearchGroup: Identifiable {
  let page: SettingsSearchEntry
  let pageMatches: Bool
  let entries: [SettingsSearchEntry]
  let more: Int

  var id: String { page.id }
}

struct SettingsSearchResults {
  let groups: [SettingsSearchGroup]
  let best: String?

  var stops: [String] {
    groups.flatMap { group in
      [group.id] + group.entries.map(\.id) + (group.more > 0 ? [Self.more(of: group)] : [])
    }
  }

  static func more(of group: SettingsSearchGroup) -> String { group.id + ".more" }
}

enum SettingsSearch {
  static let shownShortcuts = 4

  static func words(in text: String) -> [String] {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
      .split { $0.isWhitespace || ",.:;/|()“”„«»\"'’‘-–—…、。・".contains($0) }
      .map(String.init)
  }

  static func matches(_ query: String, _ words: SettingsSearchWords) -> Bool {
    let asked = self.words(in: query)
    return asked.isEmpty || rank(asked, words, forgiving: false) != nil
  }

  static func results(for query: String, in entries: [SettingsSearchEntry]) -> SettingsSearchResults {
    let asked = words(in: query)
    guard !asked.isEmpty else { return SettingsSearchResults(groups: [], best: nil) }
    let exact = results(asked, in: entries, forgiving: false)
    return exact.groups.isEmpty ? results(asked, in: entries, forgiving: true) : exact
  }

  private static func results(
    _ asked: [String], in entries: [SettingsSearchEntry], forgiving: Bool
  ) -> SettingsSearchResults {
    var ranks: [String: Int] = [:]
    for entry in entries {
      ranks[entry.id] = rank(asked, entry.words, forgiving: forgiving)
    }
    let found = entries.filter(\.isPage).compactMap { page -> (group: SettingsSearchGroup, rank: Int, best: String)? in
      let inside = entries.filter { !$0.isPage && $0.location == page.location }
      let hits = inside.enumerated().compactMap { index, entry in ranks[entry.id].map { (entry, $0, index) } }
        .sorted { ($0.1, $0.2) < ($1.1, $1.2) }
      let shown = page.location.page == .shortcuts ? Array(hits.prefix(shownShortcuts)) : hits
      let pageRank = ranks[page.id]
      guard pageRank != nil || !hits.isEmpty else { return nil }
      let entryRank = hits.first?.1 ?? .max
      let leadsWithPage = (pageRank ?? .max) <= entryRank
      let group = SettingsSearchGroup(
        page: page, pageMatches: pageRank != nil, entries: shown.map(\.0), more: hits.count - shown.count)
      return (group, min(pageRank ?? .max, entryRank), leadsWithPage ? page.id : hits[0].0.id)
    }
    let ordered = found.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element)
    return SettingsSearchResults(groups: ordered.map(\.group), best: ordered.first?.best)
  }

  private static func rank(_ asked: [String], _ words: SettingsSearchWords, forgiving: Bool) -> Int? {
    var total = 0
    var isOwn = false
    for token in asked {
      let own = [
        distance(token, words.title, forgiving: forgiving),
        distance(token, words.also, forgiving: forgiving).map { $0 + 2 },
      ].compactMap(\.self).min()
      if let own {
        isOwn = true
        total += own
      } else if let around = distance(token, words.within, forgiving: forgiving) {
        total += around + 2
      } else {
        return nil
      }
    }
    return isOwn ? total : nil
  }

  private static func distance(_ token: String, _ words: [String], forgiving: Bool) -> Int? {
    if words.contains(token) { return 0 }
    if words.contains(where: { $0.hasPrefix(token) }) { return 1 }
    // Chinese and Japanese put no spaces between words, and German and Korean join them.
    if token.count >= 4 || token.unicodeScalars.contains(where: { $0.value >= 0x2E80 }),
       words.contains(where: { $0.contains(token) }) { return 2 }
    if forgiving, token.count >= 4, words.contains(where: { isOneSlip(token, from: $0) }) { return 6 }
    return nil
  }

  private static func isOneSlip(_ token: String, from word: String) -> Bool {
    let token = Array(token)
    let word = Array(word)
    guard let at = zip(token, word).enumerated().first(where: { $0.element.0 != $0.element.1 })?.offset else {
      return token.count == word.count + 1
    }
    let rest = token[(at + 1)...]
    if word[(at + 1)...].starts(with: rest) { return true }
    if word[at...].starts(with: rest) { return true }
    if word[(at + 1)...].starts(with: token[at...]) { return true }
    return at + 1 < token.count && at + 1 < word.count
      && token[at] == word[at + 1] && token[at + 1] == word[at]
      && word[(at + 2)...].starts(with: token[(at + 2)...])
  }
}
