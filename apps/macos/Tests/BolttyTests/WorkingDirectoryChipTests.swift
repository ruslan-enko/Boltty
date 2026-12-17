import XCTest
@testable import Boltty

final class WorkingDirectoryChipTests: XCTestCase {
  private func conversation(
    remoteSessionID: String? = nil,
    providerID: String = AgentId.opencode.rawValue,
    directory: String = "/Users/someone/Code/thing"
  ) -> Conversation {
    Conversation(
      providerID: providerID,
      remoteSessionID: remoteSessionID,
      title: "A chat",
      workingDirectory: directory
    )
  }

  func testANewPromptInheritsTheFolderAndCanStillChangeIt() {
    let chip = WorkingDirectoryChip.forNewPrompt(
      path: "/Users/someone/Code/thing"
    )
    XCTAssertEqual(chip.path, "/Users/someone/Code/thing")
    XCTAssertTrue(chip.isEditable)
  }

  func testTheFolderIsStillChangeableBeforeTheProviderHasASession() {
    let chip = WorkingDirectoryChip.forConversation(
      conversation()
    )
    XCTAssertTrue(chip.isEditable, "no remote session yet — the store would accept a change")
    XCTAssertEqual(chip.tooltip.split(separator: "\n").first.map(String.init), "Choose Folder")
  }

  func testASessionFixesTheFolderAndTheChipSaysWhy() {
    let chip = WorkingDirectoryChip.forConversation(
      conversation(remoteSessionID: "ses_abc")
    )
    XCTAssertFalse(chip.isEditable, "setWorkingDirectory would refuse this silently")
    XCTAssertTrue(
      chip.tooltip.contains("can't move to another folder"),
      "a lock with no reason reads as a bug: \(chip.tooltip)"
    )
    XCTAssertTrue(chip.accessibilityLabel.contains("fixed"))
  }

  func testTheChipNamesTheFolderAndCallsTheDefaultHome() {
    let home = WorkingDirectoryResolver.homeDirectoryPath
    let homeChip = WorkingDirectoryChip.forNewPrompt(
      path: home
    )
    let moviesChip = WorkingDirectoryChip.forNewPrompt(
      path: home + "/Movies"
    )
    XCTAssertEqual(homeChip.displayPath, "Home")
    XCTAssertEqual(moviesChip.displayPath, "Movies")
    XCTAssertEqual(moviesChip.tooltip, "Choose Folder\n~/Movies")
    XCTAssertEqual(homeChip.tooltip, "Choose Folder\nHome")
  }

  func testTheChipNamesAnyFolderButHome() {
    let home = WorkingDirectoryResolver.homeDirectoryPath
    XCTAssertTrue(WorkingDirectoryChip.forNewPrompt(path: home).isHome)
    XCTAssertNil(WorkingDirectoryChip.forNewPrompt(path: home).folderName)
    XCTAssertNil(WorkingDirectoryChip.forNewPrompt(path: " ").folderName)
    XCTAssertEqual(
      WorkingDirectoryChip.forNewPrompt(path: "/Users/someone/Code/boltty")
        .folderName, "boltty", "as it is on disk")
  }
}

final class RecentFoldersTests: XCTestCase {
  private let home = "/Users/someone"
  private func day(_ n: Double) -> Date { Date(timeIntervalSince1970: n * 86_400) }

  func testNewestFirstOnceEachWithoutHome() {
    let places: [(path: String, touched: Date)] = [
      ("/Users/someone/Code/boltty", day(3)),
      ("/Users/someone/Code/vdl", day(5)),
      ("/Users/someone/Code/boltty/", day(9)),
      (home, day(10)),
      ("", day(11)),
      ("/Users/someone/a", day(1)), ("/Users/someone/b", day(2)), ("/Users/someone/c", day(4)),
      ("/Users/someone/d", day(0.5)),
    ]
    XCTAssertEqual(
      RecentFolders.list(places, home: home) { _ in true },
      ["/Users/someone/Code/boltty", "/Users/someone/Code/vdl", "/Users/someone/c",
       "/Users/someone/b", "/Users/someone/a"])
  }

  func testAFolderThatIsGoneIsSkippedAndAskedOnlyUntilTheListIsFull() {
    var asked: [String] = []
    let places = (1...20).map { (path: "/p/\($0)", touched: day(Double($0))) }
    let list = RecentFolders.list(places, home: home, limit: 2) { path in
      asked.append(path)
      return path != "/p/20"
    }
    XCTAssertEqual(list, ["/p/19", "/p/18"])
    XCTAssertEqual(asked, ["/p/20", "/p/19", "/p/18"])
  }

