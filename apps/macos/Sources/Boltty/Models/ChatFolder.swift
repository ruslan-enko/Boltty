import Foundation

/// The folder a chat works in, as a row shows it.
enum ChatFolder {
  static func label(for path: String, home: String = NSHomeDirectory()) -> String {
    let standard = (path as NSString).standardizingPath
    if standard == (home as NSString).standardizingPath { return String(localized: "Home") }
    let name = (standard as NSString).lastPathComponent
    return name.isEmpty ? standard : name
  }
}
