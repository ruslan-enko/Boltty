import Foundation

/// The folder a chat works in, as a row shows it.
enum ChatFolder {
  static func label(for path: String, home: String = NSHomeDirectory()) -> String {
    let standard = (path as NSString).standardizingPath
    if standard == (home as NSString).standardizingPath { return String(localized: "Home") }
    let name = (standard as NSString).lastPathComponent
    return name.isEmpty ? standard : name
  }

  static func shortPath(_ path: String) -> String {
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    let home = WorkingDirectoryResolver.homeDirectoryPath
    if trimmed == home { return String(localized: "Home") }
    guard trimmed.hasPrefix(home + "/") else { return trimmed }
    return "~" + trimmed.dropFirst(home.count)
  }
}
