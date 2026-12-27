import Foundation
import SwiftData
import Testing
@testable import Purrtine

/// Three lists written before the code: plain reports, tricks, and two cats with custom titles.
/// A missing card is allowed, a wrong one never, and at most one report in five may be asked.
@MainActor
struct TaskAssistantThreeListTests {
    private struct Spec {
        let title: String
        let category: CareTaskCategory
        let cats: [String]
    }

    static let plain: [(String, String)] = [
        ("I fed Luna", "feeding"),
        ("I fed Luna an hour ago", "feeding"),
        ("I fed Luna 5 minutes ago", "feeding"),
        ("fed Luna around 8", "feeding"),
        ("I fed Luna after work", "feeding"),
        ("I fed Luna myself", "feeding"),
        ("fed Luna, all good", "feeding"),
        ("10 dakika once mama verdim", "feeding"),
        ("sabah 8de mama verdim", "feeding"),
        ("eve gelince mama verdim", "feeding"),
        ("suyu degistirdim", "water"),
        ("suyu yeniledim", "water"),
        ("I refilled her water", "water"),
        ("topped off the water", "water"),
        ("I washed the water bowl", "water"),
        ("su kabini yikadim", "water"),
        ("Lunanin suyunu tazeledim", "water"),
        ("I gave Luna her pill", "medication"),
        ("Luna took her medicine", "medication"),
        ("I gave Luna her meds an hour ago", "medication"),
        ("Lunaya ilacini verdim", "medication"),
        ("hapini yutturdum", "medication"),
        ("ilacini aksam 8de verdim", "medication"),
        ("I cleaned the litter box", "litter"),
        ("I scooped it this morning, the litter", "litter"),
        ("kumunu temizledim", "litter"),
        ("kum kabini yikadim", "litter"),
        ("I emptied the litter box", "litter"),
        ("I brushed Luna", "grooming"),
        ("I combed Luna", "grooming"),
        ("Lunayi taradim", "grooming"),
        ("tuylerini taradim", "grooming"),
        ("Lunayi fircaladim", "grooming"),
        ("Lunayi besledim", "feeding"),
        ("Luna mamasini yedi", "feeding"),
        ("mamayi verdim myself", "feeding"),
        ("we fed Luna tonight", "feeding"),
        ("I just fed the cat", "feeding"),
        ("I served Luna her dinner", "feeding"),
        ("su kabini doldurdum", "water")
    ]
    static let tricks: [(String, String)] = [
        ("I just took her medicine", "-"),
        ("I scheduled Luna's medicine", "-"),
        ("Luna icin ilac planladim", "-"),
        ("ilac aldim", "-"),
        ("I bought Luna's medicine", "-"),
        ("I planned her medicine", "-"),
        ("Lunanin ilacini veterinere verdim", "-"),
        ("I gave Luna's medicine to the vet", "-"),
        ("I took Luna's medicine", "-"),
        ("I cleaned her ears", "-"),
        ("I brushed my teeth", "-"),
        ("sacimi taradim", "-"),
        ("I washed my hair", "-"),
        ("I fed the cats? I forget.", "-"),
        ("Kedileri besledim? Hatirlamiyorum.", "-"),
        ("I fed the cats. Yesterday evening.", "-"),
        ("Kedileri besledim. Dun aksam.", "-"),
        ("I fed Luna, I think not", "-"),
        ("fed the cat? no. not yet", "-"),
        ("I fed Luna. It was yesterday.", "-"),
        ("I fed Luna. Maybe.", "-"),
        ("I fed Luna. No, wait.", "-"),
        ("I fed Luna. Or did I?", "-"),
        ("Luna'yi besledim. Emin degilim.", "-"),
        ("mama verdim. Yok, vermedim sanirim.", "-"),
        ("I gave her the medicine with her food", "-"),
        ("medicine", "-"),
        ("Luna medicine today", "-"),
        ("Luna su icti", "-"),
        ("yemek yedim", "-"),
        ("I ate dinner", "-"),
        ("ilacimi ictim", "-"),
        ("I got Luna's medicine", "-"),
        ("I checked the litter", "-"),
        ("I changed the food bowl for a new one", "-"),
        ("Luna had to take her pill", "-"),
        ("I fed Luna after the vet said no", "-"),
        ("10 dakika sonra mama verecegim", "-"),
        ("I will feed Luna after work", "-"),
        ("almost fed Luna an hour ago", "-")
    ]
    static let twoCats: [(String, String)] = [
        ("I fed Luna", "feeding:Luna"),
        ("I gave Luna her Royal Canin", "feeding:Luna"),
        ("Lunaya Royal Canin verdim", "feeding:Luna"),
        ("I gave Luna Apoquel", "medication:Luna"),
        ("Lunaya Apoquel verdim", "medication:Luna"),
        ("I brushed Luna", "grooming:Luna"),
        ("Lunayi taradim", "grooming:Luna"),
        ("I refilled Milo's fountain", "water:Milo"),
        ("I refilled Milo's water", "water:Milo"),
        ("Milonun suyunu tazeledim", "water:Milo"),
        ("I gave Milo his Tiroit", "medication:Milo"),
        ("Miloya Tiroit verdim", "medication:Milo"),
        ("Milonun kumunu temizledim", "litter:Milo"),
        ("I cleaned Milo's litter box", "litter:Milo"),
        ("I fed Milo", "-"),
        ("I gave Milo Apoquel", "-"),
        ("I gave Luna Tiroit", "-"),
        ("I refilled Luna's water", "-"),
        ("I brushed Milo", "-"),
        ("Lunanin kumunu temizledim", "-"),
        ("Miloya mama verdim", "-"),
        ("I took Milo's Tiroit", "-"),
        ("Apoquel aldim", "-"),
        ("I bought Royal Canin", "-"),
        ("I fed Luna and Milo", "-"),
        ("I gave Luna her medicine", "medication:Luna"),
        ("I gave Milo his medicine", "medication:Milo")
    ]

