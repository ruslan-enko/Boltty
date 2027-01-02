import Foundation

enum ConversationExecutionState: String, Codable, Equatable, Sendable {
  case idle
  case working
  case waiting
  case failed
  case interrupted
  case rateLimited

  var blocksSending: Bool {
    switch self {
    case .working, .waiting: return true
    case .idle, .failed, .interrupted, .rateLimited: return false
    }
  }
}

enum AgentConnectionState: Equatable, Sendable {
  case offline
  case starting
  case connected
  case reconnecting
  case failed(String)

}

struct Conversation: Identifiable, Codable, Equatable, Sendable {
  let id: UUID
  var providerID: String
  var remoteSessionID: String?
  var title: String
  var hasOwnName: Bool = false
  var workingDirectory: String
  var canChangeWorkingDirectory: Bool { remoteSessionID == nil }
  var model: ModelSelection?
  var reasoningEffort: String?
  var permissionMode: String?
  var readOnly: Bool = false
  var planMode: Bool = false
  var forkedFrom: ForkPoint?
  var carriesHistory = false
  var resumesAt: Date?
  var automationID: UUID?
  var check: WorkCheck?
  var groupID: UUID?
  var pinnedAt: Date?
  var isAskBoltty: Bool = false
  var isGroupHelper: Bool { groupID.map { $0 != id } ?? false }
  var createdAt: Date
  var updatedAt: Date
  var draft: String
  var panelDraft: PromptDraft? = nil
  var draftAttachments: [ConversationAttachment]
  var sentFiles: [SentFile] = []
  var hasUnread: Bool
  var lastKnownState: ConversationExecutionState

  init(
    id: UUID = UUID(),
    providerID: String = OpenCodeProvider.identifier,
    remoteSessionID: String? = nil,
    title: String,
    workingDirectory: String,
    model: ModelSelection? = nil,
    reasoningEffort: String? = nil,
    permissionMode: String? = nil,
    createdAt: Date = Date(),
    updatedAt: Date = Date(),
    draft: String = "",
    draftAttachments: [ConversationAttachment] = [],
    hasUnread: Bool = false,
    lastKnownState: ConversationExecutionState = .idle
  ) {
    self.id = id
    self.providerID = providerID
    self.remoteSessionID = remoteSessionID
    self.title = title
    self.workingDirectory = workingDirectory
    self.model = model
    self.reasoningEffort = reasoningEffort
    self.permissionMode = permissionMode
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.draft = draft
    self.draftAttachments = draftAttachments
    self.hasUnread = hasUnread
    self.lastKnownState = lastKnownState
  }

  private enum CodingKeys: String, CodingKey {
    case id, providerID, remoteSessionID, title, workingDirectory, model
    case reasoningEffort, permissionMode, readOnly, createdAt, updatedAt, draft, draftAttachments
    case hasUnread, lastKnownState, panelDraft, sentFiles, hasOwnName, planMode, forkedFrom
    case carriesHistory, resumesAt, automationID, pinnedAt, check, groupID
    case isAskBoltty = "isTalk"
  }

