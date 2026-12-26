import Foundation

struct TaskAssistantTaskChoice: Identifiable {
    let id = UUID()
    let task: CareTask
    let selectedCats: [Cat]
}

struct TaskAssistantTaskDisambiguation {
    let message: String
    let choices: [TaskAssistantTaskChoice]
    var completedForDate: Date?
    var completedAtTime: TimeOfDay?
    let notes: String?
    /// The message only named or implied care, so a tap opens the confirm card at once.
    var confirmsOnTap = false
    /// The list stands where "could not match" stood, so the cloud AI may still be asked.
    var replacesNoMatch = false
    /// The message holds a day or number the app did not read: no "complete" without it.
    var isDayUnread = false
    /// Which cat got the care is not clear: ask before a card.
    var asksWhichCat = false
}
