import Foundation
import SwiftData
import Testing
@testable import Purrtine

@Suite
@MainActor
struct TaskAssistantInterpreterTests {
    @Test
    func exactEnglishTaskTitleCreatesCompletionConfirmation() throws {
        let fixture = try makeFixture()
        let result = fixture.interpreter.interpret(text: "complete Feed Luna", tasks: fixture.tasks)

        assertConfirmation(result, expectedTitle: "Feed Luna") { action in
            guard case .complete(let task, _, _, _, _) = action else {
                Issue.record("Expected a completion action.")
                return
            }

            #expect(task.title == "Feed Luna")
        }
    }

    @Test
    func englishParaphraseMatchesFeedingTask() throws {
        let fixture = try makeFixture()
        let result = fixture.interpreter.interpret(text: "I fed Luna", tasks: fixture.tasks)

        assertConfirmation(result, expectedTitle: "Feed Luna") { action in
            guard case .complete(let task, _, _, _, _) = action else {
                Issue.record("Expected a completion action.")
                return
            }

            #expect(task.title == "Feed Luna")
        }
    }

    @Test
    func turkishLitterParaphraseMatchesTask() throws {
        let fixture = try makeFixture()
        let result = fixture.interpreter.interpret(text: "kedilerin kumunu değiştirdim", tasks: fixture.tasks)

        assertConfirmation(result, expectedTitle: "kum değiş") { action in
            guard case .complete(let task, _, _, _, _) = action else {
                Issue.record("Expected a completion action.")
                return
            }

            #expect(task.title == "kum değiş")
        }
    }

    @Test
    func turkishWaterBowlParaphraseMatchesTask() throws {
        let fixture = try makeFixture()
        let result = fixture.interpreter.interpret(text: "kedilerin su kabını yıkadım", tasks: fixture.tasks)

        assertConfirmation(result, expectedTitle: "su kabı yıka") { action in
            guard case .complete(let task, _, _, _, _) = action else {
                Issue.record("Expected a completion action.")
                return
            }

            #expect(task.title == "su kabı yıka")
        }
    }

    @Test
    func abbreviatedTurkishPostponePhraseCreatesReminderAction() throws {
        let fixture = try makeFixture()
        let result = fixture.interpreter.interpret(text: "kum için 30 dk sonra hatırlat", tasks: fixture.tasks)

        guard case .confirmation(let confirmation) = result else {
            Issue.record("Expected a confirmation response.")
            return
        }

        guard case .postpone(let task, let minutes) = confirmation.action else {
            Issue.record("Expected a postpone action.")
            return
        }

        #expect(task.title == "kum değiş")
        #expect(minutes == 30)
    }

    @Test
    func explicitOpenPhraseCreatesOpenAction() throws {
        let fixture = try makeFixture()
        let result = fixture.interpreter.interpret(text: "open Luna feeding details", tasks: fixture.tasks)

        guard case .confirmation(let confirmation) = result else {
            Issue.record("Expected a confirmation response.")
            return
        }

        guard case .open(let task) = confirmation.action else {
            Issue.record("Expected an open action.")
            return
        }

        #expect(task.title == "Feed Luna")
    }

    @Test
    func ambiguousCategoryPhraseRequestsClarification() throws {
        let fixture = try makeFixture()
        let result = fixture.interpreter.interpret(text: "open feeding", tasks: fixture.tasks)

        guard case .clarification(let clarification) = result else {
            Issue.record("Expected a clarification response.")
            return
        }

        #expect(clarification.suggestions.count == 2)
        #expect(clarification.suggestions.map(\.title).contains("Feed Luna"))
        #expect(clarification.suggestions.map(\.title).contains("Feed Mochi"))
    }

    @Test
    func pluralFeedingPhraseAsksClarificationBetweenFeedingTasks() throws {
        let fixture = try makeFixture()
        let result = fixture.interpreter.interpret(text: "I fed the cats", tasks: fixture.tasks)

        guard case .clarification(let clarification) = result else {
            Issue.record("Expected a clarification response.")
            return
        }

        #expect(clarification.suggestions.count == 2)
        #expect(clarification.suggestions.map(\.title).contains("Feed Luna"))
        #expect(clarification.suggestions.map(\.title).contains("Feed Mochi"))
    }

