/// Whether a sentence reports care that already happened. Only such a sentence may offer to
/// record care. The shape of the verb decides (a past form or participle), so a request, need,
/// wish or alarm needs no word of its own: it has no past care verb, and the app asks instead.
///
/// One value reads one part of the text (see `parts(of:)`), so a "not" in a note or in another
/// sentence says nothing about the care.
///
/// Works on the interpreter's normalized words ("ı" reads "i", "ş" reads "s"; "haven't" is
/// "haven", "t"), so voice text and typing without Turkish letters read the same.
struct TaskAssistantCareReport {
    private let words: [String]

    init(words: [String]) {
        // "No problem" opens or closes a report, it denies nothing.
        self.words = words.indices.filter { index in
            let isProblem = { (at: Int) in words.indices.contains(at) && ["problem", "problems"].contains(words[at]) }
            return (words[index] == "no" && isProblem(index + 1)) == false
                && (isProblem(index) && index > 0 && words[index - 1] == "no") == false
        }.map { words[$0] }
    }

    /// The Turkish care verbs said in the past ("verdim" and "verildi" give "ver").
    var pastVerbStems: Set<String> {
        Set(words.indices.compactMap { index in
            let word = words[index]
            // "saat yedi", "akşam yedi" is seven o'clock, not "ate".
            if word == "yedi", index > 0, Self.clockWords.contains(words[index - 1]) { return nil }
            return Self.pastStem(of: word)
        })
    }

    static func isTurkishPast(_ word: String) -> Bool {
        pastStem(of: word) != nil
    }

    static func pastStem(of word: String) -> String? {
        turkishStems.first { stem in
            word.hasPrefix(stem) && word.dropFirst(stem.count)
                .range(of: turkishPastEnding, options: .regularExpression) != nil
                && harmonizes(word, after: stem)
        }
    }

    /// "vermedim", "verilmemiş": a Turkish past that says the care did not happen.
    private static func isNegatedPast(_ word: String) -> Bool {
        turkishStems.contains { stem in
            word.hasPrefix(stem) && word.dropFirst(stem.count)
                .range(of: turkishNegatedEnding, options: .regularExpression) != nil
        }
    }

    /// The past is "-ti" only after a hard consonant ("gitti"), so "altı" (six) is not "al".
    private static func harmonizes(_ word: String, after stem: String) -> Bool {
        let ending = word.dropFirst(stem.count)
        guard ending.hasPrefix("ti") || ending.hasPrefix("tu"), let last = stem.last else { return true }
        return "cfhkpst".contains(last)
    }

