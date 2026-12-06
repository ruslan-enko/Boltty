import AppKit

final class PaletteStreamingTailView: NSView {
  struct HandOff {
    let words: [String]
    let births: [CFTimeInterval]
    let light: [NSColor]
    let interval: TimeInterval
  }

  private let text = PaletteAnswerTextView()
  private var arrival: WordArrival { text.arrival }
  private(set) var textForTesting = ""
  private var raw: String { textForTesting }
  private var height: NSLayoutConstraint!
  private var column: CGFloat = 0
  private var agent: AgentId?
  private var births: [CFTimeInterval] = []
  private var buffer = TextBuffer()
  private var shownCount = 0
  private var link: CADisplayLink?
  private(set) var lightForTesting: [NSColor] = []
  var onHandOff: ((HandOff) -> Void)?
  var onGrow: (() -> Void)?

  init() {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    text.isSelectable = false
    addSubview(text)
    height = heightAnchor.constraint(equalToConstant: 0)
    NSLayoutConstraint.activate([
      text.leadingAnchor.constraint(equalTo: leadingAnchor),
      text.trailingAnchor.constraint(equalTo: trailingAnchor),
      text.topAnchor.constraint(equalTo: topAnchor),
      height,
    ])
  }
  required init?(coder: NSCoder) { nil }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil { stopDraining() } else { drain() }
  }

  func apply(_ newText: String, column: CGFloat, agent: AgentId) {
    self.column = column
    if agent != self.agent {
      self.agent = agent
      lightForTesting = MascotLook.face(for: agent).palette.arrivalLight
      arrival.light = lightForTesting
    }
    guard newText != raw else { return fit() }
    let now = Motion.now
    if raw.isEmpty || !newText.hasPrefix(raw) {
      let waits = handOff(at: now)
      shownCount = 0
      births = []
      buffer.restart(at: now, after: waits)
    }
    textForTesting = newText
    buffer.heard(at: now)
    guard window != nil, !MotionPreferences.reduceMotion else { return show(newText.count, at: now) }
    drain()
  }

  func clear() {
    _ = handOff(at: Motion.now)
    stopDraining()
    arrival.finish()
    births = []
    shownCount = 0
    buffer = TextBuffer()
    textForTesting = ""
    text.attributedStringValue = NSAttributedString()
    fit()
  }

  /// The words not yet shown go with the rest, to arrive in the reply's row at the pace they were going.
  private func handOff(at now: CFTimeInterval) -> CFTimeInterval? {
    guard !raw.isEmpty else { return nil }
    let whole = Self.rendered(raw).string as NSString
    let shownLength = (text.string as NSString).length
    let ranges = Self.words(in: whole as String)
    let pace = buffer.drainRate(for: raw.count - shownCount)
    var made: [CFTimeInterval] = []
    for (index, range) in ranges.enumerated() {
      if index < births.count, range.location < shownLength {
        made.append(births[index])
      } else {
        made.append(now + Double(max(0, range.location - shownLength)) / pace)
      }
    }
    let settling = zip(ranges, made).filter { now - $0.1 < AgentPaletteMetrics.previewStreamingWordSettle }
    if !settling.isEmpty {
      onHandOff?(HandOff(
        words: settling.map { whole.substring(with: $0.0) },
        births: settling.map(\.1),
        light: lightForTesting,
        interval: 6 / pace))
    }
    arrival.finish()
    return made.last.flatMap { $0 > now ? $0 : nil }
  }

  private func drain() {
    guard link == nil, window != nil, shownCount < raw.count else { return }
    let link = displayLink(target: self, selector: #selector(tick))
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  private func stopDraining() {
    link?.invalidate()
    link = nil
  }

  @objc private func tick() {
    let now = Motion.now
    let count = buffer.release(toward: raw.count, shown: shownCount, at: now)
    if count != shownCount { show(count, at: now) }
    if shownCount >= raw.count { stopDraining() }
  }

  private func show(_ count: Int, at now: CFTimeInterval) {
    shownCount = min(count, raw.count)
    let rendered = Self.rendered(Self.closingOpenMarks(String(raw.prefix(shownCount))))
    text.attributedStringValue = rendered
    let ranges = Self.words(in: rendered.string)
    births = Array(births.prefix(ranges.count))
    births += Array(repeating: now, count: ranges.count - births.count)
    arrival.show(zip(ranges, births).map { WordArrival.Word(range: $0, born: $1) })
    fit()
  }

  func arriveForTesting(every interval: TimeInterval) {
    show(raw.count, at: Motion.now)
    let now = Motion.now
    let count = births.count
    births = (0..<count).map { now - Double(count - $0) * interval }
    arrival.show(zip(arrival.words, births).map { WordArrival.Word(range: $0.range, born: $1) })
  }

  func suspend() {
    stopDraining()
    arrival.stop()
  }

  func resume() {
    arrival.resume()
    drain()
  }

  static func rendered(_ text: String) -> NSAttributedString {
    PaletteAnswerText.growing(text, color: PaletteInk.primary)
  }

  static func height(of text: String, width: CGFloat) -> CGFloat {
    PaletteAnswerText.height(of: rendered(text), width: width)
  }

  /// A cut can fall inside `**bold` or `` `code``: closed for the moment, the words do not flip from marks to style.
  static func closingOpenMarks(_ shown: String) -> String {
    guard shown.components(separatedBy: "```").count % 2 == 1 else { return shown }
    var text = shown
    if text.hasSuffix("*"), !text.hasSuffix("**") { text.removeLast() }
    if text.filter({ $0 == "`" }).count % 2 == 1 {
      return text.hasSuffix("`") ? String(text.dropLast()) : text + "`"
    }
    if (text.components(separatedBy: "**").count - 1) % 2 == 1 {
      return text.hasSuffix("**") ? String(text.dropLast(2)) : text + "**"
    }
    return text
  }

  private func fit() {
    if column > 0, abs(text.frame.width - column) > 0.5 {
      text.setFrameSize(NSSize(width: column, height: text.frame.height))
    }
    text.fit(width: column)
    let measured = PaletteAnswerText.height(of: text.attributedStringValue, width: column)
    guard abs(height.constant - measured) > 0.5 else { return }
    height.constant = measured
    onGrow?()
  }

  static func births(
    for count: Int, after last: CFTimeInterval?, now: CFTimeInterval, interval: TimeInterval
  ) -> [CFTimeInterval] {
    guard count > 0 else { return [] }
    let start = max(now, last.map { $0 + interval } ?? now)
    return (0..<count).map { start + interval * Double($0) }
  }

  static func words(in text: String) -> [NSRange] {
    let ns = text as NSString
    var ranges: [NSRange] = []
    var start: Int?
    for index in 0..<ns.length {
      let isSpace = CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(ns.character(at: index)) ?? " ")
      if isSpace {
        if let s = start { ranges.append(NSRange(location: s, length: index - s)); start = nil }
      } else if start == nil {
        start = index
      }
    }
    if let s = start { ranges.append(NSRange(location: s, length: ns.length - s)) }
    return ranges
  }

  static func light(at progress: Double, through light: [NSColor], ink: NSColor) -> NSColor {
    let stops = light + [ink]
    guard stops.count >= 2 else { return ink }
    let scaled = CGFloat(min(1, max(0, progress))) * CGFloat(stops.count - 1)
    let index = min(Int(scaled), stops.count - 2)
    let local = scaled - CGFloat(index)
    return MascotPalette.mix(stops[index], stops[index + 1], local)
  }
}

