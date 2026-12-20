import Foundation

/// A care task's recurrence rule (GLOSSARY: Recurrence Rule), written as a subset of the iCalendar
/// `RRULE` (RFC 5545, section 3.3.10): `FREQ`, `INTERVAL`, `BYDAY` (weekly rules), `WKST`, `COUNT` and
/// `UNTIL`. The rule's first occurrence, `DTSTART` in RFC terms, is passed to each query as `start`, so one
/// rule can be asked about any anchor and any calendar.
///
/// A one-time task has no rule, as an iCalendar event with no `RRULE` has none.
///
/// Two deliberate differences from RFC 5545, both to keep today's schedules on the same days:
/// - A monthly or yearly occurrence on a day the month does not have (the 31st, 29 February) falls on
///   the month's last day. RFC 5545 skips such a month instead; a care task should not vanish for a month.
/// - Without `WKST`, a week starts on the calendar's own first weekday (Monday in Turkey, Sunday in the
///   US), not on RFC 5545's Monday. `BYDAY` with an interval counts weeks from that day.
nonisolated struct CareRecurrenceRule: Sendable, Hashable {
    nonisolated enum Frequency: String, Sendable, Hashable, CaseIterable {
        case daily = "DAILY"
        case weekly = "WEEKLY"
        case monthly = "MONTHLY"
        case yearly = "YEARLY"

        var component: Calendar.Component {
            switch self {
            case .daily: .day
            case .weekly: .weekOfYear
            case .monthly: .month
            case .yearly: .year
            }
        }
    }

    /// An RFC 5545 weekday. The raw value is its two-letter code.
    nonisolated enum Weekday: String, Sendable, Hashable, CaseIterable, Comparable {
        case sunday = "SU"
        case monday = "MO"
        case tuesday = "TU"
        case wednesday = "WE"
        case thursday = "TH"
        case friday = "FR"
        case saturday = "SA"

        /// Foundation's weekday number: 1 is Sunday, 7 is Saturday.
        var calendarWeekday: Int {
            switch self {
            case .sunday: 1
            case .monday: 2
            case .tuesday: 3
            case .wednesday: 4
            case .thursday: 5
            case .friday: 6
            case .saturday: 7
            }
        }

        init?(calendarWeekday: Int) {
            guard let match = Self.allCases.first(where: { $0.calendarWeekday == calendarWeekday }) else {
                return nil
            }
            self = match
        }

        static func < (lhs: Weekday, rhs: Weekday) -> Bool {
            lhs.calendarWeekday < rhs.calendarWeekday
        }
    }

    /// How a rule stops: never, after a number of occurrences (`COUNT`), or after an instant (`UNTIL`,
    /// which is inclusive).
    nonisolated enum End: Sendable, Hashable {
        case never
        case count(Int)
        case until(Date)
    }

    let frequency: Frequency
    /// Repeat every `interval` days, weeks, months or years. Always 1 or more.
    let interval: Int
    /// The weekdays of a weekly rule. Empty means the weekday of `start`.
    let byDay: Set<Weekday>
    /// The weekday a week starts on, for `BYDAY` with an interval. Nil means the calendar's own.
    let weekStart: Weekday?
    let end: End

    /// Returns nil for an invalid rule: an interval or count below 1, or `BYDAY` on a rule that is not weekly
    /// (this engine supports `BYDAY` only on weekly rules).
    init?(
        frequency: Frequency,
        interval: Int = 1,
        byDay: Set<Weekday> = [],
        weekStart: Weekday? = nil,
        end: End = .never
    ) {
        guard interval >= 1 else { return nil }
        guard byDay.isEmpty || frequency == .weekly else { return nil }
        if case .count(let count) = end, count < 1 { return nil }
        self.frequency = frequency
        self.interval = interval
        self.byDay = byDay
        self.weekStart = weekStart
        self.end = end
    }

    // MARK: - Occurrences

    /// The first occurrence at or after `reference`, for a rule whose first occurrence is `start`.
    func occurrence(onOrAfter reference: Date, start: Date, calendar: Calendar) -> Date? {
        firstOccurrence(relativeTo: reference, includesReference: true, start: start, calendar: calendar)
    }

    /// The first occurrence strictly after `reference`.
    func occurrence(after reference: Date, start: Date, calendar: Calendar) -> Date? {
        firstOccurrence(relativeTo: reference, includesReference: false, start: start, calendar: calendar)
    }

    /// Up to `limit` occurrences, in order, from `reference` on (inclusive). Each step jumps straight to the
    /// next occurrence, so asking about a date years after `start` does not walk through the years between.
    func occurrences(from reference: Date, start: Date, limit: Int, calendar: Calendar) -> [Date] {
        guard limit > 0,
              var next = occurrence(onOrAfter: reference, start: start, calendar: calendar) else {
            return []
        }
        var result = [next]
        while result.count < limit,
              let following = occurrence(after: next, start: start, calendar: calendar) {
            result.append(following)
            next = following
        }
        return result
    }

    private func firstOccurrence(
        relativeTo reference: Date,
        includesReference: Bool,
        start: Date,
        calendar: Calendar
    ) -> Date? {
        let found: (date: Date, index: Int)?
        if frequency == .weekly, !byDay.isEmpty {
            found = weekdayOccurrence(
                relativeTo: reference, includesReference: includesReference, start: start, calendar: calendar
            )
        } else {
            found = intervalOccurrence(
                relativeTo: reference, includesReference: includesReference, start: start, calendar: calendar
            )
        }
        guard let found, isWithinEnd(found.date, index: found.index) else { return nil }
        return found.date
    }

    private func isWithinEnd(_ date: Date, index: Int) -> Bool {
        switch end {
        case .never: true
        case .count(let count): index < count
        case .until(let until): date <= until
        }
    }

    private static func qualifies(_ candidate: Date, relativeTo reference: Date, includesReference: Bool) -> Bool {
        includesReference ? candidate >= reference : candidate > reference
    }

    /// Occurrence k is `start` plus k × interval units. The elapsed-units estimate from Foundation can read
    /// low around short months and daylight saving changes, so a few steps forward absorb that.
    private func intervalOccurrence(
        relativeTo reference: Date,
        includesReference: Bool,
        start: Date,
        calendar: Calendar
    ) -> (date: Date, index: Int)? {
        let component = frequency.component
        let elapsedUnits = calendar.dateComponents([component], from: start, to: reference).value(for: component)
        let elapsed = max(0, elapsedUnits ?? 0)
        var index = elapsed / interval
        for _ in 0..<4 {
            let (units, overflowed) = index.multipliedReportingOverflow(by: interval)
            guard !overflowed,
                  let candidate = calendar.date(byAdding: component, value: units, to: start) else {
                return nil
            }
            if Self.qualifies(candidate, relativeTo: reference, includesReference: includesReference) {
                return (candidate, index)
            }
            let (next, indexOverflowed) = index.addingReportingOverflow(1)
            guard !indexOverflowed else { return nil }
            index = next
        }
        return nil
    }

    /// A weekly rule with `BYDAY`: every `interval`-th week from the week that holds `start`, on each listed
    /// weekday, at `start`'s time of day. Days of the first week before `start` are not occurrences, as in
    /// RFC 5545, where `DTSTART` is the first.
    private func weekdayOccurrence(
        relativeTo reference: Date,
        includesReference: Bool,
        start: Date,
        calendar: Calendar
    ) -> (date: Date, index: Int)? {
        let firstWeekday = weekStart?.calendarWeekday ?? calendar.firstWeekday
        let anchorWeek = Self.weekStart(for: start, firstWeekday: firstWeekday, calendar: calendar)
        let referenceWeek = Self.weekStart(
            for: max(reference, start), firstWeekday: firstWeekday, calendar: calendar
        )
        let dayOffsets = byDay.map { ($0.calendarWeekday - firstWeekday + 7) % 7 }.sorted()
        let time = calendar.dateComponents([.hour, .minute, .second], from: start)

        let firstWeekCount = occurrencesInWeek(
            0, anchorWeek: anchorWeek, dayOffsets: dayOffsets, time: time, start: start, calendar: calendar
        ).count
        let elapsedWeeks = max(
            0, calendar.dateComponents([.weekOfYear], from: anchorWeek, to: referenceWeek).weekOfYear ?? 0
        )
        // The first active week at or after the reference's week (rounding up, as the stored schedule does).
        var activeWeek = elapsedWeeks / interval + (elapsedWeeks % interval == 0 ? 0 : 1)

        // Three active weeks are enough: the reference's own week, whose days may all come before the
        // reference, the next one, and one more for an elapsed-weeks estimate that reads one low where a
        // week starts on a day with no local midnight. A fourth is a margin.
        for _ in 0..<4 {
            let (weekOffset, overflowed) = activeWeek.multipliedReportingOverflow(by: interval)
            guard !overflowed else { return nil }
            let days = occurrencesInWeek(
                weekOffset, anchorWeek: anchorWeek, dayOffsets: dayOffsets, time: time, start: start, calendar: calendar
            )
            let earlier = activeWeek == 0 ? 0 : firstWeekCount + (activeWeek - 1) * dayOffsets.count
            for (position, day) in days.enumerated()
            where Self.qualifies(day, relativeTo: reference, includesReference: includesReference) {
                return (day, earlier + position)
            }
            let (next, nextOverflowed) = activeWeek.addingReportingOverflow(1)
            guard !nextOverflowed else { return nil }
            activeWeek = next
        }
        return nil
    }

    /// The occurrences in the week `weekOffset` weeks after `anchorWeek`, in order, leaving out any before `start`.
    private func occurrencesInWeek(
        _ weekOffset: Int,
        anchorWeek: Date,
        dayOffsets: [Int],
        time: DateComponents,
        start: Date,
        calendar: Calendar
    ) -> [Date] {
        guard let week = calendar.date(byAdding: .weekOfYear, value: weekOffset, to: anchorWeek) else { return [] }
        return dayOffsets.compactMap { offset -> Date? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: week) else { return nil }
            // `bySettingHour` moves to the next day when the wall time does not exist that day (a 02:00
            // change). Keep the chosen weekday and fall back to its first instant.
            let resolved = calendar.date(
                bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: day
            )
            let candidate = resolved.flatMap { calendar.isDate($0, inSameDayAs: day) ? $0 : nil }
                ?? calendar.startOfDay(for: day)
            return candidate >= start ? candidate : nil
        }
    }

    /// The first instant of the day that starts `date`'s week. Weekday arithmetic over `startOfDay`, not
    /// `dateInterval(of: .weekOfYear)`, which returns nil for a week whose first day has no local midnight.
    private static func weekStart(for date: Date, firstWeekday: Int, calendar: Calendar) -> Date {
        let day = calendar.startOfDay(for: date)
        let offset = (calendar.component(.weekday, from: day) - firstWeekday + 7) % 7
        guard offset > 0, let shifted = calendar.date(byAdding: .day, value: -offset, to: day) else {
            return day
        }
        return calendar.startOfDay(for: shifted)
    }
}
