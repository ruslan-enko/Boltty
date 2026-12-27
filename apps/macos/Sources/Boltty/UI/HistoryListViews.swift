import AppKit

enum HistoryListMetrics {
  static let stripTopInset: CGFloat = 14
  static let stripHeight: CGFloat = 36
  static let stripPadding: CGFloat = 3
  static let stripGap: CGFloat = 3
  static let tabHeight: CGFloat = 30
  static let tabRing: CGFloat = 24
  static let tabRingLine: CGFloat = 2.5
  static let tabCount: CGFloat = 20
  static let tabIcon: CGFloat = 18
  static let tabRingIcon: CGFloat = 13
  static let tabNameGap: CGFloat = 8
  static let tabNameTrailing: CGFloat = 14
  static let stripBottomGap: CGFloat = 2
  static var stripAreaHeight: CGFloat { stripTopInset + stripHeight + stripBottomGap }

  static let suggestionTilesGap: CGFloat = 20
  static let suggestionWhenGap: CGFloat = 3
  static let suggestionTilePadding: CGFloat = 8
  /// Under this a tile's words go a size down, or its schedule and long names would not fit.
  static let suggestionNarrow: CGFloat = 145
  static let suggestionRowGap: CGFloat = 12

  static let cardCorner: CGFloat = 30
  static let cardPaddingX: CGFloat = 16
  static let cardPaddingTop: CGFloat = 16
  static let cardPaddingBottom: CGFloat = 14
  static let cardGap: CGFloat = 10
  static let cardSpacing: CGFloat = 8
  static let cardTitleLine: CGFloat = 19
  static let cardChatLine: CGFloat = 16
  static let ringColumnInset: CGFloat = 15
  static let ringTextLeading: CGFloat = 90
  static let ringRowHeight: CGFloat = 78
  static let figureGap: CGFloat = 16
  static let switchGap: CGFloat = 18
  static let commandLineHeight: CGFloat = 19
  static let commandMaxLines = 3
  static let questionMaxLines = 2
  static var buttonHeight: CGFloat { AgentPaletteMetrics.signalButtonHeight }
  static var buttonGap: CGFloat { AgentPaletteMetrics.signalButtonGap }
  static let restFace: CGFloat = 104
  static let restFaces: CGFloat = 300
  static let restLean: CGFloat = 0.74
  static let restTitleGap: CGFloat = 20
}

@MainActor
func historyLabel(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, colour: NSColor = PaletteInk.primary) -> NSTextField {
  let field = NSTextField(labelWithString: text)
  field.font = roundedAppFont(size: size, weight: weight)
  field.textColor = colour
  field.lineBreakMode = .byTruncatingTail
  field.maximumNumberOfLines = 1
  return field
}

// MARK: - Now card

/// A chat that waits for the person, answerable from the list where that is safe: a permission
/// whose command fits in three lines, or a question whose few options say everything. Anything
/// else opens the chat.
@MainActor
final class HistoryNowCardView: NSView {
  private typealias H = HistoryListMetrics

  var onAnswer: ((CardAnswer) -> Void)?
  var onOpen: (() -> Void)?
  var onHover: (() -> Void)?
  var isChosen = false {
    didSet { if isChosen != oldValue { cardLayer.paint(isChosen ? SignalInk.groundLit : SignalInk.ground) } }
  }

  let item: BolttyAISessionItem
  let question: AgentQuestion?
  private let face: ChatRingFaceView
  private let title: NSTextField
  private let chat: NSTextField
  private let command = NSTextField(wrappingLabelWithString: "")
  private let cardLayer = CALayer()
  private let ink = SignalInk(.waiting)
  private var buttons: [GlassPillLabelButton] = []
  private var actions: [() -> Void] = []
  private var trackingArea: NSTrackingArea?

  override var isFlipped: Bool { true }

