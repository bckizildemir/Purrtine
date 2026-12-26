import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Purrtine

/// A resync after the due time (opening the app) keeps the still wanted overdue follow-up.
@MainActor
struct OverdueFollowUpResyncTests {
    @Test
    func aResyncAfterTheDueTimeKeepsTheFollowUpOfThatDayOnce() async throws {
        let fakeCenter = FakeUserNotificationCenterClient()
        let sut = try await makeManager(notificationCenter: fakeCenter)
        let due = minutesFromNow(-15)
        let info = makeInfo(due: due)

        try await sut.resyncCareTaskNotifications(with: [info])
        try await sut.resyncCareTaskNotifications(with: [info])

        let followUp = try #require(followUps(in: fakeCenter).first)
        #expect(followUps(in: fakeCenter).count == 1)
        #expect(followUp.identifier.hasSuffix("_overdue_\(Int(due.timeIntervalSince1970))"))
        #expect(followUp.content.userInfo[NotificationManager.occurrenceDateKey] as? Double == due.timeIntervalSince1970)
        #expect(try fireDate(of: followUp) == minute(of: due.addingTimeInterval(3_600)))
    }

    @Test
    func aDailyTaskKeepsTodaysFollowUpAndAlsoHasTheNextOne() async throws {
        let fakeCenter = FakeUserNotificationCenterClient()
        let sut = try await makeManager(notificationCenter: fakeCenter)
        let todaysDue = minutesFromNow(-15)
        let yesterdaysDue = try #require(Calendar.current.date(byAdding: .day, value: -1, to: todaysDue))
        let tomorrowsDue = try #require(Calendar.current.date(byAdding: .day, value: 1, to: todaysDue))

        try await sut.resyncCareTaskNotifications(with: [makeInfo(due: yesterdaysDue, frequency: .daily)])

        let days = followUps(in: fakeCenter)
            .compactMap { $0.content.userInfo[NotificationManager.occurrenceDateKey] as? Double }
            .sorted()
        #expect(days == [todaysDue.timeIntervalSince1970, tomorrowsDue.timeIntervalSince1970])
    }

    @Test(arguments: [(newDelay: 30, expected: 1), (newDelay: 10, expected: 0)])
    func aChangedDelayMovesOrDropsTheFollowUp(newDelay: Int, expected: Int) async throws {
        let fakeCenter = FakeUserNotificationCenterClient()
        let sut = try await makeManager(notificationCenter: fakeCenter)
        let due = minutesFromNow(-15)
        try await sut.resyncCareTaskNotifications(with: [makeInfo(due: due)])
        var settings = sut.settings
        settings.overdueReminderDelayMinutes = newDelay
        sut.applySettings(settings)

        try await sut.resyncCareTaskNotifications(with: [makeInfo(due: due)])

        #expect(followUps(in: fakeCenter).count == expected)
        for followUp in followUps(in: fakeCenter) {
            #expect(try fireDate(of: followUp) == minute(of: due.addingTimeInterval(Double(newDelay) * 60)))
        }
    }

    @Test
    func aResyncAfterTheFollowUpFiredDoesNotScheduleItAgain() async throws {
        let fakeCenter = FakeUserNotificationCenterClient()
        let sut = try await makeManager(notificationCenter: fakeCenter)

        try await sut.resyncCareTaskNotifications(with: [makeInfo(due: minutesFromNow(-90))])

        #expect(followUps(in: fakeCenter).isEmpty)
    }

    enum Removal: CaseIterable {
        case completion, delete, remindersOff
    }

