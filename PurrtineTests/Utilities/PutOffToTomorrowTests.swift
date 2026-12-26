import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Purrtine

/// "Remind me tomorrow": the day put off gets no "overdue" alert any more, and the next day rings once.
/// Wall-clock times on a day ahead, or a due time just past: a daily task has the next day's follow-up
/// only once today is due.
@MainActor
struct PutOffToTomorrowTests {
    @Test
    func theOverdueAlertOfThatDayGoesAndStaysGoneAfterAResync() async throws {
        let (center, manager) = try await makeManager()
        let due = try time(9)
        let task = CareTask(title: "Feed Mochi", category: .feeding)
        let reminder = info(task, due: due, frequency: .once)
        manager.onFullResyncAwaited = { try await manager.resyncCareTaskNotifications(with: [reminder]) }
        try await manager.resyncCareTaskNotifications(with: [reminder])
        try #require(followUps(in: center, of: due).count == 1)

        try await snooze(manager, task, occurrence: due, until: try nextDay(due))
        #expect(followUps(in: center, of: due).isEmpty)

        try await manager.resyncCareTaskNotifications(with: [reminder])
        #expect(followUps(in: center, of: due).isEmpty)
        #expect(snoozes(in: center).count == 1)
        #expect(saysTodayIsOpen(snoozes(in: center)) == [false])
    }

    @Test
    func theNextDayRingsOnceAndKeepsItsOwnOverdueAlert() async throws {
        let (center, manager) = try await makeManager()
        let due = justPast()
        let tomorrow = try nextDay(due)
        let task = CareTask(title: "Feed Mochi", category: .feeding)
        let reminder = info(task, due: due, frequency: .daily)
        manager.onFullResyncAwaited = { try await manager.resyncCareTaskNotifications(with: [reminder]) }
        try await manager.resyncCareTaskNotifications(with: [reminder])
        try #require(reminders(in: center, of: tomorrow).count == 1)

        try await snooze(manager, task, occurrence: due, until: tomorrow)
        try await manager.resyncCareTaskNotifications(with: [reminder])

        #expect(reminders(in: center, of: tomorrow).isEmpty)
        #expect(snoozes(in: center).map(occurrence(of:)) == [due])
        #expect(saysTodayIsOpen(snoozes(in: center)) == [true])
        #expect(followUps(in: center, of: tomorrow).count == 1)
    }

    /// An 08:00 task put off to 09:00: tomorrow's follow-up is what would ring together with it.
    @Test(.enabled(if: SameDayFollowUp.isPossibleNow, SameDayFollowUp.reason))
    func theNextDaysOverdueAlertAtTheSnoozeTimeIsTheSameAlert() async throws {
        let (center, manager) = try await makeManager()
        let due = justPast()
        let tomorrow = try nextDay(due)
        let task = CareTask(title: "Feed Mochi", category: .feeding)
        let reminder = info(task, due: due, frequency: .daily)
        manager.onFullResyncAwaited = { try await manager.resyncCareTaskNotifications(with: [reminder]) }
        try await manager.resyncCareTaskNotifications(with: [reminder])

        try await snooze(manager, task, occurrence: due, until: tomorrow.addingTimeInterval(3_600))
        try await manager.resyncCareTaskNotifications(with: [reminder])

        #expect(followUps(in: center, of: tomorrow).isEmpty)
        #expect(reminders(in: center, of: tomorrow).count == 1)
        #expect(saysTodayIsOpen(snoozes(in: center)) == [true])
    }

    /// The second tap replaces the first snooze, after the next day's reminder is already gone.
    @Test
    func aSecondTomorrowKeepsTheLineAboutToday() async throws {
        let (center, manager) = try await makeManager()
        let due = justPast()
        let tomorrow = try nextDay(due)
        let task = CareTask(title: "Feed Mochi", category: .feeding)
        let reminder = info(task, due: due, frequency: .daily)
        manager.onFullResyncAwaited = { try await manager.resyncCareTaskNotifications(with: [reminder]) }
        try await manager.resyncCareTaskNotifications(with: [reminder])

        try await snooze(manager, task, occurrence: due, until: tomorrow)
        try await snooze(manager, task, occurrence: due, until: tomorrow)

        #expect(saysTodayIsOpen(snoozes(in: center)) == [true])
    }

    /// Two hours from 22:00 is still tonight, not "tomorrow".
    @Test
    func aShortSnoozePastMidnightKeepsTheOverdueAlert() async throws {
        let (center, manager) = try await makeManager()
        let due = try time(22)
        let task = CareTask(title: "Feed Mochi", category: .feeding)
        let reminder = info(task, due: due, frequency: .once)
        manager.onFullResyncAwaited = { try await manager.resyncCareTaskNotifications(with: [reminder]) }
        try await manager.resyncCareTaskNotifications(with: [reminder])

        try await snooze(manager, task, occurrence: due, until: due.addingTimeInterval(2 * 3_600 + 600))
        try await manager.resyncCareTaskNotifications(with: [reminder])

        #expect(followUps(in: center, of: due).count == 1)
    }

