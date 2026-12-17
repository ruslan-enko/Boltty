import AppKit
import XCTest
@testable import Boltty

@MainActor
final class KeycapShotsOnScreen: XCTestCase {
  func testPhotographTheBoard() async throws {
    guard let directory = ProcessInfo.processInfo.environment["BOLTTY_KEYCAP_SHOTS"] else {
      throw XCTSkip("set TEST_RUNNER_BOLTTY_KEYCAP_SHOTS=<dir> to photograph the keycaps")
    }
    let screen = try XCTUnwrap(NSScreen.main)
    let size = CGSize(width: 560, height: 560)
    let frame = CGRect(
      x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2,
      width: size.width, height: size.height)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
    window.collectionBehavior = [.canJoinAllSpaces, .stationary]
    window.backgroundColor = .black
    window.appearance = NSAppearance(named: .darkAqua)
    let sunset = SunsetView(frame: CGRect(origin: .zero, size: size))
    window.contentView = sunset

    let board = NSStackView()
    board.orientation = .vertical
    board.alignment = .leading
    board.spacing = 18
    board.translatesAutoresizingMaskIntoConstraints = false
    sunset.addSubview(board)
    NSLayoutConstraint.activate([
      board.leadingAnchor.constraint(equalTo: sunset.leadingAnchor, constant: 28),
      board.topAnchor.constraint(equalTo: sunset.topAnchor, constant: 26),
    ])

    board.addArrangedSubview(heading("Help tag"))
    let tag = NSStackView()
    tag.orientation = .vertical
    tag.alignment = .leading
    tag.spacing = 6
    tag.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
    tag.translatesAutoresizingMaskIntoConstraints = false
    PaletteHelpBackdrop.install(in: tag)
    for (title, shortcut) in [("Attach", "⇧⌘A"), ("Queue", "↵"), ("Stop", "⌘.")] {
      let row = NSStackView()
      row.orientation = .horizontal
      row.alignment = .centerY
      row.spacing = 16
      let label = NSTextField(labelWithString: title)
      label.font = roundedAppFont(size: AgentPaletteMetrics.typeMeta)
      label.textColor = PaletteInk.primary
      label.isSelectable = false
      let caps = NSStackView(views: PaletteHelpPresenter.keys(of: shortcut).map {
        PaletteKeycapView(key: $0)
      })
      caps.orientation = .horizontal
      caps.spacing = AgentPaletteMetrics.helpKeycapSpacing
      row.addArrangedSubview(label)
      row.addArrangedSubview(caps)
      tag.addArrangedSubview(row)
    }
    board.addArrangedSubview(tag)

    board.addArrangedSubview(heading("Ask Boltty — key hints"))
    let bare = PaletteKeyHints(frame: .zero)
    bare.translatesAutoresizingMaskIntoConstraints = false
    bare.colours = [BolttyBrand.accentOnGlass]
    bare.setHints([
      PaletteKeyHints.Hint(key: "⌥", words: "Ask more"),
      PaletteKeyHints.Hint(key: "esc", words: "Close"),
    ])
    let bareSize = bare.size
    board.addArrangedSubview(bare)
    NSLayoutConstraint.activate([
      bare.widthAnchor.constraint(equalToConstant: bareSize.width),
      bare.heightAnchor.constraint(equalToConstant: bareSize.height),
    ])

    board.addArrangedSubview(heading("Ask Boltty — filling toward “Ask”"))
    let filling = PaletteKeyHints(frame: .zero)
    filling.translatesAutoresizingMaskIntoConstraints = false
    filling.colours = [BolttyBrand.accentOnGlass]
    filling.setHints([
      PaletteKeyHints.Hint(key: "⏎", words: "Ask"),
      PaletteKeyHints.Hint(key: "esc", words: "Cancel"),
    ])
    let fillingSize = filling.size
    board.addArrangedSubview(filling)
    NSLayoutConstraint.activate([
      filling.widthAnchor.constraint(equalToConstant: fillingSize.width),
      filling.heightAnchor.constraint(equalToConstant: fillingSize.height),
    ])

    board.addArrangedSubview(heading("First run — launch keys"))
    let large = NSStackView(views: [PaletteKeycapView(key: "⌥", side: 54), PaletteKeycapView(key: "Space", side: 54)])
    large.orientation = .horizontal
    large.alignment = .centerY
    large.spacing = 8
    board.addArrangedSubview(large)

    window.orderFrontRegardless()
    sunset.dawn()
    board.layoutSubtreeIfNeeded()
    bare.show()
    filling.show()
    try await Task.sleep(for: .seconds(1.2))
    filling.progress = 0.55
    try await Task.sleep(for: .seconds(1))
    try photograph(window, to: "\(directory)/board.png")
    window.orderOut(nil)
  }

  private func heading(_ words: String) -> NSTextField {
    let label = NSTextField(labelWithString: words)
    label.font = roundedAppFont(size: AgentPaletteMetrics.typeMeta)
    label.textColor = PaletteInk.secondary
    label.isSelectable = false
    return label
  }

  private func photograph(_ window: NSWindow, to file: String) throws {
    let area = window.frame.intersection(NSScreen.main?.frame ?? window.frame)
    let top = NSScreen.screens.first?.frame.maxY ?? area.maxY
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    process.arguments = ["-x", "-R", "\(Int(area.minX)),\(Int(top - area.maxY)),\(Int(area.width)),\(Int(area.height))", file]
    try process.run()
    process.waitUntilExit()
  }
}
