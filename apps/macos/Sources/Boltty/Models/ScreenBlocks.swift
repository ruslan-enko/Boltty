import CoreGraphics

/// What stands in a picture of the screen, found by its empty rows and columns: a pane, a list, a row, a paragraph.
struct ScreenBlocks: Sendable {
  enum Kind: Equatable, Sendable { case area, row, list, table, text, picture }

  struct Block: Equatable, Sendable {
    var frame: CGRect
    var kind: Kind
  }

  private struct Box: Equatable {
    var x0: Int, y0: Int, x1: Int, y1: Int
    var width: Int { x1 - x0 }
    var height: Int { y1 - y0 }
    func contains(_ x: Int, _ y: Int) -> Bool { x >= x0 && x < x1 && y >= y0 && y < y1 }
    func grown(_ by: Int, in room: Box) -> Box {
      Box(x0: max(room.x0, x0 - by), y0: max(room.y0, y0 - by), x1: min(room.x1, x1 + by), y1: min(room.y1, y1 + by))
    }
    var rect: CGRect { CGRect(x: x0, y: y0, width: width, height: height) }
  }

  private struct Split {
    enum Way { case rows, columns, panes }
    var way: Way
    var regions: [Box]
    var inks: [Box]
  }

  static let tolerance = 7
  static let padding = 6
  static let rowPadding = 14
  static let deepest = 14

  let width: Int
  let height: Int
  private let alongRow: [UInt16]
  private let acrossRow: [UInt16]
  private let alongColumn: [UInt16]
  private let acrossColumn: [UInt16]

