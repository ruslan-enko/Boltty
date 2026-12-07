import Foundation

struct AskBolttyTarget: Equatable, Sendable {
  var providerID: String
  var model: ModelSelection?
  var effort: String?
  var readOnly: Bool
}

struct AskBolttyLineup: Equatable {
  var targets: [AskBolttyTarget]
  var note: String?
}

enum AskBolttyConfiguration {
  static func lineup(
    settings: AppSettings,
    candidates: [String],
    chosen: String?,
    routed: ([String]) -> [String],
    isSpent: (String) -> Bool,
    models: [String: [AgentModelOption]]
  ) -> AskBolttyLineup {
    let asked = chosen ?? settings.askBolttyProviderID
    let order = asked == nil && settings.routesAutomatically
      ? routed(candidates)
      : ranked(settings: settings, candidates: candidates, chosen: chosen)
    let spent = order.filter(isSpent)
    let targets = (order.filter { !spent.contains($0) } + spent).map {
      target(for: $0, settings: settings, models: models)
    }
    let wanted = asked ?? (settings.routesAutomatically ? nil : settings.agentPreset?.rawValue)
    var note: String?
    if let wanted, let answering = targets.first?.providerID, wanted != answering, isSpent(wanted),
       let skipped = AgentId(rawValue: wanted), let next = AgentId(rawValue: answering) {
      note = AgentHandOver.sentence(skipped: skipped.displayName, why: .spent, next: next.displayName)
    }
    return AskBolttyLineup(targets: targets, note: note)
  }

  static func fastestEffort(_ options: [AgentEffortOption]) -> String? {
    let values = options.map(\.value)
    return effortOrder.first { values.contains($0) } ?? values.first
  }

  private static let effortOrder = ["low", "minimal", "none", "medium", "high", "xhigh", "max"]

  static func canAnswer(_ capabilities: AgentCapabilities) -> Bool {
    capabilities.contains(.images) || capabilities.contains(.attachments)
  }

  static func resolve(
    settings: AppSettings,
    candidates: [String],
    models: [String: [AgentModelOption]]
  ) -> AskBolttyTarget? {
    ranked(settings: settings, candidates: candidates)
      .first.map { target(for: $0, settings: settings, models: models) }
  }

  static func ranked(settings: AppSettings, candidates: [String], chosen: String? = nil) -> [String] {
    var order: [String] = []
    for id in [chosen, settings.askBolttyProviderID, settings.agentPreset?.rawValue] + candidates.map(Optional.some) {
      guard let id, candidates.contains(id), !order.contains(id) else { continue }
      order.append(id)
    }
    return order
  }

  static func target(
    for providerID: String, settings: AppSettings, models: [String: [AgentModelOption]]
  ) -> AskBolttyTarget {
    let model = providerID == settings.askBolttyProviderID
      ? (models[providerID] ?? []).option(stored: settings.askBolttyModelID)
      : nil
    return AskBolttyTarget(
      providerID: providerID, model: model?.selection,
      effort: fastestEffort(model?.effortOptions ?? []),
      readOnly: settings.askBolttyReadOnly)
  }

  static func isSpent(_ usage: AgentUsage?, now: Date) -> Bool {
    AgentRouting.isSpent(usage, now: now)
  }
}

enum AskBolttyPrompt {
  static let labelByteLimit = 5_000

  static func text(question: String, region: AskBolttyRegion, readOnly: Bool) -> String {
    bracket(region: region, readOnly: readOnly) + question
  }

