import Foundation

/// Words that say a time, and so change as it goes.
enum LiveWords: Equatable, Sendable {
  case words(String)
  case clock(since: Date)
  case left(until: Date)

  func said(now: Date = Date()) -> String {
    switch self {
    case .words(let words): return words
    case .clock(let since): return Self.clock(Self.seconds(since, now))
    case .left(let until): return Self.left(until.timeIntervalSince(now))
    }
  }

  /// How often the words are worth reading again; none for words that stand.
  var beat: TimeInterval? {
    switch self {
    case .words: nil
    case .clock: 1
    case .left: 20
    }
  }

  private static func seconds(_ since: Date, _ now: Date) -> Int { max(0, Int(now.timeIntervalSince(since))) }

  static func clock(_ seconds: Int) -> String {
    guard seconds >= 3600 else { return "\(seconds / 60):\(String(format: "%02d", seconds % 60))" }
    return String(localized: "\(seconds / 3600)h \(seconds % 3600 / 60)m")
  }

  /// What is left in full, for a number that stands alone: 3h 12m, 4d 3h.
  static func whole(_ time: TimeInterval) -> String {
    let minutes = max(1, Int((time / 60).rounded(.up)))
    guard minutes >= 60 else { return left(time) }
    return minutes >= 1_440
      ? String(localized: "\(minutes / 1_440)d \(minutes % 1_440 / 60)h") : String(localized: "\(minutes / 60)h \(minutes % 60)m")
  }

  /// The one unit that matters: 3d, 18h, 22m.
  static func left(_ time: TimeInterval) -> String {
    let minutes = max(1, Int((time / 60).rounded(.up)))
    if minutes >= 1_440 { return String(localized: "\(minutes / 1_440)d") }
    if minutes >= 60 { return String(localized: "\(minutes / 60)h") }
    return String(localized: "\(minutes)m")
  }
}

/// A number at a row's end, and what it counts under it.
struct RowFigure: Equatable, Sendable {
  var value: LiveWords
  var caption: LiveWords
  var isAdded = false
  var repeats = false

  init(_ value: LiveWords, _ caption: LiveWords = .words(""), isAdded: Bool = false, repeats: Bool = false) {
    (self.value, self.caption, self.isAdded, self.repeats) = (value, caption, isAdded, repeats)
  }

  init(_ value: String, _ caption: LiveWords = .words(""), isAdded: Bool = false, repeats: Bool = false) {
    self.init(.words(value), caption, isAdded: isAdded, repeats: repeats)
  }

  var beat: TimeInterval? { [value.beat, caption.beat].compactMap { $0 }.min() }

  func spoken(now: Date = Date()) -> String {
    [value, caption].map { $0.said(now: now) }.filter { !$0.isEmpty }.joined(separator: " ")
  }
}
