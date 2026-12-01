import Foundation
import SwiftData
import Testing
@testable import Purrtine

@MainActor
struct CatDeletionServiceTests {
    @Test
    func deletingCatRemovesExclusiveTaskAndFinishesCleanupBeforeReturning() async throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let cat = Cat(name: "Mochi", photoURLs: ["mochi-1.jpg", "mochi-2.jpg"])
        let task = CareTask(title: "Brush Mochi", category: .grooming)
        task.assignedCats = [cat]
        context.insert(cat)
        context.insert(task)
        try context.save()
        var deletedPhotos: [String] = []
        let spy = NotificationSchedulerSpy()
        spy.observe(container)
        let sut = CatDeletionService(
            taskWriter: CareTaskWriter(scheduler: spy),
            deletePhoto: { deletedPhotos.append($0) }
        )

        let summary = try await sut.delete(cat, from: context)

        #expect(deletedPhotos == ["mochi-1.jpg", "mochi-2.jpg"])
        #expect(summary.deletedPhotoFileNames == deletedPhotos)
        #expect(summary.deletedTaskIds == [task.id])
        #expect(spy.resyncCount == 1)
        #expect(spy.lastResyncedInfos.isEmpty)
        #expect(try context.fetch(FetchDescriptor<Cat>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<CareTask>()).isEmpty)
    }

    @Test
    func deletingCatPreservesSharedTaskAndReschedulesForRemainingCatBeforeReturning() async throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let deletedCat = Cat(name: "Mochi")
        let remainingCat = Cat(name: "Luna")
        let task = CareTask(
            title: "Clean water bowls",
            description: "Refresh both bowls",
            category: .water,
            iconName: "drop.fill",
            priority: .high
        )
        task.assignedCats = [deletedCat, remainingCat]
        let scheduledDate = Date(timeIntervalSince1970: 1_800_000_000)
        let scheduledTime = Date(timeIntervalSince1970: 1_800_036_000)
        let schedule = CareTaskSchedule(
            scheduledDate: scheduledDate,
            scheduledTime: scheduledTime,
            frequency: .weekly,
            frequencyInterval: 2,
            reminderMinutes: 45,
            customDays: [2, 5]
        )
        task.schedules = [schedule]
        context.insert(deletedCat)
        context.insert(remainingCat)
        context.insert(task)
        try context.save()
        let spy = NotificationSchedulerSpy()
        spy.observe(container)
        let sut = CatDeletionService(taskWriter: CareTaskWriter(scheduler: spy), deletePhoto: { _ in })

        let summary = try await sut.delete(deletedCat, from: context)

        let tasks = try context.fetch(FetchDescriptor<CareTask>())
        let remainingTask = try #require(tasks.first)
        #expect(tasks.count == 1)
        #expect(remainingTask.id == task.id)
        #expect(remainingTask.assignedCats.map(\.name) == ["Luna"])
        #expect(summary.deletedTaskIds.isEmpty)

        let rescheduleGroup = spy.lastResyncedInfos
        let rescheduleInfo = try #require(rescheduleGroup.first)
        #expect(spy.resyncCount == 1)
        #expect(rescheduleGroup.count == 1)
        #expect(rescheduleInfo.scheduleId == schedule.id)
        #expect(rescheduleInfo.taskId == task.id)
        #expect(rescheduleInfo.taskTitle == "Clean water bowls")
        #expect(rescheduleInfo.taskDescription == "Refresh both bowls")
        #expect(rescheduleInfo.catNames == "Luna")
        #expect(rescheduleInfo.category == .water)
        #expect(rescheduleInfo.iconName == "drop.fill")
        #expect(rescheduleInfo.priority == .high)
        #expect(rescheduleInfo.scheduledDate == scheduledDate)
        #expect(rescheduleInfo.scheduledTime == scheduledTime)
        #expect(rescheduleInfo.frequency == .weekly)
        #expect(rescheduleInfo.frequencyInterval == 2)
        #expect(rescheduleInfo.customDays == [2, 5])
        #expect(rescheduleInfo.reminderMinutes == 45)
    }

    // MARK: - Failures

    /// The cat is gone once the delete commits, so a reminder failure after it reads as "deleted,
    /// reminders stale" — never as "not deleted".
    @Test
    func reminderRefreshFailureAfterTheCommitThrowsRemindersOutOfSync() async throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let (cat, task) = try insertCatWithTask(in: context)
        let writer = CareTaskWriterSpy()
        writer.refreshError = RefreshFailure()
        var deletedPhotos: [String] = []
        let sut = CatDeletionService(taskWriter: writer, deletePhoto: { deletedPhotos.append($0) })

        let error = try await #require(throws: CareTaskRemindersOutOfSyncError.self) {
            try await sut.delete(cat, from: context)
        }

        #expect(error.taskIds == [task.id])
        #expect(error.underlyingError is RefreshFailure)
        #expect(writer.refreshedTaskIds == [[task.id]])
        #expect(deletedPhotos == ["mochi.jpg"])
        #expect(try context.fetch(FetchDescriptor<Cat>()).isEmpty)
    }

    /// The real writer already wraps its scheduler failure; the service must not wrap it twice.
    @Test
    func writerOutOfSyncErrorPassesThroughUnwrapped() async throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let (cat, task) = try insertCatWithTask(in: context)
        let spy = NotificationSchedulerSpy()
        spy.observe(container)
        spy.resyncError = .forcedFailure
        let sut = CatDeletionService(taskWriter: CareTaskWriter(scheduler: spy), deletePhoto: { _ in })

        let error = try await #require(throws: CareTaskRemindersOutOfSyncError.self) {
            try await sut.delete(cat, from: context)
        }

        #expect(error.taskIds == [task.id])
        #expect(!(error.underlyingError is CareTaskRemindersOutOfSyncError))
        #expect(try context.fetch(FetchDescriptor<Cat>()).isEmpty)
    }

    /// Cancellation is not a reminder failure: it reaches the caller as itself, and the delete stands.
    @Test
    func cancellationDuringTheRefreshPassesThroughAndTheDeleteStands() async throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let (cat, _) = try insertCatWithTask(in: context)
        let writer = CareTaskWriterSpy()
        writer.refreshError = CancellationError()
        let sut = CatDeletionService(taskWriter: writer, deletePhoto: { _ in })

        await #expect(throws: CancellationError.self) {
            try await sut.delete(cat, from: context)
        }

        #expect(try context.fetch(FetchDescriptor<Cat>()).isEmpty)
    }

    /// A failed commit throws the commit error itself. Nothing was written, so no photo is deleted
    /// and no reminder is touched; the delete stays staged for the next save, not rolled back
    /// (#7 behaviour).
    @Test(.bug("https://github.com/bckizildemir/Purrtine/issues/31", id: 31))
    func commitFailureThrowsTheCommitErrorAndLeavesTheDeleteStaged() async throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let (cat, sharedTask) = try insertCatWithTask(in: context)
        let remainingCat = Cat(name: "Luna")
        context.insert(remainingCat)
        sharedTask.assignedCats.append(remainingCat)
        try context.save()
        let catModelId = cat.persistentModelID
        let writer = CareTaskWriterSpy()
        var deletedPhotos: [String] = []
        let sut = CatDeletionService(
            taskWriter: writer,
            deletePhoto: { deletedPhotos.append($0) },
            saveContext: { _ in throw CommitFailure() }
        )

        await #expect(throws: CommitFailure.self) {
            try await sut.delete(cat, from: context)
        }

        #expect(deletedPhotos.isEmpty)
        #expect(writer.refreshedTaskIds.isEmpty)
        // Staged, not rolled back: the cat is still deleted in the context, and the shared task,
        // which survives, no longer lists it.
        #expect(context.hasChanges)
        #expect(context.deletedModelsArray.contains { $0.persistentModelID == catModelId })
        #expect(try context.fetch(FetchDescriptor<Cat>()).map(\.name) == ["Luna"])
        #expect(sharedTask.isDeleted == false)
        #expect(sharedTask.assignedCats.map(\.name) == ["Luna"])
        // Lands the delete, so the watch it armed stops observing before the test ends.
        try context.save()
        await CatDeletionService.pendingFollowUp(in: context)?.value
    }

    /// The user asked for the cat to go, so the snoozes of the tasks only it had go at once, even
    /// if the commit failed: a 30-minute snooze must not fire for a task the user deleted. A task
    /// shared with another cat survives, so its snoozes stay (#173).
    @Test(.bug("https://github.com/bckizildemir/Purrtine/issues/173", id: 173))
    func aFailedCatDeleteStillCancelsTheSnoozesOfTheTasksOnlyThatCatHad() async throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let (cat, exclusiveTask) = try insertCatWithTask(in: context)
        let remainingCat = Cat(name: "Luna")
        let sharedTask = CareTask(title: "Clean bowls", category: .water)
        sharedTask.assignedCats = [cat, remainingCat]
        context.insert(remainingCat)
        context.insert(sharedTask)
        try context.save()
        let spy = NotificationSchedulerSpy()
        spy.observe(container)
        let sut = failingService(scheduler: spy, deletePhoto: { _ in })

        await #expect(throws: CommitFailure.self) {
            try await sut.delete(cat, from: context)
        }

        #expect(spy.cancelledSnoozeTaskIds == [exclusiveTask.id])
        // Lands the delete, so the watch it armed stops observing before the test ends.
        try context.save()
        await CatDeletionService.pendingFollowUp(in: context)?.value
    }

    /// Between the failed save and the save that lands it, a "Remind me" for a task only that cat had
    /// must not schedule a new snooze. The cascade is staged before the save, so the task's own delete
    /// already shows in the main context and the writer's staged-delete check refuses it (#173).
    @Test(.bug("https://github.com/bckizildemir/Purrtine/issues/173", id: 173))
    func snoozingATaskOfAFailedCatDeleteIsRefused() async throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let (cat, task) = try insertCatWithTask(in: context)
        let schedule = CareTaskSchedule(
            scheduledDate: Date().addingTimeInterval(3_600),
            frequency: .daily,
            frequencyInterval: 1,
            reminderMinutes: 15
        )
        schedule.task = task
        task.schedules = [schedule]
        try context.save()
        let spy = NotificationSchedulerSpy()
        spy.observe(container)
        let writer = CareTaskWriter(scheduler: spy)
        let sut = failingService(scheduler: spy, deletePhoto: { _ in })
        _ = try? await sut.delete(cat, from: context)
        let freshTask = try #require(
            try ModelContext(container).fetch(FetchDescriptor<CareTask>()).first { $0.id == task.id }
        )

        await #expect(throws: TaskActionError.taskNotFound) {
            try await writer.snooze(freshTask, minutes: 10)
        }

        #expect(spy.snoozedRequests.isEmpty)
        // Lands the delete, so the watch it armed stops observing before the test ends.
        try context.save()
        await CatDeletionService.pendingFollowUp(in: context)?.value
    }

    // MARK: - Landed deletes

    /// A failed delete stays staged, so some later save commits it. That save, whoever makes it, must
    /// delete the cat's photos and bring the reminders in line, the way a landed task delete does (#7).
    @Test(.bug("https://github.com/bckizildemir/Purrtine/issues/25", id: 25))
    func theSaveThatLandsAFailedCatDeleteDeletesItsPhotosAndResyncsOnce() async throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let (cat, _) = try insertCatWithTask(in: context, photoURLs: ["mochi-1.jpg", "mochi-2.jpg"])
        let spy = NotificationSchedulerSpy()
        spy.observe(container)
        var deletedPhotos: [String] = []
        let sut = failingService(scheduler: spy, deletePhoto: { deletedPhotos.append($0) })
        _ = try? await sut.delete(cat, from: context)

        try context.save()
        await CatDeletionService.pendingFollowUp(in: context)?.value

        #expect(deletedPhotos == ["mochi-1.jpg", "mochi-2.jpg"])
        #expect(spy.resyncAttemptCount == 1)
        #expect(spy.lastResyncedInfos.isEmpty)
        #expect(try context.fetch(FetchDescriptor<Cat>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<CareTask>()).isEmpty)
    }

    /// A save notification that names no staged cat — such as one from a save that did not commit
    /// the delete — leaves the photos and the reminders alone.
    @Test(.bug("https://github.com/bckizildemir/Purrtine/issues/25", id: 25))
    func aSaveThatDoesNotLandTheCatDeleteDeletesNothingAndDoesNotResync() async throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let (cat, _) = try insertCatWithTask(in: context)
        let spy = NotificationSchedulerSpy()
        spy.observe(container)
        var deletedPhotos: [String] = []
        let sut = failingService(scheduler: spy, deletePhoto: { deletedPhotos.append($0) })
        _ = try? await sut.delete(cat, from: context)

        NotificationCenter.default.post(name: ModelContext.didSave, object: context)
        await CatDeletionService.pendingFollowUp(in: context)?.value

        #expect(deletedPhotos.isEmpty)
        #expect(spy.resyncAttemptCount == 0)
        // Lands the delete, so the watch stops observing before the test ends.
        try context.save()
        await CatDeletionService.pendingFollowUp(in: context)?.value
        #expect(deletedPhotos == ["mochi.jpg"])
        #expect(spy.resyncAttemptCount == 1)
    }

    @Test(.bug("https://github.com/bckizildemir/Purrtine/issues/25", id: 25))
    func aSaveAfterTheFailedCatDeleteLandedDoesNothingMore() async throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let (cat, _) = try insertCatWithTask(in: context)
        let otherCat = Cat(name: "Luna")
        context.insert(otherCat)
        try context.save()
        let spy = NotificationSchedulerSpy()
        spy.observe(container)
        var deletedPhotos: [String] = []
        let sut = failingService(scheduler: spy, deletePhoto: { deletedPhotos.append($0) })
        _ = try? await sut.delete(cat, from: context)
        try context.save()
        await CatDeletionService.pendingFollowUp(in: context)?.value

        otherCat.name = "Miso"
        try context.save()
        await CatDeletionService.pendingFollowUp(in: context)?.value

        #expect(deletedPhotos == ["mochi.jpg"])
        #expect(spy.resyncAttemptCount == 1)
    }

    @Test(.bug("https://github.com/bckizildemir/Purrtine/issues/25", id: 25))
    func oneSaveThatLandsTwoFailedCatDeletesResyncsOnceAndDeletesBothCatsPhotos() async throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let (mochi, _) = try insertCatWithTask(in: context)
        let (luna, _) = try insertCatWithTask(in: context, name: "Luna", photoURLs: ["luna.jpg"])
        let spy = NotificationSchedulerSpy()
        spy.observe(container)
        var deletedPhotos: [String] = []
        let sut = failingService(scheduler: spy, deletePhoto: { deletedPhotos.append($0) })
        _ = try? await sut.delete(mochi, from: context)
        _ = try? await sut.delete(luna, from: context)

        try context.save()
        await CatDeletionService.pendingFollowUp(in: context)?.value

        #expect(deletedPhotos.sorted() == ["luna.jpg", "mochi.jpg"])
        #expect(spy.resyncAttemptCount == 1)
        #expect(try context.fetch(FetchDescriptor<Cat>()).isEmpty)
    }

    /// A cat that was never committed has no delete to land: no later save posts its identifier,
    /// so a watch for it would observe until the process ends.
    @Test(.bug("https://github.com/bckizildemir/Purrtine/issues/25", id: 25))
    func aFailedDeleteOfANeverSavedCatLeavesNothingToWatch() async throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let cat = Cat(name: "Mochi", photoURLs: ["mochi.jpg"])
        context.insert(cat)
        let spy = NotificationSchedulerSpy()
        var deletedPhotos: [String] = []
        let sut = failingService(scheduler: spy, deletePhoto: { deletedPhotos.append($0) })
        _ = try? await sut.delete(cat, from: context)

        try context.save()

        #expect(CatDeletionService.pendingFollowUp(in: context) == nil)
        #expect(deletedPhotos.isEmpty)
        #expect(spy.resyncAttemptCount == 0)
    }

    // MARK: - Helpers

    /// A service whose own commit always fails, so its delete stays staged for a later plain save.
    private func failingService(
        scheduler: NotificationSchedulerSpy,
        deletePhoto: @escaping (String) -> Void
    ) -> CatDeletionService {
        CatDeletionService(
            taskWriter: CareTaskWriter(scheduler: scheduler),
            deletePhoto: deletePhoto,
            saveContext: { _ in throw CommitFailure() }
        )
    }

    private func insertCatWithTask(
        in context: ModelContext,
        name: String = "Mochi",
        photoURLs: [String] = ["mochi.jpg"]
    ) throws -> (Cat, CareTask) {
        let cat = Cat(name: name, photoURLs: photoURLs)
        let task = CareTask(title: "Brush \(name)", category: .grooming)
        task.assignedCats = [cat]
        context.insert(cat)
        context.insert(task)
        try context.save()
        return (cat, task)
    }
}

private struct RefreshFailure: Error {}
private struct CommitFailure: Error {}
