import AppKit

enum ArrivingWords {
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
  private var end: Timer?
  private var paintedFrom: Int?

  init(text: NSTextView) {
    self.text = text
  }

  func show(_ words: [Word]) {
    self.words = words
    render(at: Motion.now)
    resume()
    endByTimer()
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
    guard isSettling else { return finish() }
    guard link == nil, let text, text.window != nil else { return }
    let link = text.displayLink(target: self, selector: #selector(tick))
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  func stop() {
    link?.invalidate()
    link = nil
  }

  private func endByTimer() {
    end?.invalidate()
    guard let last = words.map(\.born).max() else { return }
    let left = last + AgentPaletteMetrics.previewStreamingWordSettle - Motion.now
    end = Timer.scheduledTimer(withTimeInterval: Motion.scaled(max(0, left)) + 0.05, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, !self.isSettling else { return }
        self.finish()
      }
    }
  }

  /// Setting the text drops temporary attributes; drawn again at once.
  func refresh() {
    if !words.isEmpty { render(at: Motion.now) }
  }

  func finish() {
    stop()
    end?.invalidate()
    end = nil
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
    paintedFrom = nil
    layout.removeTemporaryAttribute(
      .foregroundColor, forCharacterRange: NSRange(location: 0, length: storage.length))
  }

  private func render(at now: CFTimeInterval) {
    guard let text, let layout = text.layoutManager, let storage = text.textStorage else { return }
    let length = storage.length
    let newest = words.map(\.range.location).min() ?? length
    let first = min(newest, paintedFrom ?? length, length)
    layout.removeTemporaryAttribute(
      .foregroundColor, forCharacterRange: NSRange(location: first, length: length - first))
    paintedFrom = words.isEmpty ? nil : min(newest, length)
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
          ? ink : ArrivingWords.light(at: age / settle, through: light, ink: ink)
        layout.addTemporaryAttribute(
          .foregroundColor, value: colour.withAlphaComponent(ink.alphaComponent * fade),
          forCharacterRange: word.range)
      }
    }
  }
}