/// Codex's way with a stream: what came is let out a character at a time, the rate following what is still
/// held so the text runs a third of a second behind, evenly, whatever bursts the agent sends.
struct TextBuffer {
  private var rate: Double = 0
  private var carry: Double = 0
  private var lastTick: CFTimeInterval?
  private var holdUntil: CFTimeInterval = 0

  mutating func restart(at now: CFTimeInterval, after waits: CFTimeInterval?) {
    carry = 0
    lastTick = nil
    holdUntil = waits ?? now
  }

  mutating func heard(at now: CFTimeInterval) {
    if lastTick == nil { lastTick = now }
  }

  func drainRate(for held: Int) -> Double {
    max(rate, AgentPaletteMetrics.previewStreamingCharactersFloor,
        Double(held) / AgentPaletteMetrics.previewStreamingLastDrain)
  }

  mutating func release(toward total: Int, shown: Int, at now: CFTimeInterval) -> Int {
    let step = min(max(now - (lastTick ?? now), 0), 0.1)
    lastTick = now
    guard now >= holdUntil else { return shown }
    let held = Double(total - shown) - carry
    let wanted = max(AgentPaletteMetrics.previewStreamingCharactersFloor,
                     held / AgentPaletteMetrics.previewStreamingLag)
    rate += (wanted - rate) * (1 - exp(-step / AgentPaletteMetrics.previewStreamingRateEase))
    carry += rate * step
    let whole = Int(carry)
    carry -= Double(whole)
    let next = min(total, shown + whole)
    if next == total { carry = 0 }
    return next
  }
}

