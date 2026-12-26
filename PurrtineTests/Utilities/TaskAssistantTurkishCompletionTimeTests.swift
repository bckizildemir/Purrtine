import Foundation
import SwiftData
import Testing
@testable import Purrtine

@MainActor
struct TaskAssistantTurkishCompletionTimeTests {
    @Test(arguments: [
        (text: "dün akşam 9’da Luna'yı besledim", hour: 21, minute: 0),
        (text: "dün akşam saat 9'da Luna'yı besledim", hour: 21, minute: 0),
        (text: "dün sabah 9'da Luna'yı besledim", hour: 9, minute: 0),
        (text: "dün akşam 9:30 Luna'yı besledim", hour: 21, minute: 30),
        (text: "dün Luna'yı besledim akşam 9", hour: 21, minute: 0),
        (text: "dün akşam 21:30'da Luna'yı besledim", hour: 21, minute: 30),
        (text: "dün akşam saat 21.30'da Luna'yı besledim", hour: 21, minute: 30),
        (text: "dün akşam saat 9.30'da Luna'yı besledim", hour: 21, minute: 30),
        (text: "dün akşam 09:30'da Luna'yı besledim", hour: 9, minute: 30),
        (text: "dün akşam 9:30 am Luna'yı besledim", hour: 9, minute: 30),
        (text: "dün akşam 9, Luna'yı besledim", hour: 21, minute: 0),
        (text: "dün saat 9, Luna'yı besledim", hour: 9, minute: 0)
    ])
    func completionUsesStatedPeriod(text: String, hour: Int, minute: Int) throws {
        let fixture = try makeFixture()
        let result = TaskAssistantInterpreter().interpret(
            text: text,
            tasks: [fixture.task],
            referenceDate: fixture.reference
        )

        let completion = try requireCompletion(result)
        #expect(completion.id == fixture.task.id)
        #expect(completion.day == fixture.yesterday)
        #expect(completion.time == TimeOfDay(hour: hour, minute: minute))
    }

    /// The passive "beslendi" with an apostrophe time suffix, and the dotless-ı typing of it (#193).
    @Test(arguments: [
        "Luna dün saat 9'da beslendi",
        "Luna dün saat 9’da beslendi",
        "Luna dün saat 9'da beslendı"
    ])
    func passiveFedSentenceMatchesTheFeedingTask(text: String) throws {
        let fixture = try makeFixture()
        let result = TaskAssistantInterpreter().interpret(
            text: text,
            tasks: [fixture.task],
            referenceDate: fixture.reference
        )

        let completion = try requireCompletion(result)
        #expect(completion.id == fixture.task.id)
        #expect(completion.day == fixture.yesterday)
        #expect(completion.time == TimeOfDay(hour: 9, minute: 0))
    }

    @Test(arguments: [
        "dün akşam 9 ml ile Luna'yı besledim",
        "dün akşam 1,5 ml ile Luna'yı besledim",
        "dün akşam 1.5 ml ile Luna'yı besledim",
        "dün akşam saat 21,30'da Luna'yı besledim",
        "dün saat 1,5 ml ile Luna'yı besledim",
        "dün sabah 9 saat bekleyip Luna'yı besledim",
        "dün akşam 0.25 ml ile Luna'yı besledim",
        "dün akşam 9.30 Luna'yı besledim",
        "dün akşam 9:30'dan önce Luna'yı besledim",
        "dün akşam saat 9'a kadar Luna'yı besledim",
        "dün akşam 9:30 civarında Luna'yı besledim",
        "dün akşam 9:30 civarı Luna'yı besledim",
        "dün akşam 9:30 sularında Luna'yı besledim",
        "dün akşam 12'de Luna'yı besledim",
        "dün akşam 9 görevi Luna'yı besledim"
    ])
    func ignoresNumbersWithoutClockEvidence(text: String) throws {
        let fixture = try makeFixture()
        let result = TaskAssistantInterpreter().interpret(
            text: text,
            tasks: [fixture.task],
            referenceDate: fixture.reference
        )

        let completion = try requireCompletion(result)
        #expect(completion.id == fixture.task.id)
        #expect(completion.day == fixture.yesterday)
        #expect(completion.time == nil)
    }

    @Test
    func periodDoesNotInventCompletionDate() throws {
        let fixture = try makeFixture()
        let result = TaskAssistantInterpreter().interpret(
            text: "akşam 9'da Luna'yı besledim",
            tasks: [fixture.task],
            referenceDate: fixture.reference
        )

        let completion = try requireCompletion(result)
        #expect(completion.id == fixture.task.id)
        #expect(completion.day == nil)
        #expect(completion.time == nil)
    }

    @Test(arguments: [
        (text: "dün sabah 9 saat sonra Luna'yı besledim", expectedMinutes: 540),
        (text: "dün akşam 9:30'dan sonra Luna'yı besledim", expectedMinutes: 30)
    ])
    func sonraKeepsExistingPostponeIntent(text: String, expectedMinutes: Int) throws {
        let fixture = try makeFixture()
        let result = TaskAssistantInterpreter().interpret(
            text: text,
            tasks: [fixture.task],
            referenceDate: fixture.reference
        )

        guard case .confirmation(let confirmation) = result,
              case .postpone(let task, let minutes) = confirmation.action else {
            Issue.record("Expected the existing postpone action; got \(result).")
            return
        }
        #expect(task.id == fixture.task.id)
        #expect(minutes == expectedMinutes)
    }

    private func makeFixture() throws -> (
        container: ModelContainer, task: CareTask, reference: Date, yesterday: Date
    ) {
        let calendar = Calendar.current
        let reference = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 13)))
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: reference))
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let cat = Cat(name: "Luna")
        let task = CareTask(title: "Feed Luna", category: .feeding)
        task.assignedCats = [cat]
        let schedule = CareTaskSchedule(scheduledDate: calendar.startOfDay(for: yesterday), frequency: .daily)
        schedule.task = task
        task.schedules = [schedule]
        context.insert(cat)
        context.insert(task)
        context.insert(schedule)
        try context.save()
        return (container, task, reference, yesterday)
    }

    private func requireCompletion(_ result: TaskAssistantInterpreter.Interpretation) throws -> (
        id: UUID, day: Date?, time: TimeOfDay?
    ) {
        let confirmation: TaskAssistantConfirmation? = {
            if case .confirmation(let confirmation) = result { return confirmation }
            return nil
        }()
        let action = try #require(confirmation).action
        let completion: (UUID, Date?, TimeOfDay?)? = {
            if case .complete(let task, let day, let time, _, _) = action { return (task.id, day, time) }
            return nil
        }()
        return try #require(completion)
    }
}
