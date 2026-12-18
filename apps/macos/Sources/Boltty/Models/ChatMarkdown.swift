import Foundation

enum ChatMarkdown {
  static func text(title: String, agent: String, messages: [ConversationMessage]) -> String {
    var blocks = ["# " + title]
    for message in messages {
      let words = message.copyableText.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !words.isEmpty else { continue }
      let speaker = message.role == .user ? String(localized: "chat.markdown.you", defaultValue: "You") : agent
      blocks.append("**\(speaker)**\n\n\(words)")
    }
    return blocks.joined(separator: "\n\n") + "\n"
  }
}
