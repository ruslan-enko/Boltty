import AppKit
import XCTest

@testable import Boltty

final class ScreenPointingTests: XCTestCase {
  private let size = CGSize(width: 600, height: 400)

  /// A sidebar of its own grey with five items, and beside it a table of four rows, a word in each of three columns.
  private func picture() throws -> CGImage {
    let context = try XCTUnwrap(CGContext(
      data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
      space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    func fill(_ gray: CGFloat, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
      context.setFillColor(gray: gray, alpha: 1)
      context.fill(CGRect(x: x, y: 400 - y - height, width: width, height: height))
    }
    func word(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat) {
      for letter in stride(from: x, to: x + width, by: 6) { fill(0.1, letter, y, 3, 12) }
    }
    fill(1, 0, 0, 600, 400)
    fill(0.9, 0, 0, 150, 400)
    for item in 0..<5 { word(20, 27 + CGFloat(item) * 31, 70) }
    for row in 0..<4 { for column in 0..<3 { word(180 + CGFloat(column) * 130, 40 + CGFloat(row) * 40, 60) } }
    return try XCTUnwrap(context.makeImage())
  }

  private func pointing() throws -> ScreenPointing {
    let display = CGRect(origin: .zero, size: CGSize(width: 800, height: 400))
    let window = FrozenScreen.Window(frame: CGRect(origin: .zero, size: size), app: "Numbers")
    let whole = try XCTUnwrap(CGContext(
      data: nil, width: 800, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
      space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    whole.draw(try picture(), in: CGRect(origin: .zero, size: size))
    return ScreenPointing(
      display: display, windows: [window],
      blocks: ScreenBlocks(try XCTUnwrap(whole.makeImage()), size: display.size))
  }

  func testAPointInATableTakesItsRowThenTheTableTheWindowAndTheScreen() throws {
    var pointing = try pointing()
    pointing.point(at: CGPoint(x: 200, y: 86))
    XCTAssertEqual(pointing.target?.name, .block(.row))
    let row = try XCTUnwrap(pointing.target?.frame)
    XCTAssertTrue(row.contains(CGRect(x: 180, y: 80, width: 320, height: 12)))
    XCTAssertFalse(row.contains(CGPoint(x: 200, y: 46)))
    var names: [ScreenPointing.Name?] = []
    for _ in 0..<6 {
      pointing.step(wider: true)
      names.append(pointing.target?.name)
    }
    XCTAssertEqual(names.first, .block(.table))
    XCTAssertTrue(names.contains(.window("Numbers")))
    XCTAssertEqual(names.last, .screen)
  }

  func testTwoPanesAreNotTakenForOneTable() throws {
    var pointing = try pointing()
    pointing.point(at: CGPoint(x: 40, y: 64))
    XCTAssertEqual(pointing.target?.name, .block(.row))
    XCTAssertLessThanOrEqual(try XCTUnwrap(pointing.target?.frame.maxX), 151)
  }

  func testAWiderChoiceStaysWhileThePointerIsInIt() throws {
    var pointing = try pointing()
    pointing.point(at: CGPoint(x: 200, y: 86))
    pointing.step(wider: true)
    let table = pointing.target
    pointing.point(at: CGPoint(x: 330, y: 126))
    XCTAssertEqual(pointing.target, table)
    pointing.point(at: CGPoint(x: 40, y: 64))
    XCTAssertEqual(pointing.target?.name, .block(.row))
  }

  func testWithNoPictureItIsTheWindowInFront() {
    let display = CGRect(x: 100, y: 0, width: 800, height: 600)
    var pointing = ScreenPointing(display: display, windows: [
      FrozenScreen.Window(frame: CGRect(x: 200, y: 100, width: 300, height: 200), app: "Notes"),
      FrozenScreen.Window(frame: CGRect(x: 150, y: 50, width: 600, height: 400), app: "Mail"),
    ])
    pointing.point(at: CGPoint(x: 150, y: 150))
    XCTAssertEqual(pointing.target, .init(frame: CGRect(x: 100, y: 100, width: 300, height: 200), name: .window("Notes")))
    pointing.point(at: CGPoint(x: 60, y: 60))
    XCTAssertEqual(pointing.target?.name, .window("Mail"))
    pointing.point(at: CGPoint(x: 790, y: 590))
    XCTAssertEqual(pointing.target?.name, .screen)
  }
}