  static func bracket(region: AskBolttyRegion, readOnly: Bool) -> String {
    let what = region.isWholeScreen ? "their whole screen" : "their screen"
    let screen = region.context.map { "\(what), in \($0)" } ?? what
    let area = region.isWholeScreen
      ? "They asked about the whole screen."
      : "The red outline on it is the area they selected to ask about; the second picture is that area up close. Only the windows in the area and the menu bar are shown: the rest is hidden on purpose, so do not guess at it."
    let pictures = region.isWholeScreen
      ? "Screenshot: \(region.screenPath)."
      : "Screenshots: \(region.screenPath) (the screen), \(region.areaPath) (the area)."
    let areaText = region.isWholeScreen && !region.labels.isEmpty ? nil : region.recognizedText
    let text = areaText.map {
      " The text read off the area:\n<screen-text>\n\($0)\n</screen-text>\n"
    } ?? " "
    let labels = ScreenText.listing(region.labels, byteLimit: labelByteLimit, near: region.area).map {
      "The words read off the first picture, one line each as x1 y1 x2 y2 (0 to 1000, as below) then the words:\n<screen-labels>\n\($0)</screen-labels>\n"
    } ?? ""
    let tools = readOnly
      ? "Answer from what you see: do not run commands or change anything. If they ask you to change something, say in one sentence that for now you can only look, and that “Can make changes” in Settings › Ask Boltty lets you. You may search the web when the question needs it, and give the link. If the pictures did not come with this message, open the screenshot files to look at them; those reads are allowed."
      : "Answer from what you see — if the pictures did not come with this message, open the screenshot files first; search the web when the question needs it. When they clearly ask you to do something, do it without saying what you are about to do: run the commands or change the files, then say in one sentence what you did. Otherwise change nothing."
    let place = region.finderPlace.map { place in
      let selected = place.selected.isEmpty
        ? "" : " Selected in it: \(place.selected.joined(separator: ", "))."
      return "The area is over the Finder folder \(place.folder), which is what “here” means.\(selected) "
    } ?? (region.isOverUnreadFinder
      ? "The area is over Finder, but which folder it shows could not be read: ask them rather than guess. "
      : "")
    return """
      [Talk: the person asked this about their screen. The first picture is \(screen); \
      \(area) \(pictures)\(text)\(labels)\(place)\
      Your answer is shown beside them, and may be read aloud: one or two short sentences, \
      never more, in the language they asked in, no markdown, no lists, no code, one step at \
      a time; a link goes in as it is. \
      To show them where something is, put <point x="…" y="…" text="…" label="…"/> right before \
      the sentence that names it: x and y from 0 to 1000 across the first picture (0 0 is its top \
      left), at the centre of that thing; the tag is not read aloud. When the thing has words on it \
      or beside it in <screen-labels>, give them as text, exactly as listed (a word or a few from \
      one line): Boltty puts the point on those words. At most one per sentence, none when nothing \
      on the screen is meant. \
      When doing what they ask takes three steps or more, do not squeeze it into two sentences: \
      give each step as one short sentence right after its own <step text="…" x="…" y="…"/>, in \
      order, up to eight. text is the words on what to click, as they will read on the screen, \
      even for something that shows only after an earlier step (a menu's item, a dialog's \
      button); x and y only when it is on the first picture. Boltty shows one step at a time, \
      finds its words on the screen as it is then, and moves on when they click. One sentence \
      before the first step may say what the steps do. \
      To show more, draw, in the same 0 to 1000, right before the sentence it illustrates: \
      <circle x="…" y="…" r="…" label="…"/> round something (r in the across scale), \
      <box x1="…" y1="…" x2="…" y2="…" label="…"/>, <arrow x1="…" y1="…" x2="…" y2="…" label="…"/> \
      from the first point to the second, <line x1="…" y1="…" x2="…" y2="…"/>, \
      <path d="M x y L x y Q cx cy x y C … Z"/> for any outline, <label x="…" y="…" text="…"/>. \
      For something that is not on the screen — a figure, a diagram, how a layout could be — \
      draw it on a board beside you instead: <board>those same tags, 0 to 1000 across a \
      square</board>. Keep labels to a few words; write formulas in plain Unicode \
      (a² + b² = c², ∠ABC = 90°). Draw only when it helps; most answers need none. \(tools)]


      """
  }
}

struct AskBolttyRegion: Equatable, Sendable {
  var screenPath: String
  var areaPath: String
  var context: String?
  var recognizedText: String?
  var isWholeScreen: Bool
  var finderPlace: FinderPlace? = nil
  var isOverUnreadFinder = false
  var labels: [ScreenText] = []
  var area: CGRect? = nil
}
