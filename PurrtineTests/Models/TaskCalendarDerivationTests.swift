import Foundation
import SwiftData
import Testing
@testable import Purrtine

@Suite
@MainActor
struct TaskCalendarDerivationTests {
    @Test
    func completedOneTimeTaskRemainsVisibleOnCompletedDay() async throws {
        let fixture = try makeFixture(frequency: .once, endDate: nil)

        try await fixture.sut.complete(fixture.task, with: CareTaskCompletionInput(), in: fixture.context)

        let completedDate = Calendar.current.startOfDay(for: fixture.schedule.scheduledDate)
        let tasksByDate = TaskCalendarDerivation.tasksByDate(from: [fixture.task], in: [completedDate])
        let tasksForDate = TaskCalendarDerivation.tasksForDate(completedDate, in: tasksByDate)

        #expect(tasksByDate[completedDate]?.map(\.id) == [fixture.task.id])
        #expect(tasksForDate.pending.isEmpty)
        #expect(tasksForDate.completed.map(\.id) == [fixture.task.id])
    }

    @Test
    func completedRecurringOccurrenceAppearsOnCompletedDayWithoutDuplicatingFutureDates() async throws {
        let fixture = try makeFixture(frequency: .daily, endDate: nil)
        let calendar = Calendar.current
        let completedDate = fixture.schedule.scheduledDate
        let nextDate = calendar.date(byAdding: .day, value: 1, to: completedDate) ?? completedDate

        try await fixture.sut.complete(
            fixture.task,
            with: CareTaskCompletionInput(completedForDate: completedDate),
            in: fixture.context
        )

        let tasksByDate = TaskCalendarDerivation.tasksByDate(
            from: [fixture.task],
            in: [completedDate, nextDate]
        )
        let completedDay = TaskCalendarDerivation.tasksForDate(completedDate, in: tasksByDate)
        let nextDay = TaskCalendarDerivation.tasksForDate(nextDate, in: tasksByDate)

        #expect(tasksByDate.count == 2)
        #expect(completedDay.pending.isEmpty)
        #expect(completedDay.completed.map(\.id) == [fixture.task.id])
        #expect(nextDay.pending.map(\.id) == [fixture.task.id])
        #expect(nextDay.completed.isEmpty)
    }

