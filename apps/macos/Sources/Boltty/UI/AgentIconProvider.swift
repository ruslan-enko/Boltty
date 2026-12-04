import AppKit

@MainActor
enum AgentIconProvider {
  private static var cache: [AgentId: NSImage] = [:]

  static func image(for agent: AgentId, bundle: Bundle = .main) -> NSImage {
    if let cached = cache[agent] { return cached }
    let image = makeImage(for: agent, bundle: bundle)
    cache[agent] = image
    return image
  }


  private static func makeImage(for agent: AgentId, bundle: Bundle) -> NSImage {
    if let url = bundle.url(
      forResource: agent.iconAssetName,
      withExtension: "svg",
      subdirectory: "AgentIcons"
    ), let image = NSImage(contentsOf: url) {
      image.isTemplate = true
      image.accessibilityDescription = agent.displayName
      return image
    }
    return agent.fallbackIcon.image(size: 18, description: agent.displayName)
      ?? NSImage(size: NSSize(width: 18, height: 18))
  }
}
