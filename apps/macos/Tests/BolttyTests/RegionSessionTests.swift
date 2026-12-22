import XCTest
@testable import Boltty

@MainActor
final class RegionSessionTests: XCTestCase {
  private let region = CGRect(x: 10, y: 20, width: 300, height: 200)

  private final class Asker: RegionAsking {
    var chat: UUID? = UUID()
    var dropped = 0
    var expanded = 0
    var answeringAgent: AgentId? { nil }
    func regionReady(agent: AgentId?) {}
    func regionDropped() { dropped += 1 }
    func regionExpanded() { expanded += 1 }
    func ask(
      _ words: String, about selection: ScreenSelection, on displayFrame: CGRect, agent: AgentId?, byVoice: Bool
    ) -> Bool { true }
    var askedConversationID: UUID? { chat }
    var onAskedConversationChange: ((UUID?) -> Void)?
    var onNotice: ((_ message: String, _ isFailure: Bool) -> Void)?
    var onGuiding: ((Bool) -> Void)?
  }

  private func openSession() throws -> (RegionSession, Asker, UUID) {
    let session = RegionSession()
    let asker = Asker()
    session.asker = asker
    session.hasChat = { _ in true }
    session.begin(over: PromptDraft("half a thought"), inChat: false)
    let id = try XCTUnwrap(session.answeringChat(for: nil))
    session.open(id, beside: region)
    return (session, asker, id)
  }

  func testARegionEndsOnceHoweverOftenItIsEnded() throws {
    let (session, asker, _) = try openSession()
    session.end()
    session.end()
    XCTAssertNil(session.chat)
    XCTAssertEqual(asker.dropped, 1)
  }

  func testAnExpandedChatIsNotLetGoWhenThePanelHides() throws {
    let (session, asker, _) = try openSession()
    session.end(.expanded)
    session.end()
    XCTAssertEqual(asker.expanded, 1)
    XCTAssertEqual(asker.dropped, 0)
  }

  func testARegionDrawnOverAChatIsNoneOfAskBolttys() {
    let session = RegionSession()
    let asker = Asker()
    session.asker = asker
    session.begin(over: PromptDraft(), inChat: true)
    session.end()
    XCTAssertEqual(asker.dropped, 0)
  }

  func testAHandOverMovesTheChatBesideTheRegion() throws {
    let (session, asker, first) = try openSession()
    var answeredIn: [UUID] = []
    session.onEvent = { if case .answeredIn(let id) = $0 { answeredIn.append(id) } }
    let next = UUID()
    asker.onAskedConversationChange?(first)
    asker.onAskedConversationChange?(next)
    XCTAssertEqual(answeredIn, [next])
    XCTAssertEqual(session.chat, RegionChat(region: region, sessionID: next))
  }

  func testOneChangeIsToldOnceAndStepsKeepTheRegion() throws {
    let (session, asker, id) = try openSession()
    var told: [RegionChat?] = []
    session.onEvent = { if case .changed(let chat) = $0 { told.append(chat) } }
    asker.onGuiding?(true)
    asker.onGuiding?(true)
    session.resize(to: region.offsetBy(dx: 5, dy: 0))
    XCTAssertEqual(told, [
      RegionChat(region: region, sessionID: id, isGuiding: true),
      RegionChat(region: region.offsetBy(dx: 5, dy: 0), sessionID: id, isGuiding: true),
    ])
  }

  func testAChatThatIsGoneAnswersNothing() {
    let session = RegionSession()
    let asker = Asker()
    session.asker = asker
    XCTAssertNil(session.answeringChat(for: nil))
  }
}
