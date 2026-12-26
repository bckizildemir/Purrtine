import Foundation
import SwiftData
import Testing
@testable import Purrtine

/// What Whiskers offers for an everyday sentence: "done" only for care that already happened.
/// A request, need, wish or alarm is a reminder or an open question; a question stays a question.
@MainActor
struct TaskAssistantSentenceIntentTests {
    nonisolated enum Offer: Sendable {
        case done
        case remind
        case open
        /// No card that records or snoozes by itself: the app asks, or says it found nothing.
        case ask
    }

    nonisolated struct Sentence: Sendable, CustomTestStringConvertible {
        let text: String
        let offer: Offer
        let category: CareTaskCategory
        var cat = "Luna"

        var testDescription: String { "\(text) -> \(offer)" }
    }

    nonisolated static func feed(_ text: String, _ offer: Offer, cat: String = "Luna") -> Sentence {
        Sentence(text: text, offer: offer, category: .feeding, cat: cat)
    }

    nonisolated static func med(_ text: String, _ offer: Offer) -> Sentence {
        Sentence(text: text, offer: offer, category: .medication)
    }

    nonisolated static func litter(_ text: String, _ offer: Offer) -> Sentence {
        Sentence(text: text, offer: offer, category: .litter)
    }

    nonisolated static let reports: [Sentence] = [
        feed("I fed Luna", .done), feed("fed Luna", .done), feed("Luna was fed", .done),
        feed("Luna has been fed", .done), feed("Luna's been fed", .done), feed("just fed Luna", .done),
        feed("I have fed Luna", .done), feed("I've already fed Luna", .done), feed("Luna feeding done", .done),
        feed("I gave Luna her food", .done), feed("Luna got fed this morning", .done),
        med("I gave Luna her medicine", .done), med("Luna was given her medicine", .done),
        med("medicine given to Luna", .done), litter("cleaned Luna's litter box", .done),
        litter("I scooped the litter for Luna", .done), litter("Luna's litter was changed", .done),
        feed("Luna'yı besledim", .done), feed("Luna beslendi", .done), feed("Luna'yi besledim", .done),
        feed("lunayi besledim", .done), feed("Luna beslenmis", .done), feed("Luna'yı beslemişim", .done),
        feed("Luna'ya mama verdik", .done), feed("Luna'ya mama verildi", .done), feed("Luna doyuruldu", .done),
        med("Luna'ya ilaç verdim", .done), med("Luna'ya ilac verdim", .done), med("Luna ilacı verildi", .done),
        litter("Luna'nın kumunu temizledim", .done), litter("Luna kumu temizlendi", .done),
        litter("luna kumunu degistirdim", .done),
        feed("complete Luna feeding", .done), feed("Luna mama tamamla", .done), feed("Luna mama yapıldı", .done),
        med("hatırlatma geldi, Luna'ya ilacı verdim", .done), med("ertelemeden Luna'ya ilacı verdim", .done),
        feed("thanks for the reminder, I fed Luna", .done), feed("Luna aç, mama verdim", .ask),
        feed("I fed Luna, she would not stop asking", .ask),
        med("Luna açtı, ilacını verdim", .ask),
        feed("Kim'i besledim", .done, cat: "Kim"), feed("Mi beslendi", .done, cat: "Mi"),
        feed("Mu'yu besledim", .done, cat: "Mu"), feed("Luna mama yedi", .done), feed("Kim mama yedi, besledim", .ask, cat: "Kim")
    ]

    /// A "not" in a note says nothing about the care (finding 32). A second sentence asks (codex-51).
    nonisolated static let reportsWithNotes: [Sentence] = [
        feed("I fed Luna. She was not happy", .ask), feed("I didnt forget, I fed Luna", .ask),
        feed("I didn't forget, I fed Luna", .ask), med("Luna'ya ilacı verdim not al", .done),
        med("Luna'ya ilacı verdim not: iştahsızdı", .done),
        med("gave Luna her medicine note: she was not hungry", .done),
        feed("fed Luna because she would not stop meowing", .done),
        feed("Luna'yı besledim çünkü yemek lazım", .done), feed("I fed Luna! No problems", .ask),
        // The part that reports still decides.
        feed("I did not feed Luna. She was fed yesterday?", .ask), med("Luna'ya ilaç ver, not al", .ask),
        med("not al: Luna'ya ilaç vermem lazım", .ask), feed("Luna is not fed. I checked", .ask),
        med("I need to give Luna her medicine. Don't forget", .ask),
        med("not al: Luna'ya ilacı verdim", .done), feed("I haven't, actually, fed Luna", .ask)
    ]

