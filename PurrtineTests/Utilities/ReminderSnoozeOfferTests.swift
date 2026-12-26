import Foundation
import Testing
import UserNotifications
@testable import Purrtine

/// The snooze offers fit the time of day, as in Apple's Reminders (owner, 2026-12-25).
@MainActor
struct ReminderSnoozeOfferTests {
    @Test(arguments: [
        (4, ReminderDayPart.day), (16, .day), (17, .evening), (21, .evening), (22, .night), (0, .night), (3, .night)
    ])
    func eachHourBelongsToOnePartOfTheDay(hour: Int, expected: ReminderDayPart) throws {
        #expect(ReminderDayPart(containing: try date(day: 10, hour: hour), calendar: calendar) == expected)
    }

    @Test(arguments: [
        // A morning tap waits for the evening of the same day.
        (ReminderSnoozeMoment.thisEvening, 10, 8, 0, 11 * 60),
        // Too close to the evening, or already in it: an hour from now, never the past.
        (.thisEvening, 10, 18, 30, 60),
        (.thisEvening, 10, 21, 0, 60),
        // "Tomorrow" said in the morning is the next day, not today at nine.
        (.tomorrowMorning, 10, 8, 0, 25 * 60),
        (.tomorrowMorning, 10, 20, 0, 13 * 60),
        // After midnight it is the morning about to come.
        (.tomorrowMorning, 10, 1, 0, 8 * 60),
        (.nextMorning, 10, 23, 0, 10 * 60),
        (.nextMorning, 10, 1, 30, 7 * 60 + 30)
    ] as [(ReminderSnoozeMoment, Int, Int, Int, Int)])
    func aMomentIsResolvedAtTheTap(
        moment: ReminderSnoozeMoment,
        day: Int,
        hour: Int,
        minute: Int,
        expectedMinutes: Int
    ) throws {
        let now = try date(day: day, hour: hour, minute: minute)

        #expect(moment.minutes(from: now, calendar: calendar) == expectedMinutes)
    }

    @Test
    func startedMinutesAreRoundedUpSoTheReminderIsNeverEarly() throws {
        let now = try date(day: 10, hour: 23).addingTimeInterval(20)

        #expect(ReminderSnoozeMoment.nextMorning.minutes(from: now, calendar: calendar) == 10 * 60)
    }

    /// Istanbul keeps one offset, so this uses Berlin: the night of 2027-03-28 is an hour shorter.
    @Test
    func theMorningStaysAtNineWhenTheClocksChange() throws {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let now = try #require(berlin.date(from: DateComponents(year: 2027, month: 3, day: 27, hour: 23)))

        #expect(ReminderSnoozeMoment.nextMorning.minutes(from: now, calendar: berlin) == 9 * 60)
    }

    @Test(arguments: [
        ("TASK_REMINDER_DAY", ["COMPLETE_ACTION", "REMIND_1HOUR", "REMIND_EVENING", "REMIND_TOMORROW"]),
        ("TASK_OVERDUE_EVENING", ["COMPLETE_ACTION", "REMIND_30MIN", "REMIND_1HOUR", "REMIND_TOMORROW"]),
        ("TASK_REMINDER_NIGHT", ["COMPLETE_ACTION", "REMIND_30MIN", "REMIND_1HOUR", "REMIND_MORNING"]),
        // Urgent medication is never offered "tomorrow".
        ("MEDICATION_CRITICAL", ["COMPLETE_ACTION", "REMIND_10MIN", "REMIND_30MIN", "REMIND_1HOUR"]),
        // A reminder delivered by an older version keeps its buttons.
        ("TASK_REMINDER", ["COMPLETE_ACTION", "REMIND_10MIN", "REMIND_30MIN", "REMIND_1HOUR"])
    ])
    func eachPartOfTheDayRegistersItsOwnButtons(category: String, actions: [String]) throws {
        let registration = try #require(NotificationCategory.registrations.first { $0.identifier == category })

        #expect(registration.actions.map(\.identifier) == actions)
    }

    @Test
    func everyRegisteredButtonIsHandledAndEveryCategoryIsUnique() {
        let registrations = NotificationCategory.registrations
        let actions = registrations.flatMap(\.actions).map(\.identifier)

        #expect(actions.allSatisfy { NotificationActionCommand(identifier: $0) != nil })
        #expect(Set(registrations.map(\.identifier)).count == registrations.count)
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3 * 3600) ?? .gmt
        return calendar
    }

    private func date(day: Int, hour: Int, minute: Int = 0) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute)))
    }
}
