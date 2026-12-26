import Foundation

enum TaskAssistantCommandKind {
    case complete
    case postpone
    case open
}

enum TaskAssistantResponseFormatting {
    static func confirmationTitle(for command: TaskAssistantCommandKind) -> String {
        switch command {
        case .complete:
            return String(localized: .taskAssistantConfirmCompletion)
        case .postpone:
            return String(localized: .taskAssistantConfirmPostpone)
        case .open:
            return String(localized: .taskAssistantConfirmOpen)
        }
    }

    static func clarificationMessage(for command: TaskAssistantCommandKind) -> String {
        switch command {
        case .complete:
            return String(localized: .taskAssistantClarifyCompletion)
        case .postpone:
            return String(localized: .taskAssistantClarifyPostpone)
        case .open:
            return String(localized: .taskAssistantClarifyOpen)
        }
    }

    static func confirmationMessage(for action: TaskAssistantAction) -> String {
        switch action {
        case .complete(let task, let completedForDate, let completedAtTime, _, let cats):
            let catNames = (cats.isEmpty ? task.assignedCats : cats).map(\.name).joined(separator: ", ")
            // With no day named, the completion records the open day. A card for another day than
            // today names it, so it never says "today" for a late or a later day.
            let openDay = TaskActionService.openOccurrence(of: task)
            let otherOpenDay = openDay.flatMap { Calendar.current.isDateInToday($0) ? nil : $0 }
            if let completedForDate = completedForDate ?? otherOpenDay {
                if let timeOnDay = completedAtTime?.date(on: completedForDate) {
                    return String(localized: .taskAssistantConfirmCompletionMessageAtTime(
                        task.title,
                        catNames.isEmpty ? String(localized: .tasksConfigAllCats) : catNames,
                        completedForDate.formatted(date: .abbreviated, time: .omitted),
                        timeOnDay.formatted(date: .omitted, time: .shortened)
                    ))
                }
                return String(localized: .taskAssistantConfirmCompletionMessage(task.title, catNames.isEmpty ? String(localized: .tasksConfigAllCats) : catNames, completedForDate.formatted(date: .abbreviated, time: .omitted)))
            }

            return String(localized: .taskAssistantConfirmCompletionToday(task.title, catNames.isEmpty ? String(localized: .tasksConfigAllCats) : catNames))

        case .postpone(let task, let minutes):
            return String(localized: .taskAssistantConfirmPostponeMessage(task.title, Int32(minutes)))

        case .open(let task):
            return String(localized: .taskAssistantConfirmOpenMessage(task.title))
        }
    }
}
