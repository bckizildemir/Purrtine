import Foundation

/// Today's stored repeat settings (`CareTaskSchedule.frequency`, `frequencyInterval`, `customDays`,
/// `endDate`) read as a recurrence rule. Nothing is stored differently: this is the bridge the app's
/// date paths can move onto one at a time (#1, #164).
extension CareRecurrenceRule {
    /// The rule for a stored schedule's settings, or nil for a one-time task. `customDays` holds weekdays
    /// as 0 (Sunday) to 6 (Saturday); values outside that range are ignored, as the schedule ignores them.
    @MainActor
    static func legacy(
        frequency: CareTaskFrequency,
        interval: Int,
        customDays: [Int]?,
        endDate: Date?
    ) -> CareRecurrenceRule? {
        let interval = max(1, interval)
        let end: End = endDate.map { .until($0) } ?? .never
        switch frequency {
        case .once:
            return nil
        case .daily, .custom:
            return CareRecurrenceRule(frequency: .daily, interval: interval, end: end)
        case .weekly:
            let days = Set((customDays ?? []).compactMap { Weekday(calendarWeekday: $0 + 1) })
            return CareRecurrenceRule(frequency: .weekly, interval: interval, byDay: days, end: end)
        case .biweekly:
            let (weeks, overflowed) = interval.multipliedReportingOverflow(by: 2)
            guard !overflowed else { return nil }
            return CareRecurrenceRule(frequency: .weekly, interval: weeks, end: end)
        case .monthly:
            return CareRecurrenceRule(frequency: .monthly, interval: interval, end: end)
        }
    }
}

extension CareTaskSchedule {
    /// This schedule's repeat settings as a recurrence rule; nil for a one-time task. Its first occurrence
    /// is `scheduledDate`.
    var recurrenceRule: CareRecurrenceRule? {
        CareRecurrenceRule.legacy(
            frequency: frequency,
            interval: frequencyInterval,
            customDays: customDays,
            endDate: endDate
        )
    }
}
