import Foundation

struct TaskAssistantConfirmation {
    let title: String
    let message: String
    let action: TaskAssistantAction
    /// The day the task was due when the card was made. Confirming completes or snoozes that
    /// day or nothing, so a task completed elsewhere in the meantime does not lose the next day.
    let openOccurrence: Date?
    /// When the card was made: its "today" is that day's.
    let madeAt: Date

    init(title: String, message: String, action: TaskAssistantAction, madeAt: Date = Date()) {
        self.madeAt = madeAt
        self.title = title
        self.message = message
        self.action = action
        switch action {
        case .complete, .postpone:
            openOccurrence = TaskActionService.openOccurrence(of: action.task)
        case .open:
            openOccurrence = nil
        }
    }
}
