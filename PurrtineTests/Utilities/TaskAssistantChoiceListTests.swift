import Foundation
import SwiftData
import Testing
@testable import Purrtine

/// A message about care that is not surely one report gets the tasks to tap, never a dead end.
@MainActor
struct TaskAssistantChoiceListTests {
    @Test(arguments: [
        "I fed Luna, she's asleep now", "fed Luna. she seemed hungry", "mama verdim, keyfi yerinde",
        "ilacını verdim, sorun çıkmadı", "Luna'yı besledim. Milo uyuyor.", "I fed Luna, yesterday"
    ])
    func anUnsureMessageListsTasks(text: String) throws {
        let fixture = try Fixture()
        #expect(fixture.list(text)?.confirmsOnTap == true)
    }

    @Test
    func theLittleOneIsOneUnnamedCatSoNoCard() throws {
        let fixture = try Fixture()
        #expect(fixture.card("fed the little one") == nil)
    }

    /// Review finding 54: a message that is no clear done report never taps through to "mark done".
    @Test(arguments: [
        "dün mama vermedim", "yarın mama vereceğim", "mamayı verecektim ama uyuyordu",
        "Luna'ya mama vermeyi unuttum", "annem mama vermiş mi bilmiyorum", "Luna is sick", "I fed Luna not Milo"
    ])
    func aMessageThatIsNoDoneReportAsksWhatToDo(text: String) throws {
        let fixture = try Fixture()
        #expect(fixture.card(text) == nil)
        guard let list = fixture.list(text) else { return }
        #expect(list.confirmsOnTap == false)
        let sut = try fixture.viewModel()
        sut.pendingTaskDisambiguation = list
        sut.chooseTaskChoice(try #require(list.choices.first))
        #expect(sut.pendingConfirmation == nil)
        #expect(sut.pendingIntentSelection != nil)
    }

    @Test(arguments: ["what is the weather like", "bana bir şiir yaz"])
    func aMessageWithoutCareStaysUnmatched(text: String) throws {
        let fixture = try Fixture()
        guard case .assistantMessage(let message) = fixture.interpret(text) else {
            Issue.record("expected no match for \(text)")
            return
        }
        #expect(message == String(localized: .taskAssistantNoMatch))
    }

    @Test
    func aListWritesNothingUntilATaskIsTappedAndConfirmed() async throws {
        let fixture = try Fixture()
        let sut = try fixture.viewModel()
        sut.draftText = "I fed Luna, she's asleep now"
        await sut.sendCurrentDraft(tasks: fixture.tasks)

        #expect(sut.pendingConfirmation == nil)
        _ = await sut.confirmPendingAction(in: fixture.container.mainContext)
        #expect(fixture.tasks.allSatisfy { $0.completions.isEmpty })

        let choice = try #require(sut.pendingTaskDisambiguation?.choices.first)
        #expect(choice.task === fixture.feeding)
        sut.chooseTaskChoice(choice)
        let card = try #require(sut.pendingConfirmation)
        #expect(card.message == String(localized: .taskAssistantConfirmCompletionToday("Daily Feeding", "Luna")))
        #expect(fixture.feeding.completions.isEmpty)

        _ = await sut.confirmPendingAction(in: fixture.container.mainContext)
        // Split up: the CI compiler cannot type-check one expression over both.
        let requestedCats: [UUID]? = sut.taskCompletionRequest?.initialSelectedCats.map(\.id)
        let recordedCats: [UUID]? = fixture.feeding.completions.first?.cats.map(\.id)
        let cats: [UUID] = try #require(requestedCats ?? recordedCats)
        let day: Date? = sut.taskCompletionRequest != nil
            ? sut.taskCompletionRequest?.completedForDate
            : fixture.feeding.completions.first?.completedForDate
        #expect(cats == [fixture.luna.id])
        #expect(Calendar.current.isDateInToday(day ?? Date()))
    }

    @Test
    func aCardFromAListNamesEveryCatItWillRecord() throws {
        let fixture = try Fixture()
        let sut = try fixture.viewModel()
        sut.pendingTaskDisambiguation = try #require(fixture.list("mama verdim, keyfi yerinde"))
        sut.chooseTaskChoice(try #require(sut.pendingTaskDisambiguation?.choices.first))
        let card = try #require(sut.pendingConfirmation)
        #expect(card.message.contains("Luna") && card.message.contains("Milo"))
    }

    @Test(arguments: [
        "Hi, I topped up Luna's water 24 hours ago.", "Selam, Luna'ya 24 saat önce su koydum."
    ])
    func hoursThatReachYesterdayListTasksForYesterday(text: String) throws {
        let fixture = try Fixture()
        let day = try #require(fixture.list(text)?.completedForDate)
        #expect(Calendar.current.isDate(day, inSameDayAs: fixture.now.addingTimeInterval(-86_400)))
    }

    @Test(arguments: [
        "I fed Luna a few hours ago", "Luna'yı birkaç saat önce besledim", "I fed Luna 11 hours ago",
        "I fed Luna an hour and a half ago", "Luna'yı 700 dakika önce besledim"
    ])
    func anEarlierOrUnclearTimeAsks(text: String) throws {
        let fixture = try Fixture()
        #expect(fixture.list(text) != nil)
    }

    @Test(arguments: [
        "I fed Luna an hour ago", "I fed Luna 20 minutes ago", "Luna'yı 2 saat önce besledim",
        "Luna'yı yarım saat önce besledim", "I fed Luna half an hour ago"
    ])
    func aTimeEarlierTodayStillGetsACard(text: String) throws {
        let fixture = try Fixture()
        #expect(fixture.card(text) != nil)
    }

    @Test(arguments: [
        "I fed Milo because he was hungry. That was yesterday.", "Milo'yu besledim çünkü açtı. Dün geceydi.",
        "I fed Luna note: this was yesterday", "mama verdim not: dün akşam", "I fed Luna because it was yesterday",
        "I fed Luna because she cried. I didn't.", "Luna'yı besledim cunku dün aç kaldı",
        "I fed Luna note: at 9", "I fed Luna because Milo didn't"
    ])
    func aDayTimeOrDenialInOrAfterANoteAsks(text: String) throws {
        let fixture = try Fixture()
        #expect(fixture.card(text) == nil)
        #expect(fixture.list(text) != nil)
    }

    @Test(arguments: [
        "I fed Luna because she was crying", "Luna'yı besledim çünkü ağlıyordu", "Luna'yı besledim cunku agliyordu",
        "I fed Luna. Thanks", "I fed Luna note: she vomited"
    ])
    func aPlainReasonKeepsTheCard(text: String) throws {
        let fixture = try Fixture()
        #expect(fixture.card(text) != nil)
    }

    @Test(arguments: [
        "I gave Luna Milo's food.", "Luna'ya Milo'nun mamasını verdim.", "Luna'ya, Milo'nun mamasını verdim",
        "I fed Luna with Milo's food"
    ])
    func anotherCatsNameThatIsNotJoinedAsks(text: String) throws {
        let fixture = try Fixture()
        #expect(fixture.card(text) == nil)
        #expect(fixture.list(text) != nil)
    }

    @Test(arguments: [
        "I fed Luna and Milo", "Luna ve Milo'yu besledim", "Luna ile Milo'yu besledim", "I fed Luna, Milo",
        "I fed Luna & Milo", "I fed Luna, and Milo"
    ])
    func joinedNamesAreTwoRecipients(text: String) throws {
        let fixture = try Fixture()
        guard case .complete(_, _, _, _, let cats) = fixture.card(text) else {
            Issue.record("expected a card for \(text)")
            return
        }
        #expect(Set(cats.map(\.id)) == [fixture.luna.id, fixture.milo.id])
    }

    @Test(arguments: [
        "Hey, has Luna been fed", "Hey has Luna been fed", "Hi, did you see that Luna was fed", "Thanks, was Luna fed"
    ])
    func aQuestionAfterAGreetingIsNotAReport(text: String) throws {
        let fixture = try Fixture()
        #expect(fixture.card(text) == nil)
    }

    @Test(arguments: [
        "yep, fed Luna", "yes, I fed Luna", "evet, mama verdim", "Morning! I fed Luna", "good morning, I fed Luna",
        "Günaydın, mama verdim", "iyi geceler, mama verdim", "mama verdim, sorun yok", "I fed Luna, no problem",
        "fed Luna. No problems"
    ])
    func aSmallOpenerKeepsTheCard(text: String) throws {
        let fixture = try Fixture()
        #expect(fixture.card(text) != nil)
    }

    @Test(arguments: [true, false])
    func theAIIsStillAskedBehindAListAndAMessageNeverReplacesIt(aiAnswers: Bool) async throws {
        let fixture = try Fixture()
        let cloud = FakeTaskAssistantCloudInterpreter()
        cloud.result = .success(.assistantMessage(aiAnswers ? "AI text" : String(localized: .taskAssistantNoMatch)))
        let defaults = try #require(UserDefaults(suiteName: "ChoiceList.\(UUID().uuidString)"))
        defaults.set(true, forKey: SettingsPreferences.taskAssistantCloudConsentGrantedKey)
        let sut = TaskAssistantViewModel(cloudInterpreter: cloud, userDefaults: defaults)
        sut.draftText = "I fed Luna, she's asleep now"
        await sut.sendCurrentDraft(tasks: fixture.tasks)

        #expect(sut.pendingTaskDisambiguation != nil)
        #expect(sut.messages.count == 1)
    }

    @Test
    func theAIMayNotOfferADoneCardTheRulesWouldAsk() throws {
        let fixture = try Fixture()
        let interpreter = TaskAssistantInterpreter()
        #expect(interpreter.allowsDoneCard(
            for: fixture.feeding,
            typed: "I fed Luna 24 hours ago",
            tasks: fixture.tasks,
            referenceDate: fixture.now
        ) == false)
    }