    @Test
    func pluralFeedingPhraseConfirmsSingleFeedingTask() throws {
        let fixture = try makeFixture()
        let tasks = fixture.tasks.filter { $0.title != "Feed Mochi" }
        let result = fixture.interpreter.interpret(text: "I fed the cats", tasks: tasks)

        assertConfirmation(result, expectedTitle: "Feed Luna") { action in
            guard case .complete(let task, _, _, _, _) = action else {
                Issue.record("Expected a completion action.")
                return
            }

            #expect(task.title == "Feed Luna")
        }
    }

    @Test
    func turkishFeedingParaphraseConfirmsFeedingTask() throws {
        let fixture = try makeFixture()
        let tasks = fixture.tasks.filter { $0.title != "Feed Mochi" }
        let result = fixture.interpreter.interpret(text: "kedileri besledim", tasks: tasks)

        assertConfirmation(result, expectedTitle: "Feed Luna") { action in
            guard case .complete(let task, _, _, _, _) = action else {
                Issue.record("Expected a completion action.")
                return
            }

            #expect(task.title == "Feed Luna")
        }
    }

    @Test
    func irregularVerbWithCatNameConfirmsFeedingTask() throws {
        let fixture = try makeFixture()
        let result = fixture.interpreter.interpret(text: "I gave food to Mochi", tasks: fixture.tasks)

        assertConfirmation(result, expectedTitle: "Feed Mochi") { action in
            guard case .complete(let task, _, _, _, _) = action else {
                Issue.record("Expected a completion action.")
                return
            }

            #expect(task.title == "Feed Mochi")
        }
    }

    @Test
    func genericVerbDoesNotConfirmGeneralTask() throws {
        let fixture = try makeFixture()
        let generalTask = CareTask(title: "weekly checkup notes", category: .general)
        fixture.container.mainContext.insert(generalTask)
        try fixture.container.mainContext.save()

        let result = fixture.interpreter.interpret(text: "I finished it", tasks: fixture.tasks + [generalTask])

        assertNoMatch(result)
    }

    @Test
    func weakSingleTokenMatchOnlyListsTasks() throws {
        let fixture = try makeFixture()
        guard case .taskDisambiguation = fixture.interpreter.interpret(text: "kum", tasks: fixture.tasks) else {
            Issue.record("Expected a task list.")
            return
        }
    }