    /// The sentences of a text without its note ("not al", "because …"). A comma parts two only
    /// before "I" ("I didn't forget, I fed Luna"), never inside "I haven't, actually, fed Luna".
    static func parts(of text: String) -> [String] {
        withoutNote(text).split(separator: #/[.!?;]+(?:\s+|$)|\n|,\s*(?=[Ii]\s)/#).map(String.init)
    }

    /// The text without its note's sentence. What follows that sentence is read like any other.
    static func withoutNote(_ text: String) -> Substring {
        let unmarked = String(text.replacing(#/^\s*(?i:not al|notes?:|not:)[\s:,]*/#, with: ""))
        guard let note = noteRange(in: unmarked) else { return Substring(unmarked) }
        let tail = unmarked[note.upperBound...]
        return tail.isEmpty ? unmarked[..<note.lowerBound] : Substring("\(unmarked[..<note.lowerBound]). \(tail)")
    }

    /// Whether this part alone says, plainly, that care was done. The task is chosen from these only.
    var isPlainReport: Bool { saysDone && isNotDone == false }

    /// Every part that says care was done must say it without a "not", "need" or the like.
    static func reportsCare(in parts: [TaskAssistantCareReport]) -> Bool {
        let done = parts.filter(\.saysDone)
        return done.isEmpty == false && done.allSatisfy { $0.isNotDone == false }
    }

    private var saysDone: Bool {
        pastVerbStems.isEmpty == false
            || words.contains(where: Self.englishPastVerbs.contains)
            || isAppCommand
    }

    /// "Not", "need to", "should", "lazım": the sentence itself says the care is still to do.
    var isNotDone: Bool {
        if opensWithOrder || words.contains(where: Self.notDoneWords.contains) { return true }
        if words.contains(where: Self.isNegatedPast) { return true }
        return words.indices.dropFirst().contains { index in
            let previous = words[index - 1]
            let word = words[index]
            return (word == "t" && previous.hasSuffix("n"))
                || (word == "to" && (previous == "have" || previous == "has"))
                || (word == "sure" && previous == "make")
                || (word == "be" && previous == "to")
        }
    }

    /// "Not", "didn't", "vermedim": something is said not to be so. "Need" and "lazım" are no denial.
    var denies: Bool {
        words.contains { Self.denialWords.contains($0) || Self.isNegatedPast($0) }
            || words.indices.dropFirst().contains { words[$0] == "t" && words[$0 - 1].hasSuffix("n") }
    }

    /// "get Luna fed", "let me know when …", "tell me once …" open with an order to a person.
    private var opensWithOrder: Bool {
        guard let first = words.first(where: { $0 != "please" }) else { return false }
        return Self.englishOrderOpenings.contains(first)
    }

    /// A care verb that is not said as done ("give", "vermeyi"). Guards the AI fallback, whose
    /// sentences the local rules could not match.
    var namesCareStillToDo: Bool {
        words.contains { word in
            Self.englishBaseVerbs.contains(word)
                || Self.turkishStems.contains { $0.count >= 3 && word.hasPrefix($0) }
        }
    }

    /// An order to the app itself ("complete Feed Luna", "mama tamamla"), not to a person.
    private var isAppCommand: Bool {
        if words.contains(where: Self.turkishAppCommands.contains) { return true }
        guard let first = words.first(where: { $0 != "please" }) else { return false }
        return Self.englishAppCommands.contains(first)
    }

    // Longer stems first, where one starts another.
    private static let turkishStems = [
        "besle", "yedir", "doyur", "ver", "koy", "kon", "doldur", "tazele", "yika", "tara",
        "fircala", "temizle", "degistir", "degis", "uygula", "bak", "gozlemle", "oynat", "oyna",
        "kostur", "gotur", "git", "ayarla", "planla", "yap", "tamamla", "bitir", "icir", "ic",
        "supur", "sur", "halled", "hallet", "yuttur", "yut", "kes", "al", "ed", "et", "ye"
    ]
    /// Optional passive, then past "-di" or "-miş" with a person ending. A negative ("vermedim"),
    /// future, wish or condition does not fit.
    private static let turkishPastEnding = "^(?:n|in|il|ul|nil|nul)?"
        + "(?:(?:di|du|ti|tu)(?:m|n|k|niz|nuz|ler|lar)?"
        + "|(?:mis|mus)(?:im|um|iz|uz|sin|sun|siniz|sunuz|ler|lar|ti|tim|tik|tir)?)$"
    private static let turkishNegatedEnding = "^(?:n|in|il|ul|nil|nul)?(?:ma|me)(?:di|mis)"
        + "(?:m|n|k|niz|nuz|im|um|iz|uz|sin|sun|siniz|sunuz|ler|lar|ti|tim|tik|tir)?$"
    // "had", "got" and "put" are left out: "had to feed", "got to clean", "remember to put".
    private static let englishPastVerbs: Set<String> = [
        "fed", "gave", "given", "filled", "refilled", "freshened", "washed", "rinsed", "cleaned",
        "brushed", "combed", "checked", "inspected", "monitored", "played", "exercised", "moved",
        "changed", "replaced", "scooped", "visited", "booked", "scheduled", "done", "finished",
        "completed", "took", "taken", "administered", "dosed", "served", "poured", "ate", "eaten",
        "drank", "logged"
    ]
    private static let englishBaseVerbs: Set<String> = [
        "feed", "give", "fill", "refill", "freshen", "wash", "rinse", "clean", "brush", "comb",
        "scoop", "administer", "serve"
    ]
    private static let englishOrderOpenings: Set<String> = ["get", "let", "tell"]
    private static let clockWords: Set<String> = ["saat", "aksam", "sabah"]
    private static let englishAppCommands: Set<String> = ["complete", "mark", "log", "finish"]
    private static let turkishAppCommands: Set<String> = ["tamamla", "bitir", "isaretle", "kaydet"]
    private static let denialWords: Set<String> = [
        "not", "never", "no", "nobody", "havent", "hasnt", "didnt", "isnt", "wasnt", "dont", "degil"
    ]
    private static let notDoneWords: Set<String> = [
        "not", "never", "no", "nobody", "need", "needs", "must", "should", "can", "could", "would",
        "will", "ll", "shall", "going", "gonna", "want", "wanna", "wish", "if", "until",
        "havent", "hasnt", "didnt", "isnt", "wasnt", "dont",
        "degil", "lazim", "gerek", "gerekiyor", "gerekli", "keske", "eger"
    ]
}
