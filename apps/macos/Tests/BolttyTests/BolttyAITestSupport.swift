import Combine
import XCTest
@testable import Boltty

func makeTestFolders(_ paths: String...) throws {
  for path in paths {
    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
  }
}

@MainActor
final class FakeBolttyAIConversations: BolttyAIConversations {
  private(set) var startedPrompts: [String] = []
  private(set) var startedIdentities: [(id: UUID, providerID: String)] = []
  private(set) var followUps: [(prompt: String, id: UUID)] = []
  private(set) var answered: [(question: AgentQuestion, answer: CardAnswer)] = []
  private(set) var observed: Set<UUID> = []
  private(set) var startedDirectories: [String] = []
  private(set) var directoryChanges: [(id: UUID, path: String)] = []
  var inheritedDirectory = "/tmp"
  var plannedProvider: String? = AgentId.opencode.rawValue
  private(set) var queued: [UUID: String] = [:]
  private(set) var queuedPictures: [UUID: [ConversationAttachment]] = [:]
  private var queuedDrafts: [UUID: PromptDraft] = [:]
  private(set) var sentRequests: [String] = []
  private(set) var renamed: [(id: UUID, title: String)] = []
  private(set) var markedUnread: [UUID] = []
  private(set) var stoppedBackgroundWork: [UUID] = []

  func rememberSentRequest(_ words: String) { sentRequests.insert(words, at: 0) }
  func earlierRequests() -> [String] { sentRequests }

  var rows: [BolttyAISessionItem] = []
  var conversationsByID: [UUID: Conversation] = [:]
  var previews: [UUID: BolttyAISessionPreview] = [:]
  var canStart = true
  var providerAvailability: AgentAvailability? = .available(version: "test")
  var hasInstalledAgent = true
  var followUpResult = true

  private let changes = PassthroughSubject<Void, Never>()

  var conversationsChanged: AnyPublisher<Void, Never> {
    changes.eraseToAnyPublisher()
  }

  func saveDraft(_ draft: PromptDraft, for id: UUID) { conversationsByID[id]?.panelDraft = draft }
  var unsentDrafts: [UUID: PromptDraft] = [:]
  func takeUnsentDraft(for id: UUID) -> PromptDraft? { unsentDrafts.removeValue(forKey: id) }
  func stopConversation(id: UUID) async {}

  private(set) var switcherReads = 0
  func switcherItems() -> [BolttyAISessionItem] {
    switcherReads += 1
    return rows
  }

  func notifyChanged() { changes.send() }

  func conversation(id: UUID) -> Conversation? { conversationsByID[id] }

  var automations: [AutomationListRow] = []
  var toDosReturn: [UUID: Date] = [:]
  func automationRows(now: Date) -> [AutomationListRow] { automations }

  var pinnedChats: [UUID] = []
  var deletableChats: Set<UUID> = []
  func setPinned(_ pinned: Bool, _ id: UUID) {
    pinnedChats.removeAll { $0 == id }
    if pinned { pinnedChats.append(id) }
  }
  func rename(_ id: UUID, to title: String) { renamed.append((id, title)) }
  func markUnread(_ id: UUID) { markedUnread.append(id) }
  func chatMarkdown(_ id: UUID) -> String? { nil }
  func stopBackgroundWork(_ id: UUID, tasks: [String]) async -> Bool { stoppedBackgroundWork.append(id); return true }

  var launchable: [String] = []
  func launchableProviderIDs() -> [String] { launchable }

  private(set) var startedPictures: [[ConversationAttachment]] = []
  func setMember(_ agent: AgentId, _ isIn: Bool, in id: UUID) -> Bool { false }
  func openGroup(workingDirectory: String) -> UUID? { nil }
  func letGoOfUntouchedGroup(_ id: UUID) {}
  func toggleMember(_ agent: AgentId, in id: UUID) -> Bool { false }
  func stopMember(_ agent: AgentId, in id: UUID) {}
  func giveErrands(
    _ prompt: String, words: String, pictures: [ConversationAttachment], steering: Bool, in id: UUID
  ) -> Bool { false }

  func startConversation(
    prompt: String, id: UUID, workingDirectory: String, providerID requested: String?,
    pictures: [ConversationAttachment]
  ) -> UUID? {
    guard canStart else { return nil }
    let providerID = requested ?? AgentId.opencode.rawValue
    startedPrompts.append(prompt)
    startedPictures.append(pictures)
    startedIdentities.append((id, providerID))
    startedDirectories.append(workingDirectory)
    let conversation = Conversation(
      id: id,
      providerID: providerID,
      title: prompt,
      workingDirectory: workingDirectory
    )
    conversationsByID[conversation.id] = conversation
    previews[id] = BolttyAISessionPreview(id: id, title: prompt, agent: AgentId(rawValue: providerID) ?? .opencode, state: .running, body: "", messages: [ConversationMessage(id: "user", role: .user, createdAt: Date(), parts: [.text(TextPart(id: "text", kind: .text, text: prompt))])])
    return conversation.id
  }

