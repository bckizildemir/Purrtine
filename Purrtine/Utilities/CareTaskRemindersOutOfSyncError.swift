import Foundation

/// The write committed, but the reminders of `taskIds` could not be brought in line with it.
///
/// Thrown only after the commit, so a caller reads it as "saved, reminders stale" — never as
/// "not saved". It carries the scheduler's own error for the log; a person never sees that text, which the
/// system writes in English whatever the app's language.
struct CareTaskRemindersOutOfSyncError: LocalizedError {
    let taskIds: [UUID]
    let underlyingError: any Error

    var errorDescription: String? {
        message(reminderEnabled: true)
    }

    /// What the person is told, and what they can do about it. With the reminder switched off, the
    /// stale reminder may still ring; with it on, the wanted one is missing.
    func message(reminderEnabled: Bool) -> String {
        reminderEnabled
            ? String(localized: .errorReminderScheduleBody)
            : String(localized: .errorReminderCancelBody)
    }
}
