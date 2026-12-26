import Foundation
import Testing
@testable import Purrtine

struct CareTaskRemindersOutOfSyncErrorTests {
    /// What the system throws when it refuses a request: English, whatever the app's language.
    private struct SystemRefusal: LocalizedError {
        var errorDescription: String? { "Repository could not save notification. Source is not authorized." }
    }

    private let error = CareTaskRemindersOutOfSyncError(taskIds: [], underlyingError: SystemRefusal())

    @Test
    func theAlertSaysWhatToDoAndNeverShowsSystemText() {
        let message = error.localizedDescription

        #expect(message.contains("Repository") == false)
        #expect(message == String(localized: .errorReminderScheduleBody))
    }

    @Test
    func aReminderThatCouldNotBeTurnedOffHasItsOwnWords() {
        #expect(error.message(reminderEnabled: false) == String(localized: .errorReminderCancelBody))
        #expect(error.message(reminderEnabled: true) == error.localizedDescription)
    }

    @Test
    func theWordsAreTurkishInTurkish() {
        var body = LocalizedStringResource.errorReminderScheduleBody
        body.locale = Locale(identifier: "tr")

        #expect(String(localized: body).contains("Ayarlar"))
    }
}
