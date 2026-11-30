import Foundation

enum EarlierRequests {
  struct Request: Equatable {
    let text: String
    let at: Date
  }

  struct Chat {
    let updatedAt: Date
    let requests: () -> [Request]
  }

  static func requests(in messages: [ConversationMessage]) -> [Request] {
    messages.compactMap { message in
      guard message.role == .user else { return nil }
      let text = message.copyableText
      return text.isEmpty ? nil : Request(text: text, at: message.createdAt)
    }
  }

  static func newestFirst(_ requests: [Request]) -> [String] {
    var seen = Set<String>()
    return requests.reversed().map(\.text).filter { seen.insert($0).inserted }
  }

  /// `chats` newest first. A chat holds nothing newer than its last update, so
  /// it is read only once the walk gets that far back.
  static func newestFirst(across chats: [Chat], limit: Int) -> [String] {
    guard limit > 0 else { return [] }
    var texts: [String] = []
    var seen = Set<String>()
    var waiting: [Request] = []
    for (index, chat) in chats.enumerated() {
      waiting = (waiting + chat.requests()).sorted { $0.at > $1.at }
      let older = chats.indices.contains(index + 1) ? chats[index + 1].updatedAt : .distantPast
      let due = waiting.prefix { $0.at >= older }.count
      for request in waiting.prefix(due) where seen.insert(request.text).inserted {
        texts.append(request.text)
        if texts.count == limit { return texts }
      }
      waiting.removeFirst(due)
    }
    return texts
  }
}
