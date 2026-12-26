import Foundation
import SwiftData
import Testing
@testable import Purrtine

/// A done card only when the whole message is one report. Another clause asks, unless it is made
/// of a few harmless words. Cat, day and care come from the reporting clause.
@MainActor
struct TaskAssistantOneReportTests {
    @Test(arguments: [
        ("I topped up Luna's water. Milo is asleep.", "Kitchen fountain", CareTaskCategory.water),
        ("Luna'ya su koydum. Milo uyuyor.", "Mutfak çeşmesi", CareTaskCategory.water),
        ("I fed the cats. Yesterday around 8.", "Daily Feeding", CareTaskCategory.feeding),
        ("Kedileri besledim. Dün saat 8 gibi.", "Günlük Besleme", CareTaskCategory.feeding),
        ("I fed the cats. I didn't.", "Daily Feeding", CareTaskCategory.feeding),
        ("Kedileri besledim. Hayır, beslemedim.", "Günlük Besleme", CareTaskCategory.feeding)
    ])
    func aSecondSentenceRecordsNothing(text: String, title: String, category: CareTaskCategory) async throws {
        let fixture = try makeFixture(title: title, category: category)
        #expect(try await record(text, in: fixture) == nil)
    }

    @Test(arguments: [
        "I fed Luna. Milo watched.", "I fed Luna and Milo is asleep", "I fed Luna but Milo did not eat",
        "I fed Luna, yesterday", "I fed Luna. She was happy.", "I fed Luna. Luna.", "fed Luna - scratch that",
        "I fed Luna. ok?", "Luna'yı besledim. Milo uyuyor.", "Luna'yı besledim ama Milo yemedi",
        "Luna'yı besledim, dün akşam", "mama verdim. Yanlış oldu.", "Luna'yı besledim ve Milo'ya bakacağım",
        "Kedileri besledim. Sabah 8'de.", "I fed Luna yesterday, 2.5 cups", "dün saat 9, Luna'yı besledim", "Luna'yı besledim. Aslında Milo'yu."
    ])
    func twoSentencesAreAsked(text: String) async throws {
        let fixture = try makeFixture(title: "Daily Feeding", category: .feeding)
        #expect(try await record(text, in: fixture) == nil)
    }

    @Test(arguments: [
        ("I topped up Luna's water.", "water"), ("Hi, I topped up Luna's water, thanks!", "water"),
        ("Selam, Luna'ya su koydum. Teşekkürler", "water"), ("Thanks for the reminder, I topped up Luna's water", "water")
    ])
    func oneReportSavesTheNamedCatToday(text: String, care: String) async throws {
        let fixture = try makeFixture(title: "Kitchen fountain", category: .water)
        let saved = try #require(try await record(text, in: fixture))
        #expect(saved.cats == [fixture.luna.id])
        #expect(Calendar.current.isDateInToday(saved.day))
    }

    @Test(arguments: ["I fed Luna and Milo", "Luna ve Milo'yu besledim"])
    func twoCatNamesJoinedByAndAreOneReport(text: String) async throws {
        let fixture = try makeFixture(title: "Daily Feeding", category: .feeding)
        let saved = try #require(try await record(text, in: fixture))
        #expect(saved.cats == [fixture.luna.id, fixture.milo.id])
    }

    private struct Fixture {
        let container: ModelContainer
        let task: CareTask
        let luna: Cat
        let milo: Cat
    }

    /// One open task due today, shared by both cats.
    private func makeFixture(title: String, category: CareTaskCategory) throws -> Fixture {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let luna = Cat(name: "Luna")
        let milo = Cat(name: "Milo")
        context.insert(luna)
        context.insert(milo)
        let task = CareTask(title: title, category: category)
        context.insert(task)
        task.assignedCats = [luna, milo]
        let schedule = CareTaskSchedule(scheduledDate: Calendar.current.startOfDay(for: Date()), frequency: .daily)
        context.insert(schedule)
        schedule.task = task
        task.schedules = [schedule]
        let caregiver = Caregiver(name: "Primary Caregiver", role: .primary)
        context.insert(caregiver)
        task.assignedCaregiver = caregiver
        try context.save()
        return Fixture(container: container, task: task, luna: luna, milo: milo)
    }

    /// Sends the message and confirms whatever card comes. Returns what was saved.
    private func record(_ text: String, in fixture: Fixture) async throws -> (cats: Set<UUID>, day: Date)? {
        let defaults = try #require(UserDefaults(suiteName: "OneReport.\(UUID().uuidString)"))
        let sut = TaskAssistantViewModel(
            taskWriter: CareTaskWriter(scheduler: NotificationSchedulerSpy()),
            userDefaults: defaults
        )
        sut.draftText = text
        await sut.sendCurrentDraft(tasks: [fixture.task])
        _ = await sut.confirmPendingAction(in: fixture.container.mainContext)
        if let request = sut.taskCompletionRequest {
            // The detailed sheet opens with these cats and this day already chosen.
            return (Set(request.initialSelectedCats.map(\.id)), request.completedForDate ?? Date())
        }
        guard let completion = fixture.task.completions.first else { return nil }
        return (Set(fixture.task.completions.flatMap(\.cats).map(\.id)), completion.completedForDate)
    }
}
