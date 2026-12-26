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

    @Test(arguments: zip([1, 2], ["1 task", "2 tasks"]))
    func dayTaskCountUsesTheEnglishPlural(count: Int32, expected: String) {
        var resource = LocalizedStringResource.taskCalendarDayTaskCount(count)
        resource.locale = Locale(identifier: "en_US")

        #expect(String(localized: resource) == expected)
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

    // MARK: - Month grid and day panel

    @Test
    func visibleMonthUsesCalendarAndTimeZoneInsteadOfA42DayGrid() throws {
        var calendar = Calendar(identifier: .hebrew)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let day = try #require(Self.date(2024, 3, 10, calendar: Self.gregorianCalendar()))
        let interval = try #require(calendar.dateInterval(of: .month, for: day))

        let days = TaskCalendarDerivation.daysInMonth(containing: day, calendar: calendar)

        #expect(days.first == interval.start)
        #expect(days.contains(calendar.startOfDay(for: day)))
        #expect(days.count == calendar.range(of: .day, in: .month, for: day)?.count)
        #expect(days.allSatisfy { interval.start <= $0 && $0 < interval.end && calendar.startOfDay(for: $0) == $0 })
    }

    @Test
    func dayDecorationsUseCategoryAndOpenFirstWithThreeDotCap() async throws {
        let fixture = try makeFixture(frequency: .once, endDate: nil)
        fixture.task.category = .medication
        try await fixture.sut.complete(fixture.task, with: CareTaskCompletionInput(), in: fixture.context)
        let day = Calendar.current.startOfDay(for: fixture.schedule.scheduledDate)
        let otherDay = try #require(Calendar.current.date(byAdding: .day, value: 1, to: day))
        let feed = CareTask(title: "Eat", category: .feeding)
        let water = CareTask(title: "Drink", category: .water)
        let play = CareTask(title: "Play", category: .exercise)
        let twoOpen = TaskCalendarDerivation.dotStates(
            for: [day, otherDay], in: [day: [fixture.task, feed, water]], calendar: .current
        )
        let threeOpen = TaskCalendarDerivation.dotStates(
            for: [day], in: [day: [fixture.task, feed, water, play]], calendar: .current
        )

        #expect(twoOpen[day] == [
            .init(category: .feeding, isCompleted: false),
            .init(category: .water, isCompleted: false),
            .init(category: .medication, isCompleted: true)
        ])
        #expect(twoOpen[otherDay] == nil)
        #expect(threeOpen[day] == [
            .init(category: .feeding, isCompleted: false),
            .init(category: .water, isCompleted: false),
            .init(category: .exercise, isCompleted: false)
        ])
    }

    @Test
    func decorationReloadsOnlyChangedAddedAndRemovedDays() {
        let unchanged = Date(timeIntervalSince1970: 0)
        let changed = Date(timeIntervalSince1970: 86_400)
        let removed = Date(timeIntervalSince1970: 172_800)
        let added = Date(timeIntervalSince1970: 259_200)
        let pending = TaskCalendarDerivation.DotState(category: .water, isCompleted: false)
        let completed = TaskCalendarDerivation.DotState(category: .water, isCompleted: true)
        let previous = [unchanged: [pending], changed: [pending], removed: [pending]]
        let next = [unchanged: [pending], changed: [completed], added: [pending]]

        #expect(TaskCalendarDerivation.changedDecorationDays(from: previous, to: next) == [changed, removed, added])
        #expect(TaskCalendarDerivation.changedDecorationDays(from: next, to: next).isEmpty)
    }

    /// The day panel lists the earliest due task first and a task with no due date last; ties fall back
    /// to the title, so the order does not change between renders.
    @Test
    func dayPanelListsEarliestDueFirstThenUndatedByTitle() throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let day = Calendar.current.startOfDay(for: Date())
        let evening = try #require(Calendar.current.date(byAdding: .hour, value: 20, to: day))
        let morning = try #require(Calendar.current.date(byAdding: .hour, value: 8, to: day))
        // Titles in the opposite order of the due times, so the test proves the time decides.
        let late = CareTask(title: "Apple evening")
        let early = CareTask(title: "Zinc morning")
        let undatedB = CareTask(title: "Brush")
        let undatedA = CareTask(title: "Air out")
        for (task, date) in [(late, evening), (early, morning)] {
            let schedule = CareTaskSchedule(scheduledDate: day, scheduledTime: date, frequency: .once)
            schedule.task = task
            task.schedules = [schedule]
            context.insert(schedule)
        }
        for task in [late, early, undatedB, undatedA] {
            context.insert(task)
        }
        try context.save()

        let panel = TaskCalendarDerivation.dayPanelTasks(
            on: morning,
            in: [day: [undatedB, late, undatedA, early]],
            calendar: .current
        )

        #expect(panel.map(\.title) == ["Zinc morning", "Apple evening", "Air out", "Brush"])
        #expect(TaskCalendarDerivation.dayPanelTasks(on: day, in: [:], calendar: .current).isEmpty)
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
