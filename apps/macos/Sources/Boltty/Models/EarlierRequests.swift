import Foundation

enum EarlierRequests {
  struct Request: Equatable {
    let text: String
    let at: Date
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
}
