import Foundation

/// What makes a report unsure although its reporting clause reads well. An unsure message gets the
/// tasks to tap, never a done card.
extension TaskAssistantCareReport {
    /// How long ago the message says the care was done.
    enum TimeBack: Equatable {
        case unsaid
        case seconds(TimeInterval)
        /// "A few hours ago": a time that cannot be placed.
        case unclear

        func reachesBeforeToday(of referenceDate: Date) -> Bool {
            switch self {
            case .unsaid: false
            case .unclear: true
            case .seconds(let seconds):
                referenceDate.addingTimeInterval(-seconds) < Calendar.current.startOfDay(for: referenceDate)
            }
        }
    }

    /// Reads "3 hours ago", "20 dakika önce" and the like.
    static func timeBack(in text: String) -> TimeBack {
        let text = plain(text)
        let exact = #/(?:\b(?<amount>half an?|[0-9]+(?:[.,][0-9]+)?|[a-z]+)\s*)?(?<unit>hours?|hrs?|h|minutes?|mins?|saat|dakika|dk)\s+(?:ago|once)\b/#
        let matches = text.matches(of: exact)
        guard let match = matches.first else {
            let english = text.contains(#/\bago\b/#) && text.contains(#/\b(?:hours?|hrs?|minutes?|mins?)\b/#)
            let turkish = text.contains(#/\b(?:saat|dakika|dk)(?:ler|lar)?(?:\s+kadar)?\s+once\b/#)
            return english || turkish ? .unclear : .unsaid
        }
        let before = text[..<match.range.lowerBound].split { $0.isLetter == false }.last.map(String.init)
        // Two amounts ("1 saat 30 dakika"), or half of one that was read ("twenty four").
        let isPartOfMore = matches.count > 1 || before.map(wordsBeforeAnAmount.contains) == true
            || text[..<match.range.lowerBound].contains(#/\b(?:hours?|saat)\b/#)
        guard isPartOfMore == false, let word = match.output.amount.map(String.init),
              let amount = amounts[word] ?? Double(word.replacing(",", with: ".")) else {
            return .unclear
        }
        let isHours = ["h", "hr", "hrs", "hour", "hours", "saat"].contains(String(match.output.unit))
        return .seconds(amount * (isHours ? 3600 : 60))
    }

    /// The sentence that starts at "note:", "because" and the like, without that mark.
    static func note(of text: String) -> String? {
        noteRange(in: text).map { range in
            String(text[range]).replacingOccurrences(
                of: #"^(not al|notes?:|not:|because|çünkü|cunku)"#,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
        }
    }

    /// A day, a clock time or a denial: it may take back the report it follows.
    static func namesDayOrDenial(_ words: [String]) -> Bool {
        TaskAssistantCareReport(words: words).denies
            || words.contains { word in
                dayWords.contains(word) || turkishDayStems.contains { word.hasPrefix($0) }
            }
    }

    /// The range of the note's sentence. Nil with no note, or when the message opens with it
    /// ("Because she cried, I fed Luna").
    static func noteRange(in text: String) -> Range<String.Index>? {
        let marks = [
            #"\bnot al\b"#, #"\bnotes?:"#, #"\bnot:"#, #"\bbecause\b"#, #"\bçünkü\b"#, #"\bcunku\b"#
        ]
        let starts = marks.compactMap { text.range(of: $0, options: [.regularExpression, .caseInsensitive])?.lowerBound }
        guard let start = starts.min(), text[..<start].allSatisfy(\.isWhitespace) == false else { return nil }
        let end = text[start...].firstMatch(of: #/[.!?]+(?:\s+|$)|\n/#)?.range.upperBound ?? text.endIndex
        return start..<end
    }

    /// Whether a second cat is named without being joined to the first one ("and", "ve", "ile",
    /// a comma, "&"). "I gave Luna Milo's food" does not say both ate.
    static func namesCatsApart(_ text: String, catNames: [String]) -> Bool {
        let words = plain(text).matches(of: #/[a-z0-9]+(?:['’][a-z]+)?|[,&]/#).map { String($0.output) }
        let names = Set(catNames.map(plain)).map { $0.split(separator: " ").map(String.init) }
        var found: [(start: Int, end: Int, name: [String], isOwner: Bool)] = []
        for index in words.indices {
            for name in names {
                guard let last = name.last, index + name.count <= words.count else { continue }
                let end = index + name.count - 1
                let spoken = words[end].replacing("’", with: "").replacing("'", with: "")
                guard Array(words[index..<end]) == Array(name.dropLast()),
                      TaskAssistantCareTable.word(spoken, is: last) else { continue }
                let ending = String(spoken.dropFirst(last.count))
                found.append((index, end, name, ownerEndings.contains(ending)))
            }
        }
        return zip(found, found.dropFirst()).contains { first, second in
            guard first.name != second.name else { return false }
            let between = first.end + 1 < second.start ? Array(words[(first.end + 1)..<second.start]) : []
            return between.isEmpty || between.allSatisfy(nameJoiners.contains) == false
                || first.isOwner || second.isOwner
        }
    }

    private static let amounts: [String: Double] = [
        "half an": 0.5, "half a": 0.5, "yarim": 0.5, "a": 1, "an": 1, "one": 1, "bir": 1, "two": 2, "iki": 2,
        "three": 3, "uc": 3, "four": 4, "dort": 4, "five": 5, "bes": 5, "six": 6, "alti": 6, "seven": 7,
        "yedi": 7, "eight": 8, "sekiz": 8, "nine": 9, "dokuz": 9, "ten": 10, "on": 10, "eleven": 11,
        "twelve": 12
    ]
    private static let wordsBeforeAnAmount: Set<String> = [
        "twenty", "thirty", "forty", "fifty", "on", "yirmi", "otuz", "kirk", "elli", "and", "bucuk"
    ]
    private static let dayWords: Set<String> = [
        "yesterday", "today", "tonight", "tomorrow", "last", "morning", "evening", "afternoon", "night",
        "noon", "ago", "ogle"
    ]
    private static let turkishDayStems = ["dun", "bugun", "yarin", "gece", "sabah", "aksam", "oglen"]
    private static let nameJoiners: Set<String> = ["and", "ve", "ile", ",", "&"]
    /// "Milo's", "Milo'nun": the owner of a thing, not a second cat that got the care.
    private static let ownerEndings: Set<String> = ["s", "in", "un", "nin", "nun"]
}
