import AppKit

@MainActor
final class PaletteKeyPlaces {
  struct Group {
    var place: PaletteKeyPlace
    var stops: [KeyStop] = []
  }

  var groups: () -> [Group] = { [] }
  weak var page: BolttyAIPreviewCard?
  var onChange: ((PaletteKeyPlace, String?) -> Void)?

  private(set) var place = PaletteKeyPlace.words {
    didSet { if place == .words, oldValue != .words { onChange?(.words, nil) } }
  }
  private let walk = PaletteKeyWalk()

  var stop: KeyStop? { place == .transcript ? page?.walkStop : walk.stop }

  func step(by delta: Int) {
    var round: [(place: PaletteKeyPlace, stop: KeyStop?)] = [(.words, nil)]
    for group in groups() {
      round += group.place == .transcript ? [(.transcript, nil)] : group.stops.map { (group.place, $0) }
    }
    var index = round.firstIndex { entry in
      entry.place == place && (entry.stop == nil || entry.stop?.view === walk.stop?.view)
    } ?? 0
    for _ in round {
      index = (index + delta + round.count) % round.count
      if arrive(at: round[index]) { return }
    }
  }

  private func arrive(at entry: (place: PaletteKeyPlace, stop: KeyStop?)) -> Bool {
    if entry.place == .transcript {
      guard let said = page?.enterWalk() else { return false }
      walk.light(nil, page: nil)
      place = .transcript
      onChange?(place, said)
      return true
    }
    page?.leaveWalk()
    walk.light(entry.stop, page: nil)
    entry.stop?.view.scrollToVisible(entry.stop?.view.bounds ?? .zero)
    place = entry.place
    if place != .words { onChange?(place, entry.stop?.label) }
    return true
  }

  func walk(_ direction: KeyWalk.Direction) {
    guard place == .transcript, let page else { return }
    switch page.walk(direction) {
    case .moved(let said): onChange?(place, said)
    case .held: break
    case .left: leave()
    }
  }

  func press() {
    guard let stop else { return NSSound.beep() }
    stop.press()
    settle()
  }

  func leave() {
    page?.leaveWalk()
    walk.light(nil, page: nil)
    place = .words
  }

  func settle() {
    switch place {
    case .words: return
    case .transcript: if page?.settleWalk() != true { leave() }
    default:
      guard let view = walk.stop?.view, view.superview != nil, !view.isOutOfSight else { return leave() }
      if let button = view as? NSButton, !button.isEnabled { return leave() }
      walk.settle()
    }
  }
}
