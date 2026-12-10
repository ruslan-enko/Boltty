import AppKit

enum EditorLink {
  static let schemes: [String: String] = [
    "com.todesktop.230313mzl4w4u92": "cursor",
    "com.microsoft.VSCode": "vscode",
    "com.microsoft.VSCodeInsiders": "vscode-insiders",
    "com.vscodium": "vscodium",
    "com.exafunction.windsurf": "windsurf",
    "dev.zed.Zed": "zed",
    "dev.zed.Zed-Preview": "zed",
  ]
  static let readLimit = 2 * 1024 * 1024

  static func url(scheme: String, path: String, line: Int?) -> URL? {
    var components = URLComponents()
    components.scheme = scheme
    components.host = "file"
    components.path = path + (line.map { ":\($0)" } ?? "")
    return components.url
  }

  static func firstChangedLine(of diff: FileDiff, in text: String) -> Int? {
    let added = diff.lines.split(separator: "\n", omittingEmptySubsequences: false)
      .filter { $0.hasPrefix("+") && !$0.hasPrefix("+++") }
      .map { $0.dropFirst().trimmingCharacters(in: .whitespaces) }
      .first { !$0.isEmpty }
    guard let added else { return nil }
    return text.split(separator: "\n", omittingEmptySubsequences: false)
      .firstIndex { $0.trimmingCharacters(in: .whitespaces) == added }
      .map { $0 + 1 }
  }

  @MainActor
  static func open(_ path: String, at diff: FileDiff?) -> Bool {
    let file = URL(fileURLWithPath: path)
    guard FileManager.default.fileExists(atPath: path) else { return false }
    guard let app = NSWorkspace.shared.urlForApplication(toOpen: file) else {
      return NSWorkspace.shared.open(file)
    }
    if let scheme = Bundle(url: app)?.bundleIdentifier.flatMap({ schemes[$0] }),
       let link = url(scheme: scheme, path: path, line: diff.flatMap { line(of: $0, in: file) }) {
      return NSWorkspace.shared.open(link)
    }
    NSWorkspace.shared.open([file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    return true
  }

  private static func line(of diff: FileDiff, in file: URL) -> Int? {
    let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    guard size <= readLimit, let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
    return firstChangedLine(of: diff, in: text)
  }
}