  func testTheFolderInUseIsAlwaysOffered() {
    XCTAssertEqual(
      RecentFolders.offered(recent: ["/a", "/b"], current: "/c", home: home), ["/c", "/a", "/b"])
    XCTAssertEqual(RecentFolders.offered(recent: ["/a", "/b"], current: "/b", home: home), ["/a", "/b"])
    XCTAssertEqual(RecentFolders.offered(recent: ["/a"], current: home, home: home), ["/a"])
  }

  func testFoldersOfOneNameAreToldApart() {
    XCTAssertEqual(
      RecentFolders.titles(for: ["/w/work/app", "/w/personal/app", "/w/EXUA"]),
      ["app — work", "app — personal", "EXUA"])
  }
}


@MainActor
final class WorkingDirectoryMenuTests: XCTestCase {
  func testTheMenuIsNoFolderTheRecentFoldersAndOpenFolder() {
    var chosen: [String] = []
    var opened = 0
    let menu = WorkingDirectoryMenu.make(
      current: "/h/Code/vdl", home: "/h", recent: ["/h/Code/boltty", "/h/Code/vdl"],
      choose: { chosen.append($0) }, openFolder: { opened += 1 })

    XCTAssertEqual(menu.items.map(\.title),
                   ["No Folder", "", "Recent", "boltty", "vdl", "", "Open Folder…"])
    XCTAssertTrue(menu.items[1].isSeparatorItem)
    XCTAssertTrue(menu.items[2].isSectionHeader)
    XCTAssertEqual(menu.items.map(\.state), [.off, .off, .off, .off, .on, .off, .off],
                   "the folder in use is checked, and only it")
    XCTAssertEqual(menu.items[3].toolTip, "/h/Code/boltty", "the full path is the row's help")

    menu.performActionForItem(at: 0)
    menu.performActionForItem(at: 3)
    menu.performActionForItem(at: 6)
    XCTAssertEqual(chosen, ["/h", "/h/Code/boltty"], "No Folder is home")
    XCTAssertEqual(opened, 1)
  }

  func testAtHomeWithNothingRecentTheMenuIsNoFolderAndOpenFolder() {
    let menu = WorkingDirectoryMenu.make(
      current: "/h", home: "/h", recent: [], choose: { _ in }, openFolder: {})
    XCTAssertEqual(menu.items.map(\.title), ["No Folder", "", "Open Folder…"])
    XCTAssertEqual(menu.items[0].state, .on)
  }
}

@MainActor
final class WorkingDirectoryMenuActionsTests: XCTestCase {
  private func actions(
    gitHub: URL? = nil, record: @escaping (String) -> Void
  ) -> WorkingDirectoryMenu.FolderActions {
    WorkingDirectoryMenu.FolderActions(
      gitHubURL: gitHub,
      showInFinder: { record("finder") }, copyPath: { record("copy") },
      openGitHub: { record("github") })
  }

  func testTheActionsStandOverTheChoosing() {
    var done: [String] = []
    let menu = WorkingDirectoryMenu.make(
      current: "/h/boltty", home: "/h", recent: ["/h/boltty"],
      actions: actions(gitHub: URL(string: "https://github.com/o/boltty")) { done.append($0) },
      choose: { _ in }, openFolder: {})
    XCTAssertEqual(menu.items.map(\.title),
                   ["Show in Finder", "Copy Path", "Open on GitHub", "",
                    "No Folder", "", "Recent", "boltty", "", "Open Folder…"])
    for index in 0..<3 { menu.performActionForItem(at: index) }
    XCTAssertEqual(done, ["finder", "copy", "github"])
  }

  func testAFixedFolderIsActionsOnly() {
    let menu = WorkingDirectoryMenu.make(
      current: "/h/boltty", home: "/h", recent: [], canChoose: false,
      actions: actions { _ in }, choose: { _ in }, openFolder: {})
    XCTAssertEqual(menu.items.map(\.title), ["Show in Finder", "Copy Path"])
  }
}

@MainActor
final class BranchMenuTests: XCTestCase {
  func testSwitchingAsksTheAgentAndOffersTheOtherBranches() throws {
    var switched: [String] = []
    var copied = 0
    let menu = BranchMenu.make(
      current: "main", branches: ["feature/login", "main", "release"], asks: "Claude Code",
      switchTo: { switched.append($0) }, copyName: { copied += 1 })

    XCTAssertEqual(menu.items.map(\.title), ["Switch Branch", "Copy Branch Name"])
    XCTAssertEqual(menu.items[0].badge?.stringValue, "Asks Claude Code")
    let submenu = try XCTUnwrap(menu.items[0].submenu)
    XCTAssertEqual(submenu.items.map(\.title), ["feature/login", "release"],
                   "the branch in use is not offered")

    submenu.performActionForItem(at: 1)
    menu.performActionForItem(at: 1)
    XCTAssertEqual(switched, ["release"])
    XCTAssertEqual(copied, 1)
  }

