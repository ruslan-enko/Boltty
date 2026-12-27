import AppKit
import SwiftUI

struct NotchSample: NSViewRepresentable {
  let isOn: Bool
  let roster: MascotRoster

  func makeNSView(context: Context) -> NotchSampleView { NotchSampleView() }

  func updateNSView(_ view: NotchSampleView, context: Context) {
    view.show(isOn: isOn, roster: roster)
  }
}

final class NotchSampleView: NSView {
  static let height: CGFloat = 224
  private static let notch = CGSize(width: 150, height: 32)
  private static let corner: CGFloat = 10
  private static let beatEvery: TimeInterval = 1.2
  private static let beats = 6
  private static let doneBeats = 3

  @MainActor static var hasNotch: Bool { NSScreen.screens.contains { NotchGeometry.notch(on: $0) != nil } }

  private let hardware = NSView()
  private let island = NotchIslandView()
  private let chat = UUID()
  private var isOn: Bool?
  private var roster = MascotRoster()
  private var beat = 0
  private var timer: Timer?

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.masksToBounds = true
    hardware.wantsLayer = true
    hardware.layer?.backgroundColor = NSColor.black.cgColor
    hardware.layer?.cornerRadius = Self.corner
    hardware.layer?.cornerCurve = .continuous
    hardware.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
    hardware.isHidden = !Self.hasNotch
    addSubview(island)
    addSubview(hardware)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    let screen = CGRect(origin: .zero, size: bounds.size)
    let width = Self.hasNotch ? Self.notch.width : 0
    let geometry = NotchGeometry(
      screen: screen,
      notch: CGRect(x: bounds.midX - width / 2, y: bounds.maxY - Self.notch.height, width: width, height: Self.notch.height),
      bar: Self.notch.height)
    hardware.frame = geometry.notch
    island.frame = geometry.window
    island.stand(in: geometry)
    place(animated: false)
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    timer?.invalidate()
    timer = nil
    guard window != nil else { return island.stopAnimating() }
    timer = Timer.scheduledTimer(withTimeInterval: Self.beatEvery, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.work() }
    }
  }

  func show(isOn: Bool, roster: MascotRoster) {
    let changed = self.isOn != nil && self.isOn != isOn
    self.isOn = isOn
    self.roster = roster
    place(animated: changed)
  }

  private func work() {
    guard isOn == true, !MotionPreferences.reduceMotion,
          window?.occlusionState.contains(.visible) == true else { return }
    beat = (beat + 1) % Self.beats
    place(animated: true)
  }

  private func place(animated: Bool) {
    let isDone = isOn == true && (MotionPreferences.reduceMotion || beat >= Self.beats - Self.doneBeats)
    let sample = NotchChat(
      id: chat, agent: roster.restingAgent, state: isDone ? .idle : .working, title: Self.title,
      badge: isDone ? .done : .working, words: Attention.words(for: isDone ? .idle : .working, ask: nil), line: "")
    island.show(NotchStatus(chats: [sample]), facts: [chat: Self.facts(beat, isDone: isDone)], roster: roster)
    let posture: NotchIsland.Posture = isOn != true ? .away : isDone ? .speaking : .resting
    guard posture != island.posture else { return }
    island.take(posture, said: isDone ? sample : nil, animated: animated)
    if isDone { island.celebrate(sample) }
  }

  private static func facts(_ beat: Int, isDone: Bool) -> NotchFacts {
    let kinds: [NotchStep.Kind] = [.read, .think, .read, .edit, .run, .edit, .run]
    let steps = kinds.prefix(isDone ? kinds.count : beat * 2).enumerated().map { index, kind in
      NotchStep(kind: kind, seconds: [4, 1, 9, 24, 14, 6, 30][index])
    }
    var turn = NotchTurn(steps: Array(steps), plan: .init(done: isDone ? plan : beat, count: plan))
    (turn.since, turn.until) = (Date(timeIntervalSince1970: 0), Date(timeIntervalSince1970: took))
    (turn.files, turn.added, turn.removed) = (2, 48, 6)
    return NotchFacts(turn: turn, limit: .init(used: 36, grew: isDone ? 3 : 0))
  }

  private static let title = AutomationSuggestion.all.first { $0.id == "downloads" }?.name ?? ""
  private static let plan = 4
  private static let took: TimeInterval = 134
}
