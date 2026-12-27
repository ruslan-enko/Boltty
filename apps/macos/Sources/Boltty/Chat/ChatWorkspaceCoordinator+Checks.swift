import Foundation

extension ChatWorkspaceCoordinator {
  func checkers(for id: UUID) -> [AgentId] {
    guard let conversation = store.conversation(id: id), !conversation.lastKnownState.blocksSending,
          !outbox.isSending(id), !isUnderCheck(id),
          store.transcript(id: id).messages.contains(where: { $0.role == .agent && !$0.plainText.isEmpty })
    else { return [] }
    return routing.order(among: forkAgents(for: id).map(\.rawValue)).compactMap(AgentId.init(rawValue:))
  }

  func check(_ id: UUID, with providerID: String) -> UUID? {
    guard let source = store.conversation(id: id), checkers(for: id).contains(where: { $0.rawValue == providerID }),
          let preview = preview(for: id),
          let history = CarriedHistory.reference(to: preview.messages, titled: name(of: source))
    else { return nil }
    let turn = Array(preview.messages.suffix(while: { $0.role != .user }))
    let author = AgentId(rawValue: source.providerID)?.displayName ?? source.providerID
    let material = [
      history, WorkCheckRequest.changes(TurnChanges(id: "check", messages: turn)),
      WorkCheckRequest.instructions(author: author),
    ].compactMap { $0 }.joined(separator: "\n\n")
    let start = newChatSettings(for: providerID)
    let title = String(localized: "Check: \(name(of: source))")
    let made = store.createConversation(
      title: title, workingDirectory: source.workingDirectory, providerID: providerID,
      model: start.model, reasoningEffort: start.effort, permissionMode: start.permissionMode, readOnly: true)
    store.giveName(title, to: made.id)
    store.setCheck(WorkCheck(source: id, questions: questions(in: id)), for: made.id)
    send(WorkCheckRequest.words, bringing: material, titled: name(of: source), in: made.id) {
      outbox.start($0, pictures: [], in: made.id, routedFrom: nil)
      return true
    }
    return made.id
  }

  func fixChecked(_ checkID: UUID) -> UUID? {
    guard let check = store.conversation(id: checkID), let source = check.check?.source,
          let work = store.conversation(id: source), !work.lastKnownState.blocksSending, !outbox.isSending(source),
          let reply = WorkCheckVerdict.without(store.transcript(id: checkID).messages).last(where: { $0.role == .agent }),
          let findings = CarriedHistory.reference(to: [reply], titled: check.title)
    else { return nil }
    let checker = AgentId(rawValue: check.providerID)?.displayName ?? check.providerID
    let sent = send(
      WorkCheckRequest.fixWords(checker: checker), bringing: findings + "\n\n" + WorkCheckRequest.fixInstructions,
      titled: check.title, in: source
    ) { outbox.sendFollowUp($0, to: source) }
    return sent ? source : nil
  }

  @discardableResult
  private func send(
    _ words: String, bringing material: String, titled title: String, in id: UUID, through deliver: (String) -> Bool
  ) -> Bool {
    let card = PromptAttachment.chat(material, title: title)
    let file = (try? attachmentStore.fileURL(for: card).path).map {
      SentFile(path: $0, label: "", name: title + ".txt", expansion: material)
    }
    guard deliver(words + "\n\n" + material) else { return false }
    if let file { recordSentFiles([file], in: id) }
    return true
  }

  func checkReport(of id: UUID) -> WorkCheckReport? {
    guard let conversation = store.conversation(id: id) else { return nil }
    if let own = conversation.check {
      guard questions(in: id) <= 1, let source = store.conversation(id: own.source),
            let report = report(of: conversation, on: source, isInCheck: true)
      else { return nil }
      return report.state == .checking || report.state == .waiting || report.state == .failed ? nil : report
    }
    let asked = questions(in: id)
    guard let latest = store.conversations.filter({ $0.check == WorkCheck(source: id, questions: asked) })
      .max(by: { $0.createdAt < $1.createdAt })
    else { return nil }
    return report(of: latest, on: conversation, isInCheck: false)
  }

  private func report(of check: Conversation, on source: Conversation, isInCheck: Bool) -> WorkCheckReport? {
    guard let checker = AgentId(rawValue: check.providerID), let author = AgentId(rawValue: source.providerID),
          let state = WorkCheckReport.state(
            check.lastKnownState, isSending: outbox.isSending(check.id),
            reply: store.transcript(id: check.id).messages.last { $0.role == .agent && !$0.plainText.isEmpty }?.plainText)
    else { return nil }
    return WorkCheckReport(
      check: check.id, source: source.id, checker: checker, author: author, state: state, isInCheck: isInCheck)
  }

  private func isUnderCheck(_ id: UUID) -> Bool {
    switch checkReport(of: id)?.state {
    case .checking?, .waiting?: true
    default: false
    }
  }

  private func questions(in id: UUID) -> Int {
    store.transcript(id: id).messages.count { $0.role == .user && $0.carriedFrom == nil } + (outbox.isSending(id) ? 1 : 0)
  }

  private func name(of conversation: Conversation) -> String {
    ChatTitle.forRow(conversation, transcript: store.transcript(id: conversation.id))
  }
}

private extension Array {
  func suffix(while predicate: (Element) -> Bool) -> ArraySlice<Element> {
    let start = lastIndex { !predicate($0) }.map { index(after: $0) } ?? startIndex
    return self[start...]
  }
}
