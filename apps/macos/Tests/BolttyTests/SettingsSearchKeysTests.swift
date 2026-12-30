@testable import Boltty
import Carbon.HIToolbox
import SwiftUI
import XCTest

@MainActor
final class SettingsSearchKeysTests: XCTestCase {
  func testTheSearchIsWorkedFromTheKeyboard() async throws {
    let defaults = isolatedDefaults("boltty.tests.settings-search-keys")
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("boltty-search-\(UUID().uuidString)")
    let navigation = SettingsNavigation(defaults: defaults, landingTime: .seconds(30))
    let model = BolttyAISettingsModel(
      appModel: AppModel(settings: AppSettings(), defaults: defaults),
      engine: ConversationEngine(
        store: ConversationStore(persistence: ConversationPersistence(root: root)),
        registry: AgentRegistry(clients: [FakeAgentClient()])))
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 760, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentViewController = NSHostingController(
      rootView: BolttyAISettingsView(model: model, navigation: navigation))
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }

    func press(_ key: Int, _ characters: String, _ modifiers: NSEvent.ModifierFlags = []) throws {
      let event = try XCTUnwrap(NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber,
        context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
        keyCode: UInt16(key)))
      if modifiers.contains(.command), window.performKeyEquivalent(with: event) { return }
      window.sendEvent(event)
    }

    try await settle {
      if !(window.firstResponder is NSTextView) { try? press(kVK_ANSI_F, "f", .command) }
      return window.firstResponder is NSTextView
    }
    let field = try XCTUnwrap(window.firstResponder as? NSTextView)
    field.insertText("trash", replacementRange: field.selectedRange())
    try await settle { navigation.search == "trash" }
    XCTAssertEqual(navigation.current, .general)

    try press(kVK_DownArrow, "\u{F701}", [.numericPad, .function])
    try press(kVK_Return, "\r")
    try await settle { navigation.landing != nil }
    XCTAssertEqual(navigation.current, .privacy)
    XCTAssertEqual(navigation.landing?.spot, SettingsSpot.keepChats.rawValue)

    try await settle { window.firstResponder is NSTextView }
    try press(kVK_Escape, "\u{1B}")
    try await settle { navigation.search.isEmpty }
    XCTAssertEqual(navigation.current, .privacy)
  }

  private func settle(_ done: () -> Bool, line: UInt = #line) async throws {
    for _ in 0..<100 where !done() { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertTrue(done(), line: line)
  }
}
