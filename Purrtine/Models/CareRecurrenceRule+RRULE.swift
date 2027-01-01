import Foundation

/// Reading and writing a rule as RFC 5545 `RRULE` text, such as `FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TH`.
extension CareRecurrenceRule {
    nonisolated enum ParseError: Error, Equatable {
        case missingFrequency
        /// A part this engine does not support, such as `BYMONTHDAY`. Reported, never ignored: a rule
        /// read without one of its parts would fall due on other days.
        case unsupportedPart(String)
        case invalidValue(part: String, value: String)
        case duplicatePart(String)
        /// RFC 5545 allows `COUNT` or `UNTIL`, not both.
        case countAndUntil
        /// `BYDAY` on a rule that is not weekly.
        case unsupportedCombination
    }

    /// Reads `RRULE` text, with or without the `RRULE:` prefix. `UNTIL` given as a date only (`20271231`) is
    /// read as the end of that day in `timeZone`.
    nonisolated init(rrule text: String, timeZone: TimeZone = .gmt) throws(ParseError) {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.uppercased().hasPrefix("RRULE:") {
            body = String(body.dropFirst("RRULE:".count))
        }

        var parts: [String: String] = [:]
        for pair in body.split(separator: ";", omittingEmptySubsequences: true) {
            let pieces = pair.split(separator: "=", maxSplits: 1)
            let name = pieces.first.map { String($0).uppercased() } ?? ""
            guard pieces.count == 2, !name.isEmpty else {
                throw .invalidValue(part: name, value: String(pair))
            }
            guard parts[name] == nil else { throw .duplicatePart(name) }
            parts[name] = String(pieces[1]).uppercased()
        }

        let supported: Set<String> = ["FREQ", "INTERVAL", "BYDAY", "WKST", "COUNT", "UNTIL"]
        if let unsupported = parts.keys.sorted().first(where: { !supported.contains($0) }) {
            throw .unsupportedPart(unsupported)
        }

        guard let frequencyText = parts["FREQ"] else { throw .missingFrequency }
        guard let frequency = Frequency(rawValue: frequencyText) else {
            throw .invalidValue(part: "FREQ", value: frequencyText)
        }

        var interval = 1
        if let intervalText = parts["INTERVAL"] {
            guard let value = Int(intervalText), value >= 1 else {
                throw .invalidValue(part: "INTERVAL", value: intervalText)
            }
            interval = value
        }

        var byDay: Set<Weekday> = []
        if let byDayText = parts["BYDAY"] {
            for code in byDayText.split(separator: ",") {
                // An ordinal such as `1MO` ("the first Monday") belongs to monthly rules, which this engine
                // does not take, so only a bare weekday code is accepted.
                guard let weekday = Weekday(rawValue: String(code)) else {
                    throw .invalidValue(part: "BYDAY", value: String(code))
                }
                byDay.insert(weekday)
            }
            guard !byDay.isEmpty else { throw .invalidValue(part: "BYDAY", value: byDayText) }
        }

        var weekStart: Weekday?
        if let weekStartText = parts["WKST"] {
            guard let weekday = Weekday(rawValue: weekStartText) else {
                throw .invalidValue(part: "WKST", value: weekStartText)
            }
            weekStart = weekday
        }

        var end = End.never
        switch (parts["COUNT"], parts["UNTIL"]) {
        case (.some, .some):
            throw .countAndUntil
        case (let countText?, nil):
            guard let count = Int(countText), count >= 1 else {
                throw .invalidValue(part: "COUNT", value: countText)
            }
            end = .count(count)
        case (nil, let untilText?):
            guard let until = Self.parseUntil(untilText, timeZone: timeZone) else {
                throw .invalidValue(part: "UNTIL", value: untilText)
            }
            end = .until(until)
        case (nil, nil):
            break
        }

        guard let rule = CareRecurrenceRule(
            frequency: frequency, interval: interval, byDay: byDay, weekStart: weekStart, end: end
        ) else {
            throw .unsupportedCombination
        }
        self = rule
    }

    /// The rule as `RRULE` text, without the `RRULE:` prefix, in a fixed order. Parts at their default
    /// (`INTERVAL=1`, no end) are left out, so equal rules always give equal text. `UNTIL` is written in UTC.
    nonisolated var rruleString: String {
        var parts = ["FREQ=\(frequency.rawValue)"]
        if interval != 1 {
            parts.append("INTERVAL=\(interval)")
        }
        if !byDay.isEmpty {
            parts.append("BYDAY=" + byDay.sorted().map(\.rawValue).joined(separator: ","))
        }
        if let weekStart {
            parts.append("WKST=\(weekStart.rawValue)")
        }
        switch end {
        case .never:
            break
        case .count(let count):
            parts.append("COUNT=\(count)")
        case .until(let until):
            parts.append("UNTIL=\(Self.formatUntil(until))")
        }
        return parts.joined(separator: ";")
    }

    private nonisolated static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    /// `YYYYMMDDTHHMMSSZ` (UTC), `YYYYMMDDTHHMMSS` (read in `timeZone`) or `YYYYMMDD` (end of that day in
    /// `timeZone`).
    private nonisolated static func parseUntil(_ text: String, timeZone: TimeZone) -> Date? {
        let isUTC = text.hasSuffix("Z")
        let digits = isUTC ? String(text.dropLast()) : text
        let pieces = digits.split(separator: "T", omittingEmptySubsequences: false)
        guard let datePart = pieces.first, datePart.count == 8, pieces.count <= 2,
              let year = Int(datePart.prefix(4)),
              let month = Int(datePart.dropFirst(4).prefix(2)),
              let day = Int(datePart.suffix(2)) else {
            return nil
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = isUTC ? .gmt : timeZone
        var components = DateComponents(year: year, month: month, day: day)

        if pieces.count == 2 {
            let timePart = pieces[1]
            guard timePart.count == 6,
                  let hour = Int(timePart.prefix(2)),
                  let minute = Int(timePart.dropFirst(2).prefix(2)),
                  let second = Int(timePart.suffix(2)) else {
                return nil
            }
            components.hour = hour
            components.minute = minute
            components.second = second
        } else {
            guard !isUTC else { return nil }
            components.hour = 23
            components.minute = 59
            components.second = 59
        }

        guard let date = calendar.date(from: components),
              calendar.component(.day, from: date) == day,
              calendar.component(.month, from: date) == month else {
            return nil
        }
        return date
    }

    private nonisolated static func formatUntil(_ date: Date) -> String {
        let parts = utcCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func pad(_ value: Int?, _ width: Int) -> String {
            let text = String(value ?? 0)
            return String(repeating: "0", count: max(0, width - text.count)) + text
        }
        return pad(parts.year, 4) + pad(parts.month, 2) + pad(parts.day, 2) + "T"
            + pad(parts.hour, 2) + pad(parts.minute, 2) + pad(parts.second, 2) + "Z"
    }
}

/// Stored and sent as its `RRULE` text, the form other calendar tools read.
extension CareRecurrenceRule: Codable {
    nonisolated init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        do {
            try self.init(rrule: text)
        } catch {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Invalid RRULE \(text): \(error)"
                )
            )
        }
    }

    nonisolated func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rruleString)
    }
}