    @Test(arguments: Removal.allCases)
    func theKeptFollowUpGoesWhenItIsNoLongerWanted(removal: Removal) async throws {
        let fakeCenter = FakeUserNotificationCenterClient()
        let manager = try await makeManager(notificationCenter: fakeCenter)
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let coordinator = NotificationResyncCoordinator(modelContainer: container, notificationManager: manager)
        manager.onFullResyncAwaited = { try await coordinator.resync() }
        let writer = CareTaskWriter(scheduler: manager)
        let context = container.mainContext
        let task = CareTask(title: "Feed Mochi", category: .feeding)
        let schedule = CareTaskSchedule(
            scheduledDate: minutesFromNow(-15),
            frequency: .once,
            frequencyInterval: 1,
            reminderMinutes: 0
        )
        schedule.task = task
        task.schedules = [schedule]
        context.insert(Caregiver(name: "Primary Caregiver", role: .primary))
        context.insert(task)
        context.insert(schedule)
        try context.save()
        try await coordinator.resync()
        try #require(followUps(in: fakeCenter).count == 1)

        switch removal {
        case .completion:
            try await writer.complete(task, with: CareTaskCompletionInput(), in: context)
        case .delete:
            try await writer.delete(task, in: context)
        case .remindersOff:
            var settings = manager.settings
            settings.isEnabled = false
            manager.applySettings(settings)
            try await coordinator.resync()
        }

        #expect(followUps(in: fakeCenter).isEmpty)
    }

    @Test
    func completingTodayOfADailyTaskRemovesOnlyTodaysFollowUp() async throws {
        let fakeCenter = FakeUserNotificationCenterClient()
        let manager = try await makeManager(notificationCenter: fakeCenter)
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let coordinator = NotificationResyncCoordinator(modelContainer: container, notificationManager: manager)
        manager.onFullResyncAwaited = { try await coordinator.resync() }
        let context = container.mainContext
        let due = minutesFromNow(-15)
        let task = CareTask(title: "Feed Mochi", category: .feeding)
        task.createdAt = due.addingTimeInterval(-60)
        let schedule = CareTaskSchedule(scheduledDate: due, frequency: .daily, frequencyInterval: 1, reminderMinutes: 0)
        schedule.task = task
        task.schedules = [schedule]
        context.insert(Caregiver(name: "Primary Caregiver", role: .primary))
        context.insert(task)
        context.insert(schedule)
        try context.save()
        try await coordinator.resync()
        try #require(followUps(in: fakeCenter).count == 2)

        try await CareTaskWriter(scheduler: manager).complete(task, with: CareTaskCompletionInput(), in: context)

        let days = followUps(in: fakeCenter)
            .compactMap { $0.content.userInfo[NotificationManager.occurrenceDateKey] as? Double }
        let tomorrowsDue = try #require(Calendar.current.date(byAdding: .day, value: 1, to: due))
        #expect(days == [tomorrowsDue.timeIntervalSince1970])
    }

    // MARK: - Helpers

    private func followUps(in fakeCenter: FakeUserNotificationCenterClient) -> [UNNotificationRequest] {
        fakeCenter.pendingRequests.filter { $0.identifier.contains("_overdue_") }
    }

    /// A whole minute, so a calendar trigger can name it exactly.
    private func minutesFromNow(_ minutes: Int) -> Date {
        minute(of: Date().addingTimeInterval(Double(minutes) * 60))
    }

    private func minute(of date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded(.down) * 60)
    }

    private func fireDate(of request: UNNotificationRequest) throws -> Date {
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        return try #require(Calendar.current.date(from: trigger.dateComponents))
    }

    private func makeInfo(due: Date, frequency: CareTaskFrequency = .once) -> NotificationScheduleInfo {
        NotificationScheduleInfo(
            scheduleId: scheduleId,
            taskId: taskId,
            taskTitle: "Feed Mochi",
            taskDescription: nil,
            catNames: "Mochi",
            category: .feeding,
            iconName: "fork.knife",
            priority: .medium,
            scheduledDate: due,
            scheduledTime: nil,
            frequency: frequency,
            frequencyInterval: 1,
            endDate: nil,
            customDays: nil,
            reminderMinutes: 0
        )
    }

    private let taskId = UUID()
    private let scheduleId = UUID()

    private func makeManager(notificationCenter: FakeUserNotificationCenterClient) async throws -> NotificationManager {
        let defaults = try #require(UserDefaults(suiteName: "OverdueFollowUpResyncTests.\(UUID().uuidString)"))
        let sut = NotificationManager(
            notificationCenter: notificationCenter,
            settingsStore: NotificationSettingsStore(userDefaults: defaults, key: "settings")
        )
        await sut.checkAuthorizationStatus()
        return sut
    }
}
