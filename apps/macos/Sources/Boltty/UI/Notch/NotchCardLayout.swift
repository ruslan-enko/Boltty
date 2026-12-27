import AppKit

enum NotchType {
  static var wing: NSFont { roundedAppFont(size: AgentPaletteMetrics.typeMeta, weight: .bold).withMonospacedDigits }
  static var title: NSFont { roundedAppFont(size: AgentPaletteMetrics.typeSecondary, weight: .semibold) }
  static var words: NSFont { roundedAppFont(size: AgentPaletteMetrics.typeMeta, weight: .medium) }
  static var command: NSFont { NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.typeMeta, weight: .medium) }
  static func wait(_ text: String = "") -> NSFont {
    let font = { (size: CGFloat) in roundedAppFont(size: size, weight: .bold).withMonospacedDigits }
    let whole = width(text, font(32)) + 4
    return whole > NotchCardLayout.columnWidth ? font((32 * NotchCardLayout.columnWidth / whole).rounded(.down)) : font(32)
  }
  static var button: NSFont { roundedAppFont(size: AgentPaletteMetrics.typeMeta, weight: .medium) }
  static var value: NSFont { roundedAppFont(size: AgentPaletteMetrics.typeSecondary, weight: .bold).withMonospacedDigits }
  static var unit: NSFont { roundedAppFont(size: AgentPaletteMetrics.typeFootnote, weight: .bold) }
  static var caption: NSFont { roundedAppFont(size: AgentPaletteMetrics.typeFootnote, weight: .bold).withMonospacedDigits }

  static func width(_ text: String, _ font: NSFont) -> CGFloat {
    ceil((text as NSString).size(withAttributes: [.font: font]).width)
  }

  static func line(_ font: NSFont) -> CGFloat { ceil(font.ascender - font.descender + font.leading) }

  static func height(_ text: String, _ font: NSFont, width: CGFloat, lines: Int = .max) -> CGFloat {
    let whole = (text as NSString).boundingRect(
      with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading],
      attributes: [.font: font]).height
    return min(ceil(whole), line(font) * CGFloat(min(lines, 100)))
  }

  static func lines(_ text: String, _ font: NSFont, width: CGFloat) -> Int {
    Int((height(text, font, width: width) / line(font)).rounded())
  }
}

struct NotchCardLayout: Equatable {
  struct Ring: Equatable {
    var x, y, size, line, face: CGFloat
  }

  static let width: CGFloat = 344
  static let band: CGFloat = 38
  static let tallest: CGFloat = 260
  static let turnHeight: CGFloat = 206
  static let turnRing = Ring(x: 172, y: 94, size: 102, line: 7.5, face: 56)

  static let gaugeSide: CGFloat = 54
  static let chipSide: CGFloat = 34
  static let buttonHeight: CGFloat = 34
  static let footInset = CGSize(width: 22, height: 15)

  private static let asideRing = Ring(x: 64, y: 92, size: 88, line: 7, face: 54)
  static let columnWidth: CGFloat = 200
  private static let column = CGRect(x: 124, y: 50, width: columnWidth, height: 0)
  private static let wellInset = CGSize(width: 11, height: 8)
  private static let buttonsTop: CGFloat = 146
  private static let buttonsInset = CGSize(width: 18, height: 16)
  private static let buttonGap: CGFloat = 8
  private static let buttonPadding: CGFloat = 12
  static let mostCommandLines = 4
  static let mostTitleLines = 3
  static let mostWordLines = 3

  private(set) var height = turnHeight
  private(set) var ring = turnRing
  private(set) var title = CGRect.zero
  private(set) var well = CGRect.zero
  private(set) var wait = CGRect.zero
  private(set) var words = CGRect.zero
  private(set) var buttons: [CGRect] = []

  init() {}

