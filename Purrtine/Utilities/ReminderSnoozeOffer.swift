import Foundation

/// A moment a reminder's "Remind me" button names instead of a number of minutes.
/// It is resolved when the caregiver taps, because a reminder can wait on the lock screen for hours.
enum ReminderSnoozeMoment: Equatable, Sendable {
    case thisEvening
    case tomorrowMorning
    /// The next morning to come, for a reminder at night, when "tomorrow" is unclear.
    case nextMorning

    static let morningHour = 9
    static let eveningHour = 19

    /// Whole minutes from `now` until this moment, rounded up.
    func minutes(from now: Date, calendar: Calendar = .current) -> Int {
        max(1, Int((fireDate(from: now, calendar: calendar).timeIntervalSince(now) / 60).rounded(.up)))
    }

    private func fireDate(from now: Date, calendar: Calendar) -> Date {
        let inOneHour = now.addingTimeInterval(3600)
        switch self {
        case .thisEvening:
            let evening = Self.next(hour: Self.eveningHour, after: calendar.startOfDay(for: now), calendar: calendar)
            return max(evening ?? inOneHour, inOneHour)
        case .tomorrowMorning:
            // Before dawn, "tomorrow" is the morning about to come.
            guard calendar.component(.hour, from: now) >= ReminderDayPart.dayStartHour,
                  let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) else {
                return Self.next(hour: Self.morningHour, after: now, calendar: calendar) ?? inOneHour
            }
            return Self.next(hour: Self.morningHour, after: tomorrow, calendar: calendar) ?? inOneHour
        case .nextMorning:
            return Self.next(hour: Self.morningHour, after: now, calendar: calendar) ?? inOneHour
        }
    }

    private static func next(hour: Int, after date: Date, calendar: Calendar) -> Date? {
        calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: 0), matchingPolicy: .nextTime)
    }
}

/// The part of the day a reminder fires in. iOS fixes a notification's buttons when it is scheduled,
/// so each part has its own category and its own snooze offers.
enum ReminderDayPart: String, CaseIterable, Sendable {
    case day = "DAY"
    case evening = "EVENING"
    case night = "NIGHT"

    static let dayStartHour = 4
    static let eveningStartHour = 17
    static let nightStartHour = 22

    init(containing date: Date, calendar: Calendar = .current) {
        switch calendar.component(.hour, from: date) {
        case Self.dayStartHour..<Self.eveningStartHour: self = .day
        case Self.eveningStartHour..<Self.nightStartHour: self = .evening
        default: self = .night
        }
    }
}
