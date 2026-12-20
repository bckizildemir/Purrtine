import Foundation
import Testing
@testable import Purrtine

@MainActor
struct CareRecurrenceRuleTests {
    // MARK: - RRULE text

    @Test
    func readsRRULETextAndWritesItInOneCanonicalForm() throws {
        let cases: [(input: String, canonical: String)] = [
            ("RRULE:FREQ=DAILY", "FREQ=DAILY"),
            ("freq=weekly;interval=2;byday=th,mo", "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TH"),
            ("FREQ=MONTHLY;INTERVAL=1;COUNT=6", "FREQ=MONTHLY;COUNT=6"),
            (
                "FREQ=WEEKLY;BYDAY=SU;WKST=MO;UNTIL=20271231T235959Z",
                "FREQ=WEEKLY;BYDAY=SU;WKST=MO;UNTIL=20271231T235959Z"
            ),
            ("FREQ=YEARLY", "FREQ=YEARLY")
        ]

        for (input, canonical) in cases {
            let rule = try CareRecurrenceRule(rrule: input)
            #expect(rule.rruleString == canonical, "\(input)")
            #expect(try CareRecurrenceRule(rrule: canonical) == rule, "\(input)")
        }
    }

    @Test
    func refusesTextItCannotFollowExactly() {
        #expect(throws: CareRecurrenceRule.ParseError.missingFrequency) {
            try CareRecurrenceRule(rrule: "INTERVAL=2")
        }
        #expect(throws: CareRecurrenceRule.ParseError.invalidValue(part: "FREQ", value: "HOURLY")) {
            try CareRecurrenceRule(rrule: "FREQ=HOURLY")
        }
        #expect(throws: CareRecurrenceRule.ParseError.invalidValue(part: "INTERVAL", value: "0")) {
            try CareRecurrenceRule(rrule: "FREQ=DAILY;INTERVAL=0")
        }
        // A part read and then dropped would move the task to other days, so it is refused.
        #expect(throws: CareRecurrenceRule.ParseError.unsupportedPart("BYMONTHDAY")) {
            try CareRecurrenceRule(rrule: "FREQ=MONTHLY;BYMONTHDAY=31")
        }
        #expect(throws: CareRecurrenceRule.ParseError.countAndUntil) {
            try CareRecurrenceRule(rrule: "FREQ=DAILY;COUNT=2;UNTIL=20270101")
        }
        #expect(throws: CareRecurrenceRule.ParseError.unsupportedCombination) {
            try CareRecurrenceRule(rrule: "FREQ=MONTHLY;BYDAY=MO")
        }
        #expect(throws: CareRecurrenceRule.ParseError.invalidValue(part: "BYDAY", value: "1MO")) {
            try CareRecurrenceRule(rrule: "FREQ=WEEKLY;BYDAY=1MO")
        }
        #expect(throws: CareRecurrenceRule.ParseError.duplicatePart("FREQ")) {
            try CareRecurrenceRule(rrule: "FREQ=DAILY;FREQ=WEEKLY")
        }
        #expect(throws: CareRecurrenceRule.ParseError.invalidValue(part: "UNTIL", value: "20270231")) {
            try CareRecurrenceRule(rrule: "FREQ=DAILY;UNTIL=20270231")
        }
    }

    @Test
    func aDateOnlyUntilLastsToTheEndOfThatDayInTheGivenZone() throws {
        let istanbul = try #require(TimeZone(identifier: "Europe/Istanbul"))
        let rule = try CareRecurrenceRule(rrule: "FREQ=DAILY;UNTIL=20270105", timeZone: istanbul)
        let calendar = Self.calendar(istanbul, firstWeekday: 2)

        let endOfDay = try #require(Self.date(2027, 1, 5, 23, 59, 59, calendar))
        #expect(rule.end == .until(endOfDay))
    }

    @Test
    func codableUsesTheRRULEText() throws {
        let rule = try #require(CareRecurrenceRule(frequency: .weekly, interval: 2, byDay: [.monday]))

        let data = try JSONEncoder().encode(rule)
        #expect(String(decoding: data, as: UTF8.self) == "\"FREQ=WEEKLY;INTERVAL=2;BYDAY=MO\"")
        #expect(try JSONDecoder().decode(CareRecurrenceRule.self, from: data) == rule)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(CareRecurrenceRule.self, from: Data("\"FREQ=NOPE\"".utf8))
        }
    }

    @Test
    func refusesAnIntervalOrCountBelowOne() {
        #expect(CareRecurrenceRule(frequency: .daily, interval: 0) == nil)
        #expect(CareRecurrenceRule(frequency: .daily, end: .count(0)) == nil)
        #expect(CareRecurrenceRule(frequency: .daily, byDay: [.monday]) == nil)
    }

    // MARK: - Occurrences

    @Test
    func everyThirdDayKeepsTheTimeOfDay() throws {
        let calendar = Self.calendar(.gmt, firstWeekday: 2)
        let start = try #require(Self.date(2026, 12, 14, 8, 0, 0, calendar))
        let rule = try CareRecurrenceRule(rrule: "FREQ=DAILY;INTERVAL=3")

        let dates = rule.occurrences(from: start, start: start, limit: 4, calendar: calendar)

        #expect(dates == [14, 17, 20, 23].compactMap { Self.date(2026, 12, $0, 8, 0, 0, calendar) })
    }

    /// Start on a Wednesday with Monday, Wednesday and Friday picked, every second week: the Monday before
    /// the start is not an occurrence, and the week after is skipped.
    @Test
    func weekdaysEverySecondWeekLeaveOutDaysBeforeTheStart() throws {
        let calendar = Self.calendar(.gmt, firstWeekday: 2)
        let wednesday = try #require(Self.date(2026, 12, 16, 9, 30, 0, calendar))
        let rule = try CareRecurrenceRule(rrule: "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE,FR")

        let dates = rule.occurrences(from: wednesday, start: wednesday, limit: 5, calendar: calendar)

        let expected = [(2026, 12, 16), (2026, 12, 18), (2026, 12, 28), (2026, 12, 30), (2027, 1, 1)]
            .compactMap { Self.date($0.0, $0.1, $0.2, 9, 30, 0, calendar) }
        #expect(dates == expected)
    }

    /// The week start decides which weeks an every-second-week rule falls in. Monday 14 December 2026, with
    /// Sunday and Monday picked: weeks from Monday give Sun 20; weeks from Sunday put the 13th in the first
    /// week (before the start) and next reach Sun 27.
    @Test
    func weekStartDecidesWhichWeeksAnEverySecondWeekRuleCovers() throws {
        let calendar = Self.calendar(.gmt, firstWeekday: 2)
        let monday = try #require(Self.date(2026, 12, 14, 8, 0, 0, calendar))
        let mondayWeeks = try CareRecurrenceRule(rrule: "FREQ=WEEKLY;INTERVAL=2;BYDAY=SU,MO;WKST=MO")
        let sundayWeeks = try CareRecurrenceRule(rrule: "FREQ=WEEKLY;INTERVAL=2;BYDAY=SU,MO;WKST=SU")

        let fromMonday = mondayWeeks.occurrences(from: monday, start: monday, limit: 4, calendar: calendar)
        let fromSunday = sundayWeeks.occurrences(from: monday, start: monday, limit: 4, calendar: calendar)

        let days = { (list: [Date]) in list.map { calendar.component(.day, from: $0) } }
        #expect(days(fromMonday) == [14, 20, 28, 3])
        #expect(days(fromSunday) == [14, 27, 28, 10])
    }

    @Test
    func countStopsAfterThatManyOccurrences() throws {
        let calendar = Self.calendar(.gmt, firstWeekday: 2)
        let wednesday = try #require(Self.date(2026, 12, 16, 9, 0, 0, calendar))
        let weekdays = try CareRecurrenceRule(rrule: "FREQ=WEEKLY;BYDAY=MO,WE,FR;COUNT=4")
        let daily = try CareRecurrenceRule(rrule: "FREQ=DAILY;INTERVAL=2;COUNT=3")

        let weekdayDates = weekdays.occurrences(from: wednesday, start: wednesday, limit: 10, calendar: calendar)
        let dailyDates = daily.occurrences(from: wednesday, start: wednesday, limit: 10, calendar: calendar)

        #expect(weekdayDates.map { calendar.component(.day, from: $0) } == [16, 18, 21, 23])
        #expect(dailyDates.map { calendar.component(.day, from: $0) } == [16, 18, 20])
        let last = try #require(weekdayDates.last)
        #expect(weekdays.occurrence(after: last, start: wednesday, calendar: calendar) == nil)
    }

    @Test
    func untilIncludesAnOccurrenceAtThatInstant() throws {
        let calendar = Self.calendar(.gmt, firstWeekday: 2)
        let start = try #require(Self.date(2026, 12, 14, 8, 0, 0, calendar))
        let third = try #require(Self.date(2026, 12, 16, 8, 0, 0, calendar))
        let rule = try #require(CareRecurrenceRule(frequency: .daily, end: .until(third)))

        #expect(rule.occurrences(from: start, start: start, limit: 10, calendar: calendar).last == third)
        #expect(rule.occurrence(after: third, start: start, calendar: calendar) == nil)
    }

    /// A deliberate difference from RFC 5545, which skips months without the start's day: a monthly care
    /// task on the 31st falls on the month's last day instead of vanishing.
    @Test
    func monthlyOnThe31stFallsOnTheLastDayOfShorterMonths() throws {
        let calendar = Self.calendar(.gmt, firstWeekday: 2)
        let start = try #require(Self.date(2027, 1, 31, 18, 0, 0, calendar))
        let rule = try CareRecurrenceRule(rrule: "FREQ=MONTHLY")

        let dates = rule.occurrences(from: start, start: start, limit: 4, calendar: calendar)

        let expected = [(1, 31), (2, 28), (3, 31), (4, 30)]
            .compactMap { Self.date(2027, $0.0, $0.1, 18, 0, 0, calendar) }
        #expect(dates == expected)
    }

    @Test
    func aDateDecadesLaterIsReachedDirectly() throws {
        let calendar = Self.calendar(.gmt, firstWeekday: 2)
        let start = try #require(Self.date(2026, 1, 1, 8, 0, 0, calendar))
        let reference = try #require(Self.date(2076, 6, 15, 12, 0, 0, calendar))
        let rule = try CareRecurrenceRule(rrule: "FREQ=DAILY")

        #expect(rule.occurrence(onOrAfter: reference, start: start, calendar: calendar)
            == Self.date(2076, 6, 16, 8, 0, 0, calendar))
    }

    /// Zones where a day can start without a local midnight, or a 02:00 that does not exist: every week of
    /// two years still gets each picked weekday exactly once.
    @Test(arguments: ["Asia/Beirut", "America/Havana", "America/Santiago", "Australia/Lord_Howe", "America/Nuuk"])
    func picksEveryChosenWeekdayAcrossDaylightSavingChanges(zone: String) throws {
        let timeZone = try #require(TimeZone(identifier: zone))
        let calendar = Self.calendar(timeZone, firstWeekday: 1)
        let start = try #require(Self.date(2026, 1, 4, 0, 30, 0, calendar))
        let rule = try CareRecurrenceRule(rrule: "FREQ=WEEKLY;BYDAY=SU,WE")

        let dates = rule.occurrences(from: start, start: start, limit: 208, calendar: calendar)

        #expect(dates.count == 208)
        #expect(dates.allSatisfy { [1, 4].contains(calendar.component(.weekday, from: $0)) })
        // Day numbers, not a date difference: a day that starts at 01:00 would make "Sunday to Wednesday"
        // read as two days and some hours.
        let dayNumbers = dates.compactMap { calendar.ordinality(of: .day, in: .era, for: $0) }
        #expect(dayNumbers.count == dates.count)
        for (earlier, later) in zip(dayNumbers, dayNumbers.dropFirst()) {
            #expect(later - earlier == 3 || later - earlier == 4, "\(zone): day \(earlier) to \(later)")
        }
    }

    // MARK: - Today's stored settings

    @Test
    func readsTodaysStoredRepeatSettingsAsRules() {
        let rule = { (frequency: CareTaskFrequency, interval: Int, days: [Int]?) in
            CareRecurrenceRule.legacy(frequency: frequency, interval: interval, customDays: days, endDate: nil)?
                .rruleString
        }

        #expect(rule(.once, 1, nil) == nil)
        #expect(rule(.daily, 1, nil) == "FREQ=DAILY")
        #expect(rule(.custom, 4, nil) == "FREQ=DAILY;INTERVAL=4")
        #expect(rule(.weekly, 1, nil) == "FREQ=WEEKLY")
        #expect(rule(.weekly, 1, [1, 3]) == "FREQ=WEEKLY;BYDAY=MO,WE")
        #expect(rule(.weekly, 1, [0, 9]) == "FREQ=WEEKLY;BYDAY=SU")
        #expect(rule(.biweekly, 1, nil) == "FREQ=WEEKLY;INTERVAL=2")
        #expect(rule(.monthly, 3, nil) == "FREQ=MONTHLY;INTERVAL=3")
        #expect(rule(.daily, 0, nil) == "FREQ=DAILY")
    }

    /// The rule gives the same next and following occurrence as today's schedule code, for every kind of
    /// stored repeat, before and after the start, in a fixed-offset zone and in one with daylight saving.
    @Test(arguments: ["Europe/Istanbul", "America/New_York"])
    func matchesTodaysScheduleForEveryStoredRepeatKind(zone: String) throws {
        let timeZone = try #require(TimeZone(identifier: zone))
        let calendar = Self.calendar(timeZone, firstWeekday: 2)
        let start = try #require(Self.date(2026, 3, 4, 2, 30, 0, calendar))
        let endDate = try #require(Self.date(2026, 9, 1, 0, 0, 0, calendar))
        let setups: [(CareTaskFrequency, Int, [Int]?, Date?)] = [
            (.daily, 1, nil, nil),
            (.daily, 3, nil, nil),
            (.custom, 4, nil, endDate),
            (.weekly, 1, nil, nil),
            (.weekly, 2, [1, 3, 5], nil),
            (.weekly, 1, [0, 6], endDate),
            (.biweekly, 1, nil, nil),
            (.monthly, 1, nil, nil),
            (.monthly, 2, nil, endDate)
        ]
        let offsetsInHours = [-30, 0, 1, 24 * 4 + 5, 24 * 10, 24 * 45, 24 * 200, 24 * 400]

        for (frequency, interval, days, end) in setups {
            let schedule = CareTaskSchedule(
                scheduledDate: start,
                frequency: frequency,
                frequencyInterval: interval,
                endDate: end,
                customDays: days
            )
            let rule = try #require(schedule.recurrenceRule)
            for hours in offsetsInHours {
                let reference = try #require(calendar.date(byAdding: .hour, value: hours, to: start))
                #expect(
                    rule.occurrence(onOrAfter: reference, start: start, calendar: calendar)
                        == schedule.nextOccurrence(from: reference, calendar: calendar),
                    "\(zone) \(frequency) every \(interval) \(days ?? []) at +\(hours)h"
                )
                #expect(
                    rule.occurrence(after: reference, start: start, calendar: calendar)
                        == schedule.followingOccurrence(after: reference, calendar: calendar),
                    "\(zone) \(frequency) every \(interval) \(days ?? []) after +\(hours)h"
                )
            }
        }
    }

    // MARK: - Helpers

    private static func calendar(_ timeZone: TimeZone, firstWeekday: Int) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    private static func date(
        _ year: Int, _ month: Int, _ day: Int,
        _ hour: Int, _ minute: Int, _ second: Int,
        _ calendar: Calendar
    ) -> Date? {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour, minute: minute, second: second
        ))
    }
}
