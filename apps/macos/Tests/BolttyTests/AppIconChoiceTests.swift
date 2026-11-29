import XCTest
@testable import Boltty

final class AppIconChoiceTests: XCTestCase {
  func testEveryChoiceSurvivesBeingStored() {
    let choices = [AppIconChoice.standard] + AgentHistory.tabOrder.map(AppIconChoice.agent)
    for choice in choices {
      XCTAssertEqual(AppIconChoice(stored: choice.stored), choice)
    }
  }

  func testAnythingElseIsStandard() {
    for stored in [nil, "", "standard", "daybreak", "agents", AgentId.pi.rawValue, AgentId.custom.rawValue] {
      XCTAssertEqual(AppIconChoice(stored: stored), .standard, "\(stored ?? "nil")")
    }
  }

  func testStandardShowsThreeLooksAndAnAgentTwo() {
    XCTAssertEqual(AppIconChoice.standard.looks, [.light, .dark, .clear])
    XCTAssertEqual(AppIconChoice.agent(.claude).looks, [.light, .dark])
  }

  func testTheChoiceIsReadFromItsKey() {
    let defaults = isolatedDefaults()
    XCTAssertEqual(AppIconChoice.chosen(defaults: defaults), .standard)
    defaults.set(AgentId.codex.rawValue, forKey: AppIconChoice.storageKey)
    XCTAssertEqual(AppIconChoice.chosen(defaults: defaults), .agent(.codex))
  }
}
