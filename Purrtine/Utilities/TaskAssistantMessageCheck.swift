import Foundation

/// Checks on the whole typed message, before and after the sentence that reports the care.
extension TaskAssistantCareReport {
    /// Longer text, or a longer number, is refused before any pattern reads it.
    static func isWithinLimits(_ text: String) -> Bool {
        text.utf8.count <= 1000 && text.split { $0.isNumber == false }.allSatisfy { $0.count <= 6 }
    }

    /// The one clause that reports, when the whole message is that report: every other clause is
    /// made of a few harmless words. Nil for anything more, so no time, denial or name in a second
    /// clause is ever thrown away. A note ("note:", "because") stays a note.
    static func soleClause(of text: String, catNames: [String]) -> String? {
        let body = String(withoutNote(text))
        guard body.contains("?") == false else { return nil }
        let clauses = clauses(of: body, catNames: catNames).filter { isHarmless($0) == false }
        return clauses.count == 1 ? clauses.first : nil
    }

    /// Parted at sentence ends, commas, dashes and joining words. "21.30" and "1,5" stay whole, and
    /// so does "Luna and Milo".
    private static func clauses(of text: String, catNames: [String]) -> [String] {
        let names = catNames.map(plain)
        func isName(_ word: Substring) -> Bool {
            let word = plain(String(word.prefix { $0 != "'" && $0 != "’" }))
            return names.contains { TaskAssistantCareTable.word(word, is: $0) }
        }
        let marked = text.replacingOccurrences(
            of: #"(?<![0-9])[.,]|[.,](?![0-9])|[!;…()\n]|\s[-–—]+\s"#, with: "|", options: .regularExpression
        )
        return marked.split(separator: "|").flatMap { part -> [String] in
            var clauses: [[Substring]] = [[]]
            let words = part.split(whereSeparator: \.isWhitespace)
            for (index, word) in words.enumerated() {
                let joinsNames = index > 0 && index + 1 < words.count && isName(words[index - 1])
                    && isName(words[index + 1])
                if joiningWords.contains(plain(String(word))), joinsNames == false {
                    clauses.append([])
                } else {
                    clauses[clauses.count - 1].append(word)
                }
            }
            return clauses.map { $0.joined(separator: " ") }.filter { $0.isEmpty == false }
        }
    }

    private static func isHarmless(_ clause: String) -> Bool {
        let words = plain(clause).split { $0.isLetter == false }.joined(separator: " ")
        return harmlessPhrases.reduce(" \(words) ") { $0.replacing(" \($1) ", with: " ") }
            .allSatisfy(\.isWhitespace)
    }

    /// Lowercase without Turkish letters, so voice text and plain typing read the same.
    private static func plain(_ text: String) -> String {
        text.replacing("ı", with: "i")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private static let joiningWords: Set<String> = ["and", "but", "then", "or", "ama", "ve", "fakat", "ancak"]

    /// Longer phrases first.
    private static let harmlessPhrases = [
        "thanks for the reminder", "thank you for the reminder", "hatirlatma icin tesekkurler",
        "hatirlatma geldi", "thank you", "thanks", "all good", "we are done", "hi", "hello", "hey",
        "okay", "ok", "great", "tesekkur ederim", "tesekkurler", "sag ol", "tamamdir", "tamam", "selam",
        "merhaba"
    ]
}
