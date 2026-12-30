import Foundation

struct AgentAccount: Identifiable, Equatable, Sendable {
  struct ID: RawRepresentable, Hashable, Sendable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
  }

  enum State: Equatable, Sendable {
    case ready
    case notInstalled(AgentInstaller.Recipe)
    case signedOut(command: String)
    case unavailable(String)
  }

  let id: ID
  var name: String
  var serves: String? = nil
  var state: State
  var usage: AgentUsage?
  var isChosen: Bool

  var detail: String? {
    switch state {
    case .ready: usage?.plan ?? usage?.pressing?.title
    case .notInstalled: serves
    case .signedOut: String(localized: "Signed out")
    case .unavailable(let why): why
    }
  }
}