  private(set) var sentFiles: [UUID: [SentFile]] = [:]
  func recordSentFiles(_ files: [SentFile], in id: UUID) {
    sentFiles[id, default: []] += files
  }

  private(set) var followUpPictures: [[ConversationAttachment]] = []
  func sendFollowUp(_ prompt: String, pictures: [ConversationAttachment], to id: UUID) -> Bool {
    followUps.append((prompt, id))
    followUpPictures.append(pictures)
    return followUpResult
  }

  @discardableResult
  func queueFollowUp(
    _ prompt: String, pictures: [ConversationAttachment], draft: PromptDraft? = nil, to id: UUID
  ) -> BolttyAIFollowUp.QueuedSend {
    let outcome: BolttyAIFollowUp.QueuedSend = queued[id] == nil ? .queued : .added
    queued[id] = QueuedWords.adding(prompt, to: queued[id])
    queuedDrafts[id, default: PromptDraft()].append(draft ?? PromptDraft(prompt))
    queuedPictures[id, default: []] += pictures
    previews[id]?.queuedPrompt = queued[id]
    changes.send()
    return outcome
  }

  @discardableResult
  func cancelQueuedFollowUp(for id: UUID) -> PromptDraft? {
    guard queued.removeValue(forKey: id) != nil else { return nil }
    queuedPictures[id] = nil
    previews[id]?.queuedPrompt = nil
    changes.send()
    return queuedDrafts.removeValue(forKey: id)
  }

  var modelMenus: [UUID: BolttyAIModelMenu] = [:]
  func modelMenu(for id: UUID) -> BolttyAIModelMenu? { modelMenus[id] }

  private(set) var permissionModeChanges: [(id: UUID, mode: String?)] = []
  func setPermissionMode(_ mode: String?, for id: UUID) {
    permissionModeChanges.append((id, mode))
    conversationsByID[id]?.permissionMode = mode
    changes.send()
  }

  func defaultWorkingDirectory() -> String { inheritedDirectory }
  var recentFolders: [String] = []
  func recentWorkingDirectories() -> [String] { recentFolders }

  func setWorkingDirectory(_ path: String, for id: UUID) {
    directoryChanges.append((id, path))
    guard conversationsByID[id]?.canChangeWorkingDirectory == true else { return }
    conversationsByID[id]?.workingDirectory = path
  }

  var members = GroupMembers()

  func offers(_ id: UUID) -> ChatOffers {
    ChatOffers(
      isPinned: pinnedChats.contains(id),
      pins: deletableChats.contains(id) && pinnedChats.count < AgentHistory.pinLimit,
      deletes: deletableChats.contains(id),
      movesFolder: conversationsByID[id]?.canChangeWorkingDirectory ?? false,
      members: members)
  }

  var agentsAcceptingAttachments: Set<String> = [AgentId.opencode.rawValue]
  func acceptsAttachments(providerID: String) -> Bool {
    agentsAcceptingAttachments.contains(providerID)
  }

  var usages: [String: AgentUsage] = [:]
  func usage(providerID: String) -> AgentUsage? { usages[providerID] }
  func usage(for id: UUID) -> AgentUsage? { conversation(id: id).flatMap { usages[$0.providerID] } }

  var contexts: [UUID: AgentContextUsage] = [:]
  func contextUsage(for id: UUID) -> AgentContextUsage? { contexts[id] }

  func plannedProviderID() -> String? { plannedProvider }

  var fallback: AgentRoutingFallback?
  func routingFallback() -> AgentRoutingFallback? { fallback }

  func preview(for id: UUID) -> BolttyAISessionPreview? { previews[id] }

  func observePreview(of id: UUID, _ handler: (@Sendable () -> Void)?) {
    if handler == nil { observed.remove(id) } else { observed.insert(id) }
  }

  var answerDelivers = true

  @discardableResult
  func answer(_ question: AgentQuestion, with answer: CardAnswer) async throws -> Bool {
    answered.append((question, answer))
    return answerDelivers
  }

  private(set) var addressed: UUID?
  private(set) var addressedHistory: [UUID?] = []

  func setAddressedConversation(_ id: UUID?) {
    addressed = id
    addressedHistory.append(id)
  }

