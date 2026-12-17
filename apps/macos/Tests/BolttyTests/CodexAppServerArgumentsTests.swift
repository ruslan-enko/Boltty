import XCTest
@testable import Boltty

final class CodexAppServerArgumentsTests: XCTestCase {
  private let pluginsOff = [
    "-c", "plugins.computer-use@openai-bundled.enabled=false",
    "-c", "plugins.unified-computer-use@openai-bundled.enabled=false",
  ]
  private let serverOff = ["-c", "mcp_servers.computer-use.enabled=false"]

  func testChatGPTAppsComputerUseHookIsLeftOut() {
    let config = """
      model = "gpt-5.5"
      notify = [ "/Users/me/.codex/computer-use/Codex Computer Use.app/Contents/SharedSupport/SkyComputerUseClient.app/Contents/MacOS/SkyComputerUseClient", "turn-ended" ]

      [mcp_servers.computer-use]
      command = "./SkyComputerUseClient"
      """
    XCTAssertEqual(
      CodexClient.appServerArguments(config: config),
      ["app-server", "-c", "notify=[]"] + pluginsOff + serverOff)
  }

  func testThePersonsOwnHookStays() {
    let config = """
      notify = ["/usr/local/bin/my-notifier", "done"]

      [mcp_servers.computer-use]
      command = "./SkyComputerUseClient"
      """
    XCTAssertEqual(CodexClient.appServerArguments(config: config), ["app-server"] + pluginsOff + serverOff)
  }

  func testNoConfigOrNoHook() {
    XCTAssertEqual(CodexClient.appServerArguments(config: nil), ["app-server"] + pluginsOff)
    XCTAssertEqual(CodexClient.appServerArguments(config: "model = \"o3\"\n"), ["app-server"] + pluginsOff)
  }
}

final class CodexShellScriptTests: XCTestCase {
  func testACommandWrappedInALoginShellShowsWhatItRuns() {
    XCTAssertEqual(
      ShellScript.unwrapped(#"/bin/zsh -lc "cat ~/a.md; sed -n '1,5p' \"b c.swift\"""#),
      #"cat ~/a.md; sed -n '1,5p' "b c.swift""#)
    XCTAssertEqual(ShellScript.unwrapped(#"bash -c 'echo it'"'"'s'"#), "echo it's")
    XCTAssertEqual(ShellScript.unwrapped("/bin/zsh -lc ls"), "ls")
  }

  func testACommandThatIsNotOneWrappedScriptStaysAsItCame() {
    XCTAssertEqual(ShellScript.unwrapped("git status"), "git status")
    XCTAssertEqual(ShellScript.unwrapped("/bin/zsh -lc ls extra"), "/bin/zsh -lc ls extra")
    XCTAssertEqual(ShellScript.unwrapped(#"/bin/zsh -lc "unclosed"#), #"/bin/zsh -lc "unclosed"#)
  }
}
