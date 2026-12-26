import Foundation
import Testing

/// The "overdue" alert comes an hour after the due time. A task due now, in the last hour of the day,
/// has it after midnight, and a snooze stands in only for an alert of the day it rings on.
enum SameDayFollowUp {
    static let reason: Comment = "The follow-up of a task due now would ring after midnight"

    static var isPossibleNow: Bool {
        let now = Date()
        // A margin, so the day does not turn while the test runs.
        return Calendar.current.isDate(now, inSameDayAs: now.addingTimeInterval(3_600 + 120))
    }
}
