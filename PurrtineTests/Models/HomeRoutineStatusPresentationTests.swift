import Foundation
import SwiftData
import Testing
@testable import Purrtine

@Suite
@MainActor
struct HomeRoutineStatusPresentationTests {
    private let locale = Locale(identifier: "en_US_POSIX")
    private let timeZone = TimeZone(secondsFromGMT: 0)!

    @Test
    func rowsAreDerivedPerTaskNotPerCompletion() {
        let referenceDate = makeDate(year: 2026, month: 4, day: 7, hour: 12)

        let feedingTask = makeTask(
            title: "Feed Cats",
            dueDate: makeDate(year: 2026, month: 4, day: 8, hour: 8),
            completionDates: [
                makeDate(year: 2026, month: 4, day: 7, hour: 8),
                makeDate(year: 2026, month: 4, day: 6, hour: 8),
                makeDate(year: 2026, month: 4, day: 5, hour: 8),
                makeDate(year: 2026, month: 4, day: 4, hour: 8)
            ]
        )
        let litterTask = makeTask(
            title: "Change Litter",
            dueDate: makeDate(year: 2026, month: 4, day: 8, hour: 9),
            completionDates: [makeDate(year: 2026, month: 4, day: 2, hour: 9)]
        )
        let fountainTask = makeTask(
            title: "Clean Water Fountain",
            dueDate: makeDate(year: 2026, month: 4, day: 9, hour: 10),
            completionDates: [makeDate(year: 2026, month: 3, day: 23, hour: 10)]
        )

        let rows = HomeRoutineStatusPresentation.rows(
            from: [feedingTask, litterTask, fountainTask],
            referenceDate: referenceDate,
            locale: locale,
            calendar: makeCalendar()
        )

        let actualIDs = Set(rows.map(\.taskID))
        let expectedIDs: Set<UUID> = [feedingTask.id, litterTask.id, fountainTask.id]

        #expect(actualIDs == expectedIDs)
        #expect(rows.count == 3)
    }

