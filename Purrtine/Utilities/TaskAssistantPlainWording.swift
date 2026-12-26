import Foundation

/// Everyday ways to say a care was done, rewritten to the words the rules already read
/// ("topped up the water" is "refilled the water"). A rewrite happens only beside the thing it is
/// about, so "Luna su içti" (the cat drank) or "I took my medicine" stay as typed and are asked.
/// It teaches words only: the allow list and every refusal still read the result.
enum TaskAssistantPlainWording {
    static func apply(to text: String) -> String {
        // "Dişlerini fırçaladım" is teeth, not the coat.
        let namesTeeth = text.range(of: #"\bdi[sş]"#, options: [.regularExpression, .caseInsensitive]) != nil
        return (namesTeeth ? rules : rules + [coatRule]).reduce(text) { result, rule in
            result.replacingOccurrences(
                of: rule.pattern,
                with: rule.template,
                options: [.regularExpression, .caseInsensitive]
            )
        }
    }

    private typealias Rule = (pattern: String, template: String)

    /// Only at the end of a sentence: in "mama yedi, besledim" the later verb reports.
    private static let atEnd = #"(?=\s*(?:[.!]|$))"#
    private static let food = #"\b((?:mama|yemek|yeme[gğ])\w*)"#
    private static let medicine = #"\b((?:hap|ila[cç])\w*)"#
    private static let owned = #"((?:the |her |his |\w+['’]s )?)"#

    private static let coatRule: Rule = (#"\bf[iıİ]r[cç]ala(?=d[iıİ])"#, "tara")

    private static let rules: [Rule] = [
        (#"\bchanged \#(owned)water\b"#, "refilled $1water"),
        (#"\btopped (?:up|off) \#(owned)water\b"#, "refilled $1water"),
        (#"\btopped \#(owned)water (?:up|off)\b"#, "refilled $1water"),
        (#"\bemptied (the )?litter\b"#, "cleaned $1litter"),
        (#"(?<!\bI )(?<!\bwe )\b(?:took|had) (her|his) (pill|pills|medicine|meds|medication)\b"#, "gave $1 $2"),
        (food + #" yed[iıİ]"# + atEnd, "$1 verdim"),
        (food + #" koydu([mk])\b"#, "$1 verdi$2"),
        (medicine + #" i[cç]t[iıİ]"# + atEnd, "$1 verdim"),
        (medicine + #" yutturdu([mk])\b"#, "$1 verdi$2"),
        (#"\b(suyunu|su) de[gğ]i[sş]tirdi([mk])\b"#, "$1 tazeledi$2"),
        (#"\b(suyunu|su) koydu([mk])\b"#, "$1 tazeledi$2"),
        (#"\b(suyunu|su kab[iıİ]n[iıİ]) doldurdu([mk])\b"#, "$1 tazeledi$2"),
        (#"\b(suyunu|su kab[iıİ]n[iıİ]|su) yeniledi([mk])\b"#, "$1 tazeledi$2"),
        (#"\b(kum kab[iıİ]n[iıİ]|tuvaletini) y[iıİ]kad[iıİ]([mk])\b"#, "$1 temizledi$2"),
        // "akşam yemeğini verdim" is the meal. Last: a rewrite above may end in "verdim".
        (#"\byeme[gğ]in[iıİ](?= verdi)"#, "yemek")
    ]
}