  @discardableResult
  func addConversation(
    title: String,
    state: ConversationExecutionState = .idle,
    isCurrent: Bool = false
  ) -> Conversation {
    let conversation = Conversation(
      title: title,
      workingDirectory: "/tmp",
      lastKnownState: state
    )
    conversationsByID[conversation.id] = conversation
    rows.append(
      BolttyAISessionItem(
        id: conversation.id,
        title: title,
        subtitle: AgentId.opencode.displayName,
        agent: .opencode,
        isCurrent: isCurrent,
        updatedAt: conversation.updatedAt
      )
    )
    changes.send()
    return conversation
  }
}

extension BolttyAISessionItem {
  nonisolated(unsafe) private static var lastRowStamp = Date()

  private static func nextRowStamp() -> Date {
    lastRowStamp = lastRowStamp.addingTimeInterval(-60)
    return lastRowStamp
  }

  static func row(
    _ title: String,
    _ agent: AgentId = .opencode,
    id: UUID = UUID(),
    updatedAt: Date? = nil
  ) -> BolttyAISessionItem {
    BolttyAISessionItem(
      id: id,
      title: title,
      subtitle: agent.displayName,
      agent: agent,
      isCurrent: false,
      updatedAt: updatedAt ?? nextRowStamp()
    )
  }
}

extension AgentPaletteView {
  func setSessions(
    _ rows: [BolttyAISessionItem],
    activeSessionID: UUID?,
    transcripts: [UUID: ConversationTranscript] = [:]
  ) {
    setSessions(
      rows.map {
        var item = BolttyAISessionItem(
          id: $0.id,
          title: $0.title,
          subtitle: $0.subtitle,
          agent: $0.agent,
          isCurrent: $0.id == activeSessionID,
          updatedAt: $0.updatedAt,
          state: $0.state
        )
        item.workingDirectory = $0.workingDirectory
        return item
      },
      transcripts: transcripts
    )
  }
}

extension FakeBolttyAIConversations {
  func deleteChat(id: UUID) async {}
  func awaitsUsage(providerID: String) -> Bool { false }
  func commands(providerID: String, chat: UUID?, folder: String) async -> [AgentCommand] { [] }
  func fork(_ id: UUID, after messageID: String?) -> UUID? { nil }
  func fork(_ id: UUID, after messageID: String?, into providerID: String) -> UUID? { nil }
  func switchAgent(_ id: UUID, to providerID: String) -> PromptDraft? { nil }
  func resume(_ id: UUID, at date: Date?) {}
  func branch(_ id: UUID, before questionID: String) -> UUID? { nil }
  func sideChat(_ id: UUID, after messageID: String, quoting quote: String) -> UUID? { nil }
  func check(_ id: UUID, with providerID: String) -> UUID? { nil }
  func fixChecked(_ checkID: UUID) -> UUID? { nil }
  func previewUndo(_ id: UUID, from questionID: String) async -> Result<FileUndo, Error> {
    .failure(AgentClientError.sessionNotFound)
  }
  func undoChanges(_ id: UUID, from questionID: String) async -> String? { nil }
  func refreshContext(for id: UUID) {}
  func compact(_ id: UUID) {}
  func refreshUsage() {}
  func refreshModelsIfStale() {}
  var usageChanged: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
  func sessionTranscripts() -> [UUID: ConversationTranscript] { [:] }
  func transcriptForSearch(_ id: UUID) -> ConversationTranscript? { nil }
  func panelDidHide() {}
  func listedProviderIDs() -> [String] { [] }
  func keepChat(_ id: UUID) {}
  @discardableResult
  func steerFollowUp(
    _ prompt: String, pictures: [ConversationAttachment], draft: PromptDraft? = nil, to id: UUID
  ) -> BolttyAIFollowUp.QueuedSend {
    queueFollowUp(prompt, pictures: pictures, draft: draft, to: id)
  }
  func cyclePermissionMode(for id: UUID) {}
  func chooseModel(_ option: AgentModelOption, for id: UUID) {}
  func chooseEffort(_ effort: String?, for id: UUID) {}
}

extension CardAnswer {
  var values: [String] {
    switch self {
    case let .choices(values): values
    case let .permission(decision, words): words.isEmpty ? [decision.rawValue] : [decision.rawValue, words]
    case let .plan(answer, words): [answer.rawValue] + (words.map { [$0] } ?? [])
    }
  }
}

@objc(BolttyTestHost)
final class BolttyTestHost: NSObject {
  override init() {
    super.init()
    MainActor.assumeIsolated {
      HiddenSpace.takeTestWindows()
      PersonInput.keepOut()
      NSApplication.shared.appearance = AppTheme.dark.appearance
    }
  }
}

// The panel takes the key without activating the app, so a test showing it took the
// keys and clicks of whoever was working on the Mac, and hid when they clicked elsewhere.
@MainActor
enum PersonInput {
  private static var isKeptOut = false
  fileprivate static var isOrderingOut = false

