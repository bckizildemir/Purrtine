import Foundation
import Testing
import UserNotifications
@testable import Purrtine

/// A snooze and a scheduled alert of one task within five minutes are one alert: the snooze, at the
/// later of the two times.
@MainActor
struct SameMinuteAlertTests {
    private let taskId: UUID
    private let task: CareTask

    init() {
        let task = CareTask(title: "Feed Mochi", category: .feeding)
        self.task = task
        taskId = task.id
    }

    @Test
    func anHourSnoozeAtTheDueTimeAndTheFollowUpAreOneAlert() async throws {
        let (fakeCenter, sut, info, due) = try await scheduled(dueInMinutes: 0)

        try await sut.scheduleSnoozedNotification(for: snoozeInfo(due: due), delayMinutes: 60)

        #expect(followUps(in: fakeCenter).isEmpty)
        #expect(snoozes(in: fakeCenter).count == 1)

        try await sut.resyncCareTaskNotifications(with: [info])

        #expect(followUps(in: fakeCenter).isEmpty)
        #expect(snoozes(in: fakeCenter).count == 1)
    }

    /// The follow-up is two minutes after the snooze: the one alert comes at the follow-up's time, so
    /// no later resync can bring a second one.
    @Test
    func aSnoozeShortlyBeforeTheFollowUpMovesToItsTime() async throws {
        let (fakeCenter, sut, _, due) = try await scheduled(dueInMinutes: 2)

        try await sut.scheduleSnoozedNotification(for: snoozeInfo(due: due), delayMinutes: 60)

        #expect(followUps(in: fakeCenter).isEmpty)
        let trigger = try #require(snoozes(in: fakeCenter).first?.trigger as? UNTimeIntervalNotificationTrigger)
        let followUpDate = due.addingTimeInterval(3_600)
        #expect(abs(Date().addingTimeInterval(trigger.timeInterval).timeIntervalSince(followUpDate)) < 5)
    }

    @Test
    func aSnoozePendingBeforeTheFollowUpIsScheduledKeepsItOut() async throws {
        let fakeCenter = FakeUserNotificationCenterClient()
        let sut = try await makeManager(notificationCenter: fakeCenter)
        let due = wholeMinute(inMinutes: 0)
        try await sut.scheduleSnoozedNotification(for: snoozeInfo(due: due), delayMinutes: 60)

        try await sut.resyncCareTaskNotifications(with: [reminderInfo(due: due)])

        #expect(followUps(in: fakeCenter).isEmpty)
    }

    @Test
    func aSnoozeThatCannotBeScheduledLeavesTheFollowUp() async throws {
        let (fakeCenter, sut, _, due) = try await scheduled(dueInMinutes: 0)
        fakeCenter.addError = CocoaError(.featureUnsupported)

        await #expect(throws: CocoaError.self) {
            try await sut.scheduleSnoozedNotification(for: snoozeInfo(due: due), delayMinutes: 60)
        }