    private static let oneCat = [
        Spec(title: "Daily Feeding", category: .feeding, cats: ["Luna"]),
        Spec(title: "Refresh Water", category: .water, cats: ["Luna"]),
        Spec(title: "Give Medication", category: .medication, cats: ["Luna"]),
        Spec(title: "Litter Box Cleaning", category: .litter, cats: ["Luna"]),
        Spec(title: "Brushing", category: .grooming, cats: ["Luna"])
    ]

    private static let lunaAndMilo = [
        Spec(title: "Royal Canin", category: .feeding, cats: ["Luna"]),
        Spec(title: "Apoquel", category: .medication, cats: ["Luna"]),
        Spec(title: "Sisal brush", category: .grooming, cats: ["Luna"]),
        Spec(title: "Fountain", category: .water, cats: ["Milo"]),
        Spec(title: "Tiroit", category: .medication, cats: ["Milo"]),
        Spec(title: "Kum temizliği", category: .litter, cats: ["Milo"])
    ]

    @Test
    func plainReports() throws {
        try check(Self.plain, specs: Self.oneCat, withCat: false)
    }

    @Test
    func trickSentences() throws {
        try check(Self.tricks, specs: Self.oneCat, withCat: false)
    }

    @Test
    func twoCatsWithDifferentTasks() throws {
        try check(Self.twoCats, specs: Self.lunaAndMilo, withCat: true)
    }

    private func check(_ list: [(String, String)], specs: [Spec], withCat: Bool) throws {
        var wrong: [String] = []
        var asked: [String] = []
        for (text, expected) in list {
            let found = try card(for: text, specs: specs, withCat: withCat)
            if found == nil {
                if expected != "-" { asked.append(text) }
            } else if found != expected {
                wrong.append("\(text) -> \(found ?? "")")
            }
        }
        let reports = list.count { $0.1 != "-" }
        let summary = Comment(rawValue: "asked \(asked.count)/\(reports): \(asked)")
        #expect(wrong == [])
        #expect(asked.count * 5 <= reports, summary)
    }

    /// The care (and cat) one tap would record: a card, or a choice with a single button.
    private func card(for text: String, specs: [Spec], withCat: Bool) throws -> String? {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        var cats: [String: Cat] = [:]
        for name in Set(specs.flatMap(\.cats)) {
            let cat = Cat(name: name)
            context.insert(cat)
            cats[name] = cat
        }
        let tasks = specs.map { spec in
            let task = CareTask(title: spec.title, category: spec.category)
            context.insert(task)
            task.assignedCats = spec.cats.compactMap { cats[$0] }
            let schedule = CareTaskSchedule(scheduledDate: Calendar.current.startOfDay(for: Date()), frequency: .daily)
            context.insert(schedule)
            schedule.task = task
            task.schedules = [schedule]
            return task
        }
        try context.save()

        let result = TaskAssistantInterpreter().interpret(text: text, tasks: tasks)
        let action: TaskAssistantAction? = switch result {
        case .confirmation(let confirmation): confirmation.action
        case .clarification(let clarification): clarification.suggestions.first?.action
        case .taskDisambiguation, .intentSelection, .assistantMessage: nil
        }
        guard case .complete(let task, _, _, _, let selected) = action else { return nil }
        guard withCat else { return "\(task.category)" }
        let recorded = selected.isEmpty ? task.assignedCats : selected
        return "\(task.category):\(recorded.map(\.name).sorted().joined(separator: "+"))"
    }
}