  /// `size` is in points: the picture is read at one pixel a point.
  init?(_ image: CGImage, size: CGSize) {
    let wide = Int(size.width.rounded()), high = Int(size.height.rounded())
    guard wide > 1, high > 1, wide < Int(UInt16.max), high < Int(UInt16.max),
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
            data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return nil }
    context.interpolationQuality = .medium
    context.draw(image, in: CGRect(x: 0, y: 0, width: wide, height: high))
    guard let data = context.data else { return nil }
    let bytes = UnsafePointer(data.bindMemory(to: UInt8.self, capacity: wide * high * 4))
    let rowStep = wide + 1, limit = Self.tolerance
    func table(_ fill: (UnsafeMutablePointer<UInt16>) -> Void) -> [UInt16] {
      [UInt16](unsafeUninitializedCapacity: rowStep * (high + 1)) { buffer, count in
        buffer.initialize(repeating: 0)
        buffer.baseAddress.map(fill)
        count = rowStep * (high + 1)
      }
    }
    func differs(_ a: Int, _ b: Int) -> Bool {
      abs(Int(bytes[a]) - Int(bytes[b])) > limit || abs(Int(bytes[a + 1]) - Int(bytes[b + 1])) > limit
        || abs(Int(bytes[a + 2]) - Int(bytes[b + 2])) > limit
    }
    var sideRow: [UInt16] = [], downRow: [UInt16] = []
    var sideColumn: [UInt16] = []
    let downColumn = table { downColumn in
      sideColumn = table { sideColumn in
        downRow = table { downRow in
          sideRow = table { sideRow in
            for y in 0..<high {
              for x in 0..<wide {
                let at = (y * wide + x) * 4, cell = y * rowStep + x
                let side: UInt16 = x + 1 < wide && differs(at, at + 4) ? 1 : 0
                let down: UInt16 = y + 1 < high && differs(at, at + wide * 4) ? 1 : 0
                sideRow[cell + 1] = sideRow[cell] + side
                downRow[cell + 1] = downRow[cell] + down
                sideColumn[cell + rowStep] = sideColumn[cell] + side
                downColumn[cell + rowStep] = downColumn[cell] + down
              }
            }
          }
        }
      }
    }
    (width, height) = (wide, high)
    (alongRow, acrossRow, acrossColumn, alongColumn) = (sideRow, downRow, sideColumn, downColumn)
  }

  /// The blocks a point stands in, the smallest first, all of them inside `window`.
  func blocks(at point: CGPoint, in window: CGRect) -> [Block] {
    let area = window.intersection(CGRect(x: 0, y: 0, width: width, height: height)).insetBy(dx: 2, dy: 2)
    guard !area.isNull, area.width > 40, area.height > 40, area.contains(point) else { return [] }
    let x = Int(point.x), y = Int(point.y)
    var region = Box(x0: Int(area.minX), y0: Int(area.minY), x1: Int(area.maxX), y1: Int(area.maxY))
    var found: [Block] = []
    for _ in 0..<Self.deepest {
      guard let split = split(region), let index = split.regions.firstIndex(where: { $0.contains(x, y) }) else { break }
      let like = alike(split)
      if like, let last = found.indices.last, found[last].kind == .area {
        found[last].kind = isTable(split) ? .table : .list
      }
      let child = split.regions[index], ink = split.inks[index]
      var shown = split.way == .panes ? child : ink.grown(Self.padding, in: child)
      if split.way == .rows {
        let whole = span(split.inks)
        shown.x0 = max(child.x0, whole.x0 - Self.padding)
        shown.x1 = min(child.x1, whole.x1 + Self.padding)
        if like {
          shown.y0 = max(child.y0, ink.y0 - Self.rowPadding)
          shown.y1 = min(child.y1, ink.y1 + Self.rowPadding)
        }
      }
      region = child
      guard ink.width > 0, ink.height > 0 else { break }
      let inner = self.split(child)
      let kind: Kind = like && split.way == .rows ? .row : inner != nil ? .area : isText(ink) ? .text : ink.height >= 48 ? .picture : .text
      if shown.contains(x, y), shown.width >= 24, shown.height >= 12 {
        if let last = found.last, sameSize(last.frame, shown.rect) {
          found[found.count - 1].kind = kind == .area ? last.kind : kind
        } else {
          found.append(Block(frame: shown.rect, kind: kind))
        }
      }
    }
    return found.reversed()
  }

  private func sameSize(_ a: CGRect, _ b: CGRect) -> Bool {
    let both = a.intersection(b)
    return both.width * both.height > 0.88 * max(a.width * a.height, b.width * b.height)
  }

  private func rowIsEmpty(_ y: Int, _ box: Box) -> Bool {
    let row = y * (width + 1)
    return alongRow[row + box.x1 - 1] == alongRow[row + box.x0]
  }

  private func columnIsEmpty(_ x: Int, _ box: Box) -> Bool {
    alongColumn[(box.y1 - 1) * (width + 1) + x] == alongColumn[box.y0 * (width + 1) + x]
  }

  private func ink(in box: Box) -> Box {
    var ink = box
    while ink.y0 < ink.y1, rowIsEmpty(ink.y0, box) { ink.y0 += 1 }
    while ink.y1 > ink.y0, rowIsEmpty(ink.y1 - 1, box) { ink.y1 -= 1 }
    guard ink.height > 0 else { return Box(x0: box.x0, y0: box.y0, x1: box.x0, y1: box.y0) }
    let tall = Box(x0: box.x0, y0: max(box.y0, ink.y0 - 1), x1: box.x1, y1: min(box.y1, ink.y1 + 1))
    while ink.x0 < ink.x1, columnIsEmpty(ink.x0, tall) { ink.x0 += 1 }
    while ink.x1 > ink.x0, columnIsEmpty(ink.x1 - 1, tall) { ink.x1 -= 1 }
    return ink
  }

  private func span(_ boxes: [Box]) -> Box {
    let inked = boxes.filter { $0.width > 0 }
    return Box(
      x0: inked.map(\.x0).min() ?? 0, y0: inked.map(\.y0).min() ?? 0,
      x1: inked.map(\.x1).max() ?? 0, y1: inked.map(\.y1).max() ?? 0)
  }

  private func split(_ region: Box) -> Split? {
    if let split = plainSplit(region) { return split }
    // A card's own outline stands in each of its rows and columns, so none is empty until it is taken off.
    let ink = ink(in: region)
    guard ink.width >= 80, ink.height >= 48 else { return nil }
    return plainSplit(Box(x0: ink.x0 + 3, y0: ink.y0 + 3, x1: ink.x1 - 3, y1: ink.y1 - 3))
  }

  private func plainSplit(_ region: Box) -> Split? {
    guard region.width >= 24, region.height >= 16 else { return nil }
    if let panes = panes(region) { return panes }
    let ink = ink(in: region)
    guard ink.width > 0, ink.height > 0 else { return nil }
    let across = gaps(from: ink.y0, to: ink.y1, least: 3) { rowIsEmpty($0, region) }
    let down = ink.height <= 40 ? [] : gaps(from: ink.x0, to: ink.x1, least: 14) { columnIsEmpty($0, region) }
    let widestAcross = across.map(\.count).max() ?? 0, widestDown = down.map(\.count).max() ?? 0
    if widestAcross > 0, widestDown == 0 || sharesRows(region, ink, apart: down, count: across.count) {
      let lines = across.isEmpty ? [] : bands(ink.y0, ink.y1, across)
      if widestDown == 0, isParagraph(lines, across, in: region) { return nil }
      let cuts = across.filter { Double($0.count) >= 0.7 * Double(widestAcross) }
      return made(.rows, bands(region.y0, region.y1, cuts, middle: true).map {
        Box(x0: region.x0, y0: $0.lowerBound, x1: region.x1, y1: $0.upperBound)
      })
    }
    guard widestDown > 0 else { return nil }
    let cuts = down.filter { Double($0.count) >= 0.6 * Double(widestDown) }
    return made(.columns, bands(region.x0, region.x1, cuts, middle: true).map {
      Box(x0: $0.lowerBound, y0: region.y0, x1: $0.upperBound, y1: region.y1)
    })
  }

  /// Whether the lines on both sides of the widest gap stand level, as a table's do and two panes' do not.
  private func sharesRows(_ region: Box, _ ink: Box, apart gaps: [Range<Int>], count: Int) -> Bool {
    guard let widest = gaps.max(by: { $0.count < $1.count }) else { return true }
    let middle = (widest.lowerBound + widest.upperBound) / 2
    let sides = [(region.x0, middle), (middle, region.x1)].map { side in
      let box = Box(x0: side.0, y0: region.y0, x1: side.1, y1: region.y1)
      let ink = self.ink(in: box)
      return bands(ink.y0, ink.y1, self.gaps(from: ink.y0, to: ink.y1, least: 3) { rowIsEmpty($0, box) })
    }.sorted { $0.count < $1.count }
    guard sides[0].count >= 3 else { return (count + 1) * 10 >= sides[0].count * 7 }
    let level = sides[0].count { line in
      sides[1].contains { abs($0.lowerBound + $0.upperBound - line.lowerBound - line.upperBound) <= 6 }
    }
    return level * 10 >= sides[0].count * 7
  }

  private func made(_ way: Split.Way, _ regions: [Box]) -> Split? {
    guard regions.count > 1 else { return nil }
    return Split(way: way, regions: regions, inks: regions.map(ink(in:)))
  }

  private func panes(_ region: Box) -> Split? {
    let step = width + 1, margin = 10
    func cuts(_ range: Range<Int>, _ changes: (Int) -> Bool) -> [Range<Int>] {
      var cuts: [Range<Int>] = []
      for at in range where changes(at) {
        if let last = cuts.last, at + 1 - last.upperBound <= 3 {
          cuts[cuts.count - 1] = last.lowerBound..<(at + 1)
        } else if cuts.last.map({ at - $0.upperBound > margin }) ?? true {
          cuts.append((at + 1)..<(at + 1))
        }
      }
      return cuts
    }
    if region.height > margin * 2 {
      let rows = cuts((region.y0 + margin)..<(region.y1 - margin)) { y in
        let changed = Int(acrossRow[y * step + region.x1 - 1] - acrossRow[y * step + region.x0])
        return changed * 100 >= (region.width - 1) * 96
      }
      if !rows.isEmpty {
        return made(.panes, bands(region.y0, region.y1, rows).map {
          Box(x0: region.x0, y0: $0.lowerBound, x1: region.x1, y1: $0.upperBound)
        })
      }
    }
    guard region.height > 40, region.width > margin * 2 else { return nil }
    let columns = cuts((region.x0 + margin)..<(region.x1 - margin)) { x in
      let changed = Int(acrossColumn[(region.y1 - 1) * step + x] - acrossColumn[region.y0 * step + x])
      return changed * 100 >= (region.height - 1) * 96
    }
    return made(.panes, bands(region.x0, region.x1, columns).map {
      Box(x0: $0.lowerBound, y0: region.y0, x1: $0.upperBound, y1: region.y1)
    })
  }

  private func gaps(from start: Int, to end: Int, least: Int, isEmpty: (Int) -> Bool) -> [Range<Int>] {
    var gaps: [Range<Int>] = [], open: Int?
    for at in start..<max(start, end) {
      if isEmpty(at) {
        if open == nil { open = at }
      } else if let from = open {
        if at - from >= least { gaps.append(from..<at) }
        open = nil
      }
    }
    return gaps
  }

  private func bands(_ start: Int, _ end: Int, _ cuts: [Range<Int>], middle: Bool = false) -> [Range<Int>] {
    var bands: [Range<Int>] = [], from = start
    for cut in cuts {
      let half = (cut.lowerBound + cut.upperBound) / 2
      bands.append(from..<(middle ? half : cut.lowerBound))
      from = middle ? half : cut.upperBound
    }
    bands.append(from..<end)
    return bands
  }

  private func isParagraph(_ lines: [Range<Int>], _ gaps: [Range<Int>], in region: Box) -> Bool {
    guard lines.count > 1, let tallest = lines.map(\.count).max(), tallest <= 44 else { return false }
    let middle = lines.map(\.count).sorted()[lines.count / 2]
    guard let widest = gaps.map(\.count).max(), let least = gaps.map(\.count).min() else { return false }
    guard Double(widest) <= 0.95 * Double(max(middle, 8)), widest - least <= 10 else { return false }
    guard lines.count > 3 else { return true }
    let widths = lines.map { ink(in: Box(x0: region.x0, y0: $0.lowerBound, x1: region.x1, y1: $0.upperBound)).width }.sorted()
    return widths[widths.count / 2] * 100 >= widths[widths.count - 1] * 80
  }

  private func isText(_ ink: Box) -> Bool {
    let lines = bands(ink.y0, ink.y1, gaps(from: ink.y0, to: ink.y1, least: 2) { rowIsEmpty($0, ink) })
    return lines.allSatisfy { $0.count <= 44 }
  }

  private func alike(_ split: Split) -> Bool {
    guard split.way != .columns else { return false }
    var heights = split.regions.map(\.height)
    if split.way == .rows, let first = split.inks.first, let last = split.inks.last, heights.count > 1 {
      // The first and the last row hold the empty room over and under the list.
      heights[0] = first.height + 2 * (split.regions[0].y1 - first.y1)
      heights[heights.count - 1] = last.height + 2 * (last.y0 - split.regions[heights.count - 1].y0)
    }
    heights.sort()
    guard split.regions.count >= 3, split.regions.allSatisfy({ $0.width == split.regions[0].width }) else { return false }
    let middle = heights[heights.count / 2]
    return middle <= 120 && heights.count(where: { abs($0 - middle) <= max(4, middle / 4) }) * 10 >= heights.count * 6
  }

  private func isTable(_ split: Split) -> Bool {
    let parted = zip(split.inks, split.regions).count { ink, region in
      let ink = ink.width > 0 ? Box(x0: ink.x0, y0: max(region.y0, ink.y0 - 1), x1: ink.x1, y1: min(region.y1, ink.y1 + 1)) : ink
      return ink.width > 0 && gaps(from: ink.x0, to: ink.x1, least: 20, isEmpty: { columnIsEmpty($0, ink) }).count >= 1
    }
    return parted * 10 >= split.inks.count * 7
  }
}