        #expect(followUps(in: fakeCenter).count == 1)
    }

    /// A snooze within the same day keeps a follow-up at a clearly different time.
    @Test(arguments: [10, 30, 40])
    func aSnoozeAtAClearlyDifferentTimeKeepsTheFollowUp(delay: Int) async throws {
        let (fakeCenter, sut, info, due) = try await scheduled(dueInMinutes: 0)

        try await sut.scheduleSnoozedNotification(for: snoozeInfo(due: due), delayMinutes: delay)
        try await sut.resyncCareTaskNotifications(with: [info])

        #expect(followUps(in: fakeCenter).count == 1)
        #expect(snoozes(in: fakeCenter).count == 1)
    }

    @Test(.enabled(if: SameDayFollowUp.isPossibleNow, SameDayFollowUp.reason))
    func aSnoozeOfAnotherDayAtTheSameTimeIsStillOneAlert() async throws {
        let (fakeCenter, sut, info, due) = try await scheduled(dueInMinutes: 0)
        let yesterday = try #require(Calendar.current.date(byAdding: .day, value: -1, to: due))

        try await sut.scheduleSnoozedNotification(for: snoozeInfo(due: yesterday), delayMinutes: 60)
        try await sut.resyncCareTaskNotifications(with: [info])

        #expect(followUps(in: fakeCenter).isEmpty)
        #expect(snoozes(in: fakeCenter).count == 1)
    }

    @Test
    func replacingTheCloseSnoozeWithAnEarlierOneBringsTheFollowUpBack() async throws {
        let (fakeCenter, sut, info, due) = try await scheduled(dueInMinutes: 0)
        sut.onFullResyncAwaited = { try await sut.resyncCareTaskNotifications(with: [info]) }
        try await sut.scheduleSnoozedNotification(for: snoozeInfo(due: due), delayMinutes: 60)
        try #require(followUps(in: fakeCenter).isEmpty)

        try await sut.scheduleSnoozedNotification(for: snoozeInfo(due: due), delayMinutes: 30)

        #expect(followUps(in: fakeCenter).count == 1)
        #expect(snoozes(in: fakeCenter).count == 1)
    }

    /// A delete whose save failed cancels the snoozes and runs no resync of its own.
    @Test
    func cancellingTheCloseSnoozeAsksForAResyncToBringTheFollowUpBack() async throws {
        let (_, sut, _, due) = try await scheduled(dueInMinutes: 0)
        try await sut.scheduleSnoozedNotification(for: snoozeInfo(due: due), delayMinutes: 60)
        var requests = 0
        sut.onFullResyncRequested = { requests += 1 }

        await sut.cancelSnoozedNotifications(forTaskId: taskId)

        #expect(requests == 1)
    }

    // MARK: - Helpers

    private func scheduled(
        dueInMinutes: Int
    ) async throws -> (FakeUserNotificationCenterClient, NotificationManager, NotificationScheduleInfo, Date) {
        let fakeCenter = FakeUserNotificationCenterClient()
        let sut = try await makeManager(notificationCenter: fakeCenter)
        let due = wholeMinute(inMinutes: dueInMinutes)
        let info = reminderInfo(due: due)
        try await sut.resyncCareTaskNotifications(with: [info])
        try #require(followUps(in: fakeCenter).count == 1)
        return (fakeCenter, sut, info, due)
    }

    /// The minute that is running now, plus `minutes`.
    private func wholeMinute(inMinutes minutes: Int) -> Date {
        let now = (Date().timeIntervalSince1970 / 60).rounded(.down) * 60
        return Date(timeIntervalSince1970: now + Double(minutes) * 60)
    }

    private func followUps(in fakeCenter: FakeUserNotificationCenterClient) -> [UNNotificationRequest] {
        fakeCenter.pendingRequests.filter { $0.identifier.contains("_overdue_") }
    }

    private func snoozes(in fakeCenter: FakeUserNotificationCenterClient) -> [UNNotificationRequest] {
        fakeCenter.pendingRequests.filter { $0.identifier.hasPrefix("snooze_") }
    }

    private func snoozeInfo(due: Date) -> NotificationScheduleInfo {
        NotificationScheduleInfo(snoozing: task, firingAt: Date(), occurrence: due)
    }

    private func reminderInfo(due: Date) -> NotificationScheduleInfo {
        NotificationScheduleInfo(
            scheduleId: UUID(),
            taskId: taskId,
            taskTitle: "Feed Mochi",
            taskDescription: nil,
            catNames: "Mochi",
            category: .feeding,
            iconName: "fork.knife",
            priority: .medium,
            scheduledDate: due,
            scheduledTime: nil,
            frequency: .once,
            frequencyInterval: 1,
            endDate: nil,
            customDays: nil,
            reminderMinutes: 0
        )
    }

    private func makeManager(notificationCenter: FakeUserNotificationCenterClient) async throws -> NotificationManager {
        let defaults = try #require(UserDefaults(suiteName: "SameMinuteAlertTests.\(UUID().uuidString)"))
        let sut = NotificationManager(
            notificationCenter: notificationCenter,
            settingsStore: NotificationSettingsStore(userDefaults: defaults, key: "settings")
        )
        await sut.checkAuthorizationStatus()
        return sut
    }
}
