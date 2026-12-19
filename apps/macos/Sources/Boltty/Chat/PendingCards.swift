import Foundation

@MainActor
final class PendingCards {
  private let store: ConversationStore
  private let engine: ConversationEngine
  private let outbox: ChatOutbox
  private var answersSoFar: [UUID: [String: [[String]]]] = [:]

  init(store: ConversationStore, engine: ConversationEngine, outbox: ChatOutbox) {
    self.store = store
    self.engine = engine
    self.outbox = outbox
  }

  @discardableResult
  func answer(_ question: AgentQuestion, with answer: CardAnswer) async -> Bool {
    guard let conversationID = store.conversations
      .first(where: { conversation in
        store.transcript(id: conversation.id)
          .interactions.contains { $0.id == question.requestID }
      })?.id
    else { return false }

    switch (question.kind, answer) {
    case let (.question, .choices(values)):
      let transcript = store.transcript(id: conversationID)
      guard let interaction = transcript.openInteraction ?? transcript.lateQuestion,
            interaction.id == question.requestID,
            case let .question(prompt) = interaction.kind,
            card(for: interaction, in: conversationID) == question else { return false }
      var answers = answersSoFar[conversationID]?[question.requestID] ?? []
      answers.append(values)
      if answers.count < prompt.items.count {
        answersSoFar[conversationID, default: [:]][question.requestID] = answers
        store.objectWillChange.send()
        return true
      }
      if interaction.isLate {
        return deliverLateAnswer(answers, to: prompt, interactionID: question.requestID, in: conversationID)
      }
      let delivered = await engine.answer(
        interactionID: question.requestID,
        in: conversationID,
        answers: answers
      )
      if !delivered,
         store.transcript(id: conversationID).interactions
           .first(where: { $0.id == question.requestID })?.isLate == true {
        return deliverLateAnswer(answers, to: prompt, interactionID: question.requestID, in: conversationID)
      }
      if store.transcript(id: conversationID).openInteraction?.id != question.requestID {
        answersSoFar[conversationID]?[question.requestID] = nil
      }
      return delivered
    case let (.permission, .permission(decision, words)):
      let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
      if decision == .reject, !words.isEmpty {
        return await self.answer(permissionID: question.requestID, in: conversationID, refusingWith: words)
      }
      return await engine.reply(
        permissionID: question.requestID,
        in: conversationID,
        decision: decision
      )
    case let (.plan, .plan(answer, words)):
      return await engine.reply(
        planID: question.requestID,
        in: conversationID,
        answer: answer,
        feedback: words
      )
    default:
      return false
    }
  }

  @discardableResult
  func answer(permissionID: String, in id: UUID, refusingWith words: String) async -> Bool {
    guard let conversation = store.conversation(id: id) else { return false }
    let carried = engine.registry.capabilities(forProviderID: conversation.providerID).contains(.permissionMessage)
    let delivered = await engine.reply(
      permissionID: permissionID, in: id, decision: .reject, message: words
    )
    let gone = !delivered && store.transcript(id: id).interactions
      .first(where: { $0.id == permissionID })?.resolution == .expired
    guard delivered || gone else { return false }
    guard gone || !carried else { return true }
    outbox.queue(words, to: id)
    if !gone, store.conversation(id: id)?.lastKnownState.blocksSending == true {
      await engine.stop(conversationID: id)
    }
    outbox.flush()
    return true
  }

  private func deliverLateAnswer(
    _ answers: [[String]],
    to prompt: QuestionPrompt,
    interactionID: String,
    in id: UUID
  ) -> Bool {
    guard store.answerLateQuestion(id: interactionID, in: id, answers: answers) else { return false }
    answersSoFar[id]?[interactionID] = nil
    outbox.sendOrQueue(prompt.lateAnswer(answers), to: id)
    return true
  }

  func card(for interaction: PendingInteraction, in conversationID: UUID) -> AgentQuestion? {
    guard interaction.isOpen || interaction.isLate else { return nil }

    switch interaction.kind {
    case let .question(prompt):
      let index = answersSoFar[conversationID]?[interaction.id]?.count ?? 0
      guard prompt.items.indices.contains(index) else { return nil }
      let item = prompt.items[index]
      return AgentQuestion(
        kind: .question,
        requestID: interaction.id,
        header: prompt.items.count > 1
          ? ["\(index + 1)/\(prompt.items.count)", item.header].filter { !$0.isEmpty }.joined(separator: " · ")
          : item.header,
        prompt: item.question,
        options: item.choices.map {
          AgentQuestion.Option(label: $0.label, detail: $0.detail, value: $0.value)
        },
        allowsMultiple: item.allowsMultiple,
        allowsCustom: item.allowsCustom,
        isLate: interaction.isLate
      )

    case let .permission(prompt):
      return AgentQuestion(
        kind: .permission,
        requestID: interaction.id,
        header: String(localized: "Permission"),
        prompt: PermissionSentence.sentence(
          action: prompt.action,
          resources: prompt.resources
        ),
        detail: PermissionSentence.detail(
          action: prompt.action,
          resources: prompt.resources
        ),
        options: [
          AgentQuestion.Option(
            label: String(localized: "Allow Once"),
            detail: nil,
            value: PermissionDecision.once.rawValue
          ),
          AgentQuestion.Option(
            label: String(localized: "Always Allow"),
            detail: prompt.alwaysReach ?? AgentQuestion.alwaysAllowScope(savePatterns: prompt.savePatterns),
            value: PermissionDecision.always.rawValue
          ),
          AgentQuestion.Option(
            label: String(localized: "Deny"),
            detail: nil,
            value: PermissionDecision.reject.rawValue
          ),
          AgentQuestion.Option(
            label: String(localized: "Never Allow"),
            detail: nil,
            value: PermissionDecision.rejectAlways.rawValue
          ),
        ].filter {
          ($0.value != PermissionDecision.always.rawValue || prompt.offersAlways != false)
            && ($0.value != PermissionDecision.rejectAlways.rawValue || prompt.offersRejectAlways == true)
        },
        allowsMultiple: false,
        allowsCustom: false
      )

    case let .plan(plan):
      let empty = plan.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      return AgentQuestion(
        kind: .plan,
        requestID: interaction.id,
        header: plan.title,
        prompt: empty ? PlanPrompt.emptyText : "",
        options: plan.offered.map { AgentQuestion.Option(label: $0.title, detail: nil, value: $0.rawValue) },
        allowsMultiple: false,
        allowsCustom: false,
        copyText: empty ? nil : plan.markdown
      )
    }
  }
}
