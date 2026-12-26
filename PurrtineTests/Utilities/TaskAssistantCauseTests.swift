import Foundation
import SwiftData
import Testing
@testable import Purrtine

/// The causes of wrong done cards: a noun alone, a name inside another word, a second sentence
/// that takes the report back, and unbounded numbers.
@MainActor
struct TaskAssistantCauseTests {
    @Test(arguments: [
        "I just took her medicine", "I scheduled Luna's medicine", "Luna için ilaç planladım",
        "ilac aldim", "I bought Luna's medicine", "I cleaned her ears", "I brushed my teeth",
        "saçımı taradım", "yemek yedim", "I ate dinner"
    ])
    func aVerbThatIsNotTheCareRecordsNothing(text: String) throws {
        #expect(try card(for: text) == nil)
    }

    /// Review finding 46: the person's own dose, and care that is still to come.
    @Test(arguments: [
        "I gave myself the pill", "I gave the pill to myself", "I gave myself a treat", "I fed Luna in an hour",
        "I gave Luna her medicine in 10 minutes"
    ])
    func ownIntakeAndLaterCareRecordNothing(text: String) throws {
        #expect(try card(for: text) == nil)
    }

    @Test(arguments: [
        "I fed the cats? I forget.", "Kedileri besledim? Hatırlamıyorum.", "I fed the cats. Yesterday evening.",
        "Kedileri besledim. Dün akşam.", "I fed Luna, I think not", "fed the cat? no. not yet",
        "I fed Luna. It was yesterday."
    ])
    func anotherClauseCanTakeTheReportBack(text: String) throws {
        #expect(try card(for: text) == nil)
    }

    @Test
    func aNameInsideAVerbIsNotThatTask() throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let luna = Cat(name: "Luna")
        let tara = Cat(name: "Tara")
        let grooming = task("Tara", .grooming, [luna, tara], in: container.mainContext)
        let result = TaskAssistantInterpreter().interpret(text: "Luna'yı fırçaladım", tasks: [grooming])
        let cats: [String]? = switch result {
        case .confirmation(let confirmation):
            if case .complete(_, _, _, _, let cats) = confirmation.action { cats.map(\.name) } else { nil }
        default: nil
        }
        #expect(cats == ["Luna"])
    }

    @Test
    func aTaskWithoutTheNamedCatIsOut() throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let tasks = [
            task("Feeding", .feeding, [Cat(name: "Luna")], in: context),
            task("Water", .water, [Cat(name: "Milo")], in: context)
        ]
        #expect(completedTask(TaskAssistantInterpreter().interpret(text: "I topped up Luna's water", tasks: tasks)) == nil)
    }

    @Test(arguments: [
        "snooze 200000000000000000 hours", "ertele 200000000000000000 saat",
        "snooze " + String(repeating: "9", count: 8000) + "x",
        String(repeating: "I fed Luna ", count: 2000)
    ])
    func longInputIsRefused(text: String) throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let tasks = [task("Feeding", .feeding, [Cat(name: "Luna")], in: container.mainContext)]
        let result = TaskAssistantInterpreter().interpret(text: text, tasks: tasks)
        guard case .assistantMessage = result else {
            Issue.record("expected a message")
            return
        }
    }

    @Test(arguments: ["Tomorrow at noon", "Yarın öğlen", "I took her medicine", "I fed Luna. Yesterday evening."])
    func theAIMayNotRecordWhatTheLocalRuleRefuses(text: String) throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let feeding = task("Feeding", .feeding, [Cat(name: "Luna")], in: container.mainContext)
        #expect(TaskAssistantInterpreter().allowsDoneCard(for: feeding, typed: text, tasks: [feeding]) == false)
    }

    private func task(_ title: String, _ category: CareTaskCategory, _ cats: [Cat], in context: ModelContext) -> CareTask {
        cats.forEach { context.insert($0) }
        let task = CareTask(title: title, category: category)
        context.insert(task)
        task.assignedCats = cats
        return task
    }

    private func completedTask(_ result: TaskAssistantInterpreter.Interpretation) -> CareTask? {
        let action: TaskAssistantAction? = switch result {
        case .confirmation(let confirmation): confirmation.action
        case .clarification(let clarification): clarification.suggestions.first?.action
        case .taskDisambiguation, .intentSelection, .assistantMessage: nil
        }
        guard case .complete(let task, _, _, _, _) = action else { return nil }
        return task
    }

    private func card(for text: String) throws -> CareTaskCategory? {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let luna = Cat(name: "Luna")
        let titles: [(String, CareTaskCategory)] = [
            ("Daily Feeding", .feeding), ("Refresh Water", .water), ("Give Medication", .medication),
            ("Litter Box Cleaning", .litter), ("Brushing", .grooming)
        ]
        // One task at a time: a sole open task is the easiest one to record by mistake.
        for (title, category) in titles {
            let only = task(title, category, [luna], in: container.mainContext)
            if let found = completedTask(TaskAssistantInterpreter().interpret(text: text, tasks: [only])) {
                return found.category
            }
        }
        return nil
    }
}
