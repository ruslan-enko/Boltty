import Foundation

enum EarlierRequests {
  static func newestFirst(in messages: [ConversationMessage]) -> [String] {
    var seen = Set<String>()
    return messages.reversed().compactMap { message in
      guard message.role == .user else { return nil }
      let text = message.copyableText
      return text.isEmpty || !seen.insert(text).inserted ? nil : text
    }
  }
}
