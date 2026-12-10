import Foundation

enum ChatMention {
  static let limit = 3
  static let shortestQuery = 2

  static func matching(_ query: String, in chats: [BolttyAISessionItem], leaving open: UUID?) -> [BolttyAISessionItem] {
    let words = query.trimmingCharacters(in: .whitespaces)
    guard words.count >= shortestQuery else { return [] }
    return chats
      .filter { $0.id != open && ChatFind.mentions(words, in: $0.title) }
      .sorted { $0.updatedAt > $1.updatedAt }
      .prefix(limit)
      .map { $0 }
  }
}
