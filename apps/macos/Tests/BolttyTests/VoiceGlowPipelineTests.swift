import AppKit
import XCTest
@testable import Boltty

@MainActor
final class VoiceGlowPipelineTests: XCTestCase {

  func testTheGateHasAKneeRatherThanACliff() {
    let envelope = VoiceLevelEnvelope()
    let justInside = envelope.gated(AgentPaletteMetrics.voiceGlowGate + 0.001)
    let midKnee = envelope.gated(
      AgentPaletteMetrics.voiceGlowGate + AgentPaletteMetrics.voiceGlowGateKnee / 2
    )
    let past = envelope.gated(
      AgentPaletteMetrics.voiceGlowGate + AgentPaletteMetrics.voiceGlowGateKnee + 0.01
    )
    XCTAssertLessThan(justInside, midKnee)
    XCTAssertLessThan(midKnee, past)
    XCTAssertGreaterThan(justInside, 0, "the knee opens gradually, it does not snap")
  }

  func testTheEnvelopeRisesFastAndFallsSlowly() {
    var rising = VoiceLevelEnvelope()
    rising.accept(1, dt: 0.1)
    let afterALoudTenth = rising.level

    var falling = VoiceLevelEnvelope()
    falling.settle(at: 1)
    falling.accept(0, dt: 0.1)
    let keptAfterASilentTenth = falling.level

    XCTAssertGreaterThan(afterALoudTenth, 0.2, "a consonant lights it at once")
    XCTAssertGreaterThan(keptAfterASilentTenth, 0.85, "the gap between words is not silence")
  }

  func testTheEnvelopeIsFrameRateIndependent() {
    var coarse = VoiceLevelEnvelope()
    coarse.accept(1, dt: 0.2)

    var fine = VoiceLevelEnvelope()
    for _ in 0..<20 { fine.accept(1, dt: 0.01) }

    XCTAssertEqual(coarse.level, fine.level, accuracy: 0.01)
  }

  func testOnlyListeningAndProcessingHoldAClock() {
    XCTAssertTrue(VoiceGlowPhase.listening.isAnimating)
    XCTAssertTrue(VoiceGlowPhase.processing.isAnimating)
    for phase in [VoiceGlowPhase.idle, .completed, .cancelled, .failed] {
      XCTAssertFalse(phase.isAnimating, "\(phase) must not keep a display link")
    }
  }

  func testACompletedTakeLeavesSlowerThanACancelledOne() {
    XCTAssertGreaterThan(
      VoiceGlowPhase.completed.fadeDuration,
      VoiceGlowPhase.cancelled.fadeDuration
    )
    XCTAssertEqual(
      VoiceGlowPhase.failed.fadeDuration,
      VoiceGlowPhase.cancelled.fadeDuration
    )
    XCTAssertGreaterThan(VoiceGlowPhase.cancelled.fadeDuration, 0, "a blink reads as a glitch")
  }

  func testSilenceBeforeAnySpeechNeverSends() {
    var watcher = VoiceSilenceWatcher()
    var now: TimeInterval = 0
    for _ in 0..<200 {
      XCTAssertFalse(watcher.accept(level: 0, now: now))
      now += 0.1
    }
    XCTAssertFalse(watcher.hasHeardSpeech)
  }

  func testSilenceAfterSpeechSendsOnceTheThresholdPasses() {
    var watcher = VoiceSilenceWatcher(threshold: 2)
    XCTAssertFalse(watcher.accept(level: 0.8, now: 0), "still talking")
    XCTAssertFalse(watcher.accept(level: 0, now: 1.0), "a pause for breath")
    XCTAssertFalse(watcher.accept(level: 0, now: 2.5), "not yet")
    XCTAssertTrue(watcher.accept(level: 0, now: 3.1), "two seconds after the last word")
  }

  func testSpeakingAgainRestartsTheCountdown() {
    var watcher = VoiceSilenceWatcher(threshold: 2)
    _ = watcher.accept(level: 0.8, now: 0)
    _ = watcher.accept(level: 0, now: 1.0)
    XCTAssertFalse(watcher.accept(level: 0.9, now: 1.5), "…and then they carry on")
    XCTAssertFalse(watcher.accept(level: 0, now: 3.0), "silence restarts here, not at 1.0")
    XCTAssertFalse(
      watcher.accept(level: 0, now: 4.5),
      "1.5s after the new last word — the first pause must not count toward this"
    )
    XCTAssertTrue(watcher.accept(level: 0, now: 5.1), "two full seconds after it")
  }

  func testRoomToneDoesNotCountAsTalking() {
    var watcher = VoiceSilenceWatcher(threshold: 1)
    _ = watcher.accept(level: 0.8, now: 0)
    XCTAssertFalse(watcher.accept(level: 0.03, now: 0.2), "a fan")
    XCTAssertTrue(watcher.accept(level: 0.03, now: 1.4), "which never re-armed it")
  }

  func testTheCountdownReportsItsOwnProgress() {
    var watcher = VoiceSilenceWatcher(threshold: 2)
    _ = watcher.accept(level: 0.8, now: 0)
    XCTAssertEqual(watcher.progress(now: 0), 0, "talking is not a countdown")
    _ = watcher.accept(level: 0, now: 1.0)
    XCTAssertEqual(watcher.progress(now: 1.0), 0, accuracy: 0.01)
    XCTAssertEqual(watcher.progress(now: 2.0), 0.5, accuracy: 0.01)
    XCTAssertEqual(watcher.progress(now: 4.0), 1, accuracy: 0.01)
  }

  func testResettingForgetsThatAnythingWasEverSaid() {
    var watcher = VoiceSilenceWatcher(threshold: 1)
    _ = watcher.accept(level: 0.8, now: 0)
    watcher.reset()
    XCTAssertFalse(watcher.hasHeardSpeech)
    XCTAssertFalse(watcher.accept(level: 0, now: 10), "a spent countdown is not inherited")
  }
}
