import Foundation

struct TaskAssistantConfirmation {
    let title: String
    let message: String
    /// A completion names its cats here, so Confirm writes the ones the card showed.
    let action: TaskAssistantAction
    /// The task as the card showed it. A change before Confirm means no write.
    let taskTitle: String
    let taskCatIDs: Set<UUID>
    /// The day the task was due when the card was made. Confirming completes or snoozes that
    /// day or nothing, so a task completed elsewhere in the meantime does not lose the next day.
    let openOccurrence: Date?
    /// When the card was made: its "today" is that day's.
    let madeAt: Date

    init(title: String, message: String, action: TaskAssistantAction, madeAt: Date = Date()) {
        self.madeAt = madeAt
        self.title = title
        self.message = message
        if case .complete(let task, let day, let time, let notes, let cats) = action, cats.isEmpty {
            self.action = .complete(
                task: task,
                completedForDate: day,
                completedAtTime: time,
                notes: notes,
                cats: task.assignedCats
            )
        } else {
            self.action = action
        }
        taskTitle = action.task.title
        taskCatIDs = Set(action.task.assignedCats.map(\.id))
        switch action {
        case .complete, .postpone:
            openOccurrence = TaskActionService.openOccurrence(of: action.task)
        case .open:
            openOccurrence = nil
        }
    }
}
