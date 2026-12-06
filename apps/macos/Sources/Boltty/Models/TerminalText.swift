import Foundation

enum TerminalText {
  static func clean(_ text: String) -> String {
    guard text.contains("\u{1B}") || text.contains("\r") || text.contains("\u{8}") else { return text }
    var out = ""
    out.reserveCapacity(text.utf8.count)
    var line = ""
    var scalars = text.unicodeScalars.makeIterator()
    var pending: Unicode.Scalar?
    func next() -> Unicode.Scalar? {
      if let held = pending {
        pending = nil
        return held
      }
      return scalars.next()
    }
    while let scalar = next() {
      switch scalar {
      case "\u{1B}":
        guard let kind = next() else { break }
        if kind == "[" {
          while let part = next(), !(0x40...0x7E).contains(part.value) {}
        } else if kind == "]" {
          while let part = next() {
            if part == "\u{7}" { break }
            if part == "\u{1B}" {
              _ = next()
              break
            }
          }
        }
      case "\r":
        if let after = next() {
          if after == "\n" {
            out += line + "\n"
            line = ""
          } else {
            line = ""
            pending = after
          }
        }
      case "\n":
        out += line + "\n"
        line = ""
      case "\u{8}":
        if !line.isEmpty { line.removeLast() }
      default:
        line.unicodeScalars.append(scalar)
      }
    }
    return out + line
  }
}