    @Test
    func recencyIsTodayOnlyBecauseOfTodaysRealCompletionNotAFillInForYesterday() {
        let now = makeDate(year: 2026, month: 11, day: 16, hour: 12)
        let task = makeTask(
            title: "Brush Coat",
            dueDate: makeDate(year: 2026, month: 11, day: 17, hour: 9),
            completionDates: [makeDate(year: 2026, month: 11, day: 16, hour: 8)]
        )
        // A day filled in for yesterday: it must not replace today's real completion.
        addFillIn(to: task, careDay: makeDate(year: 2026, month: 11, day: 15, hour: 0))

        let row = HomeRoutineStatusPresentation.rows(
            from: [task], referenceDate: now, locale: locale, calendar: makeCalendar()
        ).first

        #expect(row?.lastCompletionDate == makeDate(year: 2026, month: 11, day: 16, hour: 8))
        #expect(row?.primaryRecencyText == String(localized: .homeRoutineStatusLastDone(
            String(localized: .homeRoutineStatusToday)
        )))
    }

    @Test
    func aFillInForThreeDaysAgoAloneIsNotToday() {
        let now = makeDate(year: 2026, month: 11, day: 16, hour: 12)
        let task = makeTask(
            title: "Brush Coat",
            dueDate: makeDate(year: 2026, month: 11, day: 17, hour: 9),
            completionDates: []
        )
        addFillIn(to: task, careDay: makeDate(year: 2026, month: 11, day: 13, hour: 0))

        let row = HomeRoutineStatusPresentation.rows(
            from: [task], referenceDate: now, locale: locale, calendar: makeCalendar()
        ).first

        #expect(row?.lastCompletionDate == makeDate(year: 2026, month: 11, day: 13, hour: 0))
        #expect(row?.primaryRecencyText == String(localized: .homeRoutineStatusLastDone(
            String(localized: .homeRoutineStatusDaysAgo(3))
        )))
        #expect(row?.secondaryTimestampText == "Nov 13, 2026")
    }

    @Test
    func aPlainLateTapMakesRecencyTodayWithItsRealTime() {
        let now = makeDate(year: 2026, month: 11, day: 16, hour: 12)
        let task = makeTask(
            title: "Brush Coat",
            dueDate: makeDate(year: 2026, month: 11, day: 17, hour: 9),
            completionDates: []
        )
        // Due three days ago, tapped today at 11:00: done today, with its time.
        addCompletion(
            to: task,
            recordedAt: makeDate(year: 2026, month: 11, day: 16, hour: 11),
            careDay: makeDate(year: 2026, month: 11, day: 13, hour: 0)
        )

        let row = HomeRoutineStatusPresentation.rows(
            from: [task], referenceDate: now, locale: locale, calendar: makeCalendar()
        ).first

        #expect(row?.lastCompletionDate == makeDate(year: 2026, month: 11, day: 16, hour: 11))
        #expect(row?.primaryRecencyText == String(localized: .homeRoutineStatusLastDone(
            String(localized: .homeRoutineStatusToday)
        )))
        // Not the day-only text a fill-in gets: the real time is part of it.
        #expect(row?.secondaryTimestampText != "Nov 16, 2026")
        #expect(row?.secondaryTimestampText.hasPrefix("Nov 16, 2026") == true)
    }

    @Test
    func rowsExcludeTasksWithNoCompletionHistory() {
        let referenceDate = makeDate(year: 2026, month: 4, day: 7, hour: 12)

        let neverCompleted = makeTask(
            title: "Brush Teeth",
            dueDate: makeDate(year: 2026, month: 4, day: 12, hour: 9),
            completionDates: []
        )
        let completed = makeTask(
            title: "Feed Cats",
            dueDate: makeDate(year: 2026, month: 4, day: 8, hour: 8),
            completionDates: [makeDate(year: 2026, month: 4, day: 6, hour: 8)]
        )

        let rows = HomeRoutineStatusPresentation.rows(
            from: [neverCompleted, completed],
            referenceDate: referenceDate,
            locale: locale,
            calendar: makeCalendar()
        )

        #expect(rows.map(\.taskID) == [completed.id])
    }

    @Test
    func rowsSortByAttentionThenStaleCompletionAge() {
        let referenceDate = makeDate(year: 2026, month: 4, day: 7, hour: 12)

        let overdue = makeTask(
            title: "Clean Litter",
            dueDate: makeDate(year: 2026, month: 4, day: 5, hour: 9),
            completionDates: [makeDate(year: 2026, month: 4, day: 1, hour: 9)]
        )
        let dueToday = makeTask(
            title: "Feed Cats",
            dueDate: makeDate(year: 2026, month: 4, day: 7, hour: 18),
            completionDates: [makeDate(year: 2026, month: 4, day: 6, hour: 18)]
        )
        let dueTomorrow = makeTask(
            title: "Refresh Water",
            dueDate: makeDate(year: 2026, month: 4, day: 8, hour: 8),
            completionDates: [makeDate(year: 2026, month: 4, day: 6, hour: 8)]
        )
        let laterStale = makeTask(
            title: "Trim Nails",
            dueDate: makeDate(year: 2026, month: 4, day: 12, hour: 10),
            completionDates: [makeDate(year: 2026, month: 3, day: 20, hour: 10)]
        )
        let laterRecent = makeTask(
            title: "Play Time",
            dueDate: makeDate(year: 2026, month: 4, day: 11, hour: 10),
            completionDates: [makeDate(year: 2026, month: 4, day: 6, hour: 10)]
        )

        let rows = HomeRoutineStatusPresentation.rows(
            from: [laterRecent, dueTomorrow, overdue, laterStale, dueToday],
            referenceDate: referenceDate,
            locale: locale,
            calendar: makeCalendar()
        )

        let actualOrder = rows.map(\.taskID)
        let expectedOrder = [
            overdue.id,
            dueToday.id,
            dueTomorrow.id,
            laterStale.id,
            laterRecent.id
        ]

        #expect(actualOrder == expectedOrder)
    }

    @Test
    func rowsUseFullWordRelativeTime() throws {
        let referenceDate = makeDate(year: 2026, month: 4, day: 7, hour: 12)
        let staleTask = makeTask(
            title: "Clean Water Fountain",
            dueDate: makeDate(year: 2026, month: 4, day: 10, hour: 9),
            completionDates: [makeDate(year: 2026, month: 3, day: 23, hour: 9)]
        )

        let rows = HomeRoutineStatusPresentation.rows(
            from: [staleTask],
            referenceDate: referenceDate,
            locale: locale,
            calendar: makeCalendar()
        )

        let staleRow = try #require(rows.first { $0.taskID == staleTask.id })

        #expect(staleRow.primaryRecencyText.contains("15 days ago"))
        #expect(staleRow.primaryRecencyText.contains("15d") == false)
    }

    private func makeTask(
        title: String,
        dueDate: Date,
        completionDates: [Date]
    ) -> CareTask {
        let task = CareTask(title: title, iconName: "checkmark.circle")
        let schedule = CareTaskSchedule(scheduledDate: dueDate, frequency: .weekly)
        schedule.task = task
        task.schedules = [schedule]

        let completions = completionDates.map { completionDate in
            let completion = CareTaskCompletion(
                completedAt: completionDate,
                completedForDate: completionDate
            )
            // Pin the care day to the suite's calendar, not the machine's time zone.
            completion.completedForDate = makeCalendar().startOfDay(for: completionDate)
            completion.task = task
            return completion
        }

        task.completions = completions
        return task
    }

    // MARK: - Time-zone travel (#193)

    // Recorded at home, in the machine's own time zone as `TaskActionService` does it, then read three
    // hours further west (Istanbul to London).

    @Test
    func aRealCompletionReadsOnTheClockOfTheZoneTheUserTravelledTo() throws {
        let doneAt = try homeDate(day: 16, hour: 9, minute: 30)
        let fixture = try makeRecordedTask(with: CareTaskCompletionInput(), now: doneAt)

        let row = try #require(try rowAfterTravelWest(of: fixture.task))

        // iOS writes a narrow space before "AM"; which space it is does not matter here.
        let shown = row.secondaryTimestampText.replacing("\u{202F}", with: " ")
        #expect(shown == "Nov 16, 2026 6:30 AM")
    }

    /// Home's midnight is 21:00 of the day before in the west, so the row names the wrong day.
    /// Fixing it needs the care day stored without a zone, which changes the saved data.
    @Test(.bug("https://github.com/bckizildemir/Purrtine/issues/193", id: 193))
    func aFillInKeepsItsDayAndShowsNoTimeAfterTravelWest() throws {
        let fixture = try makeRecordedTask(
            with: CareTaskCompletionInput(completedForDate: homeDate(day: 15)),
            now: homeDate(day: 16, hour: 12)
        )

        let shown = try #require(try rowAfterTravelWest(of: fixture.task)).secondaryTimestampText

        withKnownIssue("A filled-in day shows as the day before after travel west") {
            #expect(shown == "Nov 15, 2026")
        } matching: { _ in
            shown == "Nov 14, 2026"
        }
    }

    private func homeDate(day: Int, hour: Int = 0, minute: Int = 0) throws -> Date {
        try #require(homeCalendar.date(
            from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute)
        ))
    }

    private var homeCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Calendar.current.timeZone
        return calendar
    }

    /// The caller keeps the container: without it the task's store is gone.
    private func makeRecordedTask(
        with input: CareTaskCompletionInput,
        now: Date
    ) throws -> (container: ModelContainer, task: CareTask) {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let task = CareTask(title: "Brush Coat")
        task.createdAt = try homeDate(day: 1)
        let schedule = CareTaskSchedule(scheduledDate: try homeDate(day: 16), frequency: .daily)
        schedule.task = task
        task.schedules = [schedule]
        context.insert(Caregiver(name: "Primary Caregiver", role: .primary))
        context.insert(task)
        context.insert(schedule)
        try context.save()
        try TaskActionService.recordCompletion(of: task, with: input, in: context, now: now)
        return (container, task)
    }

    private func rowAfterTravelWest(of task: CareTask) throws -> HomeRoutineStatusPresentation.Row? {
        let now = try homeDate(day: 16, hour: 12)
        var calendar = homeCalendar
        let homeOffset = homeCalendar.timeZone.secondsFromGMT(for: now)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: homeOffset - 3 * 3_600))
        return HomeRoutineStatusPresentation.rows(
            from: [task], referenceDate: now, locale: locale, calendar: calendar
        ).first
    }

    /// A completion done at `recordedAt` that counts for the earlier or same day `careDay`: a plain
    /// late tap, with its real time.
    private func addCompletion(to task: CareTask, recordedAt: Date, careDay: Date) {
        let completion = CareTaskCompletion(completedAt: recordedAt, completedForDate: careDay)
        completion.completedForDate = makeCalendar().startOfDay(for: careDay)
        completion.task = task
        task.completions.append(completion)
    }

    /// A day filled in with no real time: `completedAt` holds the same start-of-day instant as
    /// `completedForDate`, which the fixture pins to the suite's calendar.
    private func addFillIn(to task: CareTask, careDay: Date) {
        let completion = CareTaskCompletion(completedForDate: careDay)
        completion.completedForDate = makeCalendar().startOfDay(for: careDay)
        completion.completedAt = completion.completedForDate
        completion.task = task
        task.completions.append(completion)
    }

    private func makeCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    private func makeDate(year: Int, month: Int, day: Int, hour: Int) -> Date {
        let calendar = makeCalendar()
        return calendar.date(
            from: DateComponents(
                timeZone: timeZone,
                year: year,
                month: month,
                day: day,
                hour: hour
            )
        ) ?? .distantPast
    }
}