@MainActor
final class WordArrival: NSObject {
  struct Word {
    var range: NSRange
    var born: CFTimeInterval
  }

  private static let fadeCurve = TimingCurve(CAMediaTimingFunction(controlPoints: 0.37, 0.55, 0.86, 0.88))
  private weak var text: NSTextView?
  private(set) var words: [Word] = []
  var light: [NSColor] = []
  private var link: CADisplayLink?

  init(text: NSTextView) {
    self.text = text
  }

  func show(_ words: [Word]) {
    self.words = words
    render(at: Motion.now)
    resume()
  }

  func add(_ more: [Word]) {
    let now = Motion.now
    let kept = words.filter { word in
      now - word.born < AgentPaletteMetrics.previewStreamingWordSettle
        && !more.contains { NSIntersectionRange($0.range, word.range).length > 0 }
    }
    show(kept + more)
  }

  func resume() {
    guard link == nil, let text, text.window != nil, isSettling else { return }
    let link = text.displayLink(target: self, selector: #selector(tick))
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  func stop() {
    link?.invalidate()
    link = nil
  }

  /// Setting the text drops temporary attributes; drawn again at once.
  func refresh() {
    if !words.isEmpty { render(at: Motion.now) }
  }

  func finish() {
    stop()
    words = []
    clearInk()
  }

  private var isSettling: Bool {
    let now = Motion.now
    return words.contains { now - $0.born < AgentPaletteMetrics.previewStreamingWordSettle }
  }

  @objc private func tick() {
    guard text?.window != nil else { return stop() }
    render(at: Motion.now)
    if !isSettling { finish() }
  }

  private func clearInk() {
    guard let text, let layout = text.layoutManager, let storage = text.textStorage else { return }
    layout.removeTemporaryAttribute(
      .foregroundColor, forCharacterRange: NSRange(location: 0, length: storage.length))
  }

  private func render(at now: CFTimeInterval) {
    guard let text, let layout = text.layoutManager, let storage = text.textStorage else { return }
    let length = storage.length
    let first = words.map(\.range.location).min() ?? length
    layout.removeTemporaryAttribute(
      .foregroundColor, forCharacterRange: NSRange(location: first, length: length - first))
    let settle = AgentPaletteMetrics.previewStreamingWordSettle
    let still = MotionPreferences.reduceMotion
    text.effectiveAppearance.performAsCurrentDrawingAppearance {
      for word in words where NSMaxRange(word.range) <= length {
        let age = now - word.born
        guard age < settle else { continue }
        let own = storage.attribute(.foregroundColor, at: word.range.location, effectiveRange: nil)
          as? NSColor ?? PaletteInk.primary
        let ink = own.usingColorSpace(.sRGB) ?? own
        let fade = Self.fadeCurve.value(at: CGFloat(age / AgentPaletteMetrics.previewStreamingWordFade))
        let colour = still || light.isEmpty
          ? ink : PaletteStreamingTailView.light(at: age / settle, through: light, ink: ink)
        layout.addTemporaryAttribute(
          .foregroundColor, value: colour.withAlphaComponent(ink.alphaComponent * fade),
          forCharacterRange: word.range)
      }
    }
  }
}
