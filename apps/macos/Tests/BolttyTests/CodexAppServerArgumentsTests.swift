import XCTest
@testable import Boltty

final class CodexAppServerArgumentsTests: XCTestCase {
  func testChatGPTAppsComputerUseHookIsLeftOut() {
    let config = """
      model = "gpt-5.5"
      notify = [ "/Users/me/.codex/computer-use/Codex Computer Use.app/Contents/SharedSupport/SkyComputerUseClient.app/Contents/MacOS/SkyComputerUseClient", "turn-ended" ]

      [mcp_servers.computer-use]
      command = "./SkyComputerUseClient"
      """
    XCTAssertEqual(CodexClient.appServerArguments(config: config), ["app-server", "-c", "notify=[]"])
  }

  func testThePersonsOwnHookStays() {
    let config = """
      notify = ["/usr/local/bin/my-notifier", "done"]

      [mcp_servers.computer-use]
      command = "./SkyComputerUseClient"
      """
    XCTAssertEqual(CodexClient.appServerArguments(config: config), ["app-server"])
  }

  func testNoConfigOrNoHook() {
    XCTAssertEqual(CodexClient.appServerArguments(config: nil), ["app-server"])
    XCTAssertEqual(CodexClient.appServerArguments(config: "model = \"o3\"\n"), ["app-server"])
  }
}
