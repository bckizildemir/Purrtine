/// The allow list behind a done card: every word of the reporting sentence has to be understood.
/// One unknown word ("almost", "neden", "asked"), or a second care verb, and the app asks instead.
/// A list of forbidden words never ends; this one does.
///
/// Reads lowercase text whose Turkish letters are already folded ("ı" is "i", "ş" is "s") and whose
/// apostrophes are still there, so "Mi'yi" is the name with an ending and "don't" is unknown.
struct TaskAssistantKnownWords {
    private let titles: [String]
    private let nouns: Set<String>

    /// `titles` and `names` (cats, caregivers) come folded the same way as the sentence.
    init(titles: [String], names: [String]) {
        self.titles = titles.filter { $0.isEmpty == false }
        let titleWords = titles.flatMap(Self.words).filter { Self.englishBaseVerbs.contains($0) == false }
        nouns = Self.careNouns.union(titleWords).union(names.flatMap(Self.words))
    }

    func understands(_ sentence: String) -> Bool {
        var text = " " + Self.words(in: sentence).joined(separator: " ") + " "
        // "I took my medicine" is the person's own, not the cat's; "the little one" is one unnamed cat.
        if Self.ownIntake.contains(where: { text.contains(" \($0) ") }) { return false }
        // "in an hour" is still to come.
        if text.contains(Self.laterTime) { return false }
        for phrase in Self.phrases + titles.map({ Self.words(in: $0).joined(separator: " ") }) {
            text = text.replacing(" \(phrase) ", with: phrase == "cleaned up" ? " cleaned " : " ")
        }

        var careVerbs = 0
        for token in text.split(separator: " ").map(String.init) {
            let pieces = token.split(separator: "'", maxSplits: 1).map(String.init)
            guard let head = pieces.first else { continue }
            if pieces.count == 2 {
                guard isEnding(pieces[1], of: head) else { return false }
            }
            if Self.isCareVerb(head) {
                careVerbs += 1
            } else if isFiller(head) == false {
                return false
            }
        }
        return careVerbs <= 1
    }

    /// Words split at spaces and punctuation. An apostrophe stays inside its word.
    private static func words(in text: String) -> [String] {
        text.replacing("’", with: "'")
            .split { $0 != "'" && $0.isLetter == false && $0.isNumber == false }
            .map { $0.trimmingCharacters(in: ["'"]) }
            .filter { $0.isEmpty == false }
    }

    /// What may follow an apostrophe: "Luna's", "I've", or a Turkish case ending on a name or number.
    private func isEnding(_ ending: String, of head: String) -> Bool {
        if ending == "s" { return true }
        if ending == "ve" { return head == "i" || head == "we" }
        return ending.wholeMatch(of: Self.turkishEnding) != nil
    }

    private func isFiller(_ word: String) -> Bool {
        // "8de" is "8'de" typed without the apostrophe.
        if word.wholeMatch(of: #/[0-9]+(?:de|da|te|ta)?/#) != nil || Self.filler.contains(word) || nouns.contains(word) {
            return true
        }
        // "mamasini", "kumunu", "Lunaya"; "lunas" is "Luna's" typed without the apostrophe.
        return nouns.contains { noun in
            guard word.hasPrefix(noun) else { return false }
            let ending = word.dropFirst(noun.count)
            return ending == "s" || ending.wholeMatch(of: Self.turkishEnding) != nil
        }
    }

