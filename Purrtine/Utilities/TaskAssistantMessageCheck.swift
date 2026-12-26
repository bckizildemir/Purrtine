/// Checks on the whole typed message, before and after the sentence that reports the care.
extension TaskAssistantCareReport {
    /// Longer text, or a longer number, is refused before any pattern reads it.
    static func isWithinLimits(_ text: String) -> Bool {
        text.utf8.count <= 1000 && text.split { $0.isNumber == false }.allSatisfy { $0.count <= 6 }
    }

    /// Another sentence is only a day or a time: "Yesterday evening."
    static func isOnlyDayOrTime(_ words: [String]) -> Bool {
        words.contains(where: dayOrTimeWords.contains)
            && words.allSatisfy { dayOrTimeWords.contains($0) || dayOrTimeFiller.contains($0) || Int($0) != nil }
    }

    /// Another sentence doubts the report or takes it back: "I forget.", "No, wait.", "not yet".
    /// A sentence about some care of its own ("I forgot the medicine") is left to the other rules.
    static func takesBack(_ words: [String]) -> Bool {
        let text = words.joined(separator: " ")
        if text.contains("didn t forget") || text.contains("didnt forget") { return false }
        if words.contains(where: shortNegations.contains),
           words.allSatisfy({ shortNegations.contains($0) || negationFiller.contains($0) }) { return true }
        return words.contains(where: doubtWords.contains) && words.contains(where: careWords.contains) == false
    }

    private static let dayOrTimeWords: Set<String> = [
        "yesterday", "today", "tonight", "tomorrow", "morning", "evening", "afternoon", "night", "noon",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "ago",
        "dun", "bugun", "yarin", "sabah", "aksam", "oglen", "ogle", "gece", "once", "saat",
        "pazartesi", "sali", "carsamba", "persembe", "cuma", "cumartesi", "pazar"
    ]
    private static let dayOrTimeFiller: Set<String> = ["it", "was", "that", "at", "on", "this", "last", "am", "pm"]
    private static let shortNegations: Set<String> = ["no", "not", "nope", "degil", "hayir", "yok"]
    private static let negationFiller: Set<String> = ["yet", "i", "think", "and", "actually", "way", "oh"]
    private static let doubtWords: Set<String> = [
        "think", "thought", "forget", "forgot", "remember", "unsure", "sure", "maybe", "perhaps", "actually",
        "wait", "sorry", "scratch", "mistake", "wrong", "hatirlamiyorum", "hatirlamadim", "sanirim",
        "saniyorum", "galiba", "belki", "emin", "pardon", "yanlis", "saka", "bilmiyorum"
    ]
    private static let careWords: Set<String> = ["food", "water", "medicine", "meds", "pill", "litter", "mama", "su", "ilac", "kum"]
}