    /// The merged alert's Complete records its own day only. The next day stays open and reminds again.
    @Test
    func completingTheMergedAlertLeavesTheNextDayOpen() async throws {
        let (center, manager) = try await makeManager()
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let resyncs = NotificationResyncCoordinator(modelContainer: container, notificationManager: manager)
        manager.onFullResyncAwaited = { try await resyncs.resync() }
        let writer = CareTaskWriter(scheduler: manager)
        let actions = NotificationActionCoordinator(
            modelContainer: container,
            taskWriter: writer,
            refusalNotice: SilentCompletionRefusalNotice()
        )
        let context = container.mainContext
        let due = try time(9)
        let day = Calendar.current.startOfDay(for: due)
        let tomorrow = try nextDay(due)
        let task = CareTask(title: "Feed Mochi", category: .feeding)
        let schedule = CareTaskSchedule(scheduledDate: due, frequency: .daily, frequencyInterval: 1, reminderMinutes: 0)
        schedule.task = task
        task.schedules = [schedule]
        context.insert(Caregiver(name: "Primary Caregiver", role: .primary))
        context.insert(task)
        context.insert(schedule)
        try context.save()
        try await resyncs.resync()
        try await snooze(manager, task, occurrence: day, until: tomorrow)
        try #require(reminders(in: center, of: tomorrow).isEmpty)

        let result = await actions.handle(.complete, taskId: task.id, occurrence: day)

        #expect(result.didPerformAction)
        let fresh = ModelContext(container)
        let saved = try #require(try TaskActionService.fetchTask(task.id, in: fresh))
        #expect(saved.completions.map(\.completedForDate) == [day])
        #expect(TaskActionService.openOccurrence(of: saved) == Calendar.current.startOfDay(for: tomorrow))
        #expect(snoozes(in: center).isEmpty)
        #expect(reminders(in: center, of: tomorrow).count == 1)
        #expect(followUps(in: center, of: tomorrow).count == 1)
    }

    // MARK: - Helpers

    private func time(_ hour: Int) throws -> Date {
        let today = Calendar.current.startOfDay(for: Date())
        let ahead = try #require(Calendar.current.date(byAdding: .day, value: 2, to: today))
        return try #require(Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: ahead))
    }

    /// A due time a quarter of an hour ago, on a whole minute.
    private func justPast() -> Date {
        Date(timeIntervalSince1970: ((Date().timeIntervalSince1970 / 60).rounded(.down) - 15) * 60)
    }

    private func nextDay(_ date: Date) throws -> Date {
        try #require(Calendar.current.date(byAdding: .day, value: 1, to: date))
    }

    private func snooze(
        _ manager: NotificationManager,
        _ task: CareTask,
        occurrence: Date,
        until date: Date
    ) async throws {
        try await manager.scheduleSnoozedNotification(
            for: NotificationScheduleInfo(snoozing: task, firingAt: date, occurrence: occurrence),
            delayMinutes: Int((date.timeIntervalSinceNow / 60).rounded(.up))
        )
    }

    private func info(_ task: CareTask, due: Date, frequency: CareTaskFrequency) -> NotificationScheduleInfo {
        NotificationScheduleInfo(
            scheduleId: UUID(),
            taskId: task.id,
            taskTitle: task.title,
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

    private func saysTodayIsOpen(_ requests: [UNNotificationRequest]) -> [Bool] {
        requests.map { $0.content.body.hasSuffix(String(localized: .notificationSnoozeTodayOpenToo)) }
    }

    private func occurrence(of request: UNNotificationRequest) -> Date? {
        (request.content.userInfo[NotificationManager.occurrenceDateKey] as? Double)
            .map(Date.init(timeIntervalSince1970:))
    }

    /// The pending on-time reminders of the day that is due at `due`.
    private func reminders(in center: FakeUserNotificationCenterClient, of due: Date) -> [UNNotificationRequest] {
        center.pendingRequests.filter {
            $0.identifier.hasPrefix("snooze_") == false
                && $0.identifier.contains("_overdue_") == false
                && $0.identifier.hasSuffix("_\(Int(due.timeIntervalSince1970))")
        }
    }

    private func followUps(in center: FakeUserNotificationCenterClient, of due: Date) -> [UNNotificationRequest] {
        center.pendingRequests.filter { $0.identifier.hasSuffix("_overdue_\(Int(due.timeIntervalSince1970))") }
    }

    private func snoozes(in center: FakeUserNotificationCenterClient) -> [UNNotificationRequest] {
        center.pendingRequests.filter { $0.identifier.hasPrefix("snooze_") }
    }

    private func makeManager() async throws -> (FakeUserNotificationCenterClient, NotificationManager) {
        let center = FakeUserNotificationCenterClient()
        let defaults = try #require(UserDefaults(suiteName: "PutOffToTomorrowTests.\(UUID().uuidString)"))
        let manager = NotificationManager(
            notificationCenter: center,
            settingsStore: NotificationSettingsStore(userDefaults: defaults, key: "settings")
        )
        await manager.checkAuthorizationStatus()
        return (center, manager)
    }
}