  init(_ card: NotchCard) {
    if case let .group(count, _) = card.shape { height = NotchGroupLayout.height(of: count) }
    guard case let .aside(command, wait, words, buttons) = card.shape else { return }
    var column = Self.column
    func take(_ height: CGFloat, gap: CGFloat) -> CGRect {
      let place = CGRect(x: column.minX, y: column.minY + gap, width: column.width, height: height)
      column.origin.y = place.maxY
      return place
    }
    title = take(NotchType.height(card.title, NotchType.title, width: column.width, lines: Self.mostTitleLines), gap: 0)
    if let command {
      let inside = column.width - Self.wellInset.width * 2
      well = take(
        NotchType.height(command, NotchType.command, width: inside, lines: Self.mostCommandLines) + Self.wellInset.height * 2,
        gap: 9)
    }
    if wait != nil { self.wait = take(NotchType.line(NotchType.wait(wait ?? "")), gap: 3) }
    if !words.isEmpty {
      self.words = take(
        NotchType.height(words, NotchType.words, width: column.width, lines: Self.mostWordLines), gap: wait == nil ? 6 : 0)
    }
    let top = max(Self.buttonsTop, column.minY + 12)
    self.buttons = Self.frames(of: buttons.map(\.title), top: top)
    height = top + Self.buttonHeight + Self.buttonsInset.height
    ring = Self.asideRing
    ring.y = ((Self.band + top) / 2).rounded()
  }

  var command: CGRect { well.insetBy(dx: Self.wellInset.width, dy: Self.wellInset.height) }

  static func showsWhole(command: String) -> Bool {
    NotchType.lines(command, NotchType.command, width: column.width - wellInset.width * 2) <= mostCommandLines
  }

  static func showsWhole(title: String) -> Bool {
    NotchType.lines(title, NotchType.title, width: column.width) <= mostTitleLines
  }

  static func showsWhole(buttons: [NotchCard.Button]) -> Bool {
    room(for: buttons.count) >= buttons.map { natural($0.title) }.reduce(0, +)
  }

  private static func natural(_ title: String) -> CGFloat {
    NotchType.width(title, NotchType.button) + buttonPadding * 2
  }

  private static func room(for count: Int) -> CGFloat {
    width - buttonsInset.width * 2 - buttonGap * CGFloat(max(0, count - 1))
  }

  private static func frames(of titles: [String], top: CGFloat) -> [CGRect] {
    let room = room(for: titles.count), even = room / CGFloat(max(1, titles.count))
    let natural = titles.map(natural)
    let spare = (room - natural.reduce(0, +)) / CGFloat(max(1, titles.count))
    let fits = natural.allSatisfy { $0 <= even }
    var x = buttonsInset.width
    return natural.map { wide in
      let frame = CGRect(x: x, y: top, width: fits ? even : wide + spare, height: buttonHeight)
      x = frame.maxX + buttonGap
      return frame
    }
  }

  static func sides(gauge: Bool, chip: Bool, isLeft: Bool) -> (gauge: CGPoint, chip: CGPoint) {
    let both = gauge && chip
    let place = (
      gauge: CGPoint(x: both ? 44 : 56, y: both ? 78 : 88),
      chip: CGPoint(x: both ? 98 : 60, y: both ? 116 : 88))
    guard !isLeft else { return place }
    return (CGPoint(x: width - place.gauge.x, y: place.gauge.y), CGPoint(x: width - place.chip.x, y: place.chip.y))
  }
}

enum NotchGroupLayout {
  static func height(of count: Int) -> CGFloat { count > 3 ? 200 : 196 }

  static func rings(_ count: Int) -> [NotchCardLayout.Ring] {
    func ring(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat) -> NotchCardLayout.Ring {
      NotchCardLayout.Ring(x: x, y: y, size: size, line: size > 70 ? 6.5 : 5, face: (size * 0.6).rounded())
    }
    let middle = NotchCardLayout.width / 2
    switch count {
    case ...1: return [NotchCardLayout.turnRing]
    case 2: return [ring(middle - 48, 90, 92), ring(middle + 56, 90, 72)]
    case 3: return [ring(middle, 90, 92), ring(middle - 108, 86, 66), ring(middle + 108, 86, 66)]
    default:
      let step: CGFloat = 65, first = middle - step * CGFloat(count - 1) / 2
      let row = (0..<count).map { ring(first + step * CGFloat($0), $0.isMultiple(of: 2) ? 78 : 114, 60) }
      return row.sorted { abs($0.x - middle) < abs($1.x - middle) || abs($0.x - middle) == abs($1.x - middle) && $0.x < $1.x }
    }
  }
}