    /// Two cats that share a feeding and a water task, both due today. "Now" is 10:00.
    @MainActor
    private struct Fixture {
        let container: ModelContainer
        let luna: Cat
        let milo: Cat
        let feeding: CareTask
        let tasks: [CareTask]
        let now: Date

        init() throws {
            container = try TestModelContainerFactory.makeInMemoryContainer()
            let context = container.mainContext
            let today = Calendar.current.startOfDay(for: Date())
            now = today.addingTimeInterval(10 * 3600)
            let cats = [Cat(name: "Luna"), Cat(name: "Milo")]
            cats.forEach(context.insert)
            luna = cats[0]
            milo = cats[1]
            let caregiver = Caregiver(name: "Primary Caregiver", role: .primary)
            context.insert(caregiver)
            let titles: [(String, CareTaskCategory)] = [("Daily Feeding", .feeding), ("Refresh Water", .water)]
            tasks = titles.map { title, category in
                let task = CareTask(title: title, category: category)
                context.insert(task)
                task.assignedCats = cats
                task.assignedCaregiver = caregiver
                let schedule = CareTaskSchedule(scheduledDate: today, frequency: .daily)
                context.insert(schedule)
                schedule.task = task
                task.schedules = [schedule]
                return task
            }
            feeding = tasks[0]
            try context.save()
        }

        func interpret(_ text: String) -> TaskAssistantInterpreter.Interpretation {
            TaskAssistantInterpreter().interpret(text: text, tasks: tasks, referenceDate: now)
        }

        func list(_ text: String) -> TaskAssistantTaskDisambiguation? {
            if case .taskDisambiguation(let list) = interpret(text) { list } else { nil }
        }

        func card(_ text: String) -> TaskAssistantAction? {
            if case .confirmation(let confirmation) = interpret(text) { confirmation.action } else { nil }
        }

        func viewModel() throws -> TaskAssistantViewModel {
            let defaults = try #require(UserDefaults(suiteName: "ChoiceList.\(UUID().uuidString)"))
            return TaskAssistantViewModel(
                taskWriter: CareTaskWriter(scheduler: NotificationSchedulerSpy()),
                userDefaults: defaults
            )
        }
    }
}