  func testWithNobodyToAskOrNothingToSwitchToSwitchingIsOff() {
    let readOnly = BranchMenu.make(
      current: "main", branches: ["main", "dev"], asks: nil, switchTo: { _ in }, copyName: {})
    XCTAssertFalse(readOnly.items[0].isEnabled)
    XCTAssertNil(readOnly.items[0].submenu)
    XCTAssertTrue(readOnly.items[1].isEnabled, "the name can still be copied")

    let alone = BranchMenu.make(
      current: "main", branches: ["main"], asks: "Codex", switchTo: { _ in }, copyName: {})
    XCTAssertFalse(alone.items[0].isEnabled)
  }
}

final class GitRepositoryTests: XCTestCase {
  private func folder(_ files: [String: String]) throws -> String {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("git-\(UUID().uuidString)", isDirectory: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: root) }
    for (path, text) in files {
      let url = root.appendingPathComponent(path)
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try text.write(to: url, atomically: true, encoding: .utf8)
    }
    return root.path
  }

  func testABranchAndItsGitHubPage() throws {
    let path = try folder([
      ".git/HEAD": "ref: refs/heads/main\n",
      ".git/config": """
        [core]
        \tbare = false
        [remote "upstream"]
        \turl = https://github.com/someone-else/boltty.git
        [remote "origin"]
        \turl = git@github.com:ruslan-enko/boltty.git
        \tfetch = +refs/heads/*:refs/remotes/origin/*
        """,
    ])
    let repository = try XCTUnwrap(GitRepository.read(at: path))
    XCTAssertEqual(repository.branch, "main")
    XCTAssertEqual(repository.gitHubURL?.absoluteString, "https://github.com/ruslan-enko/boltty",
                   "origin first, whatever the order")
  }

  func testAWorktreeReadsItsOwnHeadAndTheSharedConfig() throws {
    let main = try folder([
      ".git/config": "[remote \"origin\"]\n\turl = https://github.com/o/r\n",
      ".git/worktrees/feat/HEAD": "ref: refs/heads/feature/login\n",
      ".git/worktrees/feat/commondir": "../..\n",
    ])
    let tree = try folder([".git": "gitdir: \(main)/.git/worktrees/feat\n"])
    let repository = try XCTUnwrap(GitRepository.read(at: tree))
    XCTAssertEqual(repository.branch, "feature/login")
    XCTAssertEqual(repository.gitHubURL?.absoluteString, "https://github.com/o/r")
  }

  func testLocalBranchesAreTheLooseAndThePackedOnes() throws {
    let path = try folder([
      ".git/HEAD": "ref: refs/heads/main\n",
      ".git/refs/heads/main": "1111111111111111111111111111111111111111\n",
      ".git/refs/heads/feature/login": "2222222222222222222222222222222222222222\n",
      ".git/refs/remotes/origin/elsewhere": "3333333333333333333333333333333333333333\n",
      ".git/packed-refs": """
        # pack-refs with: peeled fully-peeled sorted
        4444444444444444444444444444444444444444 refs/heads/release
        5555555555555555555555555555555555555555 refs/remotes/origin/main
        ^6666666666666666666666666666666666666666
        """,
    ])
    XCTAssertEqual(GitRepository.localBranches(at: path), ["feature/login", "main", "release"])
    XCTAssertEqual(GitRepository.localBranches(at: try folder(["README.md": "hi"])), [])
  }

  func testAWorktreeListsTheBranchesItShares() throws {
    let main = try folder([
      ".git/refs/heads/dev": "1111111111111111111111111111111111111111\n",
      ".git/worktrees/feat/HEAD": "ref: refs/heads/dev\n",
      ".git/worktrees/feat/commondir": "../..\n",
    ])
    let tree = try folder([".git": "gitdir: \(main)/.git/worktrees/feat\n"])
    XCTAssertEqual(GitRepository.localBranches(at: tree), ["dev"])
  }

  func testADetachedHeadIsItsCommitAndAFolderWithoutGitIsNone() throws {
    XCTAssertEqual(GitRepository.branch(fromHead: "3f2a1b2c9d0e8f7a6b5c4d3e2f1a0b9c8d7e6f5a\n"), "3f2a1b2")
    XCTAssertNil(GitRepository.read(at: try folder(["README.md": "hi"])))
  }

  func testTheShapesOfAGitHubRemote() {
    for remote in ["git@github.com:o/r.git", "https://github.com/o/r.git", "https://github.com/o/r",
                   "ssh://git@github.com/o/r.git", "https://github.com/o/r/"] {
      XCTAssertEqual(GitRepository.gitHubPage(fromRemote: remote)?.absoluteString,
                     "https://github.com/o/r", remote)
    }
    XCTAssertNil(GitRepository.gitHubPage(fromRemote: "git@gitlab.com:o/r.git"))
    XCTAssertNil(GitRepository.gitHubPage(fromRemote: "https://github.com/o"))
  }
}
