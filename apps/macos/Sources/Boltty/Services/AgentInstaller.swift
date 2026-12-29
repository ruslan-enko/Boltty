import Foundation

@MainActor
final class AgentInstaller: ObservableObject {
  enum State: Equatable {
    case installing
    case failed(String)
  }

  struct Recipe: Equatable {
    let script: URL
    let shell: String
    var environment: [String: String] = [:]

    var command: String {
      "curl -fsSL \(script.absoluteString) | \((shell as NSString).lastPathComponent)"
    }
  }

  typealias Fetch = @Sendable (URL) async throws -> String
  typealias Run = @Sendable (Recipe, String) async -> OneShotCommand.Result?
  typealias Locate = @Sendable (String) async -> Bool

  @Published private(set) var states: [AgentId: State] = [:]
  @Published private(set) var grokXAI: State?

  private let fetch: Fetch
  private let run: Run
  private let locate: Locate

  nonisolated static let deadline: TimeInterval = 600

  init(
    fetch: @escaping Fetch = AgentInstaller.download,
    run: @escaping Run = AgentInstaller.execute,
    locate: @escaping Locate = AgentInstaller.isHere
  ) {
    self.fetch = fetch
    self.run = run
    self.locate = locate
  }

  nonisolated static func recipe(for agent: AgentId) -> Recipe? {
    switch agent {
    case .claude: Recipe(script: URL(string: "https://claude.ai/install.sh")!, shell: "/bin/bash")
    case .codex: Recipe(script: URL(string: "https://chatgpt.com/codex/install.sh")!, shell: "/bin/sh")
    case .grok: Recipe(script: URL(string: "https://x.ai/cli/install.sh")!, shell: "/bin/bash")
    case .antigravity: Recipe(script: URL(string: "https://antigravity.google/cli/install.sh")!, shell: "/bin/bash")
    case .opencode: Recipe(script: URL(string: "https://opencode.ai/v2/install")!, shell: "/bin/bash")
    default: nil
    }
  }

  func isInstalling(_ agent: AgentId) -> Bool { states[agent] == .installing }

  /// `then` finds the agent before the installing state goes, so its button does
  /// not come back for a moment.
  func install(_ agent: AgentId, then: @MainActor () async -> Void) async {
    guard !isInstalling(agent), let recipe = Self.recipe(for: agent) else { return }
    states[agent] = .installing
    if let failure = await attempt(recipe, name: agent.displayName, isHere: { await locate(agent.program) }) {
      states[agent] = .failed(failure)
      return
    }
    await then()
    states[agent] = nil
  }

  private func attempt(_ recipe: Recipe, name: String, isHere: () async -> Bool) async -> String? {
    let script: String
    do {
      script = try await fetch(recipe.script)
    } catch {
      return error.localizedDescription
    }
    guard let result = await run(recipe, script) else {
      return String(localized: "The installer took too long.")
    }
    guard result.exitCode == 0 else {
      return Self.lastLine(of: result.output)
        ?? String(localized: "The installer failed.")
    }
    guard await isHere() else {
      return String(localized: "The installer finished, but \(name) wasn't found.")
    }
    return nil
  }

  /// A home of its own, and a PATH the script finds no folder to link `grok` into.
  nonisolated static var grokXAIRecipe: Recipe? {
    guard var recipe = recipe(for: .grok) else { return nil }
    recipe.environment = ["HOME": GrokXAI.root.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
    return recipe
  }

  func installGrokXAI(
    isHere: @Sendable () -> Bool = { GrokXAI.executable() != nil }, then: @MainActor () async -> Void
  ) async {
    guard grokXAI != .installing, let recipe = Self.grokXAIRecipe else { return }
    grokXAI = .installing
    if let failure = await attempt(recipe, name: "Grok", isHere: { isHere() }) {
      grokXAI = .failed(failure)
      return
    }
    await then()
    grokXAI = nil
  }

  nonisolated static func lastLine(of output: String) -> String? {
    output
      .replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
      .components(separatedBy: CharacterSet(charactersIn: "\r\n"))
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .last { !$0.isEmpty }
      .map { String($0.prefix(200)) }
  }

  nonisolated static func download(_ url: URL) async throws -> String {
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
    request.setValue("curl/8.7.1", forHTTPHeaderField: "User-Agent")
    let (data, response) = try await URLSession.shared.data(for: request)
    let script = String(decoding: data, as: UTF8.self)
    guard (response as? HTTPURLResponse)?.statusCode == 200,
          response.url?.scheme == "https", script.hasPrefix("#!")
    else { throw URLError(.badServerResponse) }
    return script
  }

  nonisolated static func execute(_ recipe: Recipe, script: String) async -> OneShotCommand.Result? {
    if let home = recipe.environment["HOME"] {
      try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
    }
    return await OneShotCommand.run(
      recipe.shell, ["-s"], deadline: deadline, includeStandardError: true,
      searchPath: false, input: script,
      directory: FileManager.default.homeDirectoryForCurrentUser,
      environment: recipe.environment
    )
  }

  nonisolated static func isHere(_ program: String) async -> Bool {
    await JSONLineProcess.locate(program) != nil
  }
}
