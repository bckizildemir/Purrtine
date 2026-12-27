import Foundation
import Testing

/// The "overdue" alert comes an hour after the due time. A task due in the last hour of a day has it
/// after midnight, and a snooze stands in only for an alert of the day it rings on.
enum SameDayFollowUp {
    static let reason: Comment = "The follow-up of a task due about now would ring after midnight"

    /// For a due time from a quarter of an hour ago to now, with two minutes for the test to run.
    static var isPossibleNow: Bool {
        let now = Date()
        return Calendar.current.isDate(now.addingTimeInterval(-17 * 60), inSameDayAs: now.addingTimeInterval(62 * 60))
    }
}
