import Foundation

struct ToDoDraft: Equatable {
  enum When: Equatable {
    case now
    case later
    case at(AutomationSchedule)

    var schedule: AutomationSchedule? { if case .at(let schedule) = self { schedule } else { nil } }
  }

  var id: UUID?
  var name = ""
  var words = ""
  var agent: AgentId?
  var folder: String
  var when: When

  var isSuggested: Bool { id == nil && !name.isEmpty }
  var isEmpty: Bool { words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

extension ToDoDraft {
  init(_ automation: Automation) {
    self.init(
      id: automation.id, name: automation.name, words: automation.request,
      agent: automation.providerID.flatMap(AgentId.init(rawValue:)), folder: automation.workingDirectory,
      when: automation.schedule.map(When.at) ?? .later)
  }

  init(_ suggestion: AutomationSuggestion, folder: String) {
    self.init(name: suggestion.name, words: suggestion.request, folder: folder, when: .at(suggestion.schedule))
  }
}