    nonisolated static let requests: [Sentence] = [
        med("don't let me forget to give Luna her medicine", .ask), med("I need to give Luna her medicine", .ask),
        med("I have to give Luna her medicine", .ask), med("set an alarm to give Luna her medicine", .ask),
        med("Luna needs her medicine", .ask), med("Luna should be given her medicine", .ask),
        feed("make sure Luna is fed", .ask), feed("can you get Luna fed", .ask),
        feed("I want Luna fed by nine", .ask), feed("I will have fed Luna by nine", .ask),
        feed("feed Luna", .ask), feed("Feed Luna at nine", .ask), feed("I haven't fed Luna", .ask),
        feed("Luna has not been fed", .ask), feed("Luna isn't fed yet", .ask), feed("I forgot to feed Luna", .ask),
        med("Luna ilaç vermeyi unutturma", .ask), med("Luna ilaç için alarm kur", .ask),
        med("Luna ilaç zamanı haber ver", .ask), med("Luna'ya ilaç vermem lazım", .ask),
        med("Luna'ya ilac vermem lazim", .ask), med("Luna'ya ilaç vermeliyim", .ask),
        med("Luna'ya ilaç vereceğim", .ask), med("Luna'ya ilaç ver", .ask),
        med("Luna'ya ilaç vermedim", .ask), med("Luna'ya ilaç verilmedi", .ask),
        med("Luna'ya ilaç vermiş olmam gerekiyor", .ask), feed("Luna beslenecek", .ask),
        feed("Luna'yı besle", .ask), feed("Luna beslensin", .ask), feed("Luna'yı beslemeyi unuttum", .ask),
        feed("Luna beslendi değil", .ask),
        // Numbers and English participles that only look like a report.
        med("Luna'ya saat altı ilaç ver", .ask), med("Luna'ya saat yedi ilaç ver", .ask),
        med("Luna'ya akşam yedi ilacı ver", .ask), feed("get Luna fed", .ask),
        feed("let me know when Luna has been fed", .ask), feed("tell me once Luna is fed", .ask),
        med("an alarm for Luna's medicine to be given", .ask), feed("I'll have Luna fed by nine", .ask),
        feed("remind me to feed Luna", .remind), feed("snooze Luna feeding", .remind),
        med("set a reminder to give Luna her medicine", .remind), med("Luna ilaç için hatırlatıcı ekle", .remind),
        feed("Luna mamayı hatırlat", .remind), feed("Luna mama ertele", .remind),
        feed("I fed Luna, remind me later", .remind),
        // Waits for Berk (question 12): "sonra" still means "later" here.
        med("yemekten sonra Luna'ya ilaç verdim", .remind),
        feed("open Luna feeding", .open), feed("Luna mama göster", .open), feed("Luna mama aç", .open)
    ]

    nonisolated static let questions: [Sentence] = [
        feed("did I feed Luna", .ask), feed("was Luna fed?", .ask), feed("has Luna been fed", .ask),
        feed("who fed Luna", .ask), feed("Luna fed?", .ask), feed("Luna beslendi mi", .ask),
        feed("Luna'yi besledim mi", .ask), feed("Luna'yı kim besledi", .ask), feed("Luna kacta beslendi", .ask),
        feed("Luna ne zaman beslendi", .ask), med("Luna ilacını aldı mı", .ask),
        feed("Kim besledi Luna'yı", .ask, cat: "Kim"), feed("Mi beslendi mi", .ask, cat: "Mi")
    ]

    @Test(arguments: reports)
    func aReportOfCare(sentence: Sentence) throws {
        #expect(try offer(for: sentence) == sentence.offer)
    }

    @Test(arguments: reportsWithNotes)
    func aNoteOrSecondSentenceDoesNotRefuseAReport(sentence: Sentence) throws {
        #expect(try offer(for: sentence) == sentence.offer)
    }

    @Test(arguments: requests)
    func aRequestNeedOrWish(sentence: Sentence) throws {
        #expect(try offer(for: sentence) == sentence.offer)
    }

    @Test(arguments: questions)
    func aQuestion(sentence: Sentence) throws {
        #expect(try offer(for: sentence) == sentence.offer)
    }

    private func offer(for sentence: Sentence) throws -> Offer {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let cat = Cat(name: sentence.cat)
        let title = switch sentence.category {
        case .medication: "İlaç"
        case .litter: "Kum"
        default: "Mama"
        }
        let task = CareTask(title: title, category: sentence.category)
        task.assignedCats = [cat]
        context.insert(cat)
        context.insert(task)
        // A second cat without a task, so a sentence can name two cats.
        let other = Cat(name: "Luna")
        var tasks = [task]
        if sentence.cat != "Luna" {
            context.insert(other)
            let otherTask = CareTask(title: "Tarama", category: .grooming)
            otherTask.assignedCats = [other]
            context.insert(otherTask)
            tasks.append(otherTask)
        }
        try context.save()

        let action: TaskAssistantAction
        switch TaskAssistantInterpreter().interpret(text: sentence.text, tasks: tasks) {
        case .confirmation(let confirmation):
            action = confirmation.action
        case .clarification(let clarification):
            guard let first = clarification.suggestions.first else { return .ask }
            action = first.action
        case .taskDisambiguation, .intentSelection, .assistantMessage:
            return .ask
        }
        return switch action {
        case .complete: .done
        case .postpone: .remind
        case .open: .open
        }
    }
}