    /// A past or done form. "besledin", "verdiniz" speak to someone, so they are not one.
    private static func isCareVerb(_ word: String) -> Bool {
        englishPastVerbs.contains(word)
            || (TaskAssistantCareReport.isTurkishPast(word)
                && word.wholeMatch(of: #/.*[dt][iu](n|niz|nuz)/#) == nil)
    }

    static var turkishEnding: Regex<Substring> {
        #/(?:ler|lar)?(?:si|su|im|um|in|un|i|u|m|n)?(?:miz|muz)?(?:(?:y|n)?(?:in|un|i|u|a|e))?(?:(?:d|t)(?:an|en|a|e))?(?:ki)?/#
    }

    /// Whole phrases that say nothing about whether the care was done.
    private static let phrases = [
        "thanks for the reminder", "thank you for the reminder", "hatirlatma geldi", "ertelemeden",
        "and we are done", "later than usual", "cleaned up", "bi baktim kum dolmus", "mama yedi", "before work", "evden cikmadan", "ise gitmeden"
    ]

    private static var laterTime: Regex<Substring> {
        #/ in (?:a|an|one|two|three|half an|[0-9]+) (?:minute|minutes|hour|hours) /#
    }

    private static let ownIntake = [
        "little one", "gave myself", "to myself", "took my", "had my", "ate my", "drank my", "i ate", "we ate", "my teeth", "my hair", "sacimi"
    ]

    /// Past forms and participles, and the orders to the app ("complete", "tamamla").
    private static let englishPastVerbs: Set<String> = [
        "fed", "gave", "given", "filled", "refilled", "freshened", "washed", "rinsed", "cleaned",
        "brushed", "combed", "checked", "inspected", "monitored", "played", "exercised", "moved",
        "changed", "replaced", "scooped", "visited", "booked", "scheduled", "took", "taken",
        "administered", "dosed", "served", "poured", "ate", "eaten", "drank", "logged"
    ]

    private static let englishBaseVerbs: Set<String> = [
        "feed", "give", "fill", "refill", "freshen", "wash", "rinse", "clean", "scoop", "administer",
        "serve", "besle", "ver", "temizle", "yika", "tazele", "degistir"
    ]

    private static let filler: Set<String> = [
        // Done words and orders to the app.
        "done", "finished", "completed", "complete", "mark", "log", "finish", "as",
        "tamamla", "bitir", "isaretle", "kaydet", "please",
        // Who, and small words.
        "i", "we", "ive", "weve", "the", "a", "an", "her", "him", "his", "it", "them", "their", "my",
        "our", "some", "to", "for", "of", "with", "in", "on", "at", "out", "and", "is", "are", "was",
        "were", "has", "have", "been", "got", "ok", "okay", "yes", "also", "too", "again", "all",
        "both", "already", "just", "now", "finally", "myself", "good", "after", "around", "work", "home",
        "ago", "hour", "hours", "minute", "minutes",
        "ben", "biz", "de", "da", "bir", "bu", "ve", "ile", "icin", "ona", "onu", "onun", "onlari",
        "hepsini", "hepsine", "hep", "tum", "butun", "her", "tamam", "evet",
        // Day and time.
        "yesterday", "today", "tonight", "morning", "evening", "afternoon", "night", "this", "noon",
        "am", "pm", "early", "earlier",
        "dun", "bugun", "sabah", "aksam", "oglen", "ogle", "gece", "saat", "once", "az", "biraz",
        "simdi", "demin", "tam", "yeni", "yine", "tekrar", "hemen", "zaten", "artik", "bile", "erken",
        "gec", "dakika", "isten", "eve", "gelince", "kadar", "civarinda", "civari", "sularinda", "bekleyip", "guzelce",
        // Amounts.
        "one", "two", "three", "half", "cup", "cups", "scoops", "spoon", "spoons", "spoonful",
        "pouch", "gram", "grams", "g", "gr", "ml", "mg", "tablet", "tablets", "drop", "drops",
        "bit", "little", "iki", "uc", "tane", "adet", "kez", "kere", "defa", "birkac", "kac", "olcek",
        "kasik", "kase", "paket", "poset", "damla", "yarim", "ceyrek",
        // "Luna aç, mama verdim": hungry.
        "ac", "acti", "tamamdir"
    ]

    /// Care, task and cat words, English and Turkish (Turkish ones take endings).
    private static let careNouns: Set<String> = [
        "food", "meal", "meals", "breakfast", "lunch", "dinner", "wet", "dry", "treat", "treats",
        "snack", "kibble", "feeding", "water", "fresh", "bowl", "box", "litter", "tray", "medicine",
        "med", "meds", "medication", "pill", "pills", "dose", "brush", "brushing", "coat", "fur",
        "hair", "comb", "grooming", "nails", "claws", "teeth", "ears", "toy", "toys", "vet",
        "appointment", "checkup", "check", "weight", "cleaning", "cat", "cats", "kitty", "kitten",
        "kittens", "damla", "tablet", "drop", "drops",
        "mama", "kuru", "yas", "yemek", "yemeg", "su", "suy", "kab", "kap", "kum", "tuvalet", "ilac", "hap", "tuy",
        "sac", "tirnak", "tirnag", "dis", "kulak", "kulag", "bakim", "tarak", "tarag", "firca",
        "oyun", "oyuncak", "oyuncag", "veteriner", "randevu", "kontrol", "asi", "odul", "kahvalti",
        "gorev", "kedi", "yavru"
    ]
}
