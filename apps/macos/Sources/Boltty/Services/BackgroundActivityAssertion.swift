import Foundation

@MainActor
final class BackgroundActivityAssertion {
  typealias Begin = (ProcessInfo.ActivityOptions, String) -> any NSObjectProtocol
  typealias End = (any NSObjectProtocol) -> Void

  static let reason = "Boltty's agents keep working in the background"
  static let options: ProcessInfo.ActivityOptions = .userInitiatedAllowingIdleSystemSleep

  private let begin: Begin
  private let end: End
  private let options: ProcessInfo.ActivityOptions
  private let reason: String
  private var token: (any NSObjectProtocol)?

  var isHeld: Bool { token != nil }

  init(
    options: ProcessInfo.ActivityOptions = BackgroundActivityAssertion.options,
    reason: String = BackgroundActivityAssertion.reason,
    begin: @escaping Begin = { options, reason in
      ProcessInfo.processInfo.beginActivity(options: options, reason: reason)
    },
    end: @escaping End = { token in
      ProcessInfo.processInfo.endActivity(token)
    }
  ) {
    self.options = options
    self.reason = reason
    self.begin = begin
    self.end = end
  }

  func setNeeded(_ needed: Bool) {
    if needed {
      guard token == nil else { return }
      token = begin(options, reason)
    } else {
      guard let held = token else { return }
      end(held)
      token = nil
    }
  }
}