    /// "Overdue" is judged at the reference date the answer works from, not at the wall clock. "Feed Luna"
    /// was due yesterday: as of yesterday noon it was not yet overdue, though the clock is past its due time.
    /// The assistant ranks with the same reference date, so a run that crosses midnight cannot mix two days.
    @Test
    func overdueIsJudgedAtTheReferenceDate() throws {
        let fixture = try makeFixture()
        let feedLuna = try #require(fixture.tasks.first { $0.title == "Feed Luna" })
        let dueDate = try #require(feedLuna.activeDueDate)
        let yesterdayNoon = try #require(
            Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: dueDate)
        )

        #expect(feedLuna.isOverdue)
        #expect(feedLuna.isOverdue(at: yesterdayNoon) == false)
        #expect(feedLuna.isOverdue(at: fixture.interpreter.referenceDate))
    }

    @Test
    func genericCompletionWithoutEvidenceReturnsNoMatch() throws {
        let fixture = try makeFixture()
        assertNoMatch(fixture.interpreter.interpret(text: "complete it", tasks: fixture.tasks))
    }

    @Test(arguments: ["Complete Brush coat", "Brush coat done", "Complete Coat grooming", "Coat grooming done"])
    func genericCompletionWordCompletesNamedGroomingTask(text: String) throws {
        let fixture = try makeFixture()
        let brush = try insertTask(title: "Brush coat", category: .grooming, into: fixture.container)
        let groom = try insertTask(title: "Coat grooming", category: .grooming, into: fixture.container)
        let grooming = text.contains("Brush") ? brush : groom

        let result = fixture.interpreter.interpret(text: text, tasks: fixture.tasks + [grooming])

        assertConfirmation(result, expectedTitle: grooming.title) { action in
            guard case .complete(let task, _, _, _, _) = action else {
                Issue.record("Expected a completion action.")
                return
            }

            #expect(task.title == grooming.title)
        }
    }

    @Test
    func turkishGenericCompletionWordCompletesNamedNonGeneralTask() throws {
        let fixture = try makeFixture()
        let grooming = try insertTask(title: "Fırçalama", category: .grooming, into: fixture.container)

        let result = fixture.interpreter.interpret(text: "Fırçalama tamamla", tasks: fixture.tasks + [grooming])

        assertConfirmation(result, expectedTitle: "Fırçalama") { action in
            guard case .complete(let task, _, _, _, _) = action else {
                Issue.record("Expected a completion action.")
                return
            }

            #expect(task.title == "Fırçalama")
        }
    }

    @Test
    func turkishVerbAliasStillCompletesGroomingTask() throws {
        let fixture = try makeFixture()
        let grooming = try insertTask(title: "Tarak", category: .grooming, into: fixture.container)

        let result = fixture.interpreter.interpret(text: "Tarak tamamla", tasks: fixture.tasks + [grooming])

        assertConfirmation(result, expectedTitle: "Tarak") { action in
            guard case .complete = action else {
                Issue.record("Expected a completion action.")
                return
            }
        }
    }

    @Test
    func genericCompletionWordAloneDoesNotCompleteAnyTask() throws {
        let fixture = try makeFixture()
        let grooming = try insertTask(title: "Brush coat", category: .grooming, into: fixture.container)
        let tasks = fixture.tasks + [grooming]

        assertNoMatch(fixture.interpreter.interpret(text: "done", tasks: tasks))
        assertNoMatch(fixture.interpreter.interpret(text: "tamamla", tasks: tasks))
    }

    @Test
    func genericCompletionWordWithManySimilarGeneralTasksAsksTaskDisambiguation() throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let tasks = try (1...18).map { number in
            try insertTask(
                title: "UI Test Long Task \(number < 10 ? "0\(number)" : "\(number)")",
                category: .general,
                into: container
            )
        }

        let result = TaskAssistantInterpreter().interpret(text: "complete long task", tasks: tasks)

        guard case .taskDisambiguation(let disambiguation) = result else {
            Issue.record("Expected a task-disambiguation response, got \(result).")
            return
        }

        #expect(disambiguation.choices.count > 1)
    }

    @Test
    func completeRequestSkipsTaskAlreadyDoneTodayAndConfirmsTheOpenOne() throws {
        let fixture = try makeWaterRefreshFixture(doneIndices: [0], completion: .onTime)
        let result = fixture.interpreter.interpret(
            text: "complete water refresh",
            tasks: fixture.tasks,
            referenceDate: fixture.referenceDate
        )

        guard case .confirmation(let confirmation) = result,
              case .complete(let task, _, _, _, _) = confirmation.action else {
            Issue.record("Expected a completion confirmation, got \(result).")
            return
        }

        #expect(task === fixture.tasks[1])
    }

    @Test
    func completeRequestWithEveryMatchDoneTodaySaysAlreadyDone() throws {
        let fixture = try makeWaterRefreshFixture(doneIndices: [0, 1], completion: .onTime)
        let result = fixture.interpreter.interpret(
            text: "complete water refresh",
            tasks: fixture.tasks,
            referenceDate: fixture.referenceDate
        )

        guard case .assistantMessage(let message) = result else {
            Issue.record("Expected an assistant message, got \(result).")
            return
        }

        #expect(message == String(localized: .taskAssistantAlreadyDoneToday))
    }

    @Test
    func completeRequestWithSeveralOpenMatchesListsOnlyTheOpenOnes() throws {
        let fixture = try makeWaterRefreshFixture(doneIndices: [0], taskCount: 3)
        let result = fixture.interpreter.interpret(
            text: "complete water refresh",
            tasks: fixture.tasks,
            referenceDate: fixture.referenceDate
        )

        guard case .taskDisambiguation(let disambiguation) = result else {
            Issue.record("Expected a task-disambiguation response, got \(result).")
            return
        }

        let offered = disambiguation.choices.map(\.task)
        #expect(offered.count == 2)
        #expect(offered.contains { $0 === fixture.tasks[0] } == false)
    }

    @Test
    func weakSingleOpenMatchFallsBackToACardWithThatTask() throws {
        let fixture = try makeWaterRefreshFixture(
            doneIndices: [0],
            completion: .onTime,
            titles: ["Water bowl", "Fresh water"]
        )
        let result = fixture.interpreter.interpret(
            text: "complete water",
            tasks: fixture.tasks,
            referenceDate: fixture.referenceDate
        )

        guard case .taskDisambiguation(let disambiguation) = result else {
            Issue.record("Expected a task-disambiguation response, got \(result).")
            return
        }

        #expect(disambiguation.choices.map(\.task) == [fixture.tasks[1]])
    }

    @Test
    func openMatchBeyondTheFirstThreeIsNotHiddenByDoneOnes() throws {
        let fixture = try makeWaterRefreshFixture(doneIndices: [0, 1, 2], completion: .onTime, taskCount: 4)
        let result = fixture.interpreter.interpret(
            text: "complete water refresh",
            tasks: fixture.tasks,
            referenceDate: fixture.referenceDate
        )

        guard case .confirmation(let confirmation) = result,
              case .complete(let task, _, _, _, _) = confirmation.action else {
            Issue.record("Expected a completion confirmation, got \(result).")
            return
        }

        #expect(task === fixture.tasks[3])
    }

    @Test(arguments: ["postpone water refresh", "open water refresh"])
    func nonCompleteRequestsStillOfferTasksDoneToday(text: String) throws {
        let fixture = try makeWaterRefreshFixture(doneIndices: [0])
        let result = fixture.interpreter.interpret(
            text: text,
            tasks: fixture.tasks,
            referenceDate: fixture.referenceDate
        )

        guard case .clarification(let clarification) = result else {
            Issue.record("Expected a clarification response, got \(result).")
            return
        }

        #expect(clarification.suggestions.count == 2)
    }

    /// "Done today" means a completion FOR today. A completion recorded yesterday, or one recorded
    /// today for yesterday's occurrence (caught up late, or filled in), leaves today's occurrence open.
    @Test(arguments: [WaterRefreshCompletion.yesterday, .overdueCaughtUp])
    func completionForAnEarlierDayDoesNotCountAsDoneToday(completion: WaterRefreshCompletion) throws {
        let fixture = try makeWaterRefreshFixture(doneIndices: [0], completion: completion)
        let result = fixture.interpreter.interpret(
            text: "complete water refresh",
            tasks: fixture.tasks,
            referenceDate: fixture.referenceDate
        )

        guard case .taskDisambiguation(let disambiguation) = result else {
            Issue.record("Expected a task-disambiguation response, got \(result).")
            return
        }

        #expect(disambiguation.choices.count == 2)
    }

    @Test
    func genericPostponeWithoutEvidenceReturnsNoMatch() throws {
        let fixture = try makeFixture()
        assertNoMatch(fixture.interpreter.interpret(text: "remind me later", tasks: fixture.tasks))
    }

    @Test
    func bareCatNameWithSingleStrongMatchGoesToIntentSelection() throws {
        let fixture = try makeFixture()
        let result = fixture.interpreter.interpret(text: "Luna", tasks: fixture.tasks)

        guard case .intentSelection(let selection) = result else {
            Issue.record("Expected an intent-selection response.")
            return
        }

        #expect(selection.task.title == "Feed Luna")
    }

    @Test
    func bareCatNamesWithMultipleMatchesRequestTaskDisambiguation() throws {
        let fixture = try makeFixture()
        let result = fixture.interpreter.interpret(text: "Luna and Mochi", tasks: fixture.tasks)

        guard case .taskDisambiguation(let disambiguation) = result else {
            Issue.record("Expected a task-disambiguation response.")
            return
        }

        #expect(disambiguation.message == String(localized: .taskAssistantTaskDisambiguation))
        #expect(disambiguation.choices.count >= 2)
        #expect(disambiguation.choices.map(\.task.title).contains("Feed Luna"))
        #expect(disambiguation.choices.map(\.task.title).contains("Feed Mochi"))
    }

    @Test
    func verblessUnrelatedTextReturnsNoMatch() throws {
        let fixture = try makeFixture()
        assertNoMatch(fixture.interpreter.interpret(text: "the weather", tasks: fixture.tasks))
    }

    @Test
    func verbBearingPhraseIsUnaffectedByTheNoCommandPath() throws {
        let fixture = try makeFixture()
        let result = fixture.interpreter.interpret(text: "I fed Luna", tasks: fixture.tasks)

        guard case .confirmation(let confirmation) = result else {
            Issue.record("Expected a confirmation response, not a task/intent-selection detour.")
            return
        }

        guard case .complete(let task, _, _, _, _) = confirmation.action else {
            Issue.record("Expected a completion action.")
            return
        }

        #expect(task.title == "Feed Luna")
    }

    // MARK: - A stated completion time (#163)

    /// "yesterday at 9" and "dün saat 9'da" name a time the care was done. They are a completion at
    /// 09:00 yesterday, never a postpone ("saat" is also the Turkish word for an hour-long postpone).
    @Test(arguments: [
        (text: "I fed Luna yesterday at 9", hour: 9, minute: 0),
        (text: "I fed Luna yesterday at 9:30", hour: 9, minute: 30),
        (text: "I fed Luna yesterday at 9:30 pm", hour: 21, minute: 30),
        (text: "I fed Luna yesterday at 9 pm", hour: 21, minute: 0),
        (text: "I fed Luna yesterday at 12 am", hour: 0, minute: 0),
        (text: "dün saat 9'da Luna'yı besledim", hour: 9, minute: 0),
        (text: "dün saat 21.30'da Luna'yı besledim", hour: 21, minute: 30),
        (text: "dün 21:30'da Luna'yı besledim", hour: 21, minute: 30)
    ])
    func aStatedTimeWithANamedDayIsACompletionTimeNotAPostpone(text: String, hour: Int, minute: Int) throws {
        let fixture = try makeFixture()
        let referenceDate = fixture.interpreter.referenceDate

        let result = fixture.interpreter.interpret(text: text, tasks: fixture.tasks)

        guard case .confirmation(let confirmation) = result,
              case .complete(let task, let completedForDate, let completedAtTime, _, _) = confirmation.action else {
            Issue.record("Expected a completion confirmation for \"\(text)\", got \(result).")
            return
        }
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: referenceDate)
        #expect(task.title == "Feed Luna")
        #expect(completedForDate == yesterday)
        #expect(completedAtTime == TimeOfDay(hour: hour, minute: minute))
    }

    @Test
    func aNamedDayWithNoTimeHasNoCompletionTime() throws {
        let fixture = try makeFixture()

        let result = fixture.interpreter.interpret(text: "I fed Luna yesterday", tasks: fixture.tasks)

        guard case .confirmation(let confirmation) = result,
              case .complete(_, let completedForDate, let completedAtTime, _, _) = confirmation.action else {
            Issue.record("Expected a completion confirmation.")
            return
        }
        #expect(completedForDate != nil)
        #expect(completedAtTime == nil)
    }

    /// A number with no time marker is not a time: a dose in the notes ("0.25 ml") is not 00:25. A
    /// dotted number counts only right after "at"/"saat"; a colon time counts anywhere.
    @Test(arguments: [
        "dün Luna'yı 0.25 ml besledim",
        "I fed Luna yesterday 0.25 ml",
        "dün 9'da Luna'yı besledim"
    ])
    func aNumberWithNoTimeMarkerIsNotACompletionTime(text: String) throws {
        let fixture = try makeFixture()

        let result = fixture.interpreter.interpret(text: text, tasks: fixture.tasks)

        guard case .confirmation(let confirmation) = result,
              case .complete(_, let completedForDate, let completedAtTime, _, _) = confirmation.action else {
            Issue.record("Expected a completion confirmation for \"\(text)\", got \(result).")
            return
        }
        #expect(completedForDate != nil)
        #expect(completedAtTime == nil)
    }

    /// The dose does not hide the real time next to it.
    @Test
    func aStatedTimeStillCountsNextToADoseInTheNotes() throws {
        let fixture = try makeFixture()

        let result = fixture.interpreter.interpret(
            text: "dün saat 9'da Luna'yı 0.25 ml besledim",
            tasks: fixture.tasks
        )

        guard case .confirmation(let confirmation) = result,
              case .complete(_, _, let completedAtTime, _, _) = confirmation.action else {
            Issue.record("Expected a completion confirmation, got \(result).")
            return
        }
        #expect(completedAtTime == TimeOfDay(hour: 9, minute: 0))
    }

    /// A time with no named day is not read as a completion time. It still means today, so the card of
    /// a task open since yesterday names today.
    @Test
    func aTimeWithNoNamedDayIsIgnored() throws {
        let fixture = try makeFixture()

        let noon = Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        let result = fixture.interpreter.interpret(text: "I fed Luna at 9", tasks: fixture.tasks, at: noon)

        guard case .confirmation(let confirmation) = result,
              case .complete(_, let completedForDate, let completedAtTime, _, _) = confirmation.action else {
            Issue.record("Expected a completion confirmation.")
            return
        }
        #expect(completedForDate.map(Calendar.current.isDateInToday) == true)
        #expect(completedAtTime == nil)
    }

    /// The interpreter with "now" pinned to the moment the fixture was built. Without it, a run that crossed
    /// midnight between building the fixture and asking saw the fixture's "today" tasks as overdue, and
    /// `weakSingleTokenMatchReturnsNoMatch` failed in CI at 00:00 UTC.
    @MainActor
    private struct PinnedInterpreter {
        let referenceDate: Date
        private let interpreter = TaskAssistantInterpreter()

        init(referenceDate: Date) {
            self.referenceDate = referenceDate
        }

        func interpret(text: String, tasks: [CareTask], at moment: Date? = nil) -> TaskAssistantInterpreter.Interpretation {
            interpreter.interpret(text: text, tasks: tasks, referenceDate: moment ?? referenceDate)
        }
    }

    private func makeFixture() throws -> (
        container: ModelContainer,
        tasks: [CareTask],
        interpreter: PinnedInterpreter
    ) {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let referenceDate = Date()
        let today = Calendar.current.startOfDay(for: referenceDate)

        let luna = Cat(name: "Luna")
        let mochi = Cat(name: "Mochi")

        let overdueFeeding = CareTask(title: "Feed Luna", category: .feeding)
        overdueFeeding.assignedCats = [luna]
        let overdueSchedule = CareTaskSchedule(
            scheduledDate: Calendar.current.date(byAdding: .day, value: -1, to: today) ?? today,
            frequency: .daily
        )
        overdueSchedule.task = overdueFeeding
        overdueFeeding.schedules = [overdueSchedule]

        let todayFeeding = CareTask(title: "Feed Mochi", category: .feeding)
        todayFeeding.assignedCats = [mochi]
        let todayFeedingSchedule = CareTaskSchedule(scheduledDate: today, frequency: .daily)
        todayFeedingSchedule.task = todayFeeding
        todayFeeding.schedules = [todayFeedingSchedule]

        let litterTask = CareTask(title: "kum değiş", category: .litter)
        litterTask.assignedCats = [luna, mochi]
        let litterSchedule = CareTaskSchedule(scheduledDate: today, frequency: .daily)
        litterSchedule.task = litterTask
        litterTask.schedules = [litterSchedule]

        let waterTask = CareTask(title: "su kabı yıka", category: .water)
        waterTask.assignedCats = [luna, mochi]
        let waterSchedule = CareTaskSchedule(scheduledDate: today, frequency: .daily)
        waterSchedule.task = waterTask
        waterTask.schedules = [waterSchedule]

        context.insert(luna)
        context.insert(mochi)
        context.insert(overdueFeeding)
        context.insert(overdueSchedule)
        context.insert(todayFeeding)
        context.insert(todayFeedingSchedule)
        context.insert(litterTask)
        context.insert(litterSchedule)
        context.insert(waterTask)
        context.insert(waterSchedule)
        try context.save()

        return (
            container: container,
            tasks: [overdueFeeding, todayFeeding, litterTask, waterTask],
            interpreter: PinnedInterpreter(referenceDate: referenceDate)
        )
    }

    /// How a done task in the water-refresh fixture was completed.
    enum WaterRefreshCompletion: Sendable {
        /// Due today, completed in the app today: the next occurrence is due tomorrow.
        case onTime
        /// Due yesterday, caught up in the app today: the next occurrence is due today.
        case overdueCaughtUp
        /// Completed yesterday: nothing done today, the next occurrence is due today.
        case yesterday
    }

    /// Daily general tasks with the same title, one per cat, all due today unless stated otherwise.
    /// Done tasks are completed through `TaskActionService.recordCompletion`, the app's real path,
    /// which retires the active schedule and adds the next one.
    private func makeWaterRefreshFixture(
        doneIndices: Set<Int>,
        completion: WaterRefreshCompletion = .onTime,
        taskCount: Int = 2,
        titles: [String] = []
    ) throws -> (
        container: ModelContainer,
        tasks: [CareTask],
        referenceDate: Date,
        interpreter: TaskAssistantInterpreter
    ) {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let calendar = Calendar.current
        let referenceDate = Date()
        let today = calendar.startOfDay(for: referenceDate)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        context.insert(Caregiver(name: "Tester", role: .primary))

        var tasks: [CareTask] = []
        for index in 0..<(titles.isEmpty ? taskCount : titles.count) {
            let isDone = doneIndices.contains(index)
            let cat = Cat(name: "Cat \(index)")
            let task = CareTask(title: titles.isEmpty ? "Water Refresh" : titles[index], category: .general)
            // Open tasks are the least recently touched, so a score tie ranks them after done ones.
            task.updatedAt = yesterday
            task.assignedCats = [cat]
            let dueDate = isDone && completion != .onTime ? yesterday : today
            let schedule = CareTaskSchedule(scheduledDate: dueDate, frequency: .daily)
            schedule.task = task
            task.schedules = [schedule]
            context.insert(cat)
            context.insert(task)
            context.insert(schedule)
            try context.save()

            if isDone {
                try TaskActionService.recordCompletion(of: task, with: CareTaskCompletionInput(), in: context)
                if completion == .yesterday {
                    task.lastCompletion?.completedAt = yesterday
                }
                try context.save()
            }
            tasks.append(task)
        }

        return (
            container: container,
            tasks: tasks,
            referenceDate: referenceDate,
            interpreter: TaskAssistantInterpreter()
        )
    }

    private func insertTask(
        title: String,
        category: CareTaskCategory,
        into container: ModelContainer
    ) throws -> CareTask {
        let task = CareTask(title: title, category: category)
        container.mainContext.insert(task)
        try container.mainContext.save()
        return task
    }

    private func assertConfirmation(
        _ result: TaskAssistantInterpreter.Interpretation,
        expectedTitle: String,
        validateAction: (TaskAssistantAction) -> Void
    ) {
        guard case .confirmation(let confirmation) = result else {
            Issue.record("Expected a confirmation response.")
            return
        }

        #expect(confirmation.message.contains(expectedTitle))
        validateAction(confirmation.action)
    }

    private func assertNoMatch(_ result: TaskAssistantInterpreter.Interpretation) {
        guard case .assistantMessage(let message) = result else {
            Issue.record("Expected a no-match assistant message.")
            return
        }

        #expect(message == String(localized: .taskAssistantNoMatch))
    }
}
