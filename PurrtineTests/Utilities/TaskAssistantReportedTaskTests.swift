import Foundation
import SwiftData
import Testing
@testable import Purrtine

/// The task a done card records comes only from the part of the message that reports the care,
/// never from a refused part or a note (finding 34).
@MainActor
struct TaskAssistantReportedTaskTests {
    nonisolated struct Sentence: Sendable, CustomTestStringConvertible {
        let text: String
        /// The only care a card may record. `nil`: no done card at all.
        let done: CareTaskCategory?
        /// The part names the care too weakly to be sure, so asking is right as well.
        var mayAsk = false

        var testDescription: String { "\(text) -> \(done.map { "\($0)" } ?? "ask")" }
    }

    @Test(arguments: [
        Sentence(text: "I changed the water. I did not give the medicine", done: .water),
        Sentence(text: "I fed Luna. She needs her medicine", done: .feeding),
        Sentence(text: "fed Luna. still have to give the medicine", done: .feeding),
        Sentence(text: "I didn't give the medicine. I fed her", done: .feeding, mayAsk: true),
        Sentence(text: "I cleaned the litter because I still need to give her medicine", done: .litter),
        Sentence(text: "I fed Luna. I haven't given her the medicine", done: .feeding, mayAsk: true),
        Sentence(text: "fed Luna note: give the medicine tonight", done: .feeding),
        Sentence(text: "I changed the water, I did not give the medicine", done: .water),
        Sentence(text: "mama verdim. ilaç vermem lazım", done: .feeding),
        Sentence(text: "kumu temizledim not al ilaç vermedim", done: .litter),
        Sentence(text: "suyu değiştirdim. ilacı vermedim", done: .water, mayAsk: true),
        Sentence(text: "ilacı vermedim. mama verdim", done: .feeding, mayAsk: true),
        Sentence(text: "suyu değiştirdim ilacı vermedim", done: nil),
        Sentence(text: "suyu degistirdim. ilaci vermem lazim", done: .water, mayAsk: true),
        Sentence(text: "Luna'yı besledim. ilaç vermem gerekiyor", done: .feeding),
        Sentence(text: "Luna'yı besledim çünkü ilaç vermem lazım", done: .feeding),
        Sentence(text: "kumu temizledim not: ilaç akşama", done: .litter),
        Sentence(text: "ilacı vermedim", done: nil),
        Sentence(text: "mamayı yedirmedim", done: nil),
        Sentence(text: "gave Luna water because I still need to give the medicine", done: .water),
        Sentence(text: "mama vermedim. suyu değiştirdim", done: .water),
        Sentence(text: "ilaç vermem lazım. kumu temizledim", done: .litter),
        Sentence(text: "I still need to give the medicine. I cleaned the litter box", done: .litter),
        Sentence(text: "besledim ama suyu değiştirmedim", done: nil),
        Sentence(text: "I'm not sure. I gave it maybe", done: nil),
        Sentence(text: "dün verdim bugün vermedim ilacı", done: nil)
    ])
    func aCardRecordsOnlyTheReportedCare(sentence: Sentence) throws {
        let recorded = try recordedCare(for: sentence.text)
        if sentence.mayAsk, recorded == nil { return }
        #expect(recorded == sentence.done)
    }

    /// Two different things named in the reporting words: which one was done is not clear, so no
    /// done card (finding 35). A true double report is asked too.
    @Test(arguments: [
        "I fed Luna but forgot the medicine", "I fed Luna but skipped the medicine",
        "I fed Luna, medicine still pending", "I fed Luna, only medicine left",
        "I fed Luna so only the medicine is left", "I fed Luna, who has the medicine",
        "fed Luna medicine next", "I changed the water but the litter is still dirty",
        "water changed, litter to do", "cleaned the litter, feeding in an hour",
        "mama verdim ama ilacı unuttum", "mama verdim, ilaç akşama", "mama verdim ilaç kaldı",
        "suyu değiştirdim ama kum duruyor", "suyu tazeledim, kum yarın",
        "kumu temizledim ama mama alınacak", "I fed Luna and gave her the medicine",
        "mama verdim ve ilacını verdim"
    ])
    func twoNamedThingsAreAskedNotRecorded(text: String) throws {
        #expect(try recordedCare(for: text) == nil)
    }

    /// One thing named keeps its card, also with a container word or the cat's name in a title.
    @Test(arguments: [
        (text: "I fed Luna", done: CareTaskCategory.feeding),
        (text: "I gave Luna her medicine", done: .medication),
        (text: "mama verdim", done: .feeding),
        (text: "kumu temizledim", done: .litter),
        (text: "bi baktım kum dolmuş temizledim", done: .litter)
    ])
    func oneNamedThingKeepsItsCard(text: String, done: CareTaskCategory) throws {
        #expect(try recordedCare(for: text) == done)
    }

    /// The AI reads the whole text, so a refusal anywhere in it keeps it from offering "done".
    @Test(arguments: [
        (text: "I fed Luna. She needs her medicine", refused: true),
        (text: "mama verdim. ilaç vermem lazım", refused: true),
        (text: "I fed Luna", refused: false),
        (text: "I almost fed Luna", refused: true)
    ])
    func theAIFallbackIsRefusedForAMixedMessage(text: String, refused: Bool) throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let cat = Cat(name: "Luna")
        let task = CareTask(title: "Mama", category: .feeding)
        task.assignedCats = [cat]
        container.mainContext.insert(cat)
        container.mainContext.insert(task)
        #expect(TaskAssistantInterpreter().allowsDoneCard(for: task, typed: text, tasks: [task]) != refused)
    }

    private func recordedCare(for text: String) throws -> CareTaskCategory? {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let cat = Cat(name: "Luna")
        context.insert(cat)
        let turkish = ["mama", "ilac", "ilaç", "kum", "Luna'y"].contains { text.contains($0) }
        let titles: [(String, CareTaskCategory)] = turkish
            ? [("Mama", .feeding), ("Su", .water), ("İlaç", .medication), ("Kum temizliği", .litter)]
            : [("Feeding", .feeding), ("Fresh water", .water), ("Medicine", .medication), ("Litter box", .litter)]
        let tasks = titles.map { title, category in
            let task = CareTask(title: title, category: category)
            task.assignedCats = [cat]
            context.insert(task)
            return task
        }
        try context.save()

        let action: TaskAssistantAction? = switch TaskAssistantInterpreter().interpret(text: text, tasks: tasks) {
        case .confirmation(let confirmation): confirmation.action
        case .clarification(let clarification): clarification.suggestions.first?.action
        case .taskDisambiguation, .intentSelection, .assistantMessage: nil
        }
        guard case .complete(let task, _, _, _, _) = action else { return nil }
        return task.category
    }
}