  private enum LegacyKeys: String, CodingKey {
    case autoApprove
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    providerID = try container.decodeIfPresent(String.self, forKey: .providerID)
      ?? OpenCodeProvider.identifier
    remoteSessionID = try container.decodeIfPresent(String.self, forKey: .remoteSessionID)
    title = try container.decode(String.self, forKey: .title)
    hasOwnName = try container.decodeIfPresent(Bool.self, forKey: .hasOwnName) ?? false
    workingDirectory = try container.decode(String.self, forKey: .workingDirectory)
    model = try container.decodeIfPresent(ModelSelection.self, forKey: .model)
    reasoningEffort = try container.decodeIfPresent(String.self, forKey: .reasoningEffort)
    permissionMode = try container.decodeIfPresent(String.self, forKey: .permissionMode)
    if permissionMode == nil,
       try decoder.container(keyedBy: LegacyKeys.self).decodeIfPresent(Bool.self, forKey: .autoApprove) == true {
      permissionMode = PermissionMode.legacyAuto
    }
    readOnly = try container.decodeIfPresent(Bool.self, forKey: .readOnly) ?? false
    planMode = try container.decodeIfPresent(Bool.self, forKey: .planMode) ?? false
    forkedFrom = try container.decodeIfPresent(ForkPoint.self, forKey: .forkedFrom)
    carriesHistory = try container.decodeIfPresent(Bool.self, forKey: .carriesHistory) ?? false
    resumesAt = try container.decodeIfPresent(Date.self, forKey: .resumesAt)
    automationID = try container.decodeIfPresent(UUID.self, forKey: .automationID)
    pinnedAt = try container.decodeIfPresent(Date.self, forKey: .pinnedAt)
    check = try container.decodeIfPresent(WorkCheck.self, forKey: .check)
    groupID = try container.decodeIfPresent(UUID.self, forKey: .groupID)
    isAskBoltty = try container.decodeIfPresent(Bool.self, forKey: .isAskBoltty) ?? false
    createdAt = try container.decode(Date.self, forKey: .createdAt)
    updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    draft = try container.decodeIfPresent(String.self, forKey: .draft) ?? ""
    panelDraft = try container.decodeIfPresent(PromptDraft.self, forKey: .panelDraft)
    draftAttachments = try container.decodeIfPresent(
      [ConversationAttachment].self, forKey: .draftAttachments
    ) ?? []
    sentFiles = try container.decodeIfPresent([SentFile].self, forKey: .sentFiles) ?? []
    hasUnread = try container.decodeIfPresent(Bool.self, forKey: .hasUnread) ?? false
    lastKnownState = try container.decodeIfPresent(
      ConversationExecutionState.self, forKey: .lastKnownState
    ) ?? .idle
  }
}

struct ForkPoint: Codable, Equatable, Hashable, Sendable {
  var sessionID: String
  var messageID: String?
}

struct ModelSelection: Codable, Equatable, Hashable, Sendable {
  let providerID: String
  let modelID: String
  var displayName: String

  init(providerID: String, modelID: String, displayName: String? = nil) {
    self.providerID = providerID
    self.modelID = modelID
    self.displayName = displayName.flatMap { $0 == modelID ? nil : $0 } ?? Self.readable(modelID)
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      providerID: try container.decode(String.self, forKey: .providerID),
      modelID: try container.decode(String.self, forKey: .modelID),
      displayName: try container.decodeIfPresent(String.self, forKey: .displayName))
  }

  private static let spelled = [
    "gpt": "GPT", "glm": "GLM", "deepseek": "DeepSeek", "oss": "OSS", "xai": "xAI", "ai": "AI", "vl": "VL",
    "openai": "OpenAI", "opencode": "OpenCode", "openrouter": "OpenRouter", "github": "GitHub",
  ]

  static func providerName(_ id: String) -> String { readable(id) }

  static func readable(_ id: String) -> String {
    let last = id.split(separator: "/").last.map(String.init) ?? id
    guard !last.isEmpty, !last.contains(" "), last == last.lowercased() else { return id }
    var tokens = last.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
    if tokens.count >= 3 {
      let date = tokens.suffix(3).map(\.count)
      if date == [4, 2, 2], tokens.suffix(3).allSatisfy({ $0.allSatisfy(\.isNumber) }) {
        tokens.removeLast(3)
      }
    }
    var words: [String] = []
    for token in tokens {
      if token.count == 8, token.allSatisfy(\.isNumber) { continue }
      if token.count <= 3, token.first?.isLetter == true, token.dropFirst().allSatisfy(\.isNumber) {
        words.append(token.first == "o" ? token : token.uppercased())
        continue
      }
      if let previous = words.last, Self.isVersionPart(previous), Self.isVersionPart(token),
         token.count <= 2, previous.count <= 3 {
        words[words.count - 1] = previous + "." + token
        continue
      }
      words.append(spelled[token] ?? (token.first.map { $0.uppercased() + token.dropFirst() } ?? token))
    }
    return words.joined(separator: " ")
  }

  private static func isVersionPart(_ token: String) -> Bool {
    !token.isEmpty && token.allSatisfy { $0.isNumber || $0 == "." }
  }
}

enum OpenCodeProvider {
  static let identifier = "opencode"
}
