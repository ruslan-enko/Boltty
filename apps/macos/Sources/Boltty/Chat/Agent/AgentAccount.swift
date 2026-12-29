import Foundation

struct AgentAccount: Identifiable, Equatable, Sendable {
  enum State: Equatable, Sendable {
    case ready
    case notInstalled
    case signedOut(command: String)
    case unavailable
  }

  let id: String
  var name: String
  var serves: String? = nil
  var state: State
  var usage: AgentUsage?
  var isChosen: Bool

  var detail: String? {
    switch state {
    case .ready: usage?.plan
    case .notInstalled: serves
    case .signedOut: String(localized: "Signed out")
    case .unavailable: nil
    }
  }
}
