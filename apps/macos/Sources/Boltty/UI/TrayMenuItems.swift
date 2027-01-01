import AppKit

/// The part of the menu bar's menu that says what goes on, read again while the menu is open.
@MainActor
final class TrayMenuItems: NSObject {
  enum Action: Equatable {
    case chat(UUID), chats, panel, upNext
    case notchIsland(Bool)
  }

  private enum Row: Hashable {
    case chat(UUID), more, afterChats, panel, upNext, notch, foot
  }

  var reads: () -> TrayMenu = { TrayMenu() }
  /// The chord that opens the panel now, as its keys are written.
  var launchKey: () -> String? = { nil }
  var onAction: (Action) -> Void = { _ in }

  private weak var menu: NSMenu?
  private var rows: [Row] = []
  private var items: [Row: NSMenuItem] = [:]
  private var ticker: Timer?

  func fill(_ menu: NSMenu) {
    self.menu = menu
    rows = []
    items = [:]
    sync()
  }

  // An open menu holds the run loop in its tracking mode, where a publisher does not deliver.
  func open() {
    sync()
    let ticker = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.sync(isOpen: true) }
    }
    RunLoop.main.add(ticker, forMode: .common)
    self.ticker = ticker
  }

  func close() {
    ticker?.invalidate()
    ticker = nil
  }

  /// The rows hold while the menu is open and only what they say changes: a row come or gone would
  /// put another under the pointer.
  func sync(isOpen: Bool = false) {
    guard let menu else { return }
    let says = reads()
    var next: [Row] = says.chats.map { .chat($0.id) }
    if says.more > 0 { next.append(.more) }
    if !next.isEmpty { next.append(.afterChats) }
    next.append(.panel)
    if says.hasUpNext { next.append(.upNext) }
    next += [.notch, .foot]

    let now = Date()
    for chat in says.chats where !isOpen || rows.contains(.chat(chat.id)) {
      let item = item(.chat(chat.id)) { TrayChatItem() } as? TrayChatItem
      item?.show(chat, now: now, animated: isOpen)
      item?.handler = { [weak self] in self?.onAction(.chat(chat.id)) }
    }
    if says.more > 0 {
      let more = String(
        localized: "\(says.more) More…",
        comment: "Last under the chats in the menu bar's menu: how many more there are; opens the list")
      action(.more, more, icon: .ellipsis) { .chats }
    }
    action(.panel, String(localized: "Open Boltty AI"), icon: .ask, end: launchKey().map { .init(string: $0) }) { .panel }
    if says.hasUpNext {
      action(.upNext, HistoryPage.upNext.title, icon: .clock, end: says.nextRun(now: now).map { .init(string: $0) }) { .upNext }
    }
    let island = action(
      .notch, Self.islandTitle, icon: .notch, end: says.showsNotchIsland ? TrayRow.check : nil
    ) { .notchIsland(!says.showsNotchIsland) }
    island.setAccessibilityLabel("\(Self.islandTitle), \(Self.words(isOn: says.showsNotchIsland))")
    for row in [Row.afterChats, .foot] { _ = item(row) { .separator() } }

    guard !isOpen, next != rows else { return }
    for (row, item) in items where item.menu === menu {
      menu.removeItem(item)
      if !next.contains(row) { items[row] = nil }
    }
    for (index, row) in next.enumerated() { items[row].map { menu.insertItem($0, at: index) } }
    rows = next
  }

  private static func words(isOn: Bool) -> String {
    isOn ? String(localized: "On")
      : String(localized: "automation.off", defaultValue: "Off", comment: "VoiceOver: a switch in the menu bar's menu is off")
  }

  private static var islandTitle: String {
    NotchSampleView.hasNotch
      ? String(localized: "Show Agents by the Notch") : String(localized: "Show Agents in the Menu Bar")
  }

  private func item(_ row: Row, make: () -> NSMenuItem) -> NSMenuItem {
    if let item = items[row] { return item }
    let item = make()
    items[row] = item
    return item
  }

  @discardableResult
  private func action(
    _ row: Row, _ title: String, icon: BolttyIcon, end: NSAttributedString? = nil, _ act: @escaping () -> Action
  ) -> NSMenuItem {
    let item = item(row) { TrayActionItem() }
    if item.image == nil { item.image = TrayRow.icon(icon) }
    (item as? TrayActionItem)?.show(title, end: end)
    (item as? TrayActionItem)?.handler = { [weak self] in self?.onAction(act()) }
    return item
  }
}