  init(item: BolttyAISessionItem, question: AgentQuestion?, takesCommandReturn: Bool) {
    self.item = item
    self.question = question
    face = ChatRingFaceView(build: .now, identity: item.id)
    title = NSTextField(wrappingLabelWithString: Self.titleText(for: question, chat: item.title))
    chat = historyLabel(question == nil ? Self.stateWords(for: nil) : item.title,
                 size: AgentPaletteMetrics.typeMeta, colour: PaletteInk.secondary)
    super.init(frame: .zero)
    wantsLayer = true
    cardLayer.paint(SignalInk.ground)
    layer?.addSublayer(cardLayer)
    chat.textColor = SignalInk.detail
    addSubview(face)
    face.show(ChatRing.of(item), agent: item.agent, animated: false)
    title.font = Self.titleFont
    title.textColor = ink.accent
    title.maximumNumberOfLines = H.questionMaxLines
    title.lineBreakMode = .byWordWrapping
    title.cell?.truncatesLastVisibleLine = true
    title.isSelectable = false
    addSubview(title)
    addSubview(chat)
    if let words = Self.commandText(for: question) {
      command.stringValue = words
      command.font = Self.commandFont
      command.textColor = SignalInk.words
      command.maximumNumberOfLines = H.commandMaxLines
      command.lineBreakMode = .byWordWrapping
      command.isSelectable = false
      addSubview(command)
    }
    makeButtons(takesCommandReturn: takesCommandReturn)
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel("\(item.title), \(Self.stateWords(for: question))")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  // MARK: What it says

  private static var titleFont: NSFont { roundedAppFont(size: AgentPaletteMetrics.typeSecondary, weight: .medium) }
  private static var commandFont: NSFont {
    NSFont.monospacedSystemFont(ofSize: AgentPaletteMetrics.typeMeta, weight: .regular)
  }

  static func stateWords(for question: AgentQuestion?) -> String {
    switch question?.kind {
    case .permission?:
      String(localized: "history.now.permission", defaultValue: "Needs your approval",
             comment: "State on a Now card whose agent asks to run something")
    case .plan?:
      String(localized: "history.now.plan", defaultValue: "Plan ready",
             comment: "State on a Now card whose agent waits for its plan to be approved")
    case .question?, nil:
      String(localized: "history.now.question", defaultValue: "Has a question",
             comment: "State on a Now card whose agent asks the person a question")
    }
  }

  static func titleText(for question: AgentQuestion?, chat: String) -> String {
    switch question?.kind {
    case .plan?: stateWords(for: question)
    case .permission?, .question?: question?.prompt ?? chat
    case nil: chat
    }
  }

  static func commandText(for question: AgentQuestion?) -> String? {
    guard let question, question.kind == .permission, let detail = question.detail, !detail.isEmpty else { return nil }
    return detail
  }

  /// Nobody allows what they cannot read whole: past three lines the command stays in the chat.
  static func commandFits(_ question: AgentQuestion, width: CGFloat) -> Bool {
    commandText(for: question).map {
      lines(of: $0, font: commandFont, width: textWidth(width)) <= H.commandMaxLines
    } ?? true
  }

  private static func textWidth(_ width: CGFloat) -> CGFloat {
    width - 2 * AgentPaletteMetrics.resultsRowHorizontalInset - H.ringTextLeading - H.cardPaddingX
  }

  private static func lines(of text: String, font: NSFont, width: CGFloat) -> Int {
    guard width > 0 else { return 1 }
    let height = (text as NSString).boundingRect(
      with: NSSize(width: width, height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin], attributes: [.font: font]).height
    return max(1, Int((height / NSLayoutManager().defaultLineHeight(for: font)).rounded()))
  }

  private struct Heights {
    var title: CGFloat
    var command: CGFloat
    var card: CGFloat
  }

  private static func heights(for question: AgentQuestion?, chat: String, width: CGFloat) -> Heights {
    let room = textWidth(width)
    let titleLines = min(H.questionMaxLines, lines(of: titleText(for: question, chat: chat), font: titleFont, width: room - 4))
    let title = CGFloat(titleLines) * H.cardTitleLine
    let command = commandText(for: question).map { words in
      CGFloat(min(H.commandMaxLines, lines(of: words, font: commandFont, width: room))) * H.commandLineHeight
    } ?? 0
    let text = title + H.cardChatLine + (command > 0 ? H.cardGap + command : 0) + H.cardGap + H.buttonHeight
    let inside = max(ChatRingFaceView.Build.now.size.height, text)
    return Heights(title: title, command: command, card: H.cardPaddingTop + inside + H.cardPaddingBottom)
  }

  /// The card's height at this width, so the list can place it before it is made.
  static func height(for question: AgentQuestion?, chat: String, width: CGFloat) -> CGFloat {
    heights(for: question, chat: chat, width: width).card + H.cardSpacing
  }

  // MARK: Buttons

  private func makeButtons(takesCommandReturn: Bool) {
    let answerInChat = String(localized: "history.now.answerInChat", defaultValue: "Answer in Chat…",
                              comment: "Opens the chat to answer a question that can't be answered from the list")
    guard let question else {
      addButton(String(localized: "history.now.open", defaultValue: "Open Chat", comment: "Opens the chat a Now card is about"),
                asks: true) { [weak self] in self?.onOpen?() }
      return
    }
    switch question.kind {
    case .permission:
      addButton(String(localized: "Deny")) { [weak self] in
        self?.onAnswer?(.permission(.reject))
      }
      let allow = addButton(String(localized: "Allow Once"), asks: true) { [weak self] in
        self?.onAnswer?(.permission(.once))
      }
      if takesCommandReturn {
        allow.keyEquivalent = "\r"
        allow.keyEquivalentModifierMask = [.command]
        allow.toolTip = allow.title
        allow.helpShortcut = "⌘↵"
      }
      allow.identifier = NSUserInterfaceItemIdentifier("allow")
    case .question where question.answersAtAGlance:
      for option in question.options {
        addButton(option.label) { [weak self] in
          guard let self, let answer = question.answer(choosing: [option.value]) else { return }
          self.onAnswer?(answer)
        }
      }
    case .question:
      addButton(answerInChat, asks: true) { [weak self] in self?.onOpen?() }
    case .plan:
      addButton(String(localized: "history.now.reviewPlan", defaultValue: "Review Plan", comment: "Opens the chat to review an agent's plan"),
                asks: true) { [weak self] in self?.onOpen?() }
    }
  }

  @discardableResult
  private func addButton(_ title: String, asks: Bool = false, action: @escaping () -> Void) -> GlassPillLabelButton {
    let button = GlassPillLabelButton(frame: .zero)
    button.title = title
    button.signal = ink
    button.isPrimary = asks
    button.tag = actions.count
    button.target = self
    button.action = #selector(pressButton(_:))
    actions.append(action)
    buttons.append(button)
    addSubview(button)
    return button
  }

  @objc private func pressButton(_ sender: NSButton) {
    guard actions.indices.contains(sender.tag) else { return }
    actions[sender.tag]()
  }

  // MARK: Layout

  override func layout() {
    super.layout()
    let inset = AgentPaletteMetrics.resultsRowHorizontalInset
    let card = NSRect(x: inset, y: 0, width: max(0, bounds.width - inset * 2),
                      height: max(0, bounds.height - H.cardSpacing))
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    cardLayer.frame = card
    cardLayer.applyPaletteCorner(radius: H.cardCorner)
    CATransaction.commit()
    let heights = Self.heights(for: question, chat: item.title, width: bounds.width)
    face.frame = NSRect(origin: CGPoint(x: card.minX + H.ringColumnInset, y: card.minY + H.cardPaddingTop), size: face.build.size)
    let left = card.minX + H.ringTextLeading, right = card.maxX - H.cardPaddingX
    var y = card.minY + H.cardPaddingTop
    title.frame = title.frame(forAlignmentRect: NSRect(x: left, y: y, width: right - left, height: heights.title))
    y += heights.title
    chat.frame = chat.frame(forAlignmentRect: NSRect(x: left, y: y, width: right - left, height: H.cardChatLine))
    y += H.cardChatLine
    if heights.command > 0 {
      command.frame = command.frame(
        forAlignmentRect: NSRect(x: left, y: y + H.cardGap, width: right - left, height: heights.command))
    }
    if let question, question.kind == .permission, !Self.commandFits(question, width: bounds.width) {
      // Too long to read here: Allow gives way to opening the chat.
      for button in buttons where button.identifier?.rawValue == "allow" {
        button.title = String(localized: "history.now.review", defaultValue: "Review in Chat",
                              comment: "Replaces Allow when the command is too long to read on a Now card")
        button.keyEquivalent = ""
        actions[button.tag] = { [weak self] in self?.onOpen?() }
      }
    }
    var x = right
    for button in buttons.reversed() {
      let width = button.intrinsicContentSize.width
      button.frame = NSRect(x: x - width, y: card.maxY - H.cardPaddingBottom - H.buttonHeight, width: width, height: H.buttonHeight)
      x -= width + H.buttonGap
    }
  }


  func tick() { face.tick() }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea { removeTrackingArea(trackingArea) }
    let area = NSTrackingArea(
      rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect], owner: self)
    addTrackingArea(area)
    trackingArea = area
  }

  override func mouseEntered(with event: NSEvent) { onHover?() }
  override func mouseMoved(with event: NSEvent) { onHover?() }

  override func resetCursorRects() { addCursorRect(cardLayer.frame, cursor: .pointingHand) }

  override func mouseDown(with event: NSEvent) {}

  override func mouseUp(with event: NSEvent) {
    if cardLayer.frame.contains(convert(event.locationInWindow, from: nil)) { onOpen?() }
  }
}

