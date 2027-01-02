import AppKit

enum ModelMaker: String, CaseIterable {
  case openai, claude, gemini, grok, deepseek, meta, nvidia, xiaomi, hunyuan, qwen, mistral, zai, moonshot, minimax,
    cursor, opencode

  init?(_ model: ModelSelection) {
    let parts = model.modelID.split(separator: "/").map(String.init)
    for words in parts.reversed().map(Self.words(in:)) + [Self.words(in: model.displayName)] {
      if let maker = words.lazy.compactMap({ Self.byWord[$0] }).first {
        self = maker
        return
      }
    }
    guard let maker = Self.words(in: model.providerID).lazy.compactMap({ Self.byWord[$0] }).first else { return nil }
    self = maker
  }

  func image(size: CGFloat) -> NSImage? {
    guard
      let url = Bundle.main.url(forResource: rawValue, withExtension: "svg", subdirectory: "ModelIcons"),
      let image = NSImage(contentsOf: url)
    else {
      assertionFailure("No mark \(rawValue) in Resources/ModelIcons")
      return nil
    }
    image.size = NSSize(width: size, height: size)
    image.isTemplate = true
    return image
  }

  static func image(of model: ModelSelection, size: CGFloat) -> NSImage? {
    ModelMaker(model)?.image(size: size) ?? BolttyIcon.brain.image(size: size)
  }

  private static func words(in name: String) -> [String] {
    name.lowercased().split { !$0.isLetter && !$0.isNumber }.map { token in
      let word = token.prefix { $0.isLetter }
      return String(word.isEmpty ? token : word)
    }
  }

  private static let byWord: [String: ModelMaker] = {
    let words: [ModelMaker: [String]] = [
      .openai: ["openai", "codex", "gpt", "chatgpt", "o"],
      .claude: ["claude", "anthropic", "opus", "sonnet", "haiku", "fable"],
      .gemini: ["gemini", "gemma", "google"],
      .grok: ["grok", "xai"],
      .deepseek: ["deepseek"],
      .meta: ["meta", "llama", "muse"],
      .nvidia: ["nvidia", "nemotron"],
      .xiaomi: ["xiaomi", "mimo"],
      .hunyuan: ["tencent", "hunyuan", "hy"],
      .qwen: ["qwen", "qwq"],
      .mistral: ["mistral", "mistralai", "mixtral", "ministral", "magistral", "codestral", "devstral"],
      .zai: ["zai", "zhipuai", "glm"],
      .moonshot: ["moonshotai", "moonshot", "kimi"],
      .minimax: ["minimax"],
      .cursor: ["cursor", "composer"],
      .opencode: ["opencode"],
    ]
    return Dictionary(uniqueKeysWithValues: words.flatMap { maker, words in words.map { ($0, maker) } })
  }()
}
