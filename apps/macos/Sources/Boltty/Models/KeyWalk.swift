import CoreGraphics

struct KeyWalk: Equatable {
  enum Direction: Equatable {
    case up
    case down
    case left
    case right
  }

  enum Move: Equatable {
    case to(Int)
    case scroll(CGFloat)
    case leave
    case stay
  }

  struct Place: Equatable {
    var frame: CGRect
    var leads = false
  }

  let places: [Place]
  let lines: [[Int]]

  init(_ places: [Place]) {
    self.places = places
    let order = places.indices.sorted {
      let one = places[$0].frame, other = places[$1].frame
      return one.midY == other.midY ? one.minX < other.minX : one.midY < other.midY
    }
    var lines: [[Int]] = []
    for index in order {
      if let last = lines.last?.last, Self.stand(places[last].frame, places[index].frame) {
        lines[lines.count - 1].append(index)
      } else {
        lines.append([index])
      }
    }
    self.lines = lines.map { $0.sorted { places[$0].frame.minX < places[$1].frame.minX } }
  }

  private static func stand(_ one: CGRect, _ other: CGRect) -> Bool {
    min(one.maxY, other.maxY) - max(one.minY, other.minY) > min(one.height, other.height) / 2
  }

  func entry(in visible: CGRect) -> Int? {
    let seen = lines.last { visible.minY <= middle(of: $0) && middle(of: $0) <= visible.maxY }
    let nearest = seen ?? lines.min { away($0, from: visible) < away($1, from: visible) }
    return nearest.map(lead(of:))
  }

  func nearest(to point: CGPoint) -> Int? {
    places.indices.min {
      hypot(places[$0].frame.midX - point.x, places[$0].frame.midY - point.y)
        < hypot(places[$1].frame.midX - point.x, places[$1].frame.midY - point.y)
    }
  }

  func step(_ direction: Direction, from current: Int?, visible: CGRect, content: CGRect, reach: CGFloat) -> Move {
    let line = current.flatMap { index in lines.firstIndex { $0.contains(index) } }
    switch direction {
    case .left, .right:
      guard let current, let line, let place = lines[line].firstIndex(of: current) else { return .stay }
      let next = place + (direction == .right ? 1 : -1)
      return lines[line].indices.contains(next) ? .to(lines[line][next]) : .stay
    case .up, .down:
      let down = direction == .down
      let isSeen = current.map { places[$0].frame.intersects(visible) } ?? false
      let next: Int? = if isSeen, let line {
        lines.indices.contains(line + (down ? 1 : -1)) ? line + (down ? 1 : -1) : nil
      } else if down {
        lines.firstIndex { middle(of: $0) >= visible.minY }
      } else {
        lines.lastIndex { middle(of: $0) <= visible.maxY }
      }
      if let next, isNear(lines[next], visible, reach: reach) { return .to(lead(of: lines[next])) }
      if down { return visible.maxY < content.maxY - 1 ? .scroll(reach) : .leave }
      return visible.minY > content.minY + 1 ? .scroll(-reach) : .stay
    }
  }

  private func lead(of line: [Int]) -> Int { line.first { places[$0].leads } ?? line[0] }

  private func middle(of line: [Int]) -> CGFloat { places[lead(of: line)].frame.midY }

  private func away(_ line: [Int], from visible: CGRect) -> CGFloat {
    max(visible.minY - middle(of: line), middle(of: line) - visible.maxY)
  }

  private func isNear(_ line: [Int], _ visible: CGRect, reach: CGFloat) -> Bool {
    let frame = places[lead(of: line)].frame
    return frame.maxY > visible.minY - reach && frame.minY < visible.maxY + reach
  }
}
