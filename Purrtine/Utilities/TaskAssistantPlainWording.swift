import Foundation

/// Everyday ways to say a care was done, rewritten to the words the rules already read
/// ("topped up the water" is "refilled the water"). A rewrite happens only beside the thing it is
/// about, so "Luna su içti" (the cat drank) or "I took my medicine" stay as typed and are asked.
/// It teaches words only: the allow list and every refusal still read the result.
enum TaskAssistantPlainWording {
    static func apply(to text: String, catNames: [String]) -> String {
        // "Dişlerini fırçaladım" is teeth, not the coat.
        let namesTeeth = text.range(of: #"\bdi[sş]"#, options: [.regularExpression, .caseInsensitive]) != nil
        let all = [afterFoodRule, tookRule(catNames: catNames), aldiRule(catNames: catNames)] + rules
        return (namesTeeth ? all : all + [coatRule]).reduce(text) { result, rule in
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

    /// "Luna took her pill": only with the cat as the one who took it. "I just took her medicine"
    /// is the person's own act and stays as typed.
    private static func tookRule(catNames: [String]) -> Rule {
        let subjects = (catNames.filter { $0.isEmpty == false }.map(NSRegularExpression.escapedPattern) + ["the cat"])
            .joined(separator: "|")
        return (
            #"\b(\#(subjects))((?: (?:just|already|finally|also|has))*) (?:took|had) (her|his) (pill|pills|medicine|meds|medication)\b"#,
            "$1$2 gave $3 $4"
        )
    }

    /// "yemekten sonra", "after dinner": when the care was done, never a request to be reminded later.
    private static let afterFoodRule: Rule = (
        #"\b(?:(?:yemek|mama|kahvalt[ıiİ]|yeme[gğ]in)(?:ten|tan|den|dan) sonra|after (?:breakfast|lunch|dinner|food|the meal|her meal|eating)\b),? *"#,
        ""
    )

    /// "Luna ilacını aldı": the cat took it. Not "Luna'nın ilacını aldı", where someone else did.
    private static func aldiRule(catNames: [String]) -> Rule {
        let subjects = catNames.filter { $0.isEmpty == false }.map(NSRegularExpression.escapedPattern)
        guard subjects.isEmpty == false else { return (#"(?!)"#, "") }
        return (
            #"\b(\#(subjects.joined(separator: "|"))) ((?:hap|ila[cç])\w*) ald[ıiİ]"# + atEnd,
            "$1 $2 verdi"
        )
    }

    private static let coatRule: Rule = (#"\bf[iıİ]r[cç]ala(?=d[iıİ])"#, "tara")

    private static let rules: [Rule] = [
        (#"\bchanged \#(owned)water\b"#, "refilled $1water"),
        (#"\btopped (?:up|off) \#(owned)water\b"#, "refilled $1water"),
        (#"\btopped \#(owned)water (?:up|off)\b"#, "refilled $1water"),
        (#"\bemptied (the )?litter\b"#, "cleaned $1litter"),
        (food + #" yed[iıİ]"# + atEnd, "$1 verdim"),
        (food + #" koydu([mk])\b"#, "$1 verdi$2"),
        (medicine + #" i[cç]t[iıİ]"# + atEnd, "$1 verdim"),
        (medicine + #" yutturdu([mk])\b"#, "$1 verdi$2"),
        (#"\b(suyunu|suyu|su) de[gğ]i[sş]tirdi([mk])\b"#, "$1 tazeledi$2"),
        (#"\b(suyunu|suyu|su) koydu([mk])\b"#, "$1 tazeledi$2"),
        (#"\b(suyunu|suyu|su kab[iıİ]n[iıİ]) doldurdu([mk])\b"#, "$1 tazeledi$2"),
        (#"\b(suyunu|suyu|su kab[iıİ]n[iıİ]|su) yeniledi([mk])\b"#, "$1 tazeledi$2"),
        (#"\b(kum kab[iıİ]n[iıİ]|tuvaletini) y[iıİ]kad[iıİ]([mk])\b"#, "$1 temizledi$2"),
        // "akşam yemeğini verdim" is the meal. Last: a rewrite above may end in "verdim".
        (#"\byeme[gğ]in[iıİ](?= verdi)"#, "yemek")
    ]
}
