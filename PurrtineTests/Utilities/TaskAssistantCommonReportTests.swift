import Foundation
import SwiftData
import Testing
@testable import Purrtine

/// Review findings 43 to 45, and the owner's "after food" sentences.
@MainActor
struct TaskAssistantCommonReportTests {
    private let container: ModelContainer

    init() throws {
        container = try TestModelContainerFactory.makeInMemoryContainer()
    }

    @Test(arguments: [
        "Luna ate her breakfast", "Luna ate", "Luna has eaten", "Luna kahvaltisini yedi", "Luna'nin tirnaklarini kestim"
    ])
    func aCommonReportGetsACardOrTheTaskList(text: String) throws {
        switch try interpret(text) {
        case .confirmation, .clarification:
            break
        case .taskDisambiguation(let list):
            #expect(list.choices.count > 1)
        default:
            Issue.record("expected a card or a list for \(text)")
        }
    }

    @Test(arguments: [
        "Luna ilacını aldı", "I gave Luna her tablet", "I gave Luna her drops", "Luna'ya damlasını verdim",
        "yemekten sonra ilaç verdim", "after dinner I gave the medicine", "Yemekten sonra Luna'ya ilaç verdim",
        "I gave Luna her medicine after dinner"
    ])
    func theMedicineIsRecorded(text: String) throws {
        #expect(try category(of: interpret(text)) == .medication)
    }

    /// "After food" is never a request to be reminded later.
    @Test(arguments: [
        "yemekten sonra ilaç verdim", "after dinner I gave the medicine", "after dinner, I gave the medicine",
        "mamadan sonra ilacını verdim"
    ])
    func afterSomethingNeverPostpones(text: String) throws {
        let action: TaskAssistantAction? = switch try interpret(text) {
        case .confirmation(let confirmation): confirmation.action
        case .clarification(let clarification): clarification.suggestions.first?.action
        default: nil
        }
        if case .postpone = action { Issue.record("postpone for \(text)") }
    }

    @Test(arguments: ["Annem Luna ilacını aldı", "Luna ilacını aldı mı", "ilaç aldım", "Luna'nın ilacını aldı"])
    func buyingOrAskingIsStillNoCard(text: String) throws {
        #expect(try category(of: interpret(text)) == nil)
    }

    private func category(of result: TaskAssistantInterpreter.Interpretation) -> CareTaskCategory? {
        guard case .confirmation(let confirmation) = result, case .complete(let task, _, _, _, _) = confirmation.action else {
            return nil
        }
        return task.category
    }

    private func interpret(_ text: String) throws -> TaskAssistantInterpreter.Interpretation {
        let context = container.mainContext
        let cat = Cat(name: "Luna")
        context.insert(cat)
        let titles: [(String, CareTaskCategory)] = [
            ("Daily Feeding", .feeding), ("Refresh Water", .water), ("Give Medication", .medication),
            ("Litter Box Cleaning", .litter), ("Brushing", .grooming)
        ]
        let tasks = titles.map { title, category in
            let task = CareTask(title: title, category: category)
            context.insert(task)
            task.assignedCats = [cat]
            let schedule = CareTaskSchedule(scheduledDate: Calendar.current.startOfDay(for: Date()), frequency: .daily)
            context.insert(schedule)
            schedule.task = task
            task.schedules = [schedule]
            return task
        }
        try context.save()
        return TaskAssistantInterpreter().interpret(text: text, tasks: tasks)
    }
}
