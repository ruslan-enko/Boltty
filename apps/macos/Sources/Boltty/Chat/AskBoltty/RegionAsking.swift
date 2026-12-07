import CoreGraphics

@MainActor
protocol RegionAsking: AnyObject {
  var answeringAgent: AgentId? { get }
  func regionReady(agent: AgentId?)
  func regionDropped()
  func ask(_ words: String, about selection: ScreenSelection, on displayFrame: CGRect, agent: AgentId?) -> Bool
  func faceLeft(from point: CGPoint?)
}
