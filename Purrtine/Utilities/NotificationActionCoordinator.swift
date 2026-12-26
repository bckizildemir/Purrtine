import Foundation
import SwiftData
import UserNotifications

enum NotificationActionCommand: Equatable, Sendable {
    case complete
    case snooze(minutes: Int)
    case snoozeUntil(ReminderSnoozeMoment)

    init?(identifier: String) {
        switch identifier {
        case "COMPLETE_ACTION":
            self = .complete
        case "REMIND_10MIN":
            self = .snooze(minutes: 10)
        case "REMIND_30MIN", "POSTPONE_ACTION":
            self = .snooze(minutes: 30)
        case "REMIND_1HOUR":
            self = .snooze(minutes: 60)
        case "REMIND_EVENING":
            self = .snoozeUntil(.thisEvening)
        case "REMIND_TOMORROW":
            self = .snoozeUntil(.tomorrowMorning)
        case "REMIND_MORNING":
            self = .snoozeUntil(.nextMorning)
        default:
            return nil
        }
    }
}

struct NotificationActionResult: Equatable, Sendable {
    let didPerformAction: Bool
}

/// Why a reminder's Complete recorded nothing, as far as the caregiver needs to know.
enum CompletionRefusalNoticeReason: Equatable, Sendable {
    case alreadyDone
    case notDue
    case noCaregiver
    /// The tap could not be carried out: the data store did not open, or the write failed.
    /// `title` names the tapped notification: see `NotificationManager.notSavedTitle`.
    case notSaved(title: String)
}

/// Tells the caregiver that a reminder's Complete was refused and nothing was recorded (#141).
@MainActor
protocol CompletionRefusalNoticePosting {
    func postCompletionNotRecordedNotice(forTaskId taskId: UUID, reason: CompletionRefusalNoticeReason) async
}

/// Posts nothing: for launches that must not touch the real notification center.
@MainActor
struct SilentCompletionRefusalNotice: CompletionRefusalNoticePosting {
    func postCompletionNotRecordedNotice(forTaskId taskId: UUID, reason: CompletionRefusalNoticeReason) async {}
}

@MainActor
final class NotificationActionCoordinator {
    private let modelContainer: ModelContainer
    private let taskWriter: any CareTaskWriting
    private let refusalNotice: CompletionRefusalNoticePosting

    init(
        modelContainer: ModelContainer,
        taskWriter: any CareTaskWriting,
        refusalNotice: CompletionRefusalNoticePosting
    ) {
        self.modelContainer = modelContainer
        self.taskWriter = taskWriter
        self.refusalNotice = refusalNotice
    }

    func handle(
        _ action: NotificationActionCommand,
        taskId: UUID,
        occurrence: Date? = nil,
        alertTitle: String = ""
    ) async -> NotificationActionResult {
        let context = ModelContext(modelContainer)

        do {
            switch action {
            case .complete:
                let task = try fetchTask(taskId, in: context)
                let input = TaskActionService.reminderCompletionInput(for: task, occurrence: occurrence)
                try await taskWriter.complete(task, with: input, in: context)
            case .snooze(let minutes):
                try await snooze(taskId, minutes: minutes, occurrence: occurrence, in: context)
            case .snoozeUntil(let moment):
                try await snooze(taskId, minutes: moment.minutes(from: Date()), occurrence: occurrence, in: context)
            }

            return NotificationActionResult(didPerformAction: true)
        } catch let error as CareTaskRemindersOutOfSyncError {
            // The completion committed; only its reminders are stale, and the next resync rebuilds
            // them. Reporting failure here would invite a second completion of the same occurrence.
            print("❌ Reminders stale after notification action for task \(taskId): \(error.localizedDescription)")
            return NotificationActionResult(didPerformAction: true)
        } catch let error as TaskActionError where action == .complete
            && (error == .occurrenceNotOpen || error == .caregiverUnavailable) {
            // The tap did nothing, and the lock screen would show nothing: say so (#141, #239).
            await refusalNotice.postCompletionNotRecordedNotice(
                forTaskId: taskId,
                reason: error == .occurrenceNotOpen
                    ? refusalReason(taskId, occurrence: occurrence, in: context)
                    : .noCaregiver
            )
            return NotificationActionResult(didPerformAction: false)
        } catch {
            print("❌ Failed to handle notification action for task \(taskId): \(error.localizedDescription)")
            // A `TaskActionError` is a tap with nothing to do (the task is gone, the day is done).
            // Anything else lost what the caregiver asked for.
            if error is TaskActionError == false, error is CancellationError == false {
                await refusalNotice.postCompletionNotRecordedNotice(
                    forTaskId: taskId,
                    reason: .notSaved(title: alertTitle)
                )
            }
            return NotificationActionResult(didPerformAction: false)
        }
    }

    /// No await before the writer reads the task's snooze generation: a completion landing in between
    /// would be missed (#142). The scheduler checks the permission itself and throws, which `handle`
    /// reports as no action.
    private func snooze(_ taskId: UUID, minutes: Int, occurrence: Date?, in context: ModelContext) async throws {
        try await taskWriter.snooze(try fetchTask(taskId, in: context), minutes: minutes, occurrence: occurrence)
    }

    private func refusalReason(
        _ taskId: UUID,
        occurrence: Date?,
        in context: ModelContext
    ) -> CompletionRefusalNoticeReason {
        guard let occurrence,
              let task = try? fetchTask(taskId, in: context),
              TaskCalendarDerivation.hasCompletion(for: task, on: occurrence, calendar: .current) else {
            return .notDue
        }
        return .alreadyDone
    }

    private func fetchTask(_ taskId: UUID, in context: ModelContext) throws -> CareTask {
        guard let task = try TaskActionService.fetchTask(taskId, in: context) else {
            throw TaskActionError.taskNotFound
        }
        return task
    }
}
