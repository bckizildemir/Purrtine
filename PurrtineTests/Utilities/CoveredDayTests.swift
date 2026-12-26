import Foundation
import Testing
import UserNotifications
@testable import Purrtine

/// What a snooze stands in for is worked out again on every resync, and a snooze that fails to be
/// added costs no other task its alert.
@MainActor
struct CoveredDayTests {
    /// 59 reminders, the nudge and 4 snoozes: all 64 slots. One of the snoozes is the only alert of
    /// its task's next day.
    @Test
    func aFifthSnoozeThatFailsLeavesEveryOtherAlert() async throws {
        let full = try await fullSet()
        let before = identifiers(in: full.center)
        try #require(before.count == 64)
        let newcomer = full.newcomer
        let fireDates = snoozeFireDates(in: full.center)
        var pendingAtAdd: [Int] = []
        full.center.refusesAdd = {
            pendingAtAdd += othersPending(than: $0, in: full.center)
            return $0.content.userInfo["taskId"] as? String == newcomer.id.uuidString
        }

        await #expect(throws: CocoaError.self) {
            try await snooze(full.manager, newcomer, occurrence: full.due, until: try nextDay(full.due))
        }

        #expect(identifiers(in: full.center) == before)
        #expect(snoozeFireDates(in: full.center) == fireDates)
        #expect(pendingAtAdd.allSatisfy { $0 < 64 })
    }

    @Test
    func aFifthSnoozeThatSucceedsBringsBackTheAlertOfTheOneItReplaced() async throws {
        let full = try await fullSet()
        let tomorrow = try nextDay(full.due)
        try #require(reminders(in: full.center, task: full.first, of: tomorrow).isEmpty)
        let newcomer = full.newcomer

        var pendingAtAdd: [Int] = []
        full.center.refusesAdd = {
            pendingAtAdd += othersPending(than: $0, in: full.center)
            return false
        }

        try await snooze(full.manager, newcomer, occurrence: full.due, until: tomorrow.addingTimeInterval(7_200))

        #expect(pendingAtAdd.allSatisfy { $0 < 64 })
        #expect(snoozes(in: full.center).count == 4)
        #expect(snoozes(in: full.center, of: full.first).isEmpty)
        #expect(reminders(in: full.center, task: full.first, of: tomorrow).count == 1)
    }

    /// A second tap for the same day replaces its own snooze, so with 64 pending nothing has to make
    /// room for it, and a refused add leaves the old one where it was.
    @Test
    func aRefusedSecondSnoozeOfTheSameDayTakesNothingOut() async throws {
        let full = try await fullSet()
        let before = identifiers(in: full.center)
        let old = try #require(snoozes(in: full.center, of: full.first).first?.identifier)
        var seenAtAdd: [(replacesOld: Bool, oldPending: Bool)] = []
        full.center.refusesAdd = {
            // Only the new one is refused, not anything put back after it.
            guard seenAtAdd.isEmpty, $0.identifier.hasPrefix("snooze_\(full.first.id.uuidString)") else {
                return false
            }
            seenAtAdd.append(($0.identifier == old, identifiers(in: full.center).contains(old)))
            return true
        }

        await #expect(throws: CocoaError.self) {
            try await snooze(full.manager, full.first, occurrence: full.due, until: try nextDay(full.due))
        }

        #expect(seenAtAdd.map(\.replacesOld) == [true])
        #expect(seenAtAdd.map(\.oldPending) == [true])
        #expect(identifiers(in: full.center) == before)
    }

    /// The old snooze's time passes while the new one is being refused: put back, it rings at once.
    @Test
    func anOverdueSnoozePutBackRingsAtOnce() async throws {
        let full = try await fullSet()
        let old = try #require(snoozes(in: full.center, of: full.first).first)
        let content = try #require(old.content.mutableCopy() as? UNMutableNotificationContent)
        content.userInfo["snoozeFireDate"] = Date().addingTimeInterval(-1).timeIntervalSince1970
        try await full.center.add(UNNotificationRequest(
            identifier: old.identifier,
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3_600, repeats: false)
        ))
        full.center.refusesAdd = { $0.content.userInfo["taskId"] as? String == full.newcomer.id.uuidString }

        await #expect(throws: CocoaError.self) {
            try await snooze(full.manager, full.newcomer, occurrence: full.due, until: try nextDay(full.due))
        }

        let putBack = try #require(snoozes(in: full.center, of: full.first).first)
        let trigger = try #require(putBack.trigger as? UNTimeIntervalNotificationTrigger)
        #expect(trigger.timeInterval <= 1)
    }

    /// Put off from 11:00 to 09:00 tomorrow, then the task moves to 09:00.
    @Test
    func anEditThatMovesTomorrowOntoTheSnoozeAddsTheLine() async throws {
        let (center, manager) = try await makeManager()
        let due = try time(11)
        let task = CareTask(title: "Feed Mochi", category: .feeding)
        let nineTomorrow = try nextDay(try time(9))
        try await manager.resyncCareTaskNotifications(with: [info(task, due: due)])
        try await snooze(manager, task, occurrence: due, until: nineTomorrow)
        try #require(saysTodayIsOpen(snoozes(in: center)) == [false])

        try await manager.resyncCareTaskNotifications(with: [info(task, due: try time(9))])

        #expect(saysTodayIsOpen(snoozes(in: center)) == [true])
        #expect(reminders(in: center, task: task, of: nineTomorrow).isEmpty)
    }

    /// Merged at 09:00, then the task moves to 11:00, or to once a week: tomorrow is its own alert
    /// again, or there is no tomorrow. A time-zone change moves the wall clock the same way.
    @Test(arguments: [(hour: 11, frequency: CareTaskFrequency.daily), (hour: 9, frequency: .weekly)])
    func anEditThatTakesTomorrowOffTheSnoozeRemovesTheLine(hour: Int, frequency: CareTaskFrequency) async throws {
        let (center, manager) = try await makeManager()
        let due = try time(9)
        let task = CareTask(title: "Feed Mochi", category: .feeding)
        let tomorrow = try nextDay(due)
        try await manager.resyncCareTaskNotifications(with: [info(task, due: due)])
        try await snooze(manager, task, occurrence: due, until: tomorrow)
        try #require(saysTodayIsOpen(snoozes(in: center)) == [true])
        let armedAt = try #require(fireDate(of: snoozes(in: center)))

        try await manager.resyncCareTaskNotifications(with: [info(task, due: try time(hour), frequency: frequency)])

        #expect(saysTodayIsOpen(snoozes(in: center)) == [false])
        #expect(try #require(fireDate(of: snoozes(in: center))) == armedAt)
        if frequency == .daily {
            #expect(reminders(in: center, task: task, of: try nextDay(try time(hour))).count == 1)
        }
    }

    /// The snooze cannot be written again with the line: two alerts are better than a silent day.
    @Test
    func aSnoozeThatCannotTakeTheLineLeavesTheOrdinaryAlert() async throws {
        let (center, manager) = try await makeManager()
        let task = CareTask(title: "Feed Mochi", category: .feeding)
        let nineTomorrow = try nextDay(try time(9))
        try await manager.resyncCareTaskNotifications(with: [info(task, due: try time(11))])
        try await snooze(manager, task, occurrence: try time(11), until: nineTomorrow)
        center.refusesAdd = { $0.identifier.hasPrefix("snooze_") }

        await #expect(throws: CocoaError.self) {
            try await manager.resyncCareTaskNotifications(with: [info(task, due: try time(9))])
        }

        #expect(snoozes(in: center).count == 1)
        #expect(reminders(in: center, task: task, of: nineTomorrow).count == 1)
    }

    /// The task turns weekly and the old line cannot be taken off: the pass fails, the snooze stays,
    /// and the next pass takes the line off.
    @Test
    func aLineThatCannotBeTakenOffFailsThePassAndTheNextOneTriesAgain() async throws {
        let (center, manager) = try await makeManager()
        let due = try time(9)
        let task = CareTask(title: "Feed Mochi", category: .feeding)
        try await manager.resyncCareTaskNotifications(with: [info(task, due: due)])
        try await snooze(manager, task, occurrence: due, until: try nextDay(due))
        try #require(saysTodayIsOpen(snoozes(in: center)) == [true])
        let weekly = [info(task, due: due, frequency: .weekly)]
        center.refusesAdd = { $0.identifier.hasPrefix("snooze_") }

        await #expect(throws: CocoaError.self) {
            try await manager.resyncCareTaskNotifications(with: weekly)
        }

        #expect(snoozes(in: center).count == 1)
        center.refusesAdd = nil
        try await manager.resyncCareTaskNotifications(with: weekly)
        #expect(saysTodayIsOpen(snoozes(in: center)) == [false])
    }

    /// 04:00 by the clock, also on the nights the clock jumps.
    @Test(arguments: [
        (month: 3, day: 29, hour: 4, minute: 15, careDay: 29),
        (month: 10, day: 25, hour: 3, minute: 30, careDay: 24),
        (month: 6, day: 10, hour: 3, minute: 59, careDay: 9),
        (month: 6, day: 10, hour: 4, minute: 0, careDay: 10)
    ])
    func theDayStartsAtFourByTheClock(month: Int, day: Int, hour: Int, minute: Int, careDay: Int) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/London"))
        let parts = DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute)
        let date = try #require(calendar.date(from: parts))

        let result = NotificationManager.careDay(of: date, calendar: calendar)

        #expect(calendar.component(.day, from: result) == careDay)
    }

    // MARK: - Helpers

    private struct FullSet {
        let center: FakeUserNotificationCenterClient
        let manager: NotificationManager
        let due: Date
        let first: CareTask
        /// A fifth task with no snooze yet.
        let newcomer: CareTask
    }

    /// Three daily tasks fill the 59 reminders; four snoozes fill their slots, the oldest one being the
    /// "tomorrow" of the first task.
    private func fullSet() async throws -> FullSet {
        let (center, manager) = try await makeManager()
        let due = try time(9)
        let tasks = ["A", "B", "C", "D"].map { CareTask(title: $0, category: .feeding) }
        let newcomer = CareTask(title: "Brush", category: .grooming)
        let infos = tasks.prefix(3).map { info($0, due: due) }
            + [tasks[3], newcomer].map { info($0, due: due, frequency: .once) }
        manager.onFullResyncAwaited = { try await manager.resyncCareTaskNotifications(with: infos) }
        try await manager.resyncCareTaskNotifications(with: infos)
        for (index, task) in tasks.enumerated() {
            try await snooze(manager, task, occurrence: due, until: try nextDay(due).addingTimeInterval(Double(index) * 600))
            await waitForNextMillisecond()
        }
        return FullSet(center: center, manager: manager, due: due, first: tasks[0], newcomer: newcomer)
    }

    /// The oldest snooze is told apart by the millisecond stamp in its identifier.
    private func waitForNextMillisecond() async {
        let stamp = Int(Date().timeIntervalSince1970 * 1_000)
        while Int(Date().timeIntervalSince1970 * 1_000) == stamp {
            await Task.yield()
        }
    }

    private func time(_ hour: Int) throws -> Date {
        let today = Calendar.current.startOfDay(for: Date())
        let ahead = try #require(Calendar.current.date(byAdding: .day, value: 2, to: today))
        return try #require(Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: ahead))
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

    private func info(_ task: CareTask, due: Date, frequency: CareTaskFrequency = .daily) -> NotificationScheduleInfo {
        NotificationScheduleInfo(
            scheduleId: UUID(uuid: task.id.uuid),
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

    /// How many requests an add joins; none counted for one that only replaces its own identifier.
    private func othersPending(
        than request: UNNotificationRequest,
        in center: FakeUserNotificationCenterClient
    ) -> [Int] {
        identifiers(in: center).contains(request.identifier) ? [] : [center.pendingRequests.count]
    }

    private func snoozeFireDates(in center: FakeUserNotificationCenterClient) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: snoozes(in: center).compactMap { request in
            fireDate(of: [request]).map { (request.identifier, $0) }
        })
    }

    private func identifiers(in center: FakeUserNotificationCenterClient) -> Set<String> {
        Set(center.pendingRequests.map(\.identifier))
    }

    private func reminders(
        in center: FakeUserNotificationCenterClient,
        task: CareTask,
        of due: Date
    ) -> [UNNotificationRequest] {
        center.pendingRequests.filter {
            $0.identifier.hasPrefix(task.id.uuidString)
                && $0.identifier.contains("_overdue_") == false
                && $0.identifier.hasSuffix("_\(Int(due.timeIntervalSince1970))")
        }
    }

    private func snoozes(
        in center: FakeUserNotificationCenterClient,
        of task: CareTask? = nil
    ) -> [UNNotificationRequest] {
        center.pendingRequests.filter {
            $0.identifier.hasPrefix("snooze_\(task?.id.uuidString ?? "")")
        }
    }

    private func saysTodayIsOpen(_ requests: [UNNotificationRequest]) -> [Bool] {
        requests.map { $0.content.body.hasSuffix(String(localized: .notificationSnoozeTodayOpenToo)) }
    }

    /// The fire time a snooze keeps for itself; its trigger only counts seconds from its own add.
    private func fireDate(of requests: [UNNotificationRequest]) -> Double? {
        requests.first?.content.userInfo["snoozeFireDate"] as? Double
    }

    private func makeManager() async throws -> (FakeUserNotificationCenterClient, NotificationManager) {
        let center = FakeUserNotificationCenterClient()
        let defaults = try #require(UserDefaults(suiteName: "CoveredDayTests.\(UUID().uuidString)"))
        let manager = NotificationManager(
            notificationCenter: center,
            settingsStore: NotificationSettingsStore(userDefaults: defaults, key: "settings")
        )
        // No follow-up: the ordinary reminder is the next day's only alert.
        var settings = manager.settings
        settings.overdueReminderDelayMinutes = nil
        manager.applySettings(settings)
        await manager.checkAuthorizationStatus()
        return (center, manager)
    }
}