// MARK: - Messages

/// One quiet sentence for a page with nothing on it.
@MainActor
/// The Now page with nothing on it: the agents asleep, leaning on one another. One under the pointer looks up.
final class HistoryRestPage: NSView, FillsResultsViewport {
  private typealias H = HistoryListMetrics
  private static let dozesOff = 1.2

  let agents: [AgentId]
  private let faces: [MascotNSView]
  private let title = historyLabel(
    String(localized: "history.now.empty", defaultValue: "Nothing needs you right now",
           comment: "The Now page with nothing waiting, working or unread"),
    size: AgentPaletteMetrics.typePrimary, weight: .medium)

  override var isFlipped: Bool { true }

  init(_ agents: [AgentId]) {
    self.agents = agents
    faces = agents.map { agent in
      let face = MascotNSView(conversationID: UUID(), look: MascotLook.face(for: agent))
      face.stand(as: .sleeping)
      face.reduceMotion = MotionPreferences.reduceMotion
      face.setAccessibilityElement(false)
      return face
    }
    super.init(frame: .zero)
    let hug = heightAnchor.constraint(equalToConstant: 0)
    hug.priority = .defaultLow
    NSLayoutConstraint.activate([
      heightAnchor.constraint(greaterThanOrEqualToConstant: H.restFace + H.restTitleGap * 2), hug,
    ])
    title.alignment = .center
    faces.reversed().forEach(addSubview)
    addSubview(title)
    addTrackingArea(NSTrackingArea(
      rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layout() {
    super.layout()
    let count = CGFloat(faces.count)
    let side = min(H.restFace, (H.restFaces / (1 + max(0, count - 1) * H.restLean)).rounded())
    let words = ceil(title.intrinsicContentSize.height)
    let top = max(0, ((bounds.height - side - H.restTitleGap - words) / 2).rounded())
    let wide = side * (1 + max(0, count - 1) * H.restLean)
    for (index, face) in faces.enumerated() {
      face.frame = NSRect(
        x: ((bounds.width - wide) / 2 + CGFloat(index) * side * H.restLean).rounded(), y: top, width: side, height: side)
    }
    title.frame = NSRect(x: 0, y: top + side + H.restTitleGap, width: bounds.width, height: words)
  }

  override func mouseMoved(with event: NSEvent) { look(at: convert(event.locationInWindow, from: nil)) }
  override func mouseEntered(with event: NSEvent) { look(at: convert(event.locationInWindow, from: nil)) }
  override func mouseExited(with event: NSEvent) { look(at: nil) }

  private func look(at point: NSPoint?) {
    let woken = point.flatMap { point in faces.first { $0.frame.insetBy(dx: $0.frame.width * 0.12, dy: 0).contains(point) } }
    for face in faces {
      if face === woken {
        face.emotion = .curious
      } else if face.emotion == .curious {
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.scaled(Self.dozesOff)) { [weak self, weak face] in
          guard let self, let face, self.woken !== face else { return }
          face.emotion = .sleeping
        }
      }
    }
    self.woken = woken
  }
  private weak var woken: MascotNSView?
}

/// A switch of Boltty's own: the system's takes the person's accent, and an automation that is on
/// wears Boltty's (BRAND.md).
@MainActor
final class HistorySwitch: NSView {
  static let size = NSSize(width: 38, height: 22)
  var onFlip: ((Bool) -> Void)?
  private(set) var isOn = false
  private let track = CALayer()
  private let knob = CALayer()
  private var isHovered = false { didSet { renderTrack(animated: true) } }
  private var trackingArea: NSTrackingArea?

  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.addSublayer(track)
    knob.backgroundColor = NSColor.white.cgColor
    knob.shadowColor = NSColor.black.cgColor
    knob.shadowOpacity = 0.25
    knob.shadowRadius = 1.5
    knob.shadowOffset = CGSize(width: 0, height: -0.5)
    layer?.addSublayer(knob)
    setAccessibilityElement(true)
    setAccessibilityRole(.checkBox)
    setAccessibilitySubrole(.switch)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func setOn(_ on: Bool, animated: Bool) {
    guard on != isOn || track.backgroundColor == nil else { return }
    isOn = on
    setAccessibilityValue(on ? 1 : 0)
    renderTrack(animated: animated)
    placeKnob(animated: animated)
  }

  private var trackColour: NSColor {
    if isOn { return isHovered ? BolttyBrand.accentHover : BolttyBrand.accent }
    return isHovered ? PaletteInk.fill : PaletteInk.secondaryFill
  }

  private func renderTrack(animated: Bool) {
    CATransaction.begin()
    CATransaction.setDisableActions(!animated || MotionPreferences.reduceMotion)
    CATransaction.setAnimationDuration(Motion.quick)
    track.paint(trackColour)
    CATransaction.commit()
  }

  private func placeKnob(animated: Bool) {
    let inset: CGFloat = 2
    let side = bounds.height - inset * 2
    guard side > 0 else { return }
    let x = isOn ? bounds.width - inset - side : inset
    CATransaction.begin()
    CATransaction.setDisableActions(!animated || MotionPreferences.reduceMotion)
    CATransaction.setAnimationDuration(Motion.quick)
    CATransaction.setAnimationTimingFunction(Motion.standardCurve)
    knob.frame = NSRect(x: x, y: inset, width: side, height: side)
    CATransaction.commit()
  }

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    track.frame = bounds
    track.applyPaletteCorner(radius: bounds.height / 2)
    knob.cornerRadius = (bounds.height - 4) / 2
    CATransaction.commit()
    placeKnob(animated: false)
    renderTrack(animated: false)
  }

  func flip() {
    setOn(!isOn, animated: true)
    onFlip?(isOn)
  }

  override func mouseDown(with event: NSEvent) {}

  override func mouseUp(with event: NSEvent) {
    if bounds.contains(convert(event.locationInWindow, from: nil)) { flip() }
  }

  override func keyDown(with event: NSEvent) {
    if event.charactersIgnoringModifiers == " " { flip() } else { super.keyDown(with: event) }
  }

  override func accessibilityPerformPress() -> Bool {
    flip()
    return true
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea { removeTrackingArea(trackingArea) }
    let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .cursorUpdate, .inVisibleRect],
                              owner: self, userInfo: nil)
    addTrackingArea(area)
    trackingArea = area
  }

  override func mouseEntered(with event: NSEvent) { isHovered = true }
  override func mouseExited(with event: NSEvent) {
    isHovered = false
    NSCursor.arrow.set()
  }

  override func cursorUpdate(with event: NSEvent) {
    guard !AppDelegate.isHostingUnitTests else { return }
    NSCursor.pointingHand.set()
  }
}

extension HistorySwitch: KeyStopping {
  var keyStops: [KeyStop] { [KeyStop(self)] }
}
