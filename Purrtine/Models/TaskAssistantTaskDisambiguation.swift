import Foundation

struct TaskAssistantTaskChoice: Identifiable {
    let id = UUID()
    let task: CareTask
    let selectedCats: [Cat]
}

struct TaskAssistantTaskDisambiguation {
    let message: String
    let choices: [TaskAssistantTaskChoice]
    let completedForDate: Date?
    var completedAtTime: TimeOfDay?
    let notes: String?
    /// The message only named or implied care, so a tap opens the confirm card at once.
    var confirmsOnTap = false
    /// The list stands where "could not match" stood, so the cloud AI may still be asked.
    var replacesNoMatch = false
}
