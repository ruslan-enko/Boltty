import AppKit

/// Where a face can stand. It fills its slot and takes no press.
final class FaceSlot: NSView {
  /// A face has come to stand here, or gone.
  var onChange: ((Bool) -> Void)?

  override func didAddSubview(_ subview: NSView) {
    super.didAddSubview(subview)
    onChange?(true)
  }

  override func willRemoveSubview(_ subview: NSView) {
    super.willRemoveSubview(subview)
    onChange?(false)
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    for face in subviews where face.frame != bounds { face.frame = bounds }
  }
}

/// The open chat's one face. It is where the news is: beside the chat's name at rest, on the running line at
/// work, on the card that asks; and it goes from one to the next itself.
@MainActor
final class ChatFace {
  private static let response = 0.42
  private static let length = 0.54
  private static let lead = 1.5

  private struct Flight {
    let from: CGRect
    let start: CFTimeInterval
    let timer: Timer
  }

  private(set) var view: MascotNSView?
  private(set) weak var slot: FaceSlot?
  private var owner: (id: UUID, agent: AgentId)?
  private var flight: Flight?
  private unowned let stage: NSView

  init(over stage: NSView) { self.stage = stage }

  /// Another chat, or another agent in it, is another face, with nowhere to come from.
  func wear(_ agent: AgentId, in chat: UUID) {
    guard owner?.id != chat || owner?.agent != agent else { return }
    land()
    view?.removeFromSuperview()
    let face = MascotNSView(conversationID: chat, look: MascotLook.face(for: agent))
    face.setAccessibilityElement(false)
    (view, owner, slot) = (face, (chat, agent), nil)
  }

  var place: CGRect? {
    guard let view, view.window != nil, view.superview != nil else { return nil }
    return view.convert(view.bounds, to: stage)
  }

  func go(to next: FaceSlot?, from place: CGRect?, isInSight: (CGRect) -> Bool) {
    guard let view else { return }
    guard next !== slot else { return }
    let isFlying = flight != nil
    stopFlight()
    slot = next
    guard let next else { return view.removeFromSuperview() }
    guard let place, stage.window?.isVisible == true, !MotionPreferences.reduceMotion,
          isFlying || isInSight(place), isInSight(target(of: next))
    else { return land() }
    view.removeFromSuperview()
    view.frame = place
    stage.addSubview(view)
    let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.fly() }
    }
    RunLoop.main.add(timer, forMode: .common)
    flight = Flight(from: place, start: Motion.now, timer: timer)
  }

  private func target(of slot: FaceSlot) -> CGRect { slot.convert(slot.bounds, to: stage) }

  private func fly() {
    guard let flight, let view, let slot, slot.window != nil else { return land() }
    let time = Motion.now - flight.start
    guard time < Self.length else { return land() }
    let to = target(of: slot), from = flight.from
    // Sideways first on the way down and last on the way up: straight, it crossed the words beside its place.
    let goesDown = to.midY < from.midY
    let along = Self.share(time * (goesDown ? Self.lead : 1)), down = Self.share(time * (goesDown ? 1 : Self.lead))
    let side = from.width + (to.width - from.width) * along
    view.frame = CGRect(
      x: from.midX + (to.midX - from.midX) * along - side / 2, y: from.midY + (to.midY - from.midY) * down - side / 2,
      width: side, height: side)
  }

  private static func share(_ time: Double) -> CGFloat {
    let turns = 2 * .pi / response * time
    return 1 - (1 + turns) * exp(-turns)
  }

  private func stopFlight() {
    flight?.timer.invalidate()
    flight = nil
  }

  func land() {
    stopFlight()
    guard let view, let slot, view.superview !== slot else { return }
    view.removeFromSuperview()
    view.frame = slot.bounds
    slot.addSubview(view)
  }
}
