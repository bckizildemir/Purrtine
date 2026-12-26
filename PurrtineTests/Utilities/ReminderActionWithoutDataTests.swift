import Foundation
import Testing
import UserNotifications
@testable import Purrtine

/// A reminder's button tapped while the data store could not open: there is no action coordinator.
@MainActor
struct ReminderActionWithoutDataTests {
    @Test
    func completeSaysItWasNotSaved() async throws {
        let (center, manager) = try await makeManager()
        let taskId = UUID()

        await manager.performReminderAction(.complete, taskId: taskId, occurrence: nil, title: "Care task reminder")

        let request = try #require(center.addedRequests.first)
        #expect(center.addedRequests.count == 1)
        #expect(request.identifier == NotificationManager.completionRefusalNoticeIdentifier(forTaskId: taskId))
        #expect(request.content.title == "Care task reminder")
        #expect(request.content.body == String(localized: .notificationCompletionNotSavedBody))
        #expect(request.content.userInfo["taskId"] == nil)
        #expect(request.trigger == nil)
    }

    @Test(arguments: [NotificationActionCommand.snooze(minutes: 30), .snoozeUntil(.tomorrowMorning)])
    func aSnoozeSaysTheSame(action: NotificationActionCommand) async throws {
        let (center, manager) = try await makeManager()

        await manager.performReminderAction(action, taskId: UUID(), occurrence: nil, title: "Care task reminder")

        let request = try #require(center.addedRequests.first)
        #expect(request.content.body == String(localized: .notificationCompletionNotSavedBody))
    }

    private func makeManager() async throws -> (FakeUserNotificationCenterClient, NotificationManager) {
        let center = FakeUserNotificationCenterClient()
        let defaults = try #require(UserDefaults(suiteName: "ReminderActionWithoutDataTests.\(UUID().uuidString)"))
        let manager = NotificationManager(
            notificationCenter: center,
            settingsStore: NotificationSettingsStore(userDefaults: defaults, key: "settings")
        )
        await manager.checkAuthorizationStatus()
        return (center, manager)
    }
}
