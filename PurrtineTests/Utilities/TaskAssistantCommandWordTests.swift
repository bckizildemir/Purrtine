import Foundation
import SwiftData
import Testing
@testable import Purrtine

/// Command words count as whole words: "aç" (open) is not inside "ilaç", "saç" or "birkaç".
@MainActor
struct TaskAssistantCommandWordTests {
    private enum Expected {
        case complete
        case postpone
        case open
    }

    @Test(.bug("https://github.com/bckizildemir/Purrtine/issues/193", id: 193), arguments: [
        (text: "Luna'ya ilaç verdim", category: CareTaskCategory.medication),
        (text: "Luna'nın ilacını verdim", category: .medication),
        (text: "Luna'nın saçını taradım", category: .grooming),
        (text: "Luna'yı birkaç kez besledim", category: .feeding),
        (text: "I fed Luna later than usual", category: .feeding)
    ])
    func aReportOfCareIsNotReadAsACommand(text: String, category: CareTaskCategory) throws {
        #expect(try command(for: text, category: category) == .complete)
    }

    /// Asking for a reminder is not a report: a Complete card would record care nobody gave.
    @Test(arguments: [
        "set a reminder to give Luna her medicine",
        "Luna ilaç için hatırlatıcı ekle",
        "Luna'ya ilaç ver diye hatırlatma kur",
        "Luna ilaç hatırlatmayı kur"
    ])
    func askingForAReminderIsNotAReport(text: String) throws {
        #expect(try command(for: text, category: .medication) == .postpone)
    }

    @Test(arguments: [
        "Luna beslendi mi", "Luna mama yedi mu", "Luna'yı kim besledi"
    ])
    func aCatNamedLikeAQuestionWordDoesNotHideAQuestionAboutAnotherCat(text: String) {
        #expect(TaskAssistantInterpreter().isQuestion(text, catNames: ["Luna", "Mi", "Mu", "Kim"]))
    }

    @Test(arguments: [
        "Luna mama aç", "Luna mamayı açar mısın", "Luna mama açsana", "Luna mama açabilir misin",
        "Luna mama göster", "Luna mama gösterir misin", "Luna mama incele",
        "open Luna feeding", "show Luna feeding", "view Luna feeding", "Luna feeding details",
        "Luna mama açıver", "Luna mama gösteriver", "opens Luna feeding", "opening Luna feeding", "shows Luna feeding"
    ])
    func openCommandsStillOpen(text: String) throws {
        #expect(try command(for: text, category: .feeding) == .open)
    }

    @Test(arguments: [
        "Luna mama ertele", "Luna mamayı erteler misin", "Luna mama ertelesene", "Luna mama erteleyin",
        "Luna mamayı hatırlat", "Luna mamayı hatırlatır mısın", "Luna mamayı sonra ver", "Luna mama sonraya",
        "remind me about Luna feeding", "snooze Luna feeding", "postpone Luna feeding", "feed Luna later",
        "Luna feeding snoozed", "Luna mama erteleyiver", "Luna mamayı ertelemek istiyorum"
    ])
    func postponeCommandsStillPostpone(text: String) throws {
        #expect(try command(for: text, category: .feeding) == .postpone)
    }

    /// A cat's own name is not a question word, unless the sentence holds it a second time.
    @Test(arguments: [
        (text: "Kim'i besledim", cat: "Kim"),
        (text: "Mi'yi besledim", cat: "Mi"),
        (text: "Mu'yu besledim", cat: "Mu")
    ])
    func aCatNamedLikeAQuestionWordCanBeReported(text: String, cat: String) throws {
        #expect(try command(for: text, category: .feeding, catName: cat) == .complete)
    }

    @Test(arguments: [(text: "Mi beslendi mi", cat: "Mi"), (text: "Kim'i kim besledi", cat: "Kim")])
    func aQuestionAboutSuchACatStaysAQuestion(text: String, cat: String) throws {
        #expect(try command(for: text, category: .feeding, catName: cat) != .complete)
    }

    private func command(for text: String, category: CareTaskCategory, catName: String = "Luna") throws -> Expected? {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let cat = Cat(name: catName)
        let title = switch category {
        case .medication: "İlaç"
        case .grooming: "Tarama"
        default: "Mama"
        }
        let task = CareTask(title: title, category: category)
        task.assignedCats = [cat]
        context.insert(cat)
        context.insert(task)
        try context.save()

        guard case .confirmation(let confirmation) = TaskAssistantInterpreter().interpret(text: text, tasks: [task]) else {
            return nil
        }
        return switch confirmation.action {
        case .complete: .complete
        case .postpone: .postpone
        case .open: .open
        }
    }
}