@MainActor
class TrayActionItem: NSMenuItem {
  var handler: () -> Void = {}
  private var words: NSAttributedString?

  init() {
    super.init(title: "", action: #selector(fire), keyEquivalent: "")
    target = self
    if #available(macOS 27, *) { preferredImageVisibility = .visible }
  }

  @available(*, unavailable)
  required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  /// The words at the row's end are in secondary ink, where the system would put them on a badge.
  func show(_ name: String, end: NSAttributedString? = nil) {
    let next = TrayRow.words(name, end: end)
    guard next != words else { return }
    words = next
    attributedTitle = next
    setAccessibilityLabel([name, end?.string ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
  }

  @objc private func fire() { handler() }
}

/// A chat in the menu: its state as a ring in the icons' column, turning into the next as it changes.
final class TrayChatItem: TrayActionItem {
  private var look: TrayRow.Ring?
  private var turn: TrayRingTurn?
  /// On the menu's own highlight, the person's accent, which would swallow a ring of its hue.
  var isLit = false {
    didSet {
      guard isLit != oldValue, let look else { return }
      turn = nil
      image = TrayRow.ring(from: look, to: look, at: 1, isLit: isLit)
    }
  }

  func show(_ chat: TrayMenu.Chat, now: Date, animated: Bool) {
    let word = chat.word(now: now)
    show(chat.title, end: .init(string: word))
    toolTip = [chat.agent.displayName, chat.says].filter { !$0.isEmpty }.joined(separator: "\n")
    setAccessibilityLabel([chat.title, chat.agent.displayName, word, chat.says].filter { !$0.isEmpty }.joined(separator: ", "))
    draw(TrayRow.Ring(tone: chat.ring.tone, share: chat.ring.drawn(now: now), sign: chat.ring.icon), animated: animated)
  }

  private func draw(_ next: TrayRow.Ring, animated: Bool) {
    guard next != look else { return }
    let old = look, isLit = isLit
    look = next
    turn = nil
    guard animated, let old, !MotionPreferences.reduceMotion else {
      image = TrayRow.ring(from: next, to: next, at: 1, isLit: isLit)
      return
    }
    turn = TrayRingTurn { [weak self] place in
      self?.image = TrayRow.ring(from: old, to: next, at: place, isLit: isLit)
    }
  }
}

/// One ring's way to its next look, 0 to 1, going on while the menu tracks.
@MainActor
private final class TrayRingTurn {
  private static let lasts: TimeInterval = 0.35

  private var timer: Timer?

  init(draw: @escaping @MainActor (Double) -> Void) {
    let start = Motion.now
    let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        let passed = min(1, (Motion.now - start) / Self.lasts)
        draw(1 - pow(1 - passed, 3))
        if passed >= 1 { self?.timer?.invalidate() }
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  isolated deinit { timer?.invalidate() }
}

/// One grid for every row: a mark, the name, and a word at the end.
@MainActor
enum TrayRow {
  /// A ring where there is a share to say, else a disc with the sign on it.
  struct Ring: Equatable {
    var tone: RingTone
    var share: Double?
    var sign: BolttyIcon
  }

  private static let width: CGFloat = 250
  private static let mark: CGFloat = 16
  /// A row is as high as its picture and 6 more, so every picture is this high.
  private static let height: CGFloat = 22
  private static let ringSide: CGFloat = 14
  private static let signSide: CGFloat = 11
  private static let ringLine: CGFloat = 2.5
  private static let gap: CGFloat = 16
  private static let font = NSFont.menuFont(ofSize: 0)

  static func icon(_ icon: BolttyIcon) -> NSImage {
    let drawn = icon.image(size: mark)
    let image = picture { drawn?.draw(in: $0) }
    image.isTemplate = true
    return image
  }

  static let check: NSAttributedString = {
    let drawn = BolttyIcon.check.image(size: 14), size = NSSize(width: 14, height: 14)
    let ink = NSImage(size: size, flipped: false) { rect in
      drawn?.draw(in: rect)
      NSColor.secondaryLabelColor.set()
      rect.fill(using: .sourceIn)
      return true
    }
    let mark = NSTextAttachment()
    mark.image = ink
    mark.bounds = CGRect(origin: CGPoint(x: 0, y: -2), size: size)
    return NSAttributedString(attachment: mark)
  }()

  static func ring(from: Ring, to: Ring, at place: Double, isLit: Bool) -> NSImage {
    let (old, new) = (RingInk.of(from.tone).fill, RingInk.of(to.tone).fill)
    let ink = isLit ? NSColor.white : from.tone == to.tone ? new : OklabGradient.mix(old, new, place)
    return picture { rect in
      if let start = from.share, let end = to.share {
        return drawRing(start + (end - start) * place, ink, in: rect, isLit: isLit)
      }
      for (look, shade) in from == to ? [(to, 1)] : [(from, 1 - place), (to, place)] where shade > 0.01 {
        NSGraphicsContext.current?.cgContext.setAlpha(shade)
        if let share = look.share {
          drawRing(share, ink, in: rect, isLit: isLit)
        } else {
          drawSign(look, ink, in: rect, isLit: isLit)
        }
      }
    }
  }

  private static func drawRing(_ share: Double, _ ink: NSColor, in rect: NSRect, isLit: Bool) {
    SegmentedUsageMeter.drawRing(
      center: NSPoint(x: rect.midX, y: rect.midY), radius: (ringSide - ringLine) / 2, stroke: ringLine, flipped: false,
      share: share, fill: ink, track: isLit ? .white.withAlphaComponent(0.3) : RingInk.idle.track)
  }

  private static func drawSign(_ look: Ring, _ ink: NSColor, in rect: NSRect, isLit: Bool) {
    ink.setFill()
    NSBezierPath(ovalIn: rect).fill()
    let box = NSRect(x: 0, y: 0, width: signSide, height: signSide), drawn = RingBadge.image(of: look.sign, side: signSide)
    let mark = NSImage(size: box.size, flipped: false) { rect in
      drawn?.draw(in: rect)
      (isLit ? NSColor.black : RingInk.of(look.tone).onFill).setFill()
      rect.fill(using: .sourceIn)
      return true
    }
    mark.draw(in: rect.insetBy(dx: (rect.width - signSide) / 2, dy: (rect.height - signSide) / 2))
  }

  private static func picture(_ draw: @escaping (NSRect) -> Void) -> NSImage {
    NSImage(size: NSSize(width: mark, height: height), flipped: false) { rect in
      draw(NSRect(x: 0, y: (rect.height - mark) / 2, width: mark, height: mark))
      return true
    }
  }

  static func words(_ name: String, end: NSAttributedString?, width: CGFloat = width) -> NSAttributedString {
    let line = NSMutableParagraphStyle()
    line.tabStops = [NSTextTab(textAlignment: .right, location: width)]
    let last = NSMutableAttributedString(attributedString: end ?? NSAttributedString())
    last.addAttributes([.font: font, .foregroundColor: NSColor.secondaryLabelColor], range: NSRange(location: 0, length: last.length))
    let room = width - (last.length > 0 ? ceil(last.size().width) + gap : 0)
    let row = NSMutableAttributedString(string: fitted(name, width: room) + "\t", attributes: [.font: font])
    row.append(last)
    row.addAttribute(.paragraphStyle, value: line, range: NSRange(location: 0, length: row.length))
    return row
  }

  /// A menu is as wide as its longest row, so a name ends where it would make the menu wider.
  static func fitted(_ text: String, width: CGFloat) -> String {
    func measure(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }
    guard measure(text) > width else { return text }
    var kept = String(text.prefix(120))
    while !kept.isEmpty, measure(kept + "…") > width { kept.removeLast() }
    return kept.trimmingCharacters(in: .whitespaces) + "…"
  }
}
