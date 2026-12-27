import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import Purrtine

/// From the typed message to the saved record: the day, the cats and the question (Codex 56).
@MainActor
struct TaskAssistantSavedRecordTests {
    @Test(arguments: [
        "Hi, I topped up Luna's water on 12/24/2026.", "I topped up Luna's water on 24.12", "I fed Luna on the 24th",
        "I fed Luna on December twenty fourth", "I fed Luna on Monday", "Luna'yı 24 Aralık'ta besledim",
        "I fed Luna 2 times"
    ])
    func aDayThatWasNotReadNeverBecomesTheOpenDay(text: String) async throws {
        let chat = try Chat()
        await chat.send(text)

        #expect(chat.sut.pendingConfirmation == nil)
        chat.tapFirstTask()
        #expect(chat.sut.pendingConfirmation == nil)
        #expect(chat.sut.pendingIntentSelection?.availableIntents.contains(.complete) != true)
        #expect(await chat.confirm() == nil)
    }

    @Test(arguments: [
        "Hi, I topped up Luna's water just now.", "I topped up Luna's water at 0:00",
        "Luna'ya az önce su koydum"
    ])
    func aTimeOfTodaySavesTodayWhileYesterdayIsOpen(text: String) async throws {
        let chat = try Chat(openDaysAgo: 1)
        await chat.send(text)
        chat.tapFirstTask()

        let saved = try #require(await chat.confirm())
        #expect(Calendar.current.isDateInToday(saved.day))
    }

    /// Read at noon: right after midnight "1 minute ago" is yesterday.
    @Test(arguments: ["Hi, I topped up Luna's water 1 minute ago.", "Luna'ya 1 dakika önce su koydum"])
    func aMinuteAgoIsReadAsTodayWhileYesterdayIsOpen(text: String) throws {
        let chat = try Chat(openDaysAgo: 1)
        let noon = try #require(Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()))

        let result = TaskAssistantInterpreter().interpret(text: text, tasks: chat.tasks, referenceDate: noon)

        guard case .confirmation(let card) = result, case .complete(_, let day, _, _, _) = card.action else {
            Issue.record("No done card")
            return
        }
        #expect(try Calendar.current.isDate(#require(day), inSameDayAs: noon))
    }

    @Test(arguments: ["I fed Luna 2 cups", "Luna'ya 2 ölçek mama verdim", "I fed Luna yesterday at 0:01"])
    func anUnderstoodNumberKeepsTheCard(text: String) async throws {
        let chat = try Chat(openDaysAgo: 1)
        await chat.send(text)
        #expect(chat.sut.pendingConfirmation != nil)
    }

