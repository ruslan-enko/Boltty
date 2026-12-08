import AppKit
import QuartzCore

enum MotionPreferences {
  static var reduceMotion: Bool {
    if let cached = cachedReduceMotion { return cached }
    let value = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    cachedReduceMotion = value
    startObservingAccessibilityChanges()
    return value
  }

  private nonisolated(unsafe) static var cachedReduceMotion: Bool?
  private nonisolated(unsafe) static var accessibilityObserver: NSObjectProtocol?

  private static func startObservingAccessibilityChanges() {
    guard accessibilityObserver == nil else { return }
    accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
      object: nil,
      queue: .main
    ) { _ in
      refreshReduceMotion()
    }
  }

  @discardableResult
  static func refreshReduceMotion() -> Bool {
    let value = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    cachedReduceMotion = value
    cachedIncreaseContrast = nil
    cachedReduceTransparency = nil
    return value
  }

  static var increaseContrast: Bool {
    if let cached = cachedIncreaseContrast { return cached }
    let value = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    cachedIncreaseContrast = value
    startObservingAccessibilityChanges()
    return value
  }

  static var reduceTransparency: Bool {
    if let cached = cachedReduceTransparency { return cached }
    let value = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    cachedReduceTransparency = value
    startObservingAccessibilityChanges()
    return value
  }

  private nonisolated(unsafe) static var cachedIncreaseContrast: Bool?
  private nonisolated(unsafe) static var cachedReduceTransparency: Bool?

  static let highFrameRateRange = CAFrameRateRange(
    minimum: 80,
    maximum: 120,
    preferred: 120
  )
}

extension CAAnimation {
  @discardableResult
  func preferringHighFrameRate() -> Self {
    preferredFrameRateRange = MotionPreferences.highFrameRateRange
    return self
  }
}

struct SpringParameters {
  var duration: TimeInterval
  var bounce: CGFloat = 0
}

enum Motion {
  static var quick: TimeInterval { 0.12 }
  static var standard: TimeInterval { 0.2 }
  static var emphasizedCurve: CAMediaTimingFunction {
    CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
  }
  static var standardCurve: CAMediaTimingFunction {
    CAMediaTimingFunction(name: .easeOut)
  }

  static var pressSpring: SpringParameters {
    SpringParameters(duration: pressSpringDuration, bounce: pressSpringBounce)
  }
  static var pressSpringDuration: TimeInterval { 0.24 }
  static var pressSpringBounce: CGFloat { 0 }

  static func centredScale(_ scale: CGFloat, size: CGSize) -> CATransform3D {
    let offset = CATransform3DMakeTranslation(
      size.width * (1 - scale) / 2, size.height * (1 - scale) / 2, 0
    )
    return CATransform3DScale(offset, scale, scale, 1)
  }
}

extension Motion {
  static let timeScale: Double = {
    #if DEBUG
    let value = UserDefaults.standard.double(forKey: "boltty.slowMotion")
    return value > 1 ? value : 1
    #else
    return 1
    #endif
  }()

  static var now: CFTimeInterval { CACurrentMediaTime() / timeScale }

  static func scaled(_ interval: TimeInterval) -> TimeInterval { interval * timeScale }

  @MainActor
  static func applyTimeScale(to window: NSWindow?) {
    guard timeScale > 1, let layer = window?.contentView?.layer else { return }
    layer.speed = Float(1 / timeScale)
  }
}

extension MotionPreferences {
  @MainActor
  static func fadeIn(_ view: NSView, over duration: TimeInterval) {
    view.layer?.removeAnimation(forKey: "opacity")
    guard view.window?.isVisible == true else {
      view.alphaValue = 1
      return
    }
    view.alphaValue = 0
    NSAnimationContext.runAnimationGroup { context in
      context.duration = duration
      context.timingFunction = Motion.emphasizedCurve
      view.animator().alphaValue = 1
    }
  }

  @MainActor
  static func fadeAway(_ view: NSView, over duration: TimeInterval) {
    guard view.window?.isVisible == true else {
      view.isHidden = true
      return
    }
    view.isHidden = false
    NSAnimationContext.runAnimationGroup { context in
      context.duration = duration
      context.timingFunction = Motion.emphasizedCurve
      view.animator().alphaValue = 0
    } completionHandler: { [weak view] in
      MainActor.assumeIsolated {
        guard let view, view.alphaValue < 0.01 else { return }
        view.isHidden = true
        view.alphaValue = 1
      }
    }
  }

  @MainActor
  static func crossfade(_ view: NSView, over duration: TimeInterval = Motion.quick) {
    guard !reduceMotion, view.window?.isVisible == true, let layer = view.layer else { return }
    let fade = CATransition()
    fade.type = .fade
    fade.duration = duration
    fade.timingFunction = Motion.emphasizedCurve
    layer.add(fade, forKey: "crossfade")
  }

  @MainActor
  static func popIn(_ view: NSView, from scale: CGFloat = 0.97) {
    fadeIn(view, over: Motion.quick)
    guard !reduceMotion, view.window?.isVisible == true, let layer = view.layer else { return }
    let grow = CABasicAnimation(keyPath: "transform")
    grow.fromValue = NSValue(caTransform3D: Motion.centredScale(scale, size: layer.bounds.size))
    grow.toValue = NSValue(caTransform3D: CATransform3DIdentity)
    grow.duration = Motion.quick
    grow.timingFunction = Motion.emphasizedCurve
    layer.add(grow, forKey: "popIn")
  }

  @MainActor
  static func animate(
    duration: TimeInterval,
    timingName: CAMediaTimingFunctionName = .easeOut,
    changes: () -> Void,
    completion: (@Sendable () -> Void)? = nil
  ) {
    let effective = (reduceMotion || duration <= 0) ? 0 : duration
    NSAnimationContext.runAnimationGroup({ context in
      context.duration = effective
      context.timingFunction = CAMediaTimingFunction(name: timingName)
      context.allowsImplicitAnimation = effective > 0
      changes()
    }, completionHandler: completion)
  }

  @MainActor
  static func springScale(_ layer: CALayer, to scale: CGFloat) {
    let target = Motion.centredScale(scale, size: layer.bounds.size)
    let from = (layer.presentation() ?? layer).transform
    layer.transform = target
    guard !reduceMotion else { return }
    animateSpring(
      on: layer,
      keyPath: "transform",
      from: NSValue(caTransform3D: from),
      to: NSValue(caTransform3D: target),
      spring: Motion.pressSpring
    )
  }

  @MainActor
  static func animateSpring(
    on layer: CALayer,
    keyPath: String,
    from: Any,
    to: Any,
    spring: SpringParameters = Motion.pressSpring,
    completion: (@Sendable () -> Void)? = nil
  ) {
    if reduceMotion {
      if keyPath == "opacity" {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from
        fade.toValue = to
        fade.duration = Motion.standard
        fade.timingFunction = Motion.standardCurve
        fade.preferringHighFrameRate()
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        layer.add(fade, forKey: keyPath)
        CATransaction.commit()
      } else {
        layer.setValue(to, forKeyPath: keyPath)
        completion?()
      }
      return
    }

    let anim = CASpringAnimation(perceptualDuration: spring.duration, bounce: spring.bounce)
    anim.keyPath = keyPath
    anim.fromValue = from
    anim.toValue = to
    anim.fillMode = .forwards
    anim.isRemovedOnCompletion = false
    anim.preferringHighFrameRate()

    CATransaction.begin()
    CATransaction.setAnimationDuration(anim.settlingDuration)
    CATransaction.setCompletionBlock(completion)
    layer.add(anim, forKey: keyPath)
    CATransaction.commit()
  }
}