    /// Today is due and the caregiver has tomorrow selected in the calendar: Complete passes the
    /// selected day. Nothing is recorded and today stays due, so today's dose is not dropped.
    @Test
    func completingALaterSelectedCalendarDayRecordsNothingAndLeavesTodayDue() async throws {
        let fixture = try makeFixture(frequency: .daily, endDate: nil)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: fixture.schedule.scheduledDate)
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: today))

        await #expect(throws: TaskActionError.occurrenceNotOpen) {
            try await fixture.sut.complete(
                fixture.task,
                with: CareTaskCompletionInput(completedForDate: tomorrow),
                in: fixture.context
            )
        }

        #expect(fixture.task.completions.isEmpty)
        #expect(fixture.task.activeSchedule?.id == fixture.schedule.id)
        let tasksByDate = TaskCalendarDerivation.tasksByDate(from: [fixture.task], in: [today])
        #expect(TaskCalendarDerivation.tasksForDate(today, in: tasksByDate).pending.map(\.id) == [fixture.task.id])
    }

    @Test
    func centurySpanningScheduleOnlyDerivesRequestedSparseDates() throws {
        let calendar = Self.gregorianCalendar()
        let firstDate = try #require(Self.date(1900, 1, 1, calendar: calendar))
        let secondDate = try #require(Self.date(1900, 1, 2, calendar: calendar))
        let sparseDate = try #require(Self.date(2090, 1, 1, calendar: calendar))
        let task = CareTask(title: "Daily medication")
        task.schedules = [
            CareTaskSchedule(
                scheduledDate: firstDate,
                frequency: .daily
            )
        ]

        let tasksByDate = TaskCalendarDerivation.tasksByDate(
            from: [task],
            in: [firstDate, sparseDate],
            calendar: calendar
        )

        #expect(Set(tasksByDate.keys) == [firstDate, sparseDate])
        #expect(tasksByDate[secondDate] == nil)
    }

    @Test
    func derivationUsesInjectedCalendarAcrossDaylightSavingChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let daylightSavingDay = try #require(Self.date(2024, 3, 10, calendar: calendar))
        let nextDay = try #require(Self.date(2024, 3, 11, calendar: calendar))
        let task = CareTask(title: "Daily medication")
        task.schedules = [
            CareTaskSchedule(
                scheduledDate: daylightSavingDay,
                frequency: .daily
            )
        ]

        let tasksByDate = TaskCalendarDerivation.tasksByDate(
            from: [task],
            in: [daylightSavingDay, nextDay],
            calendar: calendar
        )

        #expect(tasksByDate[nextDay]?.map(\.id) == [task.id])
    }

    // MARK: - Week strip

    /// The week strip opens on a Saturday with a Sunday-first week: Saturday is the last cell, which
    /// the strip starts with off screen, so the strip must scroll to it.
    @Test
    func weekStripScrollsToSaturdayAtTheEndOfASundayFirstWeek() throws {
        var calendar = Self.gregorianCalendar()
        calendar.firstWeekday = 1
        let saturday = try #require(Self.date(2026, 12, 19, calendar: calendar))
        let selectedAfternoon = try #require(calendar.date(byAdding: .hour, value: 15, to: saturday))

        let week = TaskCalendarDerivation.weekDates(containing: selectedAfternoon, calendar: calendar)
        let target = TaskCalendarDerivation.weekStripScrollTarget(for: selectedAfternoon, in: week, calendar: calendar)

        #expect(week.count == 7)
        #expect(week.first == Self.date(2026, 12, 13, calendar: calendar))
        #expect(week.last == saturday)
        #expect(target == saturday)
    }

    /// Turkish weeks start on Monday, so Sunday is the last cell there.
    @Test
    func weekStripScrollsToSundayAtTheEndOfAMondayFirstWeek() throws {
        var calendar = Self.gregorianCalendar()
        calendar.firstWeekday = 2
        let sunday = try #require(Self.date(2026, 12, 20, calendar: calendar))

        let week = TaskCalendarDerivation.weekDates(containing: sunday, calendar: calendar)
        let target = TaskCalendarDerivation.weekStripScrollTarget(for: sunday, in: week, calendar: calendar)

        #expect(week.first == Self.date(2026, 12, 14, calendar: calendar))
        #expect(week.last == sunday)
        #expect(target == sunday)
    }

    /// Every day of the week targets its own cell, so the strip's cell ids always contain the target.
    @Test(arguments: 0..<7)
    func weekStripTargetIsTheSelectedDaysOwnCell(dayOffset: Int) throws {
        let calendar = Self.gregorianCalendar()
        let monday = try #require(Self.date(2026, 12, 14, calendar: calendar))
        let selected = try #require(calendar.date(byAdding: .day, value: dayOffset, to: monday))

        let week = TaskCalendarDerivation.weekDates(containing: selected, calendar: calendar)
        let target = try #require(
            TaskCalendarDerivation.weekStripScrollTarget(for: selected, in: week, calendar: calendar)
        )

        #expect(week.contains(target))
        #expect(calendar.isDate(target, inSameDayAs: selected))
    }

    @Test
    func weekStripHasNoTargetForADayOutsideTheWeek() throws {
        let calendar = Self.gregorianCalendar()
        let saturday = try #require(Self.date(2026, 12, 19, calendar: calendar))
        let nextMonth = try #require(Self.date(2027, 1, 19, calendar: calendar))
        let week = TaskCalendarDerivation.weekDates(containing: saturday, calendar: calendar)

        #expect(TaskCalendarDerivation.weekStripScrollTarget(for: nextMonth, in: week, calendar: calendar) == nil)
    }

    private func makeFixture(
        frequency: CareTaskFrequency,
        endDate: Date?
    ) throws -> (
        container: ModelContainer,
        context: ModelContext,
        task: CareTask,
        schedule: CareTaskSchedule,
        sut: any CareTaskWriting
    ) {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let caregiver = Caregiver(name: "Primary Caregiver", role: .primary)
        let task = CareTask(title: "Feed Mochi")
        let schedule = CareTaskSchedule(
            scheduledDate: Calendar.current.startOfDay(for: Date()),
            frequency: frequency,
            frequencyInterval: 1,
            endDate: endDate,
            reminderMinutes: 15
        )

        task.assignedCaregiver = caregiver
        schedule.task = task
        task.schedules = [schedule]

        context.insert(caregiver)
        context.insert(task)
        context.insert(schedule)
        try context.save()

        return (container, context, task, schedule, CareTaskWriter(scheduler: NotificationSchedulerSpy()))
    }

    private static func gregorianCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    private static func date(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        calendar: Calendar
    ) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day))
    }
}
