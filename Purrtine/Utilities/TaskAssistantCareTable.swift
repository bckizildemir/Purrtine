import Foundation

/// Which care a report speaks of, from its verb and its thing together. A verb records only the
/// care it can mean ("scheduled" is never medicine), and a thing alone records nothing.
///
/// Reads the interpreter's normalized words. A word of a task's own title ("Apoquel") is a thing
/// of that task's category.
struct TaskAssistantCareTable {
    private let verbs: [Verb]
    private let things: [Thing]

    /// A built-in care noun speaks of its categories; a title's word, of the tasks that hold it.
    private struct Thing {
        let categories: Set<CareTaskCategory>
        let taskIDs: Set<UUID>
    }

    /// `catNames` are normalized words; a title's cat name is not a thing.
    init(words: [String], tasks: [CareTask], titleWords: (String) -> [String], catNames: Set<String>) {
        let text = Self.chatter.reduce(" " + words.joined(separator: " ") + " ") {
            $0.replacing(" \($1) ", with: " ")
        }
        let words = text.split(separator: " ").map(String.init)

        verbs = words.indices.compactMap { index in
            let word = words[index]
            // "saat yedi" is seven o'clock; "yedim" is the person's own meal.
            if word == "yedi", index > 0, ["saat", "aksam", "sabah"].contains(words[index - 1]) { return nil }
            if ["yedim", "yedik", "yemisim", "yemisiz"].contains(word) { return Verb(with: []) }
            return Self.verbs[TaskAssistantCareReport.pastStem(of: word) ?? word]
        }

        var titled: [String: Set<UUID>] = [:]
        for task in tasks {
            for word in titleWords(task.title) where Self.isThingInATitle(word) && catNames.contains(word) == false {
                titled[word, default: []].insert(task.id)
            }
        }
        things = words.compactMap { word in
            // "su" is too short to take endings: "sularında" is "around". Its forms are listed.
            let builtIn = Self.nouns[word] ?? Self.nouns.first { $0.key != "su" && Self.word(word, is: $0.key) }?.value
            let fromTitle = titled.first { Self.word(word, is: $0.key) }?.value
            guard builtIn != nil || fromTitle != nil else { return nil }
            return Thing(categories: builtIn ?? [], taskIDs: fromTitle ?? [])
        }
    }

    var namesACareVerb: Bool { verbs.isEmpty == false }

    /// A care verb or a care thing.
    var namesACare: Bool { verbs.isEmpty == false || things.isEmpty == false }

    /// Every thing named has to be of this task's care, and every verb has to fit it. With no thing
    /// named, the verb alone has to mean this care ("fed", "taradım").
    func allows(_ task: CareTask) -> Bool {
        let category = task.category
        guard things.allSatisfy({ $0.categories.contains(category) || $0.taskIDs.contains(task.id) }) else { return false }
        if things.isEmpty {
            return verbs.isEmpty == false && verbs.allSatisfy { $0.alone == category }
        }
        return verbs.allSatisfy { category == .general ? $0.with.isEmpty == false : $0.with.contains(category) }
    }

    /// The word itself or with a Turkish ending ("kumunu", "suyu"); "lunas" is "Luna's".
    static func word(_ word: String, is noun: String) -> Bool {
        guard word.hasPrefix(noun) else { return false }
        let ending = word.dropFirst(noun.count)
        return ending.isEmpty || ending == "s" || ending.wholeMatch(of: TaskAssistantKnownWords.turkishEnding) != nil
    }

    private static func isThingInATitle(_ word: String) -> Bool {
        word.count > 2 && nouns[word] == nil && notThings.contains(word) == false
            && verbs[word] == nil && TaskAssistantCareReport.pastStem(of: word) == nil
    }

    private struct Verb {
        let with: Set<CareTaskCategory>
        var alone: CareTaskCategory?
    }

    private static let anyCare = Set(CareTaskCategory.allCases)

