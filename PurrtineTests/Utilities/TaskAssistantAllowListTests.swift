import Foundation
import SwiftData
import Testing
@testable import Purrtine

/// A done card comes only when every word of the reporting sentence is understood. One unknown
/// word ("almost", "neden", "asked") and the app asks instead.
@MainActor
struct TaskAssistantAllowListTests {
    nonisolated struct Report: Sendable, CustomTestStringConvertible {
        let text: String
        let done: CareTaskCategory

        var testDescription: String { "\(text) -> \(done)" }
    }

    @Test(arguments: [
        "I almost fed Luna", "I asked whether Luna was fed", "I planned to get Luna fed",
        "I refused to get Luna fed", "Luna'yı neredeyse besledim", "Luna’yı neredeyse besledim",
        "Luna'yı neden besledin", "Luna’yı neden besledin", "I nearly fed Luna", "I think I fed Luna",
        "I thought I fed Luna", "I forgot whether I gave Luna her medicine",
        "any idea whether the litter was cleaned", "ilaç verildi sanıyordum ama verilmemiş",
        "ilaç verdim sanmıştım", "Luna'yı besledin", "you fed Luna", "Luna'yı besledim sandım",
        "log that I almost fed Luna", "I fed Luna last night", "Luna'yı galiba besledim"
    ])
    func anUnknownWordMeansNoCard(text: String) throws {
        #expect(try card(for: text) == nil)
    }

    @Test(arguments: [
        "I fed Luna today and yesterday", "Dün Luna'yı besledim bugün de",
        "yesterday I fed Luna this morning"
    ])
    func twoDifferentDaysAreAsked(text: String) throws {
        #expect(try card(for: text) == nil)
    }

    @Test(arguments: ["I fed Luna today. Yesterday was noisy.", "Bugün Luna'yı besledim. Dün yağmur vardı."])
    func theDayComesFromTheReportingSentence(text: String) throws {
        let now = Date()
        let completion = try #require(try card(for: text, now: now))
        #expect(completion.day == now)
    }

    @Test(arguments: [
        ("Bugün Mi'yi besledim", "Mi"), ("Dün Mu'yu besledim", "Mu"), ("Bugün Kim’i besledim", "Kim")
    ])
    func aCatNameWithAnApostropheIsNotAQuestion(text: String, cat: String) throws {
        #expect(try card(for: text, catName: cat)?.category == .feeding)
    }

    @Test
    func aNoteDoesNotTurnAReportIntoAReminder() throws {
        #expect(try card(for: "I fed Luna. Note: remind me to give medicine")?.category == .feeding)
    }

