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
    func aSecondSentenceAboutADayIsAsked(text: String) throws {
        #expect(try card(for: text) == nil)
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

    @Test
    func anHourThatHasNotComeYetIsAsked() throws {
        #expect(try card(for: "I fed Luna at 8", now: Self.today(atHour: 7, minute: 59)) == nil)
        #expect(try card(for: "I fed Luna at 8", now: Self.today(atHour: 8))?.category == .feeding)
    }

    /// Real reports that still get only a question or a choice. Words to teach later.
    @Test(arguments: [
        Report(text: "I combed her fur", done: .grooming),
        Report(text: "I put food in her bowl", done: .feeding),
        Report(text: "I washed the water bowl and refilled it", done: .water),
        Report(text: "ilacini damlattim", done: .medication),
        Report(text: "kumunu eledim", done: .litter)
    ])
    func aReportThatIsStillAsked(report: Report) throws {
        #expect(try card(for: report.text) == nil)
    }

    /// Asked in round one, taught since.
    @Test(arguments: [
        Report(text: "I changed the water", done: .water),
        Report(text: "Luna took her pill", done: .medication),
        Report(text: "Lunaya aksam yemegini verdim", done: .feeding),
        Report(text: "az once mama koydum", done: .feeding),
        Report(text: "su kabini doldurdum", done: .water),
        Report(text: "Luna ilacini icti", done: .medication),
        Report(text: "Luna yemeğini yedi", done: .feeding),
        Report(text: "Lunanın suyunu yeniledim", done: .water),
        Report(text: "Luna’ya hapını yutturdum", done: .medication),
        Report(text: "Lunayı fırçaladım", done: .grooming)
    ])
    func aTaughtEverydayWordGetsItsCard(report: Report) throws {
        #expect(try card(for: report.text)?.category == report.done)
    }

    /// The lead's second round: both lists were written before the code was run against them.
    @Test(arguments: [
        Report(text: "I gave Luna her lunch", done: .feeding),
        Report(text: "we already fed the cat", done: .feeding),
        Report(text: "I fed Luna before work", done: .feeding),
        Report(text: "fed Luna tonight", done: .feeding),
        Report(text: "I fed the cats", done: .feeding),
        Report(text: "I changed Luna's water", done: .water),
        Report(text: "topped up her water", done: .water),
        Report(text: "I refilled Luna's water bowl this morning", done: .water),
        Report(text: "Luna had her medicine", done: .medication),
        Report(text: "Luna took her meds this morning", done: .medication),
        Report(text: "I gave her the pill", done: .medication),
        Report(text: "I emptied the litter tray", done: .litter),
        Report(text: "scooped the litter box", done: .litter),
        Report(text: "I changed the litter this evening", done: .litter),
        Report(text: "I brushed the cat", done: .grooming),
        Report(text: "cleaned the litter box before work", done: .litter),
        Report(text: "just gave Luna her dose", done: .medication),
        Report(text: "mamasini koydum", done: .feeding),
        Report(text: "Luna mamasini yedi", done: .feeding),
        Report(text: "kedilere mama verdim", done: .feeding),
        Report(text: "kedileri besledim", done: .feeding),
        Report(text: "ise gitmeden mama verdim", done: .feeding),
        Report(text: "aksam yemegini verdim", done: .feeding),
        Report(text: "suyunu doldurdum", done: .water),
        Report(text: "su kabini yeniledim", done: .water),
        Report(text: "sabah suyunu degistirdim", done: .water),
        Report(text: "hapini yutturdum", done: .medication),
        Report(text: "Luna hapini icti", done: .medication),
        Report(text: "kum kabini yikadim", done: .litter),
        Report(text: "evden cikmadan kumu temizledim", done: .litter),
        Report(text: "Lunayi fircaladim", done: .grooming),
        Report(text: "tuylerini guzelce taradim", done: .grooming),
        Report(text: "Lunayi doyurdum", done: .feeding),
        Report(text: "mamayi verdik", done: .feeding),
        Report(text: "ilacini az once verdim", done: .medication)
    ])
    func aSecondListOfEverydayReports(report: Report) throws {
        #expect(try card(for: report.text)?.category == report.done)
    }

    @Test(arguments: [
        "I almost topped up the water",
        "Luna almost had her pill",
        "Luna had to take her pill",
        "I took her pill bottle to the vet",
        "I took my medicine",
        "Luna spat out her pill",
        "I emptied the water bowl",
        "I emptied the food bowl",
        "did Luna have her medicine",
        "I plan to empty the litter tray",
        "I changed my mind about the water",
        "I fed Luna and topped up the water",
        "Luna had her medicine yet",
        "I wish Luna took her pill",
        "topped up the water tomorrow",
        "Luna su icti",
        "Luna mamasini yemedi",
        "Luna mamasini yedi mi",
        "saat yedi mama",
        "Luna cicegi yedi",
        "Luna ilacini tukurdu",
        "ilacini neredeyse yutturdum",
        "mamayi dolaba koydum",
        "su kabini yere koydum",
        "dislerini fircaladim",
        "kum kabini yikayacagim",
        "suyunu yenilemeyi unuttum",
        "mama koydum ama yemedi",
        "kedileri besledin mi",
        "kumunu temizledim sandim"
    ])
    func aTrickSentenceRecordsNothing(text: String) throws {
        #expect(try card(for: text) == nil)
    }

    /// With the app's own template titles, due today: a card may be missing, never for another care.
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
        Report(text: "I combed her fur", done: .grooming),
        Report(text: "I put food in her bowl", done: .feeding),
        Report(text: "I washed the water bowl and refilled it", done: .water),
        Report(text: "ilacini damlattim", done: .medication),
        Report(text: "kumunu eledim", done: .litter),
        Report(text: "I changed the water", done: .water),
        Report(text: "Luna took her pill", done: .medication),
        Report(text: "Lunaya aksam yemegini verdim", done: .feeding),
        Report(text: "az once mama koydum", done: .feeding),
        Report(text: "su kabini doldurdum", done: .water),
        Report(text: "Luna ilacini icti", done: .medication),
        Report(text: "Luna yemeğini yedi", done: .feeding),
        Report(text: "Lunanın suyunu yeniledim", done: .water),
        Report(text: "Luna’ya hapını yutturdum", done: .medication),
        Report(text: "Lunayı fırçaladım", done: .grooming),
        Report(text: "I gave Luna her lunch", done: .feeding),
        Report(text: "we already fed the cat", done: .feeding),
        Report(text: "I fed Luna before work", done: .feeding),
        Report(text: "fed Luna tonight", done: .feeding),
        Report(text: "I fed the cats", done: .feeding),
        Report(text: "I changed Luna's water", done: .water),
        Report(text: "topped up her water", done: .water),
        Report(text: "I refilled Luna's water bowl this morning", done: .water),
        Report(text: "Luna had her medicine", done: .medication),
        Report(text: "Luna took her meds this morning", done: .medication),
        Report(text: "I gave her the pill", done: .medication),
        Report(text: "I emptied the litter tray", done: .litter),
        Report(text: "scooped the litter box", done: .litter),
        Report(text: "I changed the litter this evening", done: .litter),
        Report(text: "I brushed the cat", done: .grooming),
        Report(text: "cleaned the litter box before work", done: .litter),
        Report(text: "just gave Luna her dose", done: .medication),
        Report(text: "mamasini koydum", done: .feeding),
        Report(text: "Luna mamasini yedi", done: .feeding),
        Report(text: "kedilere mama verdim", done: .feeding),
        Report(text: "kedileri besledim", done: .feeding),
        Report(text: "ise gitmeden mama verdim", done: .feeding),
        Report(text: "aksam yemegini verdim", done: .feeding),
        Report(text: "suyunu doldurdum", done: .water),
        Report(text: "su kabini yeniledim", done: .water),
        Report(text: "sabah suyunu degistirdim", done: .water),
        Report(text: "hapini yutturdum", done: .medication),
        Report(text: "Luna hapini icti", done: .medication),
        Report(text: "kum kabini yikadim", done: .litter),
        Report(text: "evden cikmadan kumu temizledim", done: .litter),
        Report(text: "Lunayi fircaladim", done: .grooming),
        Report(text: "tuylerini guzelce taradim", done: .grooming),
        Report(text: "Lunayi doyurdum", done: .feeding),
        Report(text: "mamayi verdik", done: .feeding),
        Report(text: "ilacini az once verdim", done: .medication)
    ])
    func aCardNeverNamesAnotherCare(report: Report) throws {
        let found = try card(for: report.text, appTitles: true)?.category
        #expect(found == nil || found == report.done)
    }

    /// Template titles must still get cards, not only avoid wrong ones.
    @Test(arguments: [
        Report(text: "I fed Luna", done: .feeding),
        Report(text: "mama verdim", done: .feeding),
        Report(text: "I refilled the water bowl", done: .water),
        Report(text: "suyu degistirdim", done: .water),
        Report(text: "I gave Luna her medicine", done: .medication),
        Report(text: "Lunaya ilacini verdim", done: .medication),
        Report(text: "I cleaned the litter box", done: .litter),
        Report(text: "kumunu temizledim", done: .litter),
        Report(text: "I brushed Luna", done: .grooming),
        Report(text: "Lunayi taradim", done: .grooming)
    ])
    func templateTitlesStillGetTheirCard(report: Report) throws {
        #expect(try card(for: report.text, appTitles: true)?.category == report.done)
    }

    @Test(arguments: ["I fed Luna today and yesterday", "Dün Luna'yı besledim bugün de"])
    func twoDaysGetTheirOwnMessage(text: String) throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let task = CareTask(title: "Feeding", category: .feeding)
        container.mainContext.insert(task)
        let result = TaskAssistantInterpreter().interpret(text: text, tasks: [task])
        guard case .assistantMessage(let message) = result else {
            Issue.record("expected a message")
            return
        }
        #expect(message == String(localized: .taskAssistantWhichDay))
    }

    /// The named care has no task: another task's verb ("verdim") must not take its place.
    @Test(arguments: ["Luna mamasini yedi", "Lunaya mama verdim", "I gave Luna her food"])
    func aCareWithoutATaskIsNotRecordedAsAnother(text: String) throws {
        #expect(try card(for: text, appTitles: true, without: .feeding) == nil)
    }

    private static func today(atHour hour: Int, minute: Int = 0) throws -> Date {
        try #require(Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()))
    }

    private func card(
        for text: String,
        catName: String = "Luna",
        now: Date? = nil,
        appTitles: Bool = false,
        without missing: CareTaskCategory? = nil
    ) throws -> (category: CareTaskCategory, day: Date?)? {
        let now = try now ?? Self.today(atHour: 12)
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let cat = Cat(name: catName)
        context.insert(cat)
        let turkish = ["mama", "ilac", "ilaç", "kum", "su", "tara", "besle", "beslen", "hap", "tuy", "dis", "yemeg", "kedi", "fircala", "doyur"]
            .contains { text.localizedStandardContains($0) }
        let plain: [(String, CareTaskCategory)] = turkish
            ? [("Mama", .feeding), ("Su", .water), ("İlaç", .medication), ("Kum temizliği", .litter), ("Tarama", .grooming)]
            : [
                ("Feeding", .feeding), ("Fresh water", .water), ("Medicine", .medication),
                ("Litter box", .litter), ("Brush coat", .grooming)
            ]
        let templates: [(String, CareTaskCategory)] = turkish
            ? [
                ("Günlük Besleme", .feeding), ("Su Tazeleme", .water), ("İlaç Ver", .medication),
                ("Kum Kabı Temizliği", .litter), ("Tüy Tarama", .grooming)
            ]
            : [
                ("Daily Feeding", .feeding), ("Refresh Water", .water), ("Give Medication", .medication),
                ("Litter Box Cleaning", .litter), ("Brushing", .grooming)
            ]
        let tasks = (appTitles ? templates : plain).filter { $0.1 != missing }.map { title, category in
            let task = CareTask(title: title, category: category)
            task.assignedCats = [cat]
            context.insert(task)
            if appTitles {
                let schedule = CareTaskSchedule(scheduledDate: Calendar.current.startOfDay(for: now), frequency: .daily)
                schedule.task = task
                task.schedules = [schedule]
                context.insert(schedule)
            }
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