    @Test(arguments: ["I gave Luna Milo's food", "fed the little one", "I gave her the food", "I fed one of the cats"])
    func anUnclearCatIsAskedAndOnlyThatCatIsSaved(text: String) async throws {
        let chat = try Chat()
        await chat.send(text)
        chat.tapFirstTask()

        #expect(chat.sut.pendingConfirmation == nil)
        let suggestions = try #require(chat.sut.pendingClarification?.suggestions)
        #expect(suggestions.map(\.subtitle).sorted() == ["Luna", "Milo"])
        chat.sut.chooseSuggestion(try #require(suggestions.first { $0.subtitle == "Luna" }))

        #expect(try #require(await chat.confirm()).cats == [chat.luna.id])
    }

    @Test
    func aCatReplacedBeforeConfirmStopsTheWriteAndAsksAgain() async throws {
        let chat = try Chat()
        await chat.send("I fed Luna and Milo")
        #expect(chat.sut.pendingConfirmation != nil)
        let pip = Cat(name: "Pip")
        chat.context.insert(pip)
        chat.feeding.assignedCats = [chat.luna, pip]
        try chat.context.save()

        #expect(await chat.confirm() == nil)
        #expect(chat.sut.messages.contains { $0.text == String(localized: .taskAssistantCardChanged) })
        #expect(chat.sut.pendingConfirmation?.message.contains("Pip") == false)
        #expect(try #require(await chat.confirm()).cats == [chat.luna.id])
    }

    @Test(arguments: [
        "This morning has Luna had her pill", "Today did you give Luna her pill",
        "just now has the cat had her pill", "Hey this morning has Luna had her pill"
    ])
    func aSpokenQuestionAfterATimeSavesNothing(text: String) async throws {
        let chat = try Chat(title: "Pill", category: .medication)
        await chat.send(text)

        #expect(chat.sut.pendingConfirmation == nil)
        chat.tapFirstTask()
        #expect(chat.sut.pendingConfirmation == nil)
        #expect(await chat.confirm() == nil)
    }

    @Test
    func aTaskDoneElsewhereIsNotCardedAtTheListTap() async throws {
        let chat = try Chat()
        await chat.send("I fed Luna, she's asleep now")
        #expect(chat.sut.pendingTaskDisambiguation != nil)
        try TaskActionService.recordCompletion(
            of: chat.feeding,
            with: CareTaskCompletionInput(cats: [chat.luna]),
            in: chat.context
        )

        chat.tapFirstTask()
        #expect(chat.sut.pendingConfirmation == nil)
    }

    @Test(arguments: [0, 1])
    func eitherSuggestionOfWhichTaskSavesToday(picked: Int) async throws {
        let chat = try Chat(openDaysAgo: 1, tasks: [("Water bowl", .water), ("Water fountain", .water)])
        await chat.send("I topped up Luna's water just now")
        let suggestions = try #require(chat.sut.pendingClarification?.suggestions)
        try #require(suggestions.count == 2)
        chat.sut.chooseSuggestion(suggestions[picked])

        let saved = try #require(await chat.confirm())
        #expect(Calendar.current.isDateInToday(saved.day))
        #expect(saved.cats == [chat.luna.id])
    }

    @Test
    func aCardWhoseOnlyCatLeftTheTaskIsCancelled() async throws {
        let chat = try Chat()
        await chat.send("I fed Milo")
        #expect(chat.sut.pendingConfirmation != nil)
        let pip = Cat(name: "Pip")
        chat.context.insert(pip)
        chat.feeding.assignedCats = [chat.luna, pip]
        try chat.context.save()

        #expect(await chat.confirm() == nil)
        #expect(chat.sut.pendingConfirmation == nil)
        #expect(chat.sut.messages.last?.text == String(localized: .taskAssistantCardChanged))
        #expect(await chat.confirm() == nil)
    }

    @Test(arguments: ["I fed Luna but forgot the medicine", "Luna'yı besledim ama ilacı unuttum"])
    func aForgottenCareIsNotCardedAtTheListTap(text: String) async throws {
        let chat = try Chat(tasks: [("Daily Feeding", .feeding), ("Give Medicine", .medication)])
        await chat.send(text)
        let list = try #require(chat.sut.pendingTaskDisambiguation)
        chat.sut.chooseTaskChoice(try #require(list.choices.first { $0.task.category == .medication }))

        #expect(chat.sut.pendingConfirmation == nil)
        #expect(await chat.confirm() == nil)
    }

    @Test
    func aWhichCatButtonForACatThatLeftTheTaskWritesNothing() async throws {
        let chat = try Chat()
        await chat.send("I gave her the food")
        chat.tapFirstTask()
        let suggestions = try #require(chat.sut.pendingClarification?.suggestions)
        chat.feeding.assignedCats = [chat.milo]
        try chat.context.save()
        chat.sut.chooseSuggestion(try #require(suggestions.first { $0.subtitle == "Luna" }))

        #expect(await chat.confirm() == nil)
        #expect(chat.sut.pendingConfirmation == nil)
        #expect(chat.sut.messages.last?.text == String(localized: .taskAssistantCardChanged))
    }

    @Test
    func theTwoWhichCatButtonsReadDifferently() async throws {
        let chat = try Chat()
        await chat.send("I gave her the food")
        chat.tapFirstTask()
        let suggestions = try #require(chat.sut.pendingClarification?.suggestions)

        let drawn = try suggestions.map { suggestion in
            let label = TaskAssistantSuggestionLabel(suggestion: suggestion).frame(width: 320)
            return try #require(ImageRenderer(content: label).uiImage?.pngData())
        }
        #expect(Set(drawn).count == 2)
    }

    /// Luna and Milo share one task that is open since `openDaysAgo`.
    @MainActor
    private struct Chat {
        let container: ModelContainer
        let context: ModelContext
        let luna: Cat
        let milo: Cat
        let feeding: CareTask
        let sut: TaskAssistantViewModel

        init(
            title: String = "Food and water",
            category: CareTaskCategory? = nil,
            openDaysAgo: Int = 0,
            tasks named: [(String, CareTaskCategory)]? = nil
        ) throws {
            container = try TestModelContainerFactory.makeInMemoryContainer()
            context = container.mainContext
            let cats = [Cat(name: "Luna"), Cat(name: "Milo")]
            cats.forEach(context.insert)
            luna = cats[0]
            milo = cats[1]
            let caregiver = Caregiver(name: "Primary Caregiver", role: .primary)
            context.insert(caregiver)
            let today = Calendar.current.startOfDay(for: Date())
            let day = try #require(Calendar.current.date(byAdding: .day, value: -openDaysAgo, to: today))
            let titles: [(String, CareTaskCategory)] = named ?? category.map { [(title, $0)] }
                ?? [("Daily Feeding", .feeding), ("Refresh Water", .water)]
            let context = context
            let tasks = titles.map { title, category in
                let task = CareTask(title: title, category: category)
                context.insert(task)
                task.assignedCats = cats
                task.assignedCaregiver = caregiver
                task.createdAt = day.addingTimeInterval(-86_400)
                let schedule = CareTaskSchedule(scheduledDate: day, frequency: .daily)
                context.insert(schedule)
                schedule.task = task
                task.schedules = [schedule]
                return task
            }
            feeding = tasks[0]
            try context.save()
            self.tasks = tasks
            let defaults = try #require(UserDefaults(suiteName: "SavedRecord.\(UUID().uuidString)"))
            sut = TaskAssistantViewModel(
                taskWriter: CareTaskWriter(scheduler: NotificationSchedulerSpy()),
                userDefaults: defaults
            )
        }

        let tasks: [CareTask]

        func send(_ text: String) async {
            sut.draftText = text
            await sut.sendCurrentDraft(tasks: tasks)
        }

        func tapFirstTask() {
            if let choice = sut.pendingTaskDisambiguation?.choices.first {
                sut.chooseTaskChoice(choice)
            }
        }

        /// Confirms whatever card is up. Returns what was saved, or would be by the detail sheet.
        func confirm() async -> (cats: Set<UUID>, day: Date)? {
            _ = await sut.confirmPendingAction(in: context)
            if let request = sut.taskCompletionRequest {
                return (Set(request.initialSelectedCats.map(\.id)), request.completedForDate ?? Date())
            }
            let completions = tasks.flatMap(\.completions)
            guard let completion = completions.first else { return nil }
            return (Set(completions.flatMap(\.cats).map(\.id)), completion.completedForDate)
        }
    }
}
