import Foundation
import SwiftData
import Testing
import UIKit
@testable import Purrtine

@MainActor
struct TaskAssistantViewModelTests {
    @Test
    func endChatClearsMessagesDraftAndPendingState() throws {
        let fixture = try makeFixture()
        let sut = TaskAssistantViewModel()
        sut.draftText = "Feed Luna"
        sut.messages.append(TaskAssistantMessage(role: .user, text: "Feed Luna"))
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: fixture.task.title,
            message: "Open task?",
            action: .open(task: fixture.task)
        )
        sut.pendingClarification = TaskAssistantClarification(message: "Which task?", suggestions: [])
        sut.pendingTaskDisambiguation = TaskAssistantTaskDisambiguation(
            message: "Which task?",
            choices: [TaskAssistantTaskChoice(task: fixture.task, selectedCats: [])],
            completedForDate: nil,
            notes: nil
        )
        sut.pendingIntentSelection = TaskAssistantIntentSelection(
            task: fixture.task,
            selectedCats: [],
            completedForDate: nil,
            notes: nil
        )
        sut.taskCompletionRequest = TaskAssistantCompletionRequest(
            task: fixture.task,
            completedForDate: nil,
            initialNotes: nil,
            initialSelectedCats: []
        )

        sut.endChat()

        #expect(sut.draftText == "")
        #expect(sut.messages.isEmpty)
        #expect(sut.pendingConfirmation == nil)
        #expect(sut.pendingClarification == nil)
        #expect(sut.pendingTaskDisambiguation == nil)
        #expect(sut.pendingIntentSelection == nil)
        #expect(sut.taskCompletionRequest == nil)
    }

    @Test
    func sendCurrentDraftCreatesPendingOpenConfirmationAndClearsDraft() async throws {
        let fixture = try makeFixture()
        let sut = TaskAssistantViewModel()
        sut.draftText = "open Luna feeding details"

        await sut.sendCurrentDraft(tasks: [fixture.task])

        let confirmation = try #require(sut.pendingConfirmation)
        #expect(sut.draftText == "")
        #expect(sut.pendingClarification == nil)
        #expect(sut.messages.map(\.role) == [.user, .assistant])

        guard case .open(let task) = confirmation.action else {
            Issue.record("Expected an open action.")
            return
        }

        #expect(task.id == fixture.task.id)
    }

    @Test
    func confirmingOpenActionReturnsTaskOutcomeAndClearsPendingConfirmation() async throws {
        let fixture = try makeFixture()
        let sut = TaskAssistantViewModel()
        sut.draftText = "open Luna feeding details"
        await sut.sendCurrentDraft(tasks: [fixture.task])

        let outcome = await sut.confirmPendingAction(in: fixture.container.mainContext)

        guard case .openTask(let taskID) = outcome else {
            Issue.record("Expected open-task outcome.")
            return
        }

        #expect(taskID == fixture.task.id)
        #expect(sut.pendingConfirmation == nil)
        #expect(sut.messages.last?.text == String(localized: .taskAssistantOpenSuccess(fixture.task.title)))
    }

    @Test
    func cloudInterpreterIsNotConsultedWhenHeuristicAlreadyMatches() async throws {
        let fixture = try makeFixture()
        let cloudInterpreter = FakeTaskAssistantCloudInterpreter()
        let sut = TaskAssistantViewModel(
            cloudInterpreter: cloudInterpreter,
            userDefaults: freshUserDefaults(cloudConsentGranted: true)
        )
        sut.draftText = "open Luna feeding details"

        await sut.sendCurrentDraft(tasks: [fixture.task])

        #expect(cloudInterpreter.callCount == 0)
        #expect(sut.pendingConfirmation != nil)
    }

    @Test
    func cloudInterpreterIsNotConsultedWithoutConsent() async throws {
        let fixture = try makeFixture()
        let cloudInterpreter = FakeTaskAssistantCloudInterpreter()
        cloudInterpreter.result = .success(.confirmation(
            TaskAssistantConfirmation(title: "Open task", message: "Open Feed Luna?", action: .open(task: fixture.task))
        ))
        let sut = TaskAssistantViewModel(
            cloudInterpreter: cloudInterpreter,
            userDefaults: freshUserDefaults(cloudConsentGranted: false)
        )
        sut.draftText = "this phrase matches nothing heuristically"

        await sut.sendCurrentDraft(tasks: [fixture.task])

        #expect(cloudInterpreter.callCount == 0)
        #expect(sut.messages.last?.text == String(localized: .taskAssistantNoMatch))
        #expect(sut.messages.last?.style == .failure)
    }

    @Test
    func cloudInterpreterRescuesHeuristicNoMatch() async throws {
        let fixture = try makeFixture()
        let cloudInterpreter = FakeTaskAssistantCloudInterpreter()
        cloudInterpreter.result = .success(
            .confirmation(
                TaskAssistantConfirmation(
                    title: "Open task",
                    message: "Open Feed Luna?",
                    action: .open(task: fixture.task)
                )
            )
        )
        let sut = TaskAssistantViewModel(
            cloudInterpreter: cloudInterpreter,
            userDefaults: freshUserDefaults(cloudConsentGranted: true)
        )
        sut.draftText = "this phrase matches nothing heuristically"

        await sut.sendCurrentDraft(tasks: [fixture.task])

        #expect(cloudInterpreter.callCount == 1)
        let confirmation = try #require(sut.pendingConfirmation)
        guard case .open(let task) = confirmation.action else {
            Issue.record("Expected an open action from the cloud tier.")
            return
        }
        #expect(task.id == fixture.task.id)
    }

    @Test
    func cloudInterpreterFailureFallsBackToHeuristicNoMatchMessage() async throws {
        let fixture = try makeFixture()
        let cloudInterpreter = FakeTaskAssistantCloudInterpreter()
        cloudInterpreter.result = .failure(FakeTaskAssistantCloudInterpreter.StubError.forcedFailure)
        let sut = TaskAssistantViewModel(
            cloudInterpreter: cloudInterpreter,
            userDefaults: freshUserDefaults(cloudConsentGranted: true)
        )
        sut.draftText = "this phrase matches nothing heuristically"

        await sut.sendCurrentDraft(tasks: [fixture.task])

        #expect(cloudInterpreter.callCount == 1)
        #expect(sut.pendingConfirmation == nil)
        #expect(sut.pendingClarification == nil)
        #expect(sut.messages.last?.text == String(localized: .taskAssistantNoMatch))
        #expect(sut.messages.last?.style == .failure)
    }

    @Test
    func cloudResultIsMarkedAIGenerated() async throws {
        let fixture = try makeFixture()
        let cloudInterpreter = FakeTaskAssistantCloudInterpreter()
        cloudInterpreter.result = .success(.confirmation(
            TaskAssistantConfirmation(title: "Open task", message: "Open Feed Luna?", action: .open(task: fixture.task))
        ))
        let sut = TaskAssistantViewModel(
            cloudInterpreter: cloudInterpreter,
            userDefaults: freshUserDefaults(cloudConsentGranted: true)
        )
        sut.draftText = "this phrase matches nothing heuristically"

        await sut.sendCurrentDraft(tasks: [fixture.task])

        #expect(sut.messages.last?.role == .assistant)
        #expect(sut.messages.last?.isAIGenerated == true)
        #expect(sut.messages.first?.isAIGenerated == false)
    }

    @Test
    func cloudTaskDisambiguationIsMarkedAIGenerated() async throws {
        let fixture = try makeFixture()
        let cloudInterpreter = FakeTaskAssistantCloudInterpreter()
        cloudInterpreter.result = .success(.taskDisambiguation(
            TaskAssistantTaskDisambiguation(
                message: "Which task?",
                choices: [TaskAssistantTaskChoice(task: fixture.task, selectedCats: [])],
                completedForDate: nil,
                notes: nil
            )
        ))
        let sut = TaskAssistantViewModel(
            cloudInterpreter: cloudInterpreter,
            userDefaults: freshUserDefaults(cloudConsentGranted: true)
        )
        sut.draftText = "this phrase matches nothing heuristically"

        await sut.sendCurrentDraft(tasks: [fixture.task])

        #expect(sut.pendingTaskDisambiguation != nil)
        #expect(sut.isPendingTaskDisambiguationAIGenerated)
    }

    @Test
    func ruleBasedReplyIsNotMarkedAIGenerated() async throws {
        let fixture = try makeFixture()
        let cloudInterpreter = FakeTaskAssistantCloudInterpreter()
        let sut = TaskAssistantViewModel(
            cloudInterpreter: cloudInterpreter,
            userDefaults: freshUserDefaults(cloudConsentGranted: true)
        )
        sut.draftText = "open Luna feeding details"

        await sut.sendCurrentDraft(tasks: [fixture.task])

        #expect(cloudInterpreter.callCount == 0)
        #expect(sut.messages.allSatisfy { $0.isAIGenerated == false })
        #expect(sut.isPendingTaskDisambiguationAIGenerated == false)
    }

    @Test
    func cloudFailureFallbackIsNotMarkedAIGenerated() async throws {
        let fixture = try makeFixture()
        let cloudInterpreter = FakeTaskAssistantCloudInterpreter()
        let sut = TaskAssistantViewModel(
            cloudInterpreter: cloudInterpreter,
            userDefaults: freshUserDefaults(cloudConsentGranted: true)
        )
        sut.draftText = "this phrase matches nothing heuristically"

        await sut.sendCurrentDraft(tasks: [fixture.task])

        #expect(sut.messages.allSatisfy { $0.isAIGenerated == false })
    }

    @Test
    func forcedCompletionErrorTagsMessageAsFailure() async throws {
        let fixture = try makeFixture()
        let sut = TaskAssistantViewModel()
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: fixture.task.title,
            message: "Complete?",
            action: .complete(task: fixture.task, completedForDate: nil, notes: nil, cats: [])
        )

        let outcome = await sut.confirmPendingAction(in: fixture.container.mainContext)

        guard case .none = outcome else {
            Issue.record("Expected no outcome for a failed completion.")
            return
        }
        #expect(sut.pendingConfirmation == nil)
        #expect(sut.messages.last?.style == .failure)
        #expect(sut.messages.last?.text == TaskActionError.caregiverUnavailable.localizedDescription)
    }

    /// With notifications off, the snooze cannot be scheduled. The chat says so in the caregiver's
    /// language and offers the way to fix it: the app's page in the Settings app.
    @Test
    func postponeWithNotificationsOffReportsLocalizedFailureThatOffersSettings() async throws {
        let fixture = try makeFixture()
        let spy = NotificationSchedulerSpy()
        spy.snoozeError = NotificationSchedulingError.unauthorized
        let sut = TaskAssistantViewModel(taskWriter: CareTaskWriter(scheduler: spy))
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: fixture.task.title,
            message: "Postpone?",
            action: .postpone(task: fixture.task, minutes: 30)
        )

        _ = await sut.confirmPendingAction(in: fixture.container.mainContext)

        let message = try #require(sut.messages.last)
        #expect(message.style == .failure)
        #expect(message.text == String(localized: .errorNotificationSchedulingUnauthorized))
        #expect(message.offersOpenSettings)
    }

    @Test(.bug("https://github.com/bckizildemir/Purrtine/issues/204", id: 204))
    func postponingATaskCompletedAfterTheCardOpenedReportsNoReminderWasSet() async throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let caregiver = Caregiver(name: "Primary", role: .primary)
        context.insert(caregiver)
        fixture.task.assignedCaregiver = caregiver
        try context.save()

        let scheduler = NotificationSchedulerSpy()
        let writer = CareTaskWriter(scheduler: scheduler)
        let sut = TaskAssistantViewModel(taskWriter: writer)
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: fixture.task.title,
            message: "Postpone?",
            action: .postpone(task: fixture.task, minutes: 30)
        )
        try await writer.complete(fixture.task, with: CareTaskCompletionInput(), in: context)
        try #require(fixture.task.status == .completed)

        _ = await sut.confirmPendingAction(in: context)

        let message = try #require(sut.messages.last)
        #expect(message.style == .failure)
        #expect(message.text == String(localized: .errorTaskActionSnoozeOccurrenceNotOpen))
        #expect(message.offersOpenSettings == false)
        #expect(scheduler.snoozedRequests.isEmpty)
    }

    /// A daily task completed after the postpone card opened is due again tomorrow. Confirming
    /// the old card must refuse that finished day, not snooze tomorrow (#204).
    @Test(.bug("https://github.com/bckizildemir/Purrtine/issues/204", id: 204))
    func postponingARecurringTaskCompletedAfterTheCardOpenedReportsNoReminderWasSet() async throws {
        let fixture = try makeDailyFixture()
        let today = Calendar.current.startOfDay(for: fixture.schedule.scheduledDate)
        let scheduler = NotificationSchedulerSpy()
        let writer = CareTaskWriter(scheduler: scheduler)
        let sut = TaskAssistantViewModel(taskWriter: writer)
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: fixture.task.title,
            message: "Postpone?",
            action: .postpone(task: fixture.task, minutes: 30)
        )
        try await writer.complete(fixture.task, with: CareTaskCompletionInput(), in: fixture.context)
        try #require(fixture.task.status != .completed)
        try #require(TaskActionService.openOccurrence(of: fixture.task) != today)

        _ = await sut.confirmPendingAction(in: fixture.context)

        let message = try #require(sut.messages.last)
        #expect(message.style == .failure)
        #expect(message.text == String(localized: .errorTaskActionSnoozeOccurrenceNotOpen))
        #expect(message.offersOpenSettings == false)
        #expect(scheduler.snoozedRequests.isEmpty)
    }

    /// Settings cannot fix any other snooze failure, so its bubble offers no button.
    @Test
    func postponeWithOtherFailureDoesNotOfferSettings() async throws {
        let fixture = try makeFixture()
        let spy = NotificationSchedulerSpy()
        spy.snoozeError = NotificationSchedulerSpy.StubError.forcedFailure
        let sut = TaskAssistantViewModel(taskWriter: CareTaskWriter(scheduler: spy))
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: fixture.task.title,
            message: "Postpone?",
            action: .postpone(task: fixture.task, minutes: 30)
        )

        _ = await sut.confirmPendingAction(in: fixture.container.mainContext)

        let message = try #require(sut.messages.last)
        #expect(message.style == .failure)
        #expect(message.offersOpenSettings == false)
    }

    /// iOS writes its add error in English whatever the app's language, so the chat never shows it.
    @Test
    func postponeWithASystemErrorShowsTheAppsOwnText() async throws {
        let fixture = try makeFixture()
        let spy = NotificationSchedulerSpy()
        spy.snoozeError = NSError(
            domain: "UNErrorDomain",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Source is not authorized."]
        )
        let sut = TaskAssistantViewModel(taskWriter: CareTaskWriter(scheduler: spy))
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: fixture.task.title,
            message: "Postpone?",
            action: .postpone(task: fixture.task, minutes: 30)
        )

        _ = await sut.confirmPendingAction(in: fixture.container.mainContext)

        let message = try #require(sut.messages.last)
        #expect(message.text == String(localized: .errorReminderSchedule))
        #expect(message.style == .failure)
        #expect(message.offersOpenSettings == false)
    }

    /// With Reminders switched off in the app's settings no snooze is scheduled (#142), so the chat must
    /// not say "Postponed". Settings cannot fix it from the chat, so no button is offered.
    @Test(.bug("https://github.com/bckizildemir/Purrtine/issues/142", id: 142))
    func postponeWithRemindersOffInTheAppReportsFailureInsteadOfSuccess() async throws {
        let fixture = try makeFixture()
        let defaults = try #require(UserDefaults(suiteName: "TaskAssistantViewModelTests.\(UUID().uuidString)"))
        let store = NotificationSettingsStore(userDefaults: defaults, key: "settings")
        var settings = NotificationSettings.default
        settings.isEnabled = false
        store.save(settings)
        let manager = NotificationManager(notificationCenter: FakeUserNotificationCenterClient(), settingsStore: store)
        await manager.checkAuthorizationStatus()
        let sut = TaskAssistantViewModel(taskWriter: CareTaskWriter(scheduler: manager))
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: fixture.task.title,
            message: "Postpone?",
            action: .postpone(task: fixture.task, minutes: 30)
        )

        _ = await sut.confirmPendingAction(in: fixture.container.mainContext)

        let message = try #require(sut.messages.last)
        #expect(message.style == .failure)
        #expect(message.text == String(localized: .errorReminderSchedule))
        #expect(message.offersOpenSettings == false)
    }

    /// The completion sheet stays open on a failed save, so the request must survive and the sheet
    /// must learn that nothing was saved.
    @Test
    func failedDetailedCompletionKeepsTheRequestAndReportsTheFailure() async throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let sut = TaskAssistantViewModel()
        sut.taskCompletionRequest = TaskAssistantCompletionRequest(
            task: fixture.task,
            completedForDate: nil,
            initialNotes: nil,
            initialSelectedCats: []
        )

        // No caregiver exists and none is chosen, so the completion cannot be recorded.
        await #expect(throws: TaskActionError.caregiverUnavailable) {
            try await sut.completeDetailedTask(
                task: fixture.task,
                selectedCats: [],
                selectedCaregiver: nil,
                notes: "Ate half",
                photos: nil,
                completedForDate: nil,
                in: context
            )
        }

        #expect(sut.taskCompletionRequest?.task === fixture.task)
        #expect(fixture.task.completions.isEmpty)
        #expect(sut.messages.last?.style == .failure)
        #expect(sut.isProcessing == false)
    }

    /// A committed completion must not read as a failure, or the user completes it twice. The
    /// reminder failure follows the success message instead of replacing it.
    @Test
    func completionWithStaleRemindersConfirmsSuccessThenReportsTheReminderFailure() async throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let caregiver = Caregiver(name: "Primary", role: .primary)
        context.insert(caregiver)
        try context.save()
        let spy = NotificationSchedulerSpy()
        spy.resyncError = .forcedFailure
        let sut = TaskAssistantViewModel(taskWriter: CareTaskWriter(scheduler: spy))
        sut.taskCompletionRequest = TaskAssistantCompletionRequest(
            task: fixture.task,
            completedForDate: nil,
            initialNotes: nil,
            initialSelectedCats: []
        )

        try await sut.completeDetailedTask(
            task: fixture.task,
            selectedCats: [],
            selectedCaregiver: caregiver,
            notes: nil,
            photos: nil,
            completedForDate: nil,
            in: context
        )

        #expect(fixture.task.completions.count == 1)
        #expect(sut.taskCompletionRequest == nil)
        #expect(sut.messages.suffix(2).map(\.text) == [
            String(localized: .taskAssistantCompleteSuccess(fixture.task.title)),
            String(localized: .taskAssistantScheduleFailed)
        ])
        #expect(sut.messages.last?.style == .failure)
    }

    /// A photo that cannot be saved does not stop the completion, and the chat says it was left out.
    @Test
    func unsavedPhotoIsReportedInTheChatAndTheCompletionStands() async throws {
        let fixture = try makeFixture()
        let context = fixture.container.mainContext
        let caregiver = Caregiver(name: "Primary", role: .primary)
        context.insert(caregiver)
        try context.save()
        let folder = try CareTaskPhotoFolder(blocked: true)
        defer { folder.remove() }
        let sut = TaskAssistantViewModel(
            taskWriter: CareTaskWriter(scheduler: NotificationSchedulerSpy()),
            photoWriter: folder.sut
        )

        try await sut.completeDetailedTask(
            task: fixture.task,
            selectedCats: [],
            selectedCaregiver: caregiver,
            notes: nil,
            photos: [try CareTaskPhotoFolder.makeImage()],
            completedForDate: nil,
            in: context
        )

        let completion = try #require(fixture.task.completions.first)
        #expect(completion.photoURLs.isEmpty)
        #expect(folder.log.messages.count == 1)
        #expect(sut.messages.suffix(2).map(\.text) == [
            String(localized: .taskAssistantCompleteSuccess(fixture.task.title)),
            String(localized: .taskAssistantPhotosNotSaved(1))
        ])
        #expect(sut.messages.last?.style == .failure)
    }

    @Test
    func failedDetailedCompletionLeavesNoNewPhotoFile() async throws {
        let fixture = try makeFixture()
        let folder = try CareTaskPhotoFolder()
        defer { folder.remove() }
        let sut = TaskAssistantViewModel(photoWriter: folder.sut)

        // No caregiver exists and none is chosen, so the completion cannot be recorded.
        await #expect(throws: TaskActionError.caregiverUnavailable) {
            try await sut.completeDetailedTask(
                task: fixture.task,
                selectedCats: [],
                selectedCaregiver: nil,
                notes: nil,
                photos: [try CareTaskPhotoFolder.makeImage()],
                completedForDate: nil,
                in: fixture.container.mainContext
            )
        }

        #expect(fixture.task.completions.isEmpty)
        #expect(try folder.storedFileNames().isEmpty)
    }

    /// A detailed completion that committed keeps its photos, whether the writer then reports stale
    /// reminders or a cancellation.
    @Test(arguments: [
        CancellationError() as any Error,
        CareTaskRemindersOutOfSyncError(taskIds: [], underlyingError: CocoaError(.featureUnsupported))
    ])
    func committedDetailedCompletionKeepsItsPhotoFiles(completeError: any Error) async throws {
        let fixture = try makeFixture()
        let folder = try CareTaskPhotoFolder()
        defer { folder.remove() }
        let spy = CareTaskWriterSpy()
        spy.completeError = completeError
        let sut = TaskAssistantViewModel(taskWriter: spy, photoWriter: folder.sut)

        try await sut.completeDetailedTask(
            task: fixture.task,
            selectedCats: [],
            selectedCaregiver: nil,
            notes: nil,
            photos: [try CareTaskPhotoFolder.makeImage()],
            completedForDate: nil,
            in: fixture.container.mainContext
        )

        let completion = try #require(spy.completions.first)
        #expect(try folder.storedFileNames() == Set(completion.input.photoURLs))
        #expect(completion.input.photoURLs.count == 1)
    }

    @Test
    func cancellingPendingConfirmationRemovesTheQuestionItAnswered() async throws {
        let fixture = try makeFixture()
        let sut = TaskAssistantViewModel()
        sut.draftText = "open Luna feeding details"
        await sut.sendCurrentDraft(tasks: [fixture.task])
        let messageCountBeforeCancel = sut.messages.count

        sut.cancelPendingAction()

        #expect(sut.pendingConfirmation == nil)
        #expect(sut.messages.count == messageCountBeforeCancel - 1)
        #expect(sut.messages.last?.role == .user)
    }

    @Test
    func cancellingClarificationRemovesTheQuestionItAnswered() throws {
        let fixture = try makeFixture()
        let sut = TaskAssistantViewModel()
        let suggestion = TaskAssistantSuggestion(
            title: fixture.task.title,
            subtitle: "Today",
            action: .open(task: fixture.task)
        )
        sut.messages = [TaskAssistantMessage(role: .assistant, text: "Which task?")]
        sut.pendingClarification = TaskAssistantClarification(message: "Which task?", suggestions: [suggestion])

        sut.cancelPendingAction()

        #expect(sut.pendingClarification == nil)
        #expect(sut.messages.isEmpty)
    }

    @Test
    func choosingClarificationSuggestionCreatesConfirmationAndClearsClarification() throws {
        let fixture = try makeFixture()
        let sut = TaskAssistantViewModel()
        let suggestion = TaskAssistantSuggestion(
            title: fixture.task.title,
            subtitle: "Today",
            action: .open(task: fixture.task)
        )
        sut.pendingClarification = TaskAssistantClarification(message: "Which task?", suggestions: [suggestion])

        sut.chooseSuggestion(suggestion)

        let confirmation = try #require(sut.pendingConfirmation)
        #expect(sut.pendingClarification == nil)
        #expect(confirmation.title == fixture.task.title)
        #expect(confirmation.message == String(localized: .taskAssistantConfirmOpenMessage(fixture.task.title)))
    }

    @Test
    func sendingBareCatNameCreatesIntentSelectionWhenCommandIsAmbiguous() async throws {
        let fixture = try makeFixture()
        let schedule = CareTaskSchedule(
            scheduledDate: Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date(),
            frequency: .daily
        )
        schedule.task = fixture.task
        fixture.task.schedules = [schedule]
        fixture.container.mainContext.insert(schedule)
        try fixture.container.mainContext.save()

        let sut = TaskAssistantViewModel()
        sut.draftText = "Luna"

        await sut.sendCurrentDraft(tasks: [fixture.task])

        let selection = try #require(sut.pendingIntentSelection)
        #expect(selection.task === fixture.task)
        #expect(sut.pendingConfirmation == nil)
        #expect(sut.messages.last?.text == String(localized: .taskAssistantIntentPrompt(fixture.task.title)))
    }

    @Test
    func choosingTaskChoiceCreatesIntentSelectionAndClearsDisambiguation() throws {
        let fixture = try makeFixture()
        let sut = TaskAssistantViewModel()
        let choice = TaskAssistantTaskChoice(task: fixture.task, selectedCats: [])
        sut.pendingTaskDisambiguation = TaskAssistantTaskDisambiguation(
            message: "Found a few matching tasks — which one?",
            choices: [choice],
            completedForDate: nil,
            notes: nil
        )

        sut.chooseTaskChoice(choice)

        let selection = try #require(sut.pendingIntentSelection)
        #expect(sut.pendingTaskDisambiguation == nil)
        #expect(selection.task === fixture.task)
        #expect(sut.messages.last?.text == String(localized: .taskAssistantIntentPrompt(fixture.task.title)))
    }

    @Test
    func choosingOpenIntentCreatesConfirmationAndClearsIntentSelection() throws {
        let fixture = try makeFixture()
        let sut = TaskAssistantViewModel()
        sut.pendingIntentSelection = TaskAssistantIntentSelection(
            task: fixture.task,
            selectedCats: [],
            completedForDate: nil,
            notes: nil
        )

        sut.chooseIntent(.open)

        let confirmation = try #require(sut.pendingConfirmation)
        #expect(sut.pendingIntentSelection == nil)
        guard case .open(let task) = confirmation.action else {
            Issue.record("Expected an open action.")
            return
        }
        #expect(task === fixture.task)
        #expect(confirmation.message == String(localized: .taskAssistantConfirmOpenMessage(fixture.task.title)))
    }

    @Test
    func choosingCompleteIntentBuildsCompleteAction() throws {
        let fixture = try makeFixture()
        let sut = TaskAssistantViewModel()
        sut.pendingIntentSelection = TaskAssistantIntentSelection(
            task: fixture.task,
            selectedCats: [],
            completedForDate: nil,
            notes: nil
        )

        sut.chooseIntent(.complete)

        let confirmation = try #require(sut.pendingConfirmation)
        guard case .complete(let task, _, _, _, _) = confirmation.action else {
            Issue.record("Expected a complete action.")
            return
        }
        #expect(task === fixture.task)
    }

    @Test
    func choosingPostponeIntentDefaultsToThirtyMinutes() throws {
        let fixture = try makeFixture()
        let sut = TaskAssistantViewModel()
        sut.pendingIntentSelection = TaskAssistantIntentSelection(
            task: fixture.task,
            selectedCats: [],
            completedForDate: nil,
            notes: nil
        )

        sut.chooseIntent(.postpone)

        let confirmation = try #require(sut.pendingConfirmation)
        guard case .postpone(let task, let minutes) = confirmation.action else {
            Issue.record("Expected a postpone action.")
            return
        }
        #expect(task === fixture.task)
        #expect(minutes == 30)
    }

    @Test
    func choosingCompleteOrPostponeIntentForACompletedTaskIsIgnored() throws {
        let fixture = try makeFixture()
        fixture.task.status = .completed
        let sut = TaskAssistantViewModel()
        sut.pendingIntentSelection = TaskAssistantIntentSelection(
            task: fixture.task,
            selectedCats: [],
            completedForDate: nil,
            notes: nil
        )

        sut.chooseIntent(.complete)

        #expect(sut.pendingConfirmation == nil)
        #expect(sut.pendingIntentSelection != nil)

        sut.chooseIntent(.postpone)

        #expect(sut.pendingConfirmation == nil)
        #expect(sut.pendingIntentSelection != nil)
    }

    @Test
    func choosingOpenIntentForACompletedTaskStillWorks() throws {
        let fixture = try makeFixture()
        fixture.task.status = .completed
        let sut = TaskAssistantViewModel()
        sut.pendingIntentSelection = TaskAssistantIntentSelection(
            task: fixture.task,
            selectedCats: [],
            completedForDate: nil,
            notes: nil
        )

        sut.chooseIntent(.open)

        let confirmation = try #require(sut.pendingConfirmation)
        #expect(sut.pendingIntentSelection == nil)
        guard case .open(let task) = confirmation.action else {
            Issue.record("Expected an open action.")
            return
        }
        #expect(task === fixture.task)
    }

    @Test
    func cancellingTaskDisambiguationKeepsEarlierMessages() throws {
        let fixture = try makeFixture()
        let sut = TaskAssistantViewModel()
        let choice = TaskAssistantTaskChoice(task: fixture.task, selectedCats: [])
        // The card carries its own heading, so no assistant bubble backs it: the trailing
        // assistant message belongs to an earlier turn and must survive a cancel.
        sut.messages = [TaskAssistantMessage(role: .assistant, text: "Earlier answer")]
        sut.pendingTaskDisambiguation = TaskAssistantTaskDisambiguation(
            message: "Found a few matching tasks — which one?",
            choices: [choice],
            completedForDate: nil,
            notes: nil
        )

        sut.cancelPendingAction()

        #expect(sut.pendingTaskDisambiguation == nil)
        #expect(sut.messages.map(\.text) == ["Earlier answer"])
    }

    @Test
    func ambiguousCompleteShowsTheQuestionOnlyOnTheCard() async throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let first = CareTask(title: "Water Refresh", category: .water)
        let second = CareTask(title: "Water Refresh", category: .water)
        container.mainContext.insert(first)
        container.mainContext.insert(second)
        try container.mainContext.save()

        let sut = TaskAssistantViewModel()
        sut.draftText = "complete Water Refresh"

        await sut.sendCurrentDraft(tasks: [first, second])

        let disambiguation = try #require(sut.pendingTaskDisambiguation)
        #expect(sut.messages.map(\.role) == [.user])
        #expect(sut.messages.contains { $0.text == disambiguation.message } == false)
    }

    @Test
    func cancellingIntentSelectionRemovesTheQuestionItAnswered() throws {
        let fixture = try makeFixture()
        let sut = TaskAssistantViewModel()
        sut.messages = [TaskAssistantMessage(role: .assistant, text: "What would you like to do?")]
        sut.pendingIntentSelection = TaskAssistantIntentSelection(
            task: fixture.task,
            selectedCats: [],
            completedForDate: nil,
            notes: nil
        )

        sut.cancelPendingAction()

        #expect(sut.pendingIntentSelection == nil)
        #expect(sut.messages.isEmpty)
    }

    @Test
    func revalidationClearsIntentSelectionForDeletedTask() throws {
        let fixture = try makeFixture()
        let sut = TaskAssistantViewModel()
        sut.messages = [TaskAssistantMessage(role: .assistant, text: "What would you like to do?")]
        sut.pendingIntentSelection = TaskAssistantIntentSelection(
            task: fixture.task,
            selectedCats: [],
            completedForDate: nil,
            notes: nil
        )

        sut.revalidatePendingActions(against: [])

        #expect(sut.pendingIntentSelection == nil)
        #expect(sut.messages.isEmpty)
    }

    @Test
    func revalidationKeepsOnlyTaskDisambiguationChoicesForAvailableTasks() throws {
        let fixture = try makeFixture()
        let deletedTask = CareTask(title: "Deleted Task", category: .general)
        fixture.container.mainContext.insert(deletedTask)
        try fixture.container.mainContext.save()
        let sut = TaskAssistantViewModel()
        sut.pendingTaskDisambiguation = TaskAssistantTaskDisambiguation(
            message: "Which task?",
            choices: [
                TaskAssistantTaskChoice(task: fixture.task, selectedCats: []),
                TaskAssistantTaskChoice(task: deletedTask, selectedCats: [])
            ],
            completedForDate: nil,
            notes: nil
        )

        fixture.container.mainContext.delete(deletedTask)
        try fixture.container.mainContext.save()
        sut.revalidatePendingActions(against: [fixture.task])

        let disambiguation = try #require(sut.pendingTaskDisambiguation)
        #expect(disambiguation.choices.count == 1)
        #expect(disambiguation.choices.first?.task === fixture.task)
    }

    @Test
    func revalidationClearsConfirmationForDeletedTask() throws {
        let fixture = try makeFixture()
        let sut = TaskAssistantViewModel()
        sut.messages = [TaskAssistantMessage(role: .assistant, text: "Open task?")]
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: fixture.task.title,
            message: "Open task?",
            action: .open(task: fixture.task)
        )

        fixture.container.mainContext.delete(fixture.task)
        try fixture.container.mainContext.save()
        sut.revalidatePendingActions(against: [])

        #expect(sut.pendingConfirmation == nil)
        #expect(sut.messages.isEmpty)
    }

    @Test
    func revalidationClearsCompletionForTaskCompletedElsewhere() throws {
        let fixture = try makeFixture()
        let sut = TaskAssistantViewModel()
        sut.messages = [TaskAssistantMessage(role: .assistant, text: "Complete task?")]
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: fixture.task.title,
            message: "Complete task?",
            action: .complete(task: fixture.task, completedForDate: nil, notes: nil, cats: [])
        )

        fixture.task.status = .completed
        fixture.task.updatedAt = Date()
        sut.revalidatePendingActions(against: [fixture.task])

        #expect(sut.pendingConfirmation == nil)
        #expect(sut.messages.isEmpty)
    }

    @Test
    func revalidationKeepsOnlyClarificationSuggestionsForAvailableTasks() throws {
        let fixture = try makeFixture()
        let deletedTask = CareTask(title: "Deleted Task", category: .general)
        fixture.container.mainContext.insert(deletedTask)
        try fixture.container.mainContext.save()
        let sut = TaskAssistantViewModel()
        sut.pendingClarification = TaskAssistantClarification(
            message: "Which task?",
            suggestions: [
                TaskAssistantSuggestion(
                    title: fixture.task.title,
                    subtitle: "Today",
                    action: .open(task: fixture.task)
                ),
                TaskAssistantSuggestion(
                    title: deletedTask.title,
                    subtitle: "Today",
                    action: .open(task: deletedTask)
                )
            ]
        )

        fixture.container.mainContext.delete(deletedTask)
        try fixture.container.mainContext.save()
        sut.revalidatePendingActions(against: [fixture.task])

        let clarification = try #require(sut.pendingClarification)
        #expect(clarification.suggestions.count == 1)
        #expect(clarification.suggestions.first?.task === fixture.task)
    }

    @Test
    func deniedSpeechPermissionKeepsDictationIdleAndExplainsHowToEnableIt() async {
        let speechService = FakeSpeechRecognitionService()
        speechService.grantsPermission = false
        let sut = TaskAssistantViewModel(speechService: speechService)

        await sut.startDictation()

        #expect(sut.isRecording == false)
        #expect(speechService.startCallCount == 0)
        #expect(sut.messages.last?.text == String(localized: .taskAssistantVoicePermissionDenied))
    }

    @Test(arguments: [
        SpeechRecognitionServiceError.recognizerUnavailable,
        SpeechRecognitionServiceError.audioEngineStartFailed
    ])
    func dictationStartupFailureRestoresIdleState(error: SpeechRecognitionServiceError) async {
        let speechService = FakeSpeechRecognitionService()
        speechService.startError = error
        let sut = TaskAssistantViewModel(speechService: speechService)

        await sut.startDictation()

        #expect(sut.isRecording == false)
        #expect(speechService.stopCallCount == 1)
        #expect(sut.messages.last?.text == String(localized: .taskAssistantVoiceUnavailable))
    }

    @Test
    func partialAndFinalTranscriptsUpdateDraftAndFinishRecording() async {
        let speechService = FakeSpeechRecognitionService()
        let sut = TaskAssistantViewModel(speechService: speechService)

        await sut.startDictation()
        speechService.emitTranscript("Feed", isFinal: false)

        #expect(sut.isRecording)
        #expect(sut.draftText == "Feed")

        speechService.emitTranscript("Feed Luna", isFinal: true)

        #expect(sut.isRecording == false)
        #expect(sut.draftText == "Feed Luna")
    }

    @Test
    func asynchronousRecognitionFailureRestoresIdleState() async {
        let speechService = FakeSpeechRecognitionService()
        let sut = TaskAssistantViewModel(speechService: speechService)

        await sut.startDictation()
        speechService.emitFailure()

        #expect(sut.isRecording == false)
        #expect(speechService.stopCallCount == 1)
        #expect(sut.messages.last?.text == String(localized: .taskAssistantVoiceUnavailable))
    }

    @Test
    func manualStopEndsActiveRecording() async {
        let speechService = FakeSpeechRecognitionService()
        let sut = TaskAssistantViewModel(speechService: speechService)

        await sut.startDictation()
        sut.stopDictation()

        #expect(sut.isRecording == false)
        #expect(speechService.stopCallCount == 1)
    }

    private func freshUserDefaults(cloudConsentGranted: Bool? = nil) -> UserDefaults {
        let defaults = UserDefaults(suiteName: "TaskAssistantViewModelTests.\(UUID().uuidString)")!
        if let cloudConsentGranted {
            defaults.set(cloudConsentGranted, forKey: SettingsPreferences.taskAssistantCloudConsentGrantedKey)
        }
        return defaults
    }

    /// The card was made while today was due; the task was then completed in the list, so tomorrow
    /// is due now. Confirm must not complete tomorrow, which nobody did.
    @Test
    func confirmingACompletionAfterTheTaskWasCompletedElsewhereRecordsNothing() async throws {
        let fixture = try makeDailyFixture()
        let sut = TaskAssistantViewModel(taskWriter: fixture.writer)
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: fixture.task.title,
            message: "Complete?",
            action: .complete(task: fixture.task, completedForDate: nil, notes: nil, cats: [])
        )
        try await fixture.writer.complete(fixture.task, with: CareTaskCompletionInput(), in: fixture.context)
        let nextSchedule = try #require(fixture.task.activeSchedule)

        _ = await sut.confirmPendingAction(in: fixture.context)

        #expect(fixture.task.completions.count == 1)
        #expect(fixture.task.activeSchedule?.id == nextSchedule.id)
        #expect(sut.messages.last?.style == .failure)
        #expect(sut.messages.last?.text == TaskActionError.occurrenceNotOpen.localizedDescription)
    }

    /// "I fed her yesterday" after yesterday was completed in the list: the day is not recorded twice.
    @Test
    func confirmingADayThatAlreadyHasACompletionRecordsNothing() async throws {
        let fixture = try makeDailyFixture()
        let completedDay = fixture.schedule.scheduledDate
        try await fixture.writer.complete(fixture.task, with: CareTaskCompletionInput(), in: fixture.context)
        let sut = TaskAssistantViewModel(taskWriter: fixture.writer)
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: fixture.task.title,
            message: "Complete?",
            action: .complete(task: fixture.task, completedForDate: completedDay, notes: nil, cats: [])
        )

        _ = await sut.confirmPendingAction(in: fixture.context)

        #expect(fixture.task.completions.count == 1)
        #expect(sut.messages.last?.style == .failure)
        // The same reason the chat gives when it declines to offer a card for such a day (#193).
        #expect(sut.messages.last?.text == CompletionDayRefusal.alreadyDone.message)
    }

    @Test
    func confirmingACompletionOfTheTaskAsShownRecordsIt() async throws {
        let fixture = try makeDailyFixture()
        let sut = TaskAssistantViewModel(taskWriter: fixture.writer)
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: fixture.task.title,
            message: "Complete?",
            action: .complete(task: fixture.task, completedForDate: nil, notes: nil, cats: [])
        )

        _ = await sut.confirmPendingAction(in: fixture.context)

        #expect(fixture.task.completions.count == 1)
        #expect(sut.messages.last?.style != .failure)
    }

    /// The detailed sheet carries the day the card was made for. The task is completed elsewhere while
    /// the sheet is open, so tomorrow is due now, and submitting the sheet must not complete tomorrow.
    ///
    /// The request is built by hand: `requiresDetailedCompletion` never returns true today (a
    /// multi-cat task with no chosen cats gets all its cats), so `confirmPendingAction` cannot open
    /// the sheet. The card-to-request copy of the day is one line there; this test covers the submit.
    @Test
    func theAssistantSheetRecordsNothingAfterTheTaskWasCompletedElsewhere() async throws {
        let fixture = try makeDailyFixture()
        let secondCat = Cat(name: "Mochi")
        fixture.context.insert(secondCat)
        fixture.task.assignedCats.append(secondCat)
        let today = Calendar.current.startOfDay(for: fixture.schedule.scheduledDate)
        let sut = TaskAssistantViewModel(taskWriter: fixture.writer)
        let request = TaskAssistantCompletionRequest(
            task: fixture.task,
            completedForDate: nil,
            initialNotes: nil,
            initialSelectedCats: fixture.task.assignedCats,
            expectedOccurrence: TaskActionService.openOccurrence(of: fixture.task)
        )
        sut.taskCompletionRequest = request
        #expect(request.expectedOccurrence == today)
        try await fixture.writer.complete(fixture.task, with: CareTaskCompletionInput(), in: fixture.context)
        let tomorrowsSchedule = try #require(fixture.task.activeSchedule)

        await #expect(throws: TaskActionError.occurrenceNotOpen) {
            try await sut.completeDetailedTask(
                task: request.task,
                selectedCats: request.initialSelectedCats,
                selectedCaregiver: nil,
                notes: nil,
                photos: nil,
                completedForDate: request.completedForDate,
                expectedOccurrence: request.expectedOccurrence,
                in: fixture.context
            )
        }

        #expect(fixture.task.completions.count == 1)
        #expect(fixture.task.activeSchedule?.id == tomorrowsSchedule.id)
        #expect(sut.messages.last?.style == .failure)
    }

    /// "I fed her yesterday" while today is open: yesterday is recorded and today stays due. This is
    /// the accepted side of the rule that an explicit day must not be after the open one.
    @Test
    func confirmingYesterdayWhileTodayIsOpenRecordsYesterdayAndKeepsTodayDue() async throws {
        let fixture = try makeDailyFixture()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: fixture.schedule.scheduledDate)
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
        let sut = TaskAssistantViewModel(taskWriter: fixture.writer)
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: fixture.task.title,
            message: "Complete?",
            action: .complete(task: fixture.task, completedForDate: yesterday, notes: nil, cats: [])
        )

        _ = await sut.confirmPendingAction(in: fixture.context)

        let completion = try #require(fixture.task.completions.first)
        #expect(fixture.task.completions.count == 1)
        #expect(completion.completedForDate == yesterday)
        #expect(TaskActionService.openOccurrence(of: fixture.task) == today)
        #expect(sut.messages.last?.style != .failure)
    }

    /// "I fed her yesterday at 9": the stated time is what gets stored, and it is not a fill-in.
    @Test
    func confirmingYesterdayAtAStatedTimeRecordsThatTime() async throws {
        let fixture = try makeDailyFixture()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: fixture.schedule.scheduledDate)
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
        let sut = TaskAssistantViewModel(taskWriter: fixture.writer)
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: fixture.task.title,
            message: "Complete?",
            action: .complete(
                task: fixture.task,
                completedForDate: yesterday,
                completedAtTime: TimeOfDay(hour: 9, minute: 0),
                notes: nil,
                cats: []
            )
        )

        _ = await sut.confirmPendingAction(in: fixture.context)

        let completion = try #require(fixture.task.completions.first)
        #expect(completion.completedAt == calendar.date(bySettingHour: 9, minute: 0, second: 0, of: yesterday))
        #expect(completion.completedForDate == yesterday)
        #expect(completion.isFillIn() == false)
        #expect(sut.messages.last?.style != .failure)
    }

    /// The time the cloud interpreter returns travels in the action to the stored completion.
    @Test
    func aTimeFromTheCloudInterpreterIsStoredOnTheCompletion() async throws {
        let fixture = try makeDailyFixture()
        let calendar = Calendar.current
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date())))
        let cloudInterpreter = FakeTaskAssistantCloudInterpreter()
        cloudInterpreter.result = .success(.confirmation(
            TaskAssistantConfirmation(
                title: fixture.task.title,
                message: "Complete?",
                action: .complete(
                    task: fixture.task,
                    completedForDate: yesterday,
                    completedAtTime: TimeOfDay(hour: 21, minute: 30),
                    notes: nil,
                    cats: []
                )
            )
        ))
        let sut = TaskAssistantViewModel(
            cloudInterpreter: cloudInterpreter,
            taskWriter: fixture.writer,
            userDefaults: freshUserDefaults(cloudConsentGranted: true)
        )
        // An order the local rules cannot place: only such text may bring a done card from the AI.
        sut.draftText = "complete it please"

        await sut.sendCurrentDraft(tasks: [fixture.task])
        let confirmation = try #require(sut.pendingConfirmation)
        guard case .complete(_, _, let completedAtTime, _, _) = confirmation.action else {
            Issue.record("Expected a completion action from the cloud tier.")
            return
        }
        #expect(completedAtTime == TimeOfDay(hour: 21, minute: 30))
        _ = await sut.confirmPendingAction(in: fixture.context)

        let completion = try #require(fixture.task.completions.first)
        #expect(completion.completedAt == calendar.date(bySettingHour: 21, minute: 30, second: 0, of: yesterday))
    }

    /// A time stated before the task was chosen survives the "which task?" and "what to do?" steps.
    @Test
    func aStatedTimeSurvivesTaskAndIntentSelection() throws {
        let fixture = try makeFixture()
        // A task that has existed a while, so "yesterday" is inside its life.
        fixture.task.createdAt = try #require(Calendar.current.date(byAdding: .day, value: -30, to: Date()))
        let yesterday = try #require(Calendar.current.date(byAdding: .day, value: -1, to: Date()))
        let sut = TaskAssistantViewModel()
        let choice = TaskAssistantTaskChoice(task: fixture.task, selectedCats: [])
        sut.pendingTaskDisambiguation = TaskAssistantTaskDisambiguation(
            message: "Which one?",
            choices: [choice],
            completedForDate: yesterday,
            completedAtTime: TimeOfDay(hour: 9, minute: 0),
            notes: nil
        )

        sut.chooseTaskChoice(choice)
        #expect(sut.pendingIntentSelection?.completedAtTime == TimeOfDay(hour: 9, minute: 0))
        sut.chooseIntent(.complete)

        let confirmation = try #require(sut.pendingConfirmation)
        guard case .complete(_, let completedForDate, let completedAtTime, _, _) = confirmation.action else {
            Issue.record("Expected a completion action.")
            return
        }
        #expect(completedForDate == yesterday)
        #expect(completedAtTime == TimeOfDay(hour: 9, minute: 0))
    }

    /// "Yesterday" for a task created today: Whiskers says why at once instead of offering a card whose
    /// Confirm would fail with the generic alert.
    @Test
    func aNamedDayTheRulesRefuseGetsTheReasonInsteadOfAConfirmationCard() async throws {
        let fixture = try makeDailyFixture()
        fixture.task.createdAt = Date()
        let calendar = Calendar.current
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date())))
        let cloudInterpreter = FakeTaskAssistantCloudInterpreter()
        cloudInterpreter.result = .success(.confirmation(
            TaskAssistantConfirmation(
                title: fixture.task.title,
                message: "Complete?",
                action: .complete(task: fixture.task, completedForDate: yesterday, notes: nil, cats: [])
            )
        ))
        let sut = TaskAssistantViewModel(
            cloudInterpreter: cloudInterpreter,
            taskWriter: fixture.writer,
            userDefaults: freshUserDefaults(cloudConsentGranted: true)
        )
        // An order the local rules cannot place: only such text may bring a done card from the AI.
        sut.draftText = "complete it please"

        await sut.sendCurrentDraft(tasks: [fixture.task])

        #expect(sut.pendingConfirmation == nil)
        #expect(sut.messages.last?.style == .failure)
        #expect(sut.messages.last?.text == CompletionDayRefusal.beforeTaskExisted.message)
        #expect(fixture.task.completions.isEmpty)
    }

    /// The same check runs when the card comes from the "what to do?" step.
    @Test
    func theIntentStepAlsoRefusesARefusedDayWithItsReason() throws {
        let fixture = try makeFixture()
        fixture.task.createdAt = Date()
        let calendar = Calendar.current
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())))
        let sut = TaskAssistantViewModel()
        sut.pendingIntentSelection = TaskAssistantIntentSelection(
            task: fixture.task,
            selectedCats: [],
            completedForDate: tomorrow,
            completedAtTime: nil,
            notes: nil
        )

        sut.chooseIntent(.complete)

        #expect(sut.pendingConfirmation == nil)
        #expect(sut.messages.last?.style == .failure)
        #expect(sut.messages.last?.text == CompletionDayRefusal.dayAfterToday.message)
    }

    /// "I fed her today" while yesterday is open: the card names today. Yesterday is then recorded
    /// elsewhere, so today becomes the open day. Confirming is accepted: a card that names a day does
    /// not pin the open day it was made with.
    @Test
    func confirmingANamedDayAfterTheOpenDayMovedMeanwhileIsAccepted() async throws {
        let fixture = try makeDailyFixture()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
        fixture.schedule.scheduledDate = yesterday
        let sut = TaskAssistantViewModel(taskWriter: fixture.writer)
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: fixture.task.title,
            message: "Complete?",
            action: .complete(task: fixture.task, completedForDate: today, notes: nil, cats: [])
        )
        try await fixture.writer.complete(fixture.task, with: CareTaskCompletionInput(), in: fixture.context)

        _ = await sut.confirmPendingAction(in: fixture.context)

        #expect(Set(fixture.task.completions.map(\.completedForDate)) == [yesterday, today])
        #expect(sut.messages.last?.style != .failure)
    }

    // MARK: - Questions and a day that is already done

    /// A question asks; it does not report care, so it gets no completion card (#193).
    @Test(arguments: [
        "Luna beslendi mi?",
        "Luna beslendi mi",
        "Luna ne zaman beslendi?",
        "Luna'yı besledim mi?",
        "was Luna fed?",
        "was Luna fed",
        "when was Luna fed?",
        "Luna'yı kim besledi",
        "Luna kaçta beslendi",
        "Luna kaç kez beslendi",
        "Luna'yı beslemiş miyim",
        "Luna'yı besledin misin",
        "Luna'yı beslemiş miyiz",
        "were the cats fed",
        "are the cats fed",
        "does Luna get fed"
    ])
    func aQuestionOffersNoCompletionCard(text: String) async throws {
        let fixture = try makeDailyFixture()
        let sut = TaskAssistantViewModel(taskWriter: fixture.writer)
        sut.draftText = text

        await sut.sendCurrentDraft(tasks: [fixture.task])

        // A question may still get an open card ("kaç" holds "aç", open), never a completion one.
        let offered = [sut.pendingConfirmation?.action].compactMap(\.self)
            + (sut.pendingClarification?.suggestions.map(\.action) ?? [])
        let offersCompletion = offered.contains { action in
            if case .complete = action { true } else { false }
        }
        #expect(offersCompletion == false)
    }

    /// Words that only look like a question's: "bir kaç" (a few), and "are" past the first word.
    @Test(arguments: ["Luna'yı bir kaç kez besledim", "I fed Luna and we are done"])
    func aReportThatOnlyLooksLikeAQuestionStillGetsItsCard(text: String) async throws {
        let fixture = try makeDailyFixture()
        let sut = TaskAssistantViewModel(taskWriter: fixture.writer)
        sut.draftText = text

        await sut.sendCurrentDraft(tasks: [fixture.task])

        #expect(sut.pendingConfirmation != nil)
    }

    /// The AI fallback must not turn a question into a completion card either.
    @Test
    func aCloudCompletionForAQuestionIsDropped() async throws {
        let fixture = try makeDailyFixture()
        let cloudInterpreter = FakeTaskAssistantCloudInterpreter()
        cloudInterpreter.result = .success(.confirmation(TaskAssistantConfirmation(
            title: "Complete",
            message: "Complete?",
            action: .complete(task: fixture.task, completedForDate: nil, notes: nil, cats: [])
        )))
        let sut = TaskAssistantViewModel(
            cloudInterpreter: cloudInterpreter,
            userDefaults: freshUserDefaults(cloudConsentGranted: true)
        )
        sut.draftText = "did the little one get anything?"

        await sut.sendCurrentDraft(tasks: [fixture.task])

        #expect(cloudInterpreter.callCount == 1)
        #expect(sut.pendingConfirmation == nil)
    }

    /// Today is done, so the open day is tomorrow. A card saying "today" would record tomorrow.
    @Test(arguments: ["Luna'yı besledim", "Luna beslendi", "I fed Luna"])
    func reportingCareForADoneTodayOffersNoCardAndSaysItIsDone(text: String) async throws {
        let fixture = try makeDailyFixture()
        try await fixture.writer.complete(fixture.task, with: CareTaskCompletionInput(), in: fixture.context)
        let sut = TaskAssistantViewModel(taskWriter: fixture.writer)
        sut.draftText = text

        await sut.sendCurrentDraft(tasks: [fixture.task])

        #expect(sut.pendingConfirmation == nil)
        #expect(sut.messages.last?.text == String(localized: .taskAssistantAlreadyDoneToday))
        #expect(fixture.task.completions.count == 1)
    }

    /// The same through "what do you want to do with it?" and its Complete button.
    @Test
    func choosingCompleteForADoneTodayOffersNoCard() async throws {
        let fixture = try makeDailyFixture()
        try await fixture.writer.complete(fixture.task, with: CareTaskCompletionInput(), in: fixture.context)
        let sut = TaskAssistantViewModel(taskWriter: fixture.writer)
        sut.pendingIntentSelection = TaskAssistantIntentSelection(
            task: fixture.task, selectedCats: [], completedForDate: nil, notes: nil
        )

        sut.chooseIntent(.complete)

        #expect(sut.pendingConfirmation == nil)
        #expect(sut.messages.last?.text == String(localized: .taskAssistantAlreadyDoneToday))
    }

    @Test
    func reportingCareForADoneOneTimeTaskSaysItIsDone() async throws {
        let fixture = try makeDailyFixture()
        fixture.schedule.frequency = .once
        try await fixture.writer.complete(fixture.task, with: CareTaskCompletionInput(), in: fixture.context)
        let sut = TaskAssistantViewModel(taskWriter: fixture.writer)
        sut.draftText = "I fed Luna"

        await sut.sendCurrentDraft(tasks: [fixture.task])

        #expect(sut.pendingConfirmation == nil)
        #expect(sut.messages.last?.text == String(localized: .taskAssistantAlreadyDoneToday))
    }

    /// Twice a day is two tasks. With the morning one done, the card is for the evening one, today.
    @Test
    func withOneOfTwoDailyFeedingsDoneTheCardRecordsTheOtherToday() async throws {
        let fixture = try makeDailyFixture()
        let today = Calendar.current.startOfDay(for: Date())
        let evening = CareTask(title: "Feed Luna", category: .feeding)
        evening.createdAt = fixture.task.createdAt
        let schedule = CareTaskSchedule(scheduledDate: today, frequency: .daily, frequencyInterval: 1)
        schedule.task = evening
        evening.schedules = [schedule]
        fixture.context.insert(evening)
        fixture.context.insert(schedule)
        evening.assignedCats = fixture.task.assignedCats
        try fixture.context.save()
        try await fixture.writer.complete(fixture.task, with: CareTaskCompletionInput(), in: fixture.context)
        let sut = TaskAssistantViewModel(taskWriter: fixture.writer)
        sut.draftText = "I fed Luna"

        await sut.sendCurrentDraft(tasks: [fixture.task, evening])
        _ = await sut.confirmPendingAction(in: fixture.context)

        #expect(fixture.task.completions.count == 1)
        #expect(evening.completions.map(\.completedForDate) == [today])
    }

    /// A late task stays recordable, and its card names the late day, not "today".
    @Test
    func aLateTasksCardNamesTheDayItRecords() async throws {
        let fixture = try makeDailyFixture()
        let calendar = Calendar.current
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date())))
        fixture.schedule.scheduledDate = yesterday
        try fixture.context.save()
        let sut = TaskAssistantViewModel(taskWriter: fixture.writer)
        sut.draftText = "I fed Luna"

        await sut.sendCurrentDraft(tasks: [fixture.task])

        let card = try #require(sut.pendingConfirmation)
        #expect(card.message == String(localized: .taskAssistantConfirmCompletionMessage(
            "Feed Luna", "Luna", yesterday.formatted(date: .abbreviated, time: .omitted)
        )))
        _ = await sut.confirmPendingAction(in: fixture.context)
        #expect(fixture.task.completions.map(\.completedForDate) == [yesterday])
    }

    /// A card made before midnight said "today". Confirmed after it, that would record yesterday
    /// unsaid, so the card comes back naming the day, and only its Confirm records.
    @Test
    func aCardConfirmedOnALaterDayIsShownAgainWithItsDate() async throws {
        let fixture = try makeDailyFixture()
        let calendar = Calendar.current
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date())))
        fixture.schedule.scheduledDate = yesterday
        try fixture.context.save()
        let sut = TaskAssistantViewModel(taskWriter: fixture.writer)
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: "Complete",
            message: "Complete Feed Luna today?",
            action: .complete(task: fixture.task, completedForDate: nil, notes: nil, cats: []),
            madeAt: yesterday
        )

        _ = await sut.confirmPendingAction(in: fixture.context)

        let dated = String(localized: .taskAssistantConfirmCompletionMessage(
            "Feed Luna", "Luna", yesterday.formatted(date: .abbreviated, time: .omitted)
        ))
        #expect(fixture.task.completions.isEmpty)
        #expect(sut.pendingConfirmation?.message == dated)
        #expect(sut.messages.last?.text == dated)

        _ = await sut.confirmPendingAction(in: fixture.context)

        #expect(fixture.task.completions.map(\.completedForDate) == [yesterday])
    }

    /// The card's day was completed elsewhere before the late Confirm: refused as before, not shown
    /// again for the next day.
    @Test
    func aLateConfirmAfterTheDayWasCompletedElsewhereIsRefused() async throws {
        let fixture = try makeDailyFixture()
        let calendar = Calendar.current
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date())))
        fixture.schedule.scheduledDate = yesterday
        try fixture.context.save()
        let sut = TaskAssistantViewModel(taskWriter: fixture.writer)
        sut.pendingConfirmation = TaskAssistantConfirmation(
            title: "Complete",
            message: "Complete Feed Luna today?",
            action: .complete(task: fixture.task, completedForDate: nil, notes: nil, cats: []),
            madeAt: yesterday
        )
        try await fixture.writer.complete(fixture.task, with: CareTaskCompletionInput(), in: fixture.context)

        _ = await sut.confirmPendingAction(in: fixture.context)

        #expect(sut.pendingConfirmation == nil)
        #expect(sut.messages.last?.text == TaskActionError.occurrenceNotOpen.localizedDescription)
        #expect(fixture.task.completions.count == 1)
    }

    private func makeDailyFixture() throws -> (
        container: ModelContainer,
        context: ModelContext,
        task: CareTask,
        schedule: CareTaskSchedule,
        writer: CareTaskWriter
    ) {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let cat = Cat(name: "Luna")
        let caregiver = Caregiver(name: "Primary Caregiver", role: .primary)
        let task = CareTask(title: "Feed Luna", category: .feeding)
        // A task that has existed a while, so "yesterday" is inside its life (#163).
        task.createdAt = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        let schedule = CareTaskSchedule(
            scheduledDate: Calendar.current.startOfDay(for: Date()),
            frequency: .daily,
            frequencyInterval: 1
        )
        task.assignedCats = [cat]
        task.assignedCaregiver = caregiver
        schedule.task = task
        task.schedules = [schedule]
        context.insert(cat)
        context.insert(caregiver)
        context.insert(task)
        context.insert(schedule)
        try context.save()
        return (container, context, task, schedule, CareTaskWriter(scheduler: NotificationSchedulerSpy()))
    }

    private func makeFixture() throws -> (container: ModelContainer, task: CareTask) {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext

        let cat = Cat(name: "Luna")
        let task = CareTask(title: "Feed Luna", category: .feeding)
        task.assignedCats = [cat]

        context.insert(cat)
        context.insert(task)
        try context.save()

        return (container, task)
    }

    // MARK: - Create a task flow

    @Test
    func beginTaskCreationStartsAtNameStepAndAsksForName() throws {
        let fixture = try makeCatFixture()
        let sut = TaskAssistantViewModel()

        sut.beginTaskCreation(cats: [fixture.cat])

        #expect(sut.taskCreationSession?.step == .name)
        #expect(sut.messages.last?.role == .assistant)
        #expect(sut.messages.last?.text == String(localized: .taskAssistantCreateAskName))
    }

    @Test
    func submittingNameAdvancesToCatsWhenCatsExist() throws {
        let fixture = try makeCatFixture()
        let sut = TaskAssistantViewModel()
        sut.beginTaskCreation(cats: [fixture.cat])

        sut.submitCreationName("Brush Luna")

        #expect(sut.taskCreationSession?.title == "Brush Luna")
        #expect(sut.taskCreationSession?.step == .cats)
    }

    @Test
    func nameStepSkipsCatsWhenNoCatsExist() throws {
        let sut = TaskAssistantViewModel()
        sut.beginTaskCreation(cats: [])

        sut.submitCreationName("Buy litter")

        #expect(sut.taskCreationSession?.step == .category)
    }

    @Test
    func typingDuringAChipStepNudgesInsteadOfAdvancing() async throws {
        let fixture = try makeCatFixture()
        let sut = TaskAssistantViewModel()
        sut.beginTaskCreation(cats: [fixture.cat])
        sut.submitCreationName("Brush Luna")  // now on .cats (a chip step)

        sut.draftText = "daily"
        await sut.sendCurrentDraft(tasks: [])

        #expect(sut.taskCreationSession?.step == .cats)
        #expect(sut.messages.last?.text == String(localized: .taskAssistantCreatePickOption))
    }

    @Test
    func walkingEveryStepBuildsTheExpectedDraft() throws {
        let fixture = try makeCatFixture()
        let sut = TaskAssistantViewModel()

        sut.beginTaskCreation(cats: [fixture.cat])
        sut.submitCreationName("Brush Luna")
        sut.toggleCreationCat(fixture.cat)
        sut.confirmCreationCats()
        sut.selectCreationCategory(.grooming)
        sut.selectCreationFrequency(.daily)
        sut.selectCreationTime(.morning)

        let session = try #require(sut.taskCreationSession)
        #expect(session.step == .confirm)
        let draft = session.makeDraft()
        #expect(draft.title == "Brush Luna")
        #expect(draft.assignedCats.map(\.id) == [fixture.cat.id])
        #expect(draft.category == .grooming)
        #expect(draft.frequency == .daily)
        #expect(draft.scheduledTime != nil)
        #expect(draft.reminderMinutes == 0)
    }

    @Test
    func confirmTaskCreationPersistsTaskAndClearsSession() async throws {
        let fixture = try makeCatFixture()
        let sut = TaskAssistantViewModel()

        sut.beginTaskCreation(cats: [fixture.cat])
        sut.submitCreationName("Brush Luna")
        sut.toggleCreationCat(fixture.cat)
        sut.confirmCreationCats()
        sut.selectCreationCategory(.grooming)
        sut.selectCreationFrequency(.daily)
        sut.selectCreationTime(.morning)

        await sut.confirmTaskCreation(in: fixture.container.mainContext, existingCaregivers: [])

        #expect(sut.taskCreationSession == nil)
        #expect(sut.messages.last?.text == String(localized: .taskAssistantCreateSuccess("Brush Luna")))

        let tasks = try fixture.container.mainContext.fetch(FetchDescriptor<CareTask>())
        let created = try #require(tasks.first(where: { $0.title == "Brush Luna" }))
        #expect(created.category == .grooming)
        #expect(created.assignedCats.map(\.id) == [fixture.cat.id])
        let schedule = try #require(created.schedules.first)
        #expect(schedule.frequency == .daily)
        #expect(schedule.scheduledTime != nil)
        #expect(schedule.reminderMinutes == 0)
    }

    @Test
    func confirmTaskCreationWorksWithNoCats() async throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let sut = TaskAssistantViewModel()

        sut.beginTaskCreation(cats: [])
        sut.submitCreationName("Buy litter")   // skips cats → category
        sut.selectCreationCategory(.litter)
        sut.selectCreationFrequency(.once)
        sut.selectCreationTime(.none)

        await sut.confirmTaskCreation(in: container.mainContext, existingCaregivers: [])

        let tasks = try container.mainContext.fetch(FetchDescriptor<CareTask>())
        let created = try #require(tasks.first(where: { $0.title == "Buy litter" }))
        #expect(created.assignedCats.isEmpty)
        #expect(created.schedules.first?.frequency == .once)
        #expect(created.schedules.first?.scheduledTime == nil)
        #expect(created.schedules.first?.reminderMinutes == nil)
    }

    @Test
    func cancelTaskCreationClearsSession() throws {
        let fixture = try makeCatFixture()
        let sut = TaskAssistantViewModel()
        sut.beginTaskCreation(cats: [fixture.cat])

        sut.cancelTaskCreation()

        #expect(sut.taskCreationSession == nil)
    }

    @Test
    func endChatClearsCreationSession() throws {
        let fixture = try makeCatFixture()
        let sut = TaskAssistantViewModel()
        sut.beginTaskCreation(cats: [fixture.cat])

        sut.endChat()

        #expect(sut.taskCreationSession == nil)
        #expect(sut.messages.isEmpty)
    }

    private func makeCatFixture() throws -> (container: ModelContainer, cat: Cat) {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext

        let cat = Cat(name: "Luna")
        context.insert(cat)
        try context.save()

        return (container, cat)
    }
}
