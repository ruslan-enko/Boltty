import UniformTypeIdentifiers
import AppKit

enum BolttyIcon: String, CaseIterable {
  case plus
  case plusMinus = "plus-minus"
  case xmark
  case check
  case stop
  case eye
  case copy
  case pencil
  case ask
  case speaker
  case mic
  case settings
  case folder
  case gitBranch = "git-branch"
  case lock
  case pin
  case power
  case magnifier
  case reload
  case sync
  case chevronRight = "chevron-right"
  case chevronLeft = "chevron-left"
  case chevronDown = "chevron-down"
  case chevronUp = "chevron-up"
  case chevronsUpDown = "chevrons-up-down"
  case arrowDown = "arrow-down"
  case arrowDownCircle = "arrow-down-circle"
  case arrowUpCircle = "arrow-up-circle"
  case compact
  case expand
  case undo
  case undoCircle = "undo-circle"
  case circle
  case clock
  case circleDashed = "circle-dashed"
  case circleDotted = "circle-dotted"
  case ellipsis
  case checkCircle = "check-circle"
  case warning
  case bellBadge = "bell-badge"
  case bellSlash = "bell-slash"
  case brain
  case doc
  case link
  case terminal
  case keyboard
  case speakingPerson = "speaking-person"
  case region
  case sparkles
  case agent
  case agents
  case slash
  case film
  case photo
  case sort
  case pointerRays = "pointer-rays"
  case code
  case bolt
  case notch
  case hexGrid = "hex-grid"
  case keyReturn = "key-return"
  case keyCommand = "key-command"
  case keyShift = "key-shift"
  case keyOption = "key-option"
  case keyControl = "key-control"
  case keyDelete = "key-delete"
  case keyTab = "key-tab"
  case solidLock = "solid-lock"
  case solidAlert = "solid-alert"
  case solidQuestion = "solid-question"
  case solidPlan = "solid-plan"
  case solidTerminal = "solid-terminal"
  case solidCheck = "solid-check"
  case solidThinking = "solid-thinking"
  case solidMagnifier = "solid-magnifier"
  case solidDoc = "solid-doc"
  case solidFolder = "solid-folder"
  case solidPerson = "solid-person"
  case solidPower = "solid-power"
  case solidArrowUp = "solid-arrow-up"
  case solidArrowDown = "solid-arrow-down"
  case solidLink = "solid-link"
  case solidPencil = "solid-pencil"
  case solidAgent = "solid-agent"
  case solidHourglass = "solid-hourglass"
  case solidClock = "solid-clock"
  case solidStop = "solid-stop"

  static func disclosure(isOpen: Bool) -> BolttyIcon { isOpen ? .chevronDown : .chevronRight }

  func image(size: CGFloat, description: String? = nil) -> NSImage? {
    guard
      let url = Bundle.main.url(forResource: rawValue, withExtension: "svg", subdirectory: "Icons"),
      let image = NSImage(contentsOf: url)
    else {
      assertionFailure("No icon \(rawValue) in Resources/Icons")
      return nil
    }
    image.size = NSSize(width: size, height: size)
    image.isTemplate = true
    image.accessibilityDescription = description
    return image
  }

  /// Drawn whole, for a disc of colour.
  var isSolid: Bool { rawValue.hasPrefix("solid-") }

  /// A stroke 0.4 heavier: on a small disc of colour the plain one is lost.
  func heavyImage(size: CGFloat) -> NSImage? {
    guard let template = image(size: size) else { return nil }
    let made = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
      for turn in 0..<8 {
        let angle = CGFloat(turn) * .pi / 4
        template.draw(
          in: rect.offsetBy(dx: 0.2 * cos(angle), dy: 0.2 * sin(angle)), from: .zero, operation: .sourceOver, fraction: 1)
      }
      return true
    }
    made.isTemplate = true
    return made
  }

  func image(size: CGFloat, nudgedLeft nudge: CGFloat, description: String? = nil) -> NSImage? {
    guard let template = image(size: size) else { return nil }
    let box = NSSize(width: size + nudge * 2, height: size)
    let nudged = NSImage(size: box, flipped: false) { _ in
      template.draw(
        in: NSRect(x: 0, y: 0, width: size, height: size),
        from: .zero, operation: .sourceOver, fraction: 1)
      return true
    }
    nudged.isTemplate = true
    nudged.accessibilityDescription = description
    return nudged
  }

  func image(size: CGFloat, colour: NSColor) -> NSImage? {
    guard let template = image(size: size) else { return nil }
    let box = NSSize(width: size, height: size)
    return NSImage(size: box, flipped: false) { rect in
      template.draw(in: rect, from: .zero, operation: .sourceOver, fraction: colour.alphaComponent)
      colour.withAlphaComponent(1).set()
      rect.fill(using: .sourceAtop)
      return true
    }
  }
}

extension BolttyIcon {
  static func file(_ url: URL, isDirectory: Bool) -> BolttyIcon {
    if isDirectory { return .folder }
    if TurnChanges.typeScript.contains(url.pathExtension.lowercased()) { return .code }
    guard let type = UTType(filenameExtension: url.pathExtension) else { return .doc }
    if type.conforms(to: .image) { return .photo }
    if type.conforms(to: .audiovisualContent) { return .film }
    if type.conforms(to: .sourceCode) || type.conforms(to: .script) { return .code }
    return .doc
  }
}
