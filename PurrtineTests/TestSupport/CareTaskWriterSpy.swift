import Foundation
import SwiftData
@testable import Purrtine

/// Records what a view model asked the writer to do and does nothing else. The postcondition itself
/// is covered by `CareTaskWriterTests` against a real store; suites that use this spy assert only
/// that the right write was requested for the right task. `completeError`, `deleteError` and
/// `refreshError`, when set, are thrown after the request is recorded, the way the writer throws
/// after its commit.
final class CareTaskWriterSpy: CareTaskWriting {
    var completeError: (any Error)?
    var deleteError: (any Error)?
    var refreshError: (any Error)?
    var snoozeError: (any Error)?

    private(set) var savedTasks: [CareTask] = []
    private(set) var deletedTaskIds: [UUID] = []
    private(set) var completions: [(task: CareTask, input: CareTaskCompletionInput)] = []
    private(set) var snoozes: [(task: CareTask, minutes: Int)] = []
    private(set) var snoozeOccurrences: [Date?] = []
    private(set) var refreshedTaskIds: [[UUID]] = []
    private(set) var cancelledSnoozeTaskIds: [[UUID]] = []

    func save(_ task: CareTask, in context: ModelContext) async throws {
        savedTasks.append(task)
    }

    func delete(_ task: CareTask, in context: ModelContext) async throws {
        deletedTaskIds.append(task.id)
        if let deleteError {
            throw deleteError
        }
    }

    func complete(
        _ task: CareTask,
        with input: CareTaskCompletionInput,
        in context: ModelContext
    ) async throws {
        completions.append((task, input))
        if let completeError {
            throw completeError
        }
    }

    func snooze(_ task: CareTask, minutes: Int, occurrence: Date?) async throws {
        snoozes.append((task, minutes))
        snoozeOccurrences.append(occurrence)
        if let snoozeError {
            throw snoozeError
        }
    }

    func cancelSnoozes(forTaskIds taskIds: [UUID]) async {
        cancelledSnoozeTaskIds.append(taskIds)
    }

    func refreshReminders(for taskIds: [UUID], in context: ModelContext) async throws {
        refreshedTaskIds.append(taskIds)
        if let refreshError {
            throw refreshError
        }
    }
}
