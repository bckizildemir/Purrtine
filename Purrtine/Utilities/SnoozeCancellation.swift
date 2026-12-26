import Foundation

/// Which pending snoozes of a task go. A snooze belongs to the day of the reminder it postpones: a
/// completion takes the snoozes of its day and of earlier ones, a delete takes them all.
struct SnoozeCancellation: Equatable, Sendable {
    /// The latest day covered, at start of day; `nil` covers every snooze.
    private let lastDay: Date?
    /// The day that was open before the completion. A snooze stored without a day (made before #141)
    /// counts as this one, because its Complete action completes the open day.
    private let openDay: Date?

    static let all = SnoozeCancellation(lastDay: nil, openDay: nil)

    static func completion(of day: Date, openDay: Date?) -> SnoozeCancellation {
        SnoozeCancellation(lastDay: Calendar.current.startOfDay(for: day), openDay: openDay)
    }

    /// Whether a snooze for `snoozeDay` goes.
    func covers(_ snoozeDay: Date?) -> Bool {
        guard let lastDay, let day = snoozeDay ?? openDay else { return true }
        return Calendar.current.startOfDay(for: day) <= lastDay
    }
}
