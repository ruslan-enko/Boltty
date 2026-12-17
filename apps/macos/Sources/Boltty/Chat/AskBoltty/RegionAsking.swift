import CoreGraphics
import Foundation

@MainActor
protocol RegionAsking: AnyObject {
  var answeringAgent: AgentId? { get }
  func regionReady(agent: AgentId?)
  func regionDropped()
  func ask(
    _ words: String, about selection: ScreenSelection, on displayFrame: CGRect, agent: AgentId?, byVoice: Bool
  ) -> Bool
  func faceLeft(from point: CGPoint?)
  var askedConversationID: UUID? { get }
  var onAskedConversationChange: ((UUID?) -> Void)? { get set }
}
