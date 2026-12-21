import AppKit
import XCTest
@testable import Boltty

@MainActor
final class MotionPreferencesTests: XCTestCase {

  func testRefreshingReduceMotionReturnsTheSystemAnswerAndCachesIt() {
    let system = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    XCTAssertEqual(MotionPreferences.refreshReduceMotion(), system)
    XCTAssertEqual(MotionPreferences.reduceMotion, system, "the cache agrees after a refresh")
  }

  func testAMascotOnScreenCorrectsItselfWhenReduceMotionChanges() {
    let mascot = MascotNSView(conversationID: UUID())
    mascot.frame = CGRect(x: 0, y: 0, width: 32, height: 32)
    hostOffscreen(mascot)

    let system = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    mascot.reduceMotion = !system

    NSWorkspace.shared.notificationCenter.post(
      name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
      object: nil
    )

    XCTAssertEqual(
      mascot.reduceMotion, system,
      "the face reads the setting itself instead of waiting to be told"
    )
  }

  private func hostOffscreen(_ view: NSView) {
    let window = NSWindow(
      contentRect: view.frame,
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = view
    window.setFrame(
      NSRect(x: -20_000, y: -20_000, width: view.frame.width, height: view.frame.height),
      display: false
    )
    window.orderFrontRegardless()
    addTeardownBlock { MainActor.assumeIsolated { window.close() } }
  }
}

private extension NSColor {
  var whiteComponentOrRed: CGFloat { redComponent }
}

@MainActor
final class PressFeedbackTests: XCTestCase {

  func testAnOptionRowAnswersThePointer() {
    let row = BolttyAIOptionRow(
      option: .init(label: "Keep it", detail: nil), multiple: false
    )
    row.frame = NSRect(x: 0, y: 0, width: 400, height: 40)
    let resting = row.fillAlphaForTesting
    row.isHoveredForTesting = true
    let hovered = row.fillAlphaForTesting
    row.isFocused = true
    let lit = row.fillAlphaForTesting

    XCTAssertNotEqual(hovered, resting)
    XCTAssertNotEqual(lit, resting)
    XCTAssertNotEqual(lit, hovered)
  }

  func testAControlInAFadedSurfaceIgnoresThePointer() throws {
    let surface = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    let button = PaletteIconButton()
    button.frame = NSRect(x: 10, y: 10, width: 30, height: 30)
    surface.addSubview(button)
    let window = NSWindow(
      contentRect: surface.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = surface
    window.setFrame(
      NSRect(x: -20_000, y: -20_000, width: 100, height: 100), display: false)
    window.orderFrontRegardless()
    addTeardownBlock { MainActor.assumeIsolated { window.close() } }
    surface.alphaValue = 0
    let event = try XCTUnwrap(NSEvent.enterExitEvent(
      with: .mouseEntered, location: NSPoint(x: 25, y: 25), modifierFlags: [], timestamp: 0,
      windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))

    button.mouseEntered(with: event)
    XCTAssertFalse(button.isHoveredForTesting)

    surface.alphaValue = 1
    button.mouseEntered(with: event)
    XCTAssertTrue(button.isHoveredForTesting)
  }

  func testPressingAnOptionRowLightsItWithoutShrinkingItsWords() {
    let row = BolttyAIOptionRow(
      option: .init(label: "Keep it", detail: "and the sentence under it"), multiple: false
    )
    row.frame = NSRect(x: 0, y: 0, width: 400, height: 60)
    let resting = row.fillAlphaForTesting
    row.isPressedForTesting = true

    XCTAssertNotEqual(row.fillAlphaForTesting, resting)
    XCTAssertEqual(row.textScaleForTesting, 1)
    XCTAssertTrue(row.markUsesSystemControlForTesting)
  }

  func testAPressOnAnOptionsWordsReachesTheRow() {
    let row = BolttyAIOptionRow(
      option: .init(label: "Файл з правами 600", detail: "Окремий файл поза репозиторієм"),
      multiple: false
    )
    let host = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 200))
    host.addSubview(row)
    NSLayoutConstraint.activate([
      row.leadingAnchor.constraint(equalTo: host.leadingAnchor),
      row.trailingAnchor.constraint(equalTo: host.trailingAnchor),
      row.topAnchor.constraint(equalTo: host.topAnchor),
    ])
    host.layoutSubtreeIfNeeded()
    let words = NSPoint(x: row.frame.minX + 80, y: row.frame.midY)
    let mark = NSPoint(x: row.frame.minX + 24, y: row.frame.midY)

    XCTAssertTrue(host.hitTest(words) === row, "the words are the row's, not a field's")
    XCTAssertTrue(host.hitTest(mark) === row)
    XCTAssertFalse(row.wordsAreSelectableForTesting)
  }
}
