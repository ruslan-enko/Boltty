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
    XCTAssertEqual(PaletteSurface(use: .recalling).escape, .letRecallGo)
    XCTAssertEqual(PaletteSurface(hasChat: true, listIsOpen: true).escape, .leaveChat)
    XCTAssertEqual(PaletteSurface(listIsOpen: true).escape, .closeList)
    XCTAssertEqual(PaletteSurface().escape, .hide)
  }

  func testListeningOnTheFirstScreenIsTheOrb() {
    let surface = PaletteSurface(isListening: true)
    XCTAssertEqual(surface.shape, .listening)
    XCTAssertFalse(surface.composerIsUp)
    XCTAssertFalse(surface.acceptsScreenSelection)
    XCTAssertEqual(surface.escape, .endDictation, "Escape lets the take go and leaves the panel up")
    XCTAssertEqual(PaletteSurface(isListening: true, hasRegion: true).escape, .letGoOfRegion)
  }

  func testARegionIsDrawnOnlyFromTheFirstScreen() {
    XCTAssertTrue(PaletteSurface(takesRegions: true).acceptsScreenSelection)
    XCTAssertFalse(PaletteSurface(listIsOpen: true, takesRegions: true).acceptsScreenSelection)
    XCTAssertFalse(PaletteSurface(listIsOpen: true, use: .searchingChats, takesRegions: true).acceptsScreenSelection)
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

  func testASuggestionListTakesPlainKeysFirst() {
    let context = PaletteKeyContext(suggestionListIsOpen: true)
    XCTAssertEqual(PaletteSurface.steps(for: .down, in: context), [.suggestionList, .openList])
    var chorded = context
    chorded.plainModifiers = false
    XCTAssertEqual(PaletteSurface.steps(for: .down, in: chorded), [.openList])
  }

  func testFindingWalksMatchesWithReturnAndArrows() {
    let context = PaletteKeyContext(surface: PaletteSurface(hasChat: true, use: .finding))
    XCTAssertEqual(PaletteSurface.steps(for: .returnKey(shift: false, option: false), in: context), [.stepFind(1)])
    XCTAssertEqual(PaletteSurface.steps(for: .returnKey(shift: true, option: false), in: context), [.stepFind(-1)])
    XCTAssertEqual(PaletteSurface.steps(for: .up, in: context), [.stepFind(-1)])
    XCTAssertEqual(PaletteSurface.steps(for: .escape, in: context), [.escape(.endFind)])
  }

  func testUpInAnEmptyChatBringsBackWhatWasAsked() {
    let chat = PaletteKeyContext(surface: PaletteSurface(hasChat: true))
    XCTAssertEqual(PaletteSurface.steps(for: .up, in: chat), [.beginRecall])
    var answering = chat
    answering.cardTakesOptions = true
    answering.cardFocusedOption = 2
    XCTAssertEqual(PaletteSurface.steps(for: .up, in: answering), [.optionFocus(-1), .swallow])
  }

  func testArrowsOnTheFirstScreenOpenAndWalkTheList() {
    XCTAssertEqual(PaletteSurface.steps(for: .down, in: PaletteKeyContext()), [.openList])
    let list = PaletteKeyContext(surface: PaletteSurface(listIsOpen: true, use: .pickingChat))
    XCTAssertEqual(PaletteSurface.steps(for: .down, in: list), [.moveRow(1)])
    XCTAssertEqual(PaletteSurface.steps(for: .up, in: list), [.closeList])
    XCTAssertEqual(PaletteSurface.steps(for: .left, in: list), [.historyTab(-1)])
    XCTAssertEqual(PaletteSurface.steps(for: .tab, in: list), [.stepPlace(1)])
    XCTAssertEqual(PaletteSurface.steps(for: .deleteToStart, in: list), [.deleteChat])
    var searching = list
    searching.searchIsEmpty = false
    XCTAssertEqual(PaletteSurface.steps(for: .deleteToStart, in: searching), [.pass])
  }

  func testTabWalksTheAgentsAndShiftTabTheComposer() {
    var first = PaletteKeyContext()
    XCTAssertEqual(PaletteSurface.steps(for: .tab, in: first), [.cycleAgent])
    XCTAssertEqual(PaletteSurface.steps(for: .backtab, in: first), [.stepPlace(1)])
    first.place = .foot
    XCTAssertEqual(PaletteSurface.steps(for: .tab, in: first), [.cycleAgent])
    XCTAssertEqual(PaletteSurface.steps(for: .backtab, in: first), [.stepPlace(1)])
    let chat = PaletteKeyContext(surface: PaletteSurface(hasChat: true))
    XCTAssertEqual(PaletteSurface.steps(for: .backtab, in: chat), [.cyclePermissionMode])
    var region = chat
    region.showsRegionChat = true
    XCTAssertEqual(PaletteSurface.steps(for: .tab, in: region), [.regionChatAgent])
    XCTAssertEqual(PaletteSurface.steps(for: .backtab, in: region), [.stepPlace(1)])
    region.place = .transcript
    XCTAssertEqual(PaletteSurface.steps(for: .tab, in: region), [.focusText, .regionChatAgent])
  }

  func testWithOneAgentTabWalksTheComposerAndShiftTabWalksItBack() {
    var context = PaletteKeyContext(hasAgentChoice: false)
    XCTAssertEqual(PaletteSurface.steps(for: .tab, in: context), [.stepPlace(1)])
    XCTAssertEqual(PaletteSurface.steps(for: .backtab, in: context), [.stepPlace(-1)])
    context.place = .foot
    XCTAssertEqual(PaletteSurface.steps(for: .tab, in: context), [.stepPlace(1)])
    XCTAssertEqual(PaletteSurface.steps(for: .backtab, in: context), [.stepPlace(-1)])
  }

  func testShiftTabLeavesAnOpenSuggestionListAlone() {
    let context = PaletteKeyContext(plainModifiers: false, suggestionListIsOpen: true)
    XCTAssertEqual(PaletteSurface.steps(for: .backtab, in: context), [.swallow])
  }

  func testTabInAChatWalksItAndTheArrowsWalkTheTranscript() {
    let chat = PaletteKeyContext(surface: PaletteSurface(hasChat: true))
    XCTAssertEqual(PaletteSurface.steps(for: .tab, in: chat), [.stepPlace(1)])
    var walking = chat
    walking.place = .transcript
    XCTAssertEqual(PaletteSurface.steps(for: .down, in: walking), [.walk(.down)])
    XCTAssertEqual(PaletteSurface.steps(for: .left, in: walking), [.walk(.left)])
    XCTAssertEqual(PaletteSurface.steps(for: .escape, in: walking), [.focusWords])
    XCTAssertEqual(PaletteSurface.steps(for: .backtab, in: walking), [.stepPlace(-1)])
    walking.fieldIsWhollyEmpty = false
    XCTAssertEqual(PaletteSurface.steps(for: .returnKey(shift: false, option: false), in: walking), [.pressPlace])
  }

  func testReturnSendsWhatIsTypedWhileTheFootIsChosen() {
    var context = PaletteKeyContext(surface: PaletteSurface(hasChat: true), place: .foot)
    XCTAssertEqual(PaletteSurface.steps(for: .returnKey(shift: false, option: false), in: context), [.pressPlace])
    context.fieldIsWhollyEmpty = false
    XCTAssertEqual(PaletteSurface.steps(for: .returnKey(shift: false, option: false), in: context), [.focusText, .submit])
  }

  func testBackspaceOnAChosenCardTakesThatCard() {
    let context = PaletteKeyContext(place: .card)
    XCTAssertEqual(PaletteSurface.steps(for: .deleteBackward, in: context), [.removePlace])
  }

  func testReturnPressesAFailureCardOnlyWithNothingTyped() {
    var context = PaletteKeyContext(surface: PaletteSurface(hasChat: true), cardAnswersReturn: true)
    XCTAssertEqual(PaletteSurface.steps(for: .returnKey(shift: false, option: false), in: context), [.pressCard])
    context.fieldIsWhollyEmpty = false
    XCTAssertEqual(PaletteSurface.steps(for: .returnKey(shift: false, option: false), in: context), [.submit])
  }

  func testThePageKeysScrollTheChatAndTheEndsNeedAnEmptyField() {
    var chat = PaletteKeyContext(surface: PaletteSurface(hasChat: true))
    XCTAssertEqual(PaletteSurface.steps(for: .pageUp, in: chat), [.scrollChat(-1)])
    XCTAssertEqual(PaletteSurface.steps(for: .home, in: chat), [.scrollChatToEnd(last: false)])
    chat.fieldIsWhollyEmpty = false
    XCTAssertEqual(PaletteSurface.steps(for: .pageDown, in: chat), [.scrollChat(1)])
    XCTAssertEqual(PaletteSurface.steps(for: .home, in: chat), [.pass])
  }

  func testWhileARegionIsDrawnOnlyTheAgentAnswersAKey() {
    var context = PaletteKeyContext(selectsRegion: true, holdsRegionFrame: true)
    XCTAssertEqual(PaletteSurface.steps(for: .down, in: context), [.swallow])
    XCTAssertEqual(PaletteSurface.steps(for: .backtab, in: context), [.swallow])
    XCTAssertEqual(PaletteSurface.steps(for: .tab, in: context), [.cycleAgent])
    context.hasAgentChoice = false
    XCTAssertEqual(PaletteSurface.steps(for: .tab, in: context), [.swallow])
  }

  func testShiftOrOptionReturnIsANewLine() {
    XCTAssertEqual(PaletteSurface.steps(for: .returnKey(shift: true, option: false), in: PaletteKeyContext()), [.insertNewline])
    let listening = PaletteKeyContext(surface: PaletteSurface(isListening: true))
    XCTAssertEqual(PaletteSurface.steps(for: .returnKey(shift: false, option: false), in: listening), [.confirmVoice])
  }
}