    /// English past forms and Turkish stems.
    private static let verbs: [String: Verb] = {
        var table: [String: Verb] = [:]
        func add(_ words: [String], with: Set<CareTaskCategory>, alone: CareTaskCategory? = nil) {
            for word in words { table[word] = Verb(with: with, alone: alone) }
        }
        add(["fed", "besle", "doyur"], with: [.feeding], alone: .feeding)
        add(["yedir"], with: [.feeding, .medication], alone: .feeding)
        add(["ate", "eaten", "ye"], with: [.feeding, .medication], alone: .feeding)
        add(["gave", "given", "ver"], with: [.feeding, .water, .medication])
        add(["served", "poured", "koy", "kon"], with: [.feeding, .water])
        add(["filled", "refilled", "freshened", "doldur", "tazele"], with: [.feeding, .water])
        add(["washed", "rinsed", "yika", "cleaned", "temizle"], with: [.water, .litter, .grooming])
        add(["changed", "replaced", "degis", "degistir"], with: [.water, .litter])
        add(["scooped", "supur"], with: [.litter], alone: .litter)
        add(["brushed", "combed", "tara", "fircala"], with: [.grooming], alone: .grooming)
        add(["kes"], with: [.grooming])
        add(["checked", "inspected", "monitored", "bak", "gozlemle", "ed", "et"], with: [.health], alone: .health)
        add(["played", "exercised", "oyna", "oynat", "kostur"], with: [.exercise], alone: .exercise)
        add(["moved"], with: [.exercise])
        add(["administered", "dosed", "uygula", "yuttur", "yut", "sur"], with: [.medication], alone: .medication)
        add(["icir"], with: [.medication, .water])
        // Plans, visits and "took" never record a dose: "I took her medicine" is not giving it.
        add(["visited", "booked", "scheduled", "planla", "ayarla", "git", "gotur"], with: [.vet])
        add(["took", "taken", "al", "drank", "ic"], with: [])
        // "done", "finished", "yaptım" say nothing about which care: the thing has to.
        for word in ["done", "finished", "completed", "logged", "tamamla", "bitir", "yap", "halled", "hallet"] {
            table[word] = nil
        }
        return table
    }()

    private static let nouns: [String: Set<CareTaskCategory>] = {
        var table: [String: Set<CareTaskCategory>] = [:]
        func add(_ words: [String], _ categories: Set<CareTaskCategory>) {
            for word in words { table[word] = categories }
        }
        add([
            "food", "meal", "breakfast", "lunch", "dinner", "treat", "snack", "kibble", "feeding", "mama",
            "yemek", "yemeg", "kahvalti", "odul"
        ], [.feeding])
        add(["water", "su", "suyu", "suyun", "suyunu", "suya"], [.water])
        add(["medicine", "med", "medication", "pill", "dose", "tablet", "drop", "drops", "damla", "ilac", "hap"], [.medication])
        add([
            "brush", "brushing", "coat", "fur", "hair", "comb", "grooming", "nails", "claws", "tuy",
            "sac", "tirnak", "tirnag", "tarak", "tarag", "firca"
        ], [.grooming])
        add(["litter", "kum", "tuvalet", "tray"], [.litter])
        add(["weight", "kontrol"], [.health])
        add(["toy", "oyun", "oyuncak", "oyuncag"], [.exercise])
        add(["vet", "veteriner", "appointment", "randevu", "asi"], [.vet])
        add(["checkup"], [.health, .vet])
        add(["bakim"], [.grooming, .health, .general])
        // Things no built-in care is about. Only a task's own title can claim them.
        add(["teeth", "tooth", "ear", "ears", "eye", "eyes", "dis", "kulak", "kulag", "goz"], [])
        return table
    }()

    private static let notThings: Set<String> = [
        "daily", "weekly", "gunluk", "haftalik", "morning", "evening", "sabah", "aksam", "the", "her", "his",
        "box", "bowl", "kabi", "kap", "kab", "fresh", "refresh", "cleaning", "temizligi", "temizlik",
        "tazeleme", "tarama", "give", "feed", "ver", "cat", "cats", "kedi"
    ]

    /// Phrases whose verb or noun is not about the care reported.
    private static let chatter = ["thanks for the reminder", "thank you for the reminder", "bi baktim", "and we are done"]
}
