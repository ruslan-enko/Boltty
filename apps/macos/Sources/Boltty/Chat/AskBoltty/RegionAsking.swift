import CoreGraphics
import Foundation

@MainActor
protocol RegionAsking: AnyObject {
  var answeringAgent: AgentId? { get }
  func regionReady(agent: AgentId?)
  func regionDropped()
  func regionExpanded()
  func ask(
    _ words: String, about selection: ScreenSelection, on displayFrame: CGRect, agent: AgentId?, byVoice: Bool
  ) -> Bool
  var askedConversationID: UUID? { get }
  var onAskedConversationChange: ((UUID?) -> Void)? { get set }
  var onNotice: ((_ message: String, _ isFailure: Bool) -> Void)? { get set }
  var onGuiding: ((Bool) -> Void)? { get set }
}
