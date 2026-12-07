import AppKit

@MainActor
final class ScreenGrab {
  var freeze: (CGDirectDisplayID) async throws -> FrozenScreen
  private var task: Task<Void, Never>?
  private(set) var frozen: FrozenScreen?
  private var reading: RegionReading?
  private let primaryHeight: () -> CGFloat?

  init(
    freeze: @escaping (CGDirectDisplayID) async throws -> FrozenScreen = {
      try await ScreenRegionCapture.freeze(displayID: $0)
    },
    primaryHeight: @escaping () -> CGFloat? = { NSScreen.screens.first?.frame.height }
  ) {
    self.freeze = freeze
    self.primaryHeight = primaryHeight
  }

  var isActive: Bool { frozen != nil || task != nil }

  func begin(
    display: CGDirectDisplayID, screenHeight: CGFloat, cancelsReading: Bool,
    onFrozen: @escaping (FrozenScreen, CGRect) -> Void,
    onFailure: @escaping (Error) -> Void
  ) {
    frozen = nil
    task?.cancel()
    if cancelsReading { reading?.cancel() }
    reading = nil
    let freeze = freeze
    let height = primaryHeight() ?? screenHeight
    task = Task { [weak self] in
      do {
        let frozen = try await freeze(display)
        guard let self, !Task.isCancelled else { return }
        self.frozen = frozen
        onFrozen(frozen, frozen.displayFrameInAppKit(primaryScreenHeight: height))
      } catch {
        guard self != nil, !Task.isCancelled else { return }
        onFailure(error)
      }
    }
  }

  @discardableResult
  func read(_ region: CGRect, readsLabels: Bool) -> RegionReading {
    if let reading, reading.frame == region { return reading }
    reading?.cancel()
    let freezing = task
    let reading = RegionReading(
      of: region, primaryScreenHeight: primaryHeight() ?? region.maxY, readsLabels: readsLabels
    ) { [weak self] in
      await freezing?.value
      return self?.frozen
    }
    self.reading = reading
    return reading
  }

  func isCurrent(_ reading: RegionReading) -> Bool { self.reading === reading }

  func question(
    about region: CGRect, waitingForWords seconds: TimeInterval
  ) async -> (selection: ScreenSelection, displayFrame: CGRect)? {
    let reading = read(region, readsLabels: true)
    guard let selection = await reading.selection(waitingForWords: seconds),
          let frozen
    else { return nil }
    return (selection, frozen.displayFrameInAppKit(primaryScreenHeight: primaryHeight() ?? region.maxY))
  }

  func end() {
    task?.cancel()
    task = nil
    frozen = nil
    reading?.cancel()
    reading = nil
  }
}