  static func keepOut() {
    guard !isKeptOut,
          let a = class_getInstanceMethod(NSApplication.self, #selector(NSApplication.sendEvent(_:))),
          let b = class_getInstanceMethod(NSApplication.self, #selector(NSApplication.boltty_sendEvent(_:)))
    else { return }
    isKeptOut = true
    method_exchangeImplementations(a, b)
    if let c = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.resignKey)),
       let d = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.boltty_resignKey)) {
      method_exchangeImplementations(c, d)
    }
  }

  fileprivate static let kinds: Set<NSEvent.EventType> = [
    .keyDown, .keyUp, .flagsChanged,
    .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
    .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged,
    .otherMouseDragged, .mouseMoved, .scrollWheel, .magnify, .swipe, .rotate,
    .gesture, .pressure,
  ]

  fileprivate static func isThePersons(_ event: NSEvent) -> Bool {
    guard kinds.contains(event.type), let cgEvent = event.cgEvent else { return false }
    return cgEvent.getIntegerValueField(.eventSourceStateID)
      == Int64(CGEventSourceStateID.hidSystemState.rawValue)
  }
}

extension NSWindow {
  @objc fileprivate func boltty_resignKey() {
    if NSApp.keyWindow == nil, isVisible, !PersonInput.isOrderingOut { return }
    boltty_resignKey()
  }
}

extension NSApplication {
  @objc fileprivate func boltty_sendEvent(_ event: NSEvent) {
    if PersonInput.isThePersons(event) { return }
    boltty_sendEvent(event)
  }
}

// A Space nobody sees: AppKit keeps the windows' frames, order and visibility. Runs that
// film or shoot the screen set a BOLTTY_ variable and keep them in sight.
@MainActor
enum HiddenSpace {
  private typealias Connection = @convention(c) () -> Int32
  private typealias Create = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
  private typealias Move = @convention(c) (Int32, CFArray, CFArray) -> Void
  private typealias SpacesOf = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

  private static var hide: ((NSWindow) -> Void)?

  static func takeTestWindows() {
    guard hide == nil,
          !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("BOLTTY_") }),
          let handle = dlopen(nil, RTLD_NOW),
          let connection = dlsym(handle, "CGSMainConnectionID"),
          let create = dlsym(handle, "CGSSpaceCreate"),
          let add = dlsym(handle, "CGSAddWindowsToSpaces"),
          let remove = dlsym(handle, "CGSRemoveWindowsFromSpaces"),
          let spacesOf = dlsym(handle, "CGSCopySpacesForWindows")
    else { return }
    let cid = unsafeBitCast(connection, to: Connection.self)()
    let space = unsafeBitCast(create, to: Create.self)(cid, 1, nil)
    guard space != 0 else { return }
    let addTo = unsafeBitCast(add, to: Move.self)
    let removeFrom = unsafeBitCast(remove, to: Move.self)
    let spaces = unsafeBitCast(spacesOf, to: SpacesOf.self)
    let hidden = NSNumber(value: space)
    hide = { window in
      guard window.windowNumber > 0 else { return }
      let windows = [NSNumber(value: window.windowNumber)] as CFArray
      let shown = (spaces(cid, 7, windows)?.takeRetainedValue() as? [NSNumber] ?? [])
        .filter { $0 != hidden }
      addTo(cid, windows, [hidden] as CFArray)
      if !shown.isEmpty { removeFrom(cid, windows, shown as CFArray) }
    }
    swap(#selector(NSWindow.order(_:relativeTo:)), #selector(NSWindow.boltty_order(_:relativeTo:)))
    swap(#selector(NSWindow.orderFrontRegardless), #selector(NSWindow.boltty_orderFrontRegardless))
  }

  fileprivate static func hidden(_ window: NSWindow) { hide?(window) }

  private static func swap(_ original: Selector, _ replacement: Selector) {
    guard let a = class_getInstanceMethod(NSWindow.self, original),
          let b = class_getInstanceMethod(NSWindow.self, replacement)
    else { return }
    method_exchangeImplementations(a, b)
  }
}

extension NSWindow {
  @objc fileprivate func boltty_order(_ place: NSWindow.OrderingMode, relativeTo other: Int) {
    PersonInput.isOrderingOut = place == .out
    defer { PersonInput.isOrderingOut = false }
    boltty_order(place, relativeTo: other)
    if place != .out { HiddenSpace.hidden(self) }
  }

  @objc fileprivate func boltty_orderFrontRegardless() {
    boltty_orderFrontRegardless()
    HiddenSpace.hidden(self)
  }
}