    /// Everyday reports, Turkish ones as voice text without Turkish letters.
    @Test(arguments: [
        Report(text: "I fed Luna", done: .feeding),
        Report(text: "fed Luna", done: .feeding),
        Report(text: "I just fed Luna", done: .feeding),
        Report(text: "we fed Luna this morning", done: .feeding),
        Report(text: "I gave Luna breakfast", done: .feeding),
        Report(text: "I gave Luna her dinner", done: .feeding),
        Report(text: "Luna has been fed", done: .feeding),
        Report(text: "I fed the cat", done: .feeding),
        Report(text: "ok I fed Luna", done: .feeding),
        Report(text: "I fed Luna at 8", done: .feeding),
        Report(text: "I refilled the water bowl", done: .water),
        Report(text: "gave Luna fresh water", done: .water),
        Report(text: "I gave Luna her medicine", done: .medication),
        Report(text: "I gave Luna her meds tonight", done: .medication),
        Report(text: "I cleaned the litter box", done: .litter),
        Report(text: "I scooped the litter", done: .litter),
        Report(text: "litter box cleaned", done: .litter),
        Report(text: "changed the litter today", done: .litter),
        Report(text: "I brushed Luna", done: .grooming),
        Report(text: "brushed Luna's coat", done: .grooming),
        Report(text: "I finally fed Luna", done: .feeding),
        Report(text: "just finished feeding Luna", done: .feeding),
        Report(text: "I fed Luna some wet food", done: .feeding),
        Report(text: "I cleaned out the litter box", done: .litter),
        Report(text: "Lunayi besledim", done: .feeding),
        Report(text: "mama verdim", done: .feeding),
        Report(text: "Lunaya mamasini verdim", done: .feeding),
        Report(text: "Luna beslendi", done: .feeding),
        Report(text: "sabah Lunayi besledim", done: .feeding),
        Report(text: "Lunaya yemek verdim", done: .feeding),
        Report(text: "aksam mamasini verdim", done: .feeding),
        Report(text: "suyunu degistirdim", done: .water),
        Report(text: "Lunanin suyunu tazeledim", done: .water),
        Report(text: "su kabini yikadim", done: .water),
        Report(text: "Lunaya ilacini verdim", done: .medication),
        Report(text: "ilac verildi", done: .medication),
        Report(text: "hapini verdim", done: .medication),
        Report(text: "kumunu temizledim", done: .litter),
        Report(text: "kum kabini temizledim", done: .litter),
        Report(text: "tuvaletini temizledim", done: .litter),
        Report(text: "kumu degistirdik", done: .litter),
        Report(text: "Lunayi taradim", done: .grooming),
        Report(text: "Lunanin tuylerini taradim", done: .grooming),
        Report(text: "bugun Lunayi besledim", done: .feeding),
        Report(text: "tamam mama verdim", done: .feeding),
        Report(text: "Lunaya mama verdim bile", done: .feeding),
        Report(text: "Lunayi guzelce taradim", done: .grooming),
        Report(text: "Luna'nin kumunu yeni temizledim", done: .litter),
        Report(text: "ilaci da verdim", done: .medication),
        Report(text: "mamayi tazeledim", done: .feeding),
        Report(text: "Lunaya kuru mama verdim", done: .feeding),
        Report(text: "cleaned up the litter box", done: .litter),
        Report(text: "mamayi verdim tamamdir", done: .feeding),
    ])
    func anEverydayReportStillGetsItsCard(report: Report) throws {
        #expect(try card(for: report.text)?.category == report.done)
    }

    /// Real reports that get no single card, only a question or a choice, as before this rule.
    @Test(arguments: [
        Report(text: "I changed the water", done: .water),
        Report(text: "Luna took her pill", done: .medication),
        Report(text: "Lunaya aksam yemegini verdim", done: .feeding),
        Report(text: "az once mama koydum", done: .feeding),
        Report(text: "su kabini doldurdum", done: .water),
        Report(text: "Luna ilacini icti", done: .medication)
    ])
    func aReportThatIsStillAsked(report: Report) throws {
        #expect(try card(for: report.text)?.category != report.done)
    }

    private func card(
        for text: String,
        catName: String = "Luna",
        now: Date = Date()
    ) throws -> (category: CareTaskCategory, day: Date?)? {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let cat = Cat(name: catName)
        context.insert(cat)
        let turkish = ["mama", "ilac", "ilaç", "kum", "su", "tara", "besle", "beslen", "hap"]
            .contains { text.localizedStandardContains($0) }
        let titles: [(String, CareTaskCategory)] = turkish
            ? [("Mama", .feeding), ("Su", .water), ("İlaç", .medication), ("Kum temizliği", .litter), ("Tarama", .grooming)]
            : [
                ("Feeding", .feeding), ("Fresh water", .water), ("Medicine", .medication),
                ("Litter box", .litter), ("Brush coat", .grooming)
            ]
        let tasks = titles.map { title, category in
            let task = CareTask(title: title, category: category)
            task.assignedCats = [cat]
            context.insert(task)
            return task
        }
        try context.save()

        let result = TaskAssistantInterpreter().interpret(text: text, tasks: tasks, referenceDate: now)
        let action: TaskAssistantAction? = switch result {
        case .confirmation(let confirmation): confirmation.action
        case .clarification(let clarification): clarification.suggestions.first?.action
        case .taskDisambiguation, .intentSelection, .assistantMessage: nil
        }
        guard case .complete(let task, let day, _, _, _) = action else { return nil }
        return (task.category, day)
    }
}
