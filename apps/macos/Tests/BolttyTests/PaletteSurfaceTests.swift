import XCTest
@testable import Boltty

final class PaletteSurfaceTests: XCTestCase {
  func testEscapeEndsDictationBeforeLeavingTheChat() {
    let surface = PaletteSurface(hasChat: true, isListening: true)
    XCTAssertTrue(surface.dictatesInChat, "the microphone in a chat dictates into it")
    XCTAssertFalse(surface.showsCompactListening, "an open chat never becomes the orb")
    XCTAssertEqual(surface.escape, .endDictation)
  }

  func testEscapeWalksBackOneStepAtATime() {
    XCTAssertEqual(PaletteSurface(hasRegion: true).escape, .letGoOfRegion)
    XCTAssertEqual(PaletteSurface(isRecalling: true).escape, .letRecallGo)
    XCTAssertEqual(PaletteSurface(hasChat: true, listIsOpen: true).escape, .leaveChat)
    XCTAssertEqual(PaletteSurface(listIsOpen: true).escape, .closeList)
    XCTAssertEqual(PaletteSurface().escape, .hide)
  }

  func testListeningOnTheFirstScreenIsTheOrb() {
    let surface = PaletteSurface(isListening: true)
    XCTAssertEqual(surface.shape, .listening)
    XCTAssertFalse(surface.composerIsUp)
    XCTAssertFalse(surface.acceptsScreenSelection)
  }

  func testARegionIsDrawnOnlyFromTheFirstScreen() {
    XCTAssertTrue(PaletteSurface(takesRegions: true).acceptsScreenSelection)
    XCTAssertFalse(PaletteSurface(listIsOpen: true, takesRegions: true).acceptsScreenSelection)
    XCTAssertFalse(PaletteSurface(fieldIsPrompt: false, takesRegions: true).acceptsScreenSelection)
    XCTAssertFalse(PaletteSurface(showsNoAgents: true, takesRegions: true).acceptsScreenSelection)
  }

  func testAChatOpenedFromTheListIsTheChat() {
    let surface = PaletteSurface(hasChat: true, listIsOpen: true)
    XCTAssertEqual(surface.shape, .chat)
    XCTAssertFalse(surface.isHistoryOpen)
    XCTAssertTrue(surface.isOpenChat)
  }

  func testARegionAskedByVoiceIsTheOrb() {
    let surface = PaletteSurface(asksByVoice: true, hasRegion: true)
    XCTAssertEqual(surface.shape, .listening)
    XCTAssertTrue(surface.asksAboutRegion)
  }

  func testTheChatBesideARegionIsItsOwnShapeAndEscapeClosesIt() {
    let surface = PaletteSurface(hasChat: true, hasRegionChat: true)
    XCTAssertEqual(surface.shape, .regionChat)
    XCTAssertEqual(surface.escape, .closeRegionChat)
    XCTAssertEqual(PaletteSurface(hasChat: true, isListening: true, hasRegionChat: true).escape, .endDictation)
  }

  func testStepsFreeTheWholeScreenAndLiftTheDim() {
    let region = CGRect(x: 10, y: 10, width: 100, height: 100)
    let screens = CGRect(x: 0, y: 0, width: 2000, height: 1000)
    var chat = RegionChat(region: region, sessionID: UUID())
    XCTAssertEqual(chat.screenZone(allScreens: screens), region)
    XCTAssertTrue(chat.dimsScreen)
    chat.isGuiding = true
    XCTAssertEqual(chat.screenZone(allScreens: screens), screens)
    XCTAssertFalse(chat.dimsScreen)
  }
}
