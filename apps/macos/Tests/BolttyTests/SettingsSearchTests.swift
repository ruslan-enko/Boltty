@testable import Boltty
import XCTest

@MainActor
final class SettingsSearchTests: XCTestCase {
  private func page(_ page: SettingsPage, agent: AgentId? = nil, _ title: String, also: [String] = []) -> SettingsSearchEntry {
    SettingsSearchEntry(
      id: agent?.rawValue ?? page.rawValue, location: SettingsLocation(page, agent: agent), title: title,
      words: SettingsSearchWords(title, also: also))
  }

  private func setting(
    _ id: String, on page: SettingsPage, agent: AgentId? = nil, _ title: String, also: [String] = [], within: [String] = []
  ) -> SettingsSearchEntry {
    SettingsSearchEntry(
      id: id, location: SettingsLocation(page, agent: agent), title: title,
      words: SettingsSearchWords(title, also: also, within: within), spot: id)
  }

  private var entries: [SettingsSearchEntry] {
    [
      page(.general, "General"),
      setting("theme", on: .general, "Theme", also: ["dark mode"], within: ["General"]),
      setting("login", on: .general, "Open Boltty at login", also: ["startup"], within: ["General"]),
      page(.agents, "Agents"),
      page(.agents, agent: .claude, "Claude"),
      setting("claude.model", on: .agents, agent: .claude, "Model", within: ["Claude"]),
      page(.agents, agent: .codex, "Codex"),
      setting("codex.model", on: .agents, agent: .codex, "Model", within: ["Codex"]),
      page(.shortcuts, "Shortcuts"),
    ] + (0..<6).map { setting("key\($0)", on: .shortcuts, "Move \($0)") } + [
      page(.privacy, "Privacy"),
      setting("keep", on: .privacy, "Keep chats", also: ["history"], within: ["Privacy"]),
    ]
  }

  private func find(_ query: String) -> SettingsSearchResults { SettingsSearch.results(for: query, in: entries) }
  private func found(_ query: String) -> [String] { find(query).groups.flatMap { $0.entries.map(\.id) } }

  func testASettingIsFoundUnderItsPage() {
    let results = find("dark")
    XCTAssertEqual(results.groups.map(\.id), ["general"])
    XCTAssertEqual(results.best, "theme")
    XCTAssertFalse(results.groups[0].pageMatches)
  }

  func testWordsMatchInAnyOrderAndFromTheirStart() {
    XCTAssertEqual(found("chats keep"), ["keep"])
    XCTAssertEqual(found("KEE cha"), ["keep"])
    XCTAssertEqual(found("eep"), [])
  }

  func testAnAgentNarrowsWhatIsNamedInEach() {
    XCTAssertEqual(found("model"), ["claude.model", "codex.model"])
    XCTAssertEqual(found("codex model"), ["codex.model"])
  }

  func testAPagesNameFindsThePageAndNotEverythingOnIt() {
    XCTAssertEqual(find("privacy").best, "privacy")
    XCTAssertEqual(found("privacy"), [])
  }

  func testOneSlipIsForgivenOnlyWhenNothingElseMatches() {
    XCTAssertTrue(find("thabc").groups.isEmpty)
    XCTAssertEqual(find("tehme").best, "theme")
    XCTAssertEqual(find("hisory").best, "keep")
    XCTAssertEqual(find("themes").best, "theme")
  }

  func testManyShortcutsAreCutAndCounted() {
    let group = find("move").groups[0]
    XCTAssertEqual(group.entries.count, SettingsSearch.shownShortcuts)
    XCTAssertEqual(group.more, 2)
    XCTAssertEqual(find("move").stops.last, "shortcuts.more")
  }

  func testNothingAskedFindsNothing() {
    XCTAssertTrue(find("  ").groups.isEmpty)
    XCTAssertTrue(find("zzzz").groups.isEmpty)
  }

  func testChineseIsFoundInsideAWord() {
    let entry = setting("language", on: .general, "显示语言")
    let results = SettingsSearch.results(for: "语言", in: [page(.general, "通用"), entry])
    XCTAssertEqual(results.best, "language")
  }

  func testEnglishWordsAreReadWhateverTheLanguage() {
    var resource = SettingsSpot.theme.title
    resource.locale = Locale(identifier: "uk")
    XCTAssertEqual(String(localized: resource), "Тема")
    XCTAssertEqual(SettingsSpot.english(resource), "Theme")
  }

  func testLandingOpensThePageAndIsForgottenOnTheWayBack() {
    let navigation = SettingsNavigation(defaults: isolatedDefaults("boltty.tests.settings-search"))
    navigation.land(on: SettingsLocation(.privacy), spot: "keepChats")
    XCTAssertEqual(navigation.current, .privacy)
    XCTAssertEqual(navigation.landing?.spot, "keepChats")
    navigation.goBack()
    XCTAssertNil(navigation.landing)
  }
}
