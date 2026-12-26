import Foundation
import SwiftUI
import UserNotifications

// MARK: - Notification Categories
enum NotificationCategory: String, CaseIterable {
    case taskReminder = "TASK_REMINDER"
    case taskOverdue = "TASK_OVERDUE"
    case taskUpcoming = "TASK_UPCOMING"
    case medicationCritical = "MEDICATION_CRITICAL"

    /// The category without a part of the day. Urgent medication always uses it. The others keep it
    /// registered for reminders delivered before the parts existed.
    var identifier: String { rawValue }

    /// The category of a reminder that fires in `dayPart`. Urgent medication is offered short delays
    /// only, never "tomorrow".
    func identifier(for dayPart: ReminderDayPart) -> String {
        self == .medicationCritical ? identifier : "\(rawValue)_\(dayPart.rawValue)"
    }

    /// Everything to register with iOS: identifier and buttons.
    static var registrations: [(identifier: String, actions: [UNNotificationAction])] {
        allCases.map { ($0.identifier, fixedDelayActions) }
            + allCases.filter { $0 != .medicationCritical }.flatMap { category in
                ReminderDayPart.allCases.map { (category.identifier(for: $0), actions(for: $0)) }
            }
    }

    private static var complete: UNNotificationAction {
        action("COMPLETE_ACTION", String(localized: .notificationActionComplete))
    }

    private static var in30Minutes: UNNotificationAction {
        action("REMIND_30MIN", String(localized: .notificationActionRemind30Min))
    }

    private static var in1Hour: UNNotificationAction {
        action("REMIND_1HOUR", String(localized: .notificationActionRemind1Hour))
    }

    private static var fixedDelayActions: [UNNotificationAction] {
        [
            complete,
            action("REMIND_10MIN", String(localized: .notificationActionRemind10Min)),
            in30Minutes,
            in1Hour
        ]
    }

    private static func actions(for dayPart: ReminderDayPart) -> [UNNotificationAction] {
        let tomorrow = action("REMIND_TOMORROW", String(localized: .notificationActionRemindTomorrow))
        switch dayPart {
        case .day:
            return [
                complete,
                in1Hour,
                action("REMIND_EVENING", String(localized: .notificationActionRemindEvening)),
                tomorrow
            ]
        case .evening:
            return [complete, in30Minutes, in1Hour, tomorrow]
        case .night:
            return [
                complete,
                in30Minutes,
                in1Hour,
                action("REMIND_MORNING", String(localized: .notificationActionRemindMorning))
            ]
        }
    }

    private static func action(_ identifier: String, _ title: String) -> UNNotificationAction {
        UNNotificationAction(identifier: identifier, title: title, options: [])
    }
}

// MARK: - Notification Settings
nonisolated struct NotificationSettings: Codable, Equatable, Sendable {
    var isEnabled: Bool = true
    var overdueReminderDelayMinutes: Int? = 60
    var criticalTasksOnly: Bool = false
    var soundEnabled: Bool = true
    var badgeEnabled: Bool = true
    var showTaskDetails: Bool = true
    
    // Category specific settings
    var enabledCategories: Set<CareTaskCategory> = Set(CareTaskCategory.allCases)
    
    static let `default` = NotificationSettings()
}

// MARK: - Notification Schedule Info
struct NotificationScheduleInfo: Sendable {
    let scheduleId: UUID
    let taskId: UUID
    let taskTitle: String
    let taskDescription: String?
    let catNames: String
    let category: CareTaskCategory
    let iconName: String
    let priority: CareTaskPriority
    let scheduledDate: Date
    let scheduledTime: Date?
    let frequency: CareTaskFrequency
    let frequencyInterval: Int
    let endDate: Date?
    let customDays: [Int]?
    let reminderMinutes: Int?
    /// A snooze only: the due date of the reminder it postpones, written to its content as
    /// `NotificationManager.occurrenceDateKey` so its Complete action completes that day (#141).
    var occurrenceDate: Date?
}

enum NotificationDelayError: Error, Equatable {
    case invalidMinutes
}

#if DEBUG
/// Failure injected by the `-fail-notification-schedule` UI-test launch argument.
///
/// It exists so the UI tests can reach the failure alerts that `disablesRealNotifications`
/// otherwise makes unreachable. It is compiled into Debug builds only, and
/// `AppLaunchConfiguration.failsNotificationSchedule` gates it on `-ui-testing` on top of that, so
/// a release build cannot reach it at all.
enum NotificationTestFailure: Error, Equatable {
    case injectedByUITest
}
#endif

enum NotificationSchedulingEligibility {
    static func allows(
        info: NotificationScheduleInfo,
        settings: NotificationSettings,
        authorizationStatus: UNAuthorizationStatus
    ) -> Bool {
        settings.isEnabled
            && authorizationStatus.allowsReminderConfiguration
            && (info.reminderMinutes ?? -1) >= 0
            && (settings.criticalTasksOnly == false || info.priority == .urgent)
            && settings.enabledCategories.contains(info.category)
    }
}

// MARK: - Notification Manager
@MainActor
@Observable
final class NotificationManager:
    NSObject,
    TaskNotificationScheduling,
    CompletionRefusalNoticePosting,
    NotificationResyncing
{
    nonisolated static let shared: NotificationManager = MainActor.assumeIsolated {
        NotificationManager()
    }

    var authorizationStatus: UNAuthorizationStatus = .notDetermined
    var settings: NotificationSettings
    var actionCoordinator: NotificationActionCoordinator?

    /// How far past its first occurrence a recurring series may materialize reminders.
    /// See `calculateReminderOccurrences(for:offsetMinutes:now:)`.
    private static let schedulingHorizonMonths = 12
    /// A snooze and a scheduled alert of one task this close together are one alert. Five
    /// minutes, because "1 hour" tapped a few minutes after the reminder would otherwise ring again
    /// right after the 60-minute follow-up.
    private static let sameAlertWindow: TimeInterval = 5 * 60
    /// How many notifications iOS keeps pending.
    private static let pendingLimit = 64
    /// `userInfo` key of a snooze's fire time: a time-interval trigger cannot say it later.
    private static let snoozeFireDateKey = "snoozeFireDate"
    /// `userInfo` key of a snooze's creation stamp, kept when it took over another's identifier.
    private static let snoozeStampKey = "snoozeStamp"
    /// `userInfo` key of the day whose alert a snooze of an earlier day stands in for.
    private static let coveredDayKey = "coveredDay"

    private let notificationCenter: any UserNotificationCenterClient
    private let settingsStore: NotificationSettingsStore
    private var badgeSyncToken = UUID()
    /// Every snooze cancel per task, so a snooze add already in flight can tell its day was finished
    /// or its task deleted. See `cancelSnoozedNotifications`.
    /// Readable for tests, which wait on a new entry; only this type writes it.
    private(set) var snoozeCancellations: [UUID: [SnoozeCancellation]] = [:]
    /// The order of the snooze taps, and per task and day the newest one that was scheduled.
    private var snoozeTapCount = 0
    private var newestScheduledSnoozeTap: [SnoozeDay: Int] = [:]
    /// The newest snooze add or cancel; the next one waits for it. See `inSnoozeQueue`.
    private var snoozeQueueTail: Task<Void, any Error>?
    /// The one test a resync and a snooze add both use: the app's switch is on and iOS allows reminders.
    private var areRemindersOn: Bool {
        settings.isEnabled && authorizationStatus.allowsReminderConfiguration
    }
    /// The hook that `requestFullReminderResync()` calls. `PurrtineApp` points it at
    /// `NotificationResyncCoordinator.scheduleResync()`, which rebuilds every care-task reminder from
    /// the store. Call `requestFullReminderResync()` rather than this directly.
    var onFullResyncRequested: (@MainActor () -> Void)?
    /// The hook that `resyncAllCareTaskReminders()` awaits. `PurrtineApp` points it at
    /// `NotificationResyncCoordinator.resync()`, which waits for the newest pass. Without it — in a
    /// preview, which has no coordinator and must not schedule — the resync does nothing.
    var onFullResyncAwaited: (@MainActor () async throws -> Void)?

    private override init() {
        self.notificationCenter = SystemUserNotificationCenterClient()
        self.settingsStore = NotificationSettingsStore()
        self.settings = settingsStore.load()
        super.init()
        setupNotificationCategories()
        notificationCenter.delegate = self
    }

    init(
        notificationCenter: any UserNotificationCenterClient,
        settingsStore: NotificationSettingsStore? = nil
    ) {
        self.notificationCenter = notificationCenter
        let resolvedSettingsStore = settingsStore ?? NotificationSettingsStore()
        self.settingsStore = resolvedSettingsStore
        self.settings = resolvedSettingsStore.load()
        super.init()
        setupNotificationCategories()
        self.notificationCenter.delegate = self
    }

    // MARK: - SF Symbol to Emoji Mapping
    private func emojiForCategory(_ category: CareTaskCategory) -> String {
        switch category {
        case .feeding:
            return "🍽️"
        case .water:
            return "💧"
        case .medication:
            return "💊"
        case .grooming:
            return "✂️"
        case .health:
            return "❤️"
        case .exercise:
            return "🎾"
        case .litter:
            return "🚽"
        case .vet:
            return "🏥"
        case .general:
            return "📝"
        }
    }
    
    // MARK: - Setup
    private func setupNotificationCategories() {
        let categories = NotificationCategory.registrations.map { registration in
            UNNotificationCategory(
                identifier: registration.identifier,
                actions: registration.actions,
                intentIdentifiers: [],
                options: [.customDismissAction, .allowInCarPlay]
            )
        }

        notificationCenter.setNotificationCategories(Set(categories))
    }

    // MARK: - Permission Management
    func requestPermission() async -> Bool {
        if AppLaunchConfiguration.current.disablesRealNotifications {
            authorizationStatus = .denied
            return false
        }

        do {
            let granted = try await notificationCenter.requestAuthorization(
                options: [.alert, .badge, .sound, .providesAppNotificationSettings]
            )

            authorizationStatus = granted ? .authorized : .denied
            if granted { requestFullReminderResync() }

            return granted
        } catch {
            debugLog("Notification permission error: \(error)")
            authorizationStatus = .denied
            return false
        }
    }

    func checkAuthorizationStatus() async {
        if await updateAuthorizationStatus() {
            requestFullReminderResync()
        }
    }

    /// App activation: recount the badge, refresh the permission, then top up the reminders.
    /// Reminders that fired since the last pass freed their slots, and nothing else refills them
    /// until a task or setting changes. One request covers a permission change too, and
    /// `NotificationResyncCoordinator` coalesces back-to-back activations.
    func handleAppActivation() async {
        await syncBadgeCountIfNeededOnActivation()
        await updateAuthorizationStatus()
        requestFullReminderResync()
    }

    /// Reads the permission from the system. Returns whether reminder access changed.
    @discardableResult
    private func updateAuthorizationStatus() async -> Bool {
        let previousStatus = authorizationStatus
        if AppLaunchConfiguration.current.disablesRealNotifications {
            authorizationStatus = .denied
            return false
        }

        authorizationStatus = await notificationCenter.authorizationStatus()
        return previousStatus.allowsReminderConfiguration != authorizationStatus.allowsReminderConfiguration
    }

    func refreshAuthorizationStatusFromSystem() async -> UNAuthorizationStatus {
        let status = await notificationCenter.authorizationStatus()
        let didChangeAccess = authorizationStatus.allowsReminderConfiguration != status.allowsReminderConfiguration
        authorizationStatus = status
        if didChangeAccess { requestFullReminderResync() }
        return status
    }

    @discardableResult
    func applySettings(_ settings: NotificationSettings) -> NotificationSettingsMonitoringCommand {
        self.settings = settings
        settingsStore.save(settings)

        if settings.badgeEnabled {
            Task {
                await self.syncBadgeCount()
            }
        } else {
            clearBadge()
        }

        requestFullReminderResync()
        return NotificationSettingsApplication.monitoringCommand(for: settings, authorizationStatus: authorizationStatus)
    }

    /// Asks for one full resync, which rebuilds every care-task reminder from the store. Settings
    /// and permission changes ask for one, and so does any caller that knows some reminders went
    /// stale after a save.
    func requestFullReminderResync() {
        onFullResyncRequested?()
    }

    // MARK: - CareTask Notifications

    /// The writer's entry point: one full capped resync, awaited. See `onFullResyncAwaited`.
    func resyncAllCareTaskReminders() async throws {
        guard let onFullResyncAwaited else {
            // Only a preview may run without the hook. Anywhere else every writer verb would report
            // success with no resync behind it, which is the failure this assertion makes loud.
            assert(
                AppLaunchConfiguration.current.isRunningForPreviews,
                "NotificationManager.onFullResyncAwaited is not wired; reminders were not resynced"
            )
            return
        }
        try await onFullResyncAwaited()
    }

    /// Removes the pending snoozes of `taskId` that `cancellation` covers. The writer calls it when a
    /// day is completed or the task is deleted: the full resync leaves snoozes alone, so a snooze for
    /// a finished day would otherwise still fire and invite a second completion.
    ///
    /// A snooze whose add is still in flight (it awaits the permission check) is covered too: the
    /// cancel is recorded at once, so that add sees it and stands down, and it waits its turn in the
    /// snooze queue behind any add already past its checks.
    func cancelSnoozedNotifications(forTaskId taskId: UUID, _ cancellation: SnoozeCancellation) async {
        snoozeCancellations[taskId, default: []].append(cancellation)
        if AppLaunchConfiguration.current.disablesRealNotifications {
            // The debug store keeps no day, so its snooze counts as one for the open day.
            if cancellation.covers(nil) {
                await NotificationDebugStore.shared.removePendingNotifications(forTaskId: taskId)
            }
            return
        }

        try? await inSnoozeQueue { [notificationCenter] in
            let snoozes = await notificationCenter.pendingNotificationRequests()
                .filter { Self.isSnooze($0) && $0.content.userInfo["taskId"] as? String == taskId.uuidString }
                .filter { cancellation.covers(Self.occurrenceDay(of: $0)) }
            guard snoozes.isEmpty == false else { return }
            notificationCenter.removePendingNotificationRequests(withIdentifiers: snoozes.map(\.identifier))
            // A removed snooze may have kept a scheduled alert out, and not every caller resyncs
            // (a delete whose save failed).
            if snoozes.contains(where: { Self.snoozeFireDate(of: $0) != nil }) {
                self.requestFullReminderResync()
            }
        }
    }

    /// What one snooze stands for: a task has at most one pending per day.
    private struct SnoozeDay: Hashable {
        let taskId: String
        let day: Date?

        init(taskId: String?, occurrence: Date?) {
            self.taskId = taskId ?? ""
            day = occurrence.map { Calendar.current.startOfDay(for: $0) }
        }

        init(_ request: UNNotificationRequest) {
            self.init(
                taskId: request.content.userInfo["taskId"] as? String,
                occurrence: NotificationManager.occurrenceDay(of: request)
            )
        }
    }

    /// A pending snooze with a fire time, as a selection pass sees it.
    private struct TimedSnooze {
        let day: SnoozeDay
        let fireDate: Date
        /// Its text says that the day it rings on is open too.
        let saysFireDayIsOpen: Bool
    }

    /// Whether a pending snooze is the alert of a scheduled reminder or follow-up, which then stays
    /// out, within `sameAlertWindow`. For another day of the task that holds only for the day the
    /// snooze rings on, because its text can name that one: "tomorrow" lands on the next day's
    /// reminder, one alert rings for both, and each day stays open on its own. A day put off to a
    /// later day also loses its "overdue" follow-up.
    private static func snooze(
        of snoozeDay: SnoozeDay,
        firingAt snoozeDate: Date,
        standsInFor alertDay: SnoozeDay,
        firingAt alertDate: Date,
        isFollowUp: Bool
    ) -> Bool {
        guard snoozeDay.taskId == alertDay.taskId else { return false }
        let isClose = abs(snoozeDate.timeIntervalSince(alertDate)) <= sameAlertWindow
        guard snoozeDay == alertDay else {
            return isClose && alertDay.day == Calendar.current.startOfDay(for: snoozeDate)
        }
        return isClose || (isFollowUp && careDay(of: snoozeDate) > careDay(of: alertDate))
    }

    /// The day `date` belongs to for a caregiver: the hours before `ReminderDayPart.dayStartHour` are
    /// still the night before, so a short snooze past midnight is not "tomorrow".
    static func careDay(of date: Date, calendar: Calendar = .current) -> Date {
        let day = calendar.startOfDay(for: date)
        // By the clock, not by hours elapsed: the night the clock jumps is an hour short or long.
        guard calendar.component(.hour, from: date) < ReminderDayPart.dayStartHour else { return day }
        return calendar.date(byAdding: .day, value: -1, to: day) ?? day
    }

    /// Adds or takes away the line that says `day` is open too, always the last line of the body.
    private static func setOpenDay(_ day: Date?, in content: UNMutableNotificationContent) {
        if content.userInfo[coveredDayKey] != nil, let end = content.body.lastIndex(of: "\n") {
            content.body = String(content.body[..<end])
        }
        content.userInfo[coveredDayKey] = day?.timeIntervalSince1970
        if day != nil {
            content.body += "\n" + String(localized: .notificationSnoozeTodayOpenToo)
        }
    }

    private static func snoozeFireDate(of request: UNNotificationRequest) -> Date? {
        (request.content.userInfo[snoozeFireDateKey] as? Double).map(Date.init(timeIntervalSince1970:))
    }

    private static func occurrenceDay(of request: UNNotificationRequest) -> Date? {
        (request.content.userInfo[occurrenceDateKey] as? Double).map(Date.init(timeIntervalSince1970:))
    }

    /// Runs `work` after every earlier snooze add or cancel has finished, so a cancel can never run
    /// between another snooze's pending read and its add.
    private func inSnoozeQueue(_ work: @escaping @MainActor () async throws -> Void) async throws {
        let previous = snoozeQueueTail
        let task = Task { @MainActor in
            _ = await previous?.result
            try await work()
        }
        snoozeQueueTail = task
        try await task.value
    }

    /// Makes the pending care-task reminders match `infos`: every active schedule in the store.
    ///
    /// It builds every candidate reminder, keeps the `CareTaskReminderSelection.limit` soonest, and
    /// applies the result as a diff: it removes the care-task requests that are no longer selected and
    /// adds the selected ones that are missing or changed. Debug test requests are never touched, and
    /// snoozes only when reminders are off or their task has no active schedule in `infos` any more.
    /// With reminders turned off (settings or permission) nothing is selected, so the diff removes
    /// every care-task reminder and every snooze — that wipe is intended: the caregiver asked for
    /// silence.
    ///
    /// The "open the app" nudge rides the same diff: when the 59 limit, a series' own cap, or the
    /// scheduling horizon cut any reminders short, one nudge request is wanted (see
    /// `CareTaskReminderSelection.nudgeFireDate`); otherwise a pending one is removed.
    ///
    /// Throws when a request cannot be added, and `CancellationError` when cancelled. A cancelled pass
    /// can stop between adds; that stays safe because every cancellation comes from
    /// `NotificationResyncCoordinator.scheduleResync()`, which runs a successor pass over the whole set.
    func resyncCareTaskNotifications(with infos: [NotificationScheduleInfo]) async throws {
        #if DEBUG
        // UI-test-only; see `failsNotificationSchedule`. Checked before the stub's early return
        // below, which would otherwise leave nothing to throw.
        if AppLaunchConfiguration.current.failsNotificationSchedule {
            throw NotificationTestFailure.injectedByUITest
        }
        #endif
        guard AppLaunchConfiguration.current.disablesRealNotifications == false else { return }
        // A pass that runs before the first permission read — a cold launch from a notification
        // action — would otherwise read "not determined" as "reminders off" and wipe the whole set.
        if authorizationStatus == .notDetermined {
            await updateAuthorizationStatus()
        }
        try Task.checkCancellation()

        let remindersOn = areRemindersOn
        // A snooze is kept only while reminders are on and its task still has an active schedule in
        // the store. Every delete path ends in a full resync, so this is what removes the snooze of
        // a deleted task, including a delete that lands later (#142).
        let liveTaskIds = Set(infos.map { $0.taskId.uuidString })
        let pendingRequests = await notificationCenter.pendingNotificationRequests()
        let pendingCareTaskRequests = pendingRequests
            .filter {
                Self.isCareTaskReminder($0) || Self.isNudge($0)
                    || (Self.isSnooze($0)
                        && (remindersOn == false
                            || liveTaskIds.contains($0.content.userInfo["taskId"] as? String ?? "") == false))
            }
        try Task.checkCancellation()

        let now = Date()
        // Before anything is left out: what each snooze stands for may have changed since its tap.
        let (snoozes, rewriteFailure) = remindersOn
            ? try await refreshedSnoozes(for: infos, now: now)
            : ([], nil)
        try Task.checkCancellation()
        let pass = remindersOn
            ? selectedReminderCandidates(for: infos, now: now, snoozes: snoozes)
            : ReminderSelectionPass(selected: [], candidateCount: 0, cutSeriesEnds: [])
        var wantedRequests = pass.selected.map(reminderRequest(for:))
        // The nudge shares the diff: an unchanged one is kept, a moved one replaced in place under
        // its fixed identifier, and one that is no longer wanted falls into `staleIds`.
        if let nudgeDate = CareTaskReminderSelection.nudgeFireDate(
            selected: pass.selected,
            candidateCount: pass.candidateCount,
            cutSeriesEnds: pass.cutSeriesEnds,
            now: now
        ) {
            wantedRequests.append(nudgeRequest(firedAt: nudgeDate))
        }
        let wantedIds = Set(wantedRequests.map(\.identifier))
        let staleIds = pendingCareTaskRequests.map(\.identifier).filter { wantedIds.contains($0) == false }
        if staleIds.isEmpty == false {
            notificationCenter.removePendingNotificationRequests(withIdentifiers: staleIds)
        }

        let pendingById = Dictionary(
            pendingCareTaskRequests.map { ($0.identifier, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var addedCount = 0
        for request in wantedRequests {
            if let pending = pendingById[request.identifier], Self.isUnchanged(pending, comparedWith: request) {
                continue
            }
            try Task.checkCancellation()
            // An add with a pending identifier replaces that request, so a changed reminder is
            // updated in place.
            try await notificationCenter.add(request)
            addedCount += 1
        }
        debugLog(
            "Reminder resync: \(wantedRequests.count) selected, \(staleIds.count) removed, \(addedCount) added"
        )
        // Thrown only now, so the alerts kept beside a wrong line are in. The next pass tries again.
        if let rewriteFailure {
            throw rewriteFailure
        }
    }

    /// What one selection pass produced, with what the nudge needs to know about cuts.
    private struct ReminderSelectionPass {
        let selected: [CareTaskReminderCandidate]
        /// Candidates before the limit; more than `selected.count` means the limit cut the set.
        let candidateCount: Int
        /// The last produced reminder's fire date of each series that was cut short.
        let cutSeriesEnds: [Date]
    }

    /// The requests a resync wants pending: the soonest reminders across every eligible schedule.
    private func selectedReminderCandidates(
        for infos: [NotificationScheduleInfo],
        now: Date,
        snoozes: [TimedSnooze]
    ) -> ReminderSelectionPass {
        var candidates: [CareTaskReminderCandidate] = []
        var cutSeriesEnds: [Date] = []
        for info in eligible(infos) {
            let series = reminderCandidates(for: info, now: now)
            candidates += series.candidates.filter { candidate in
                let day = SnoozeDay(taskId: info.taskId.uuidString, occurrence: candidate.occurrenceDate)
                return snoozes.contains {
                    ($0.day == day || $0.saysFireDayIsOpen) && Self.snooze(
                        of: $0.day,
                        firingAt: $0.fireDate,
                        standsInFor: day,
                        firingAt: candidate.fireDate,
                        isFollowUp: candidate.isOverdue
                    )
                } == false
            }
            if let cutEnd = series.cutEnd {
                cutSeriesEnds.append(cutEnd)
            }
        }

        return ReminderSelectionPass(
            selected: CareTaskReminderSelection.soonest(candidates),
            candidateCount: candidates.count,
            cutSeriesEnds: cutSeriesEnds
        )
    }

    private func eligible(_ infos: [NotificationScheduleInfo]) -> [NotificationScheduleInfo] {
        infos.filter {
            NotificationSchedulingEligibility.allows(
                info: $0,
                settings: settings,
                authorizationStatus: authorizationStatus
            )
        }
    }

    /// The pending snoozes, each with the line about another open day brought in line with the
    /// schedules of now: an edit or a time-zone change can move that day onto a snooze or off it. A
    /// snooze that cannot be written again counts as saying nothing, so that day keeps its own alert,
    /// and the failure is handed back for the pass to throw.
    private func refreshedSnoozes(
        for infos: [NotificationScheduleInfo],
        now: Date
    ) async throws -> ([TimedSnooze], (any Error)?) {
        var refreshed: [TimedSnooze] = []
        var failure: (any Error)?
        // In the queue, so a snooze that is being cancelled is never written back.
        try await inSnoozeQueue { [notificationCenter] in
            // An alert that is just past was still the snooze's.
            let earlier = now.addingTimeInterval(-Self.sameAlertWindow)
            let snoozes = await notificationCenter.pendingNotificationRequests().filter(Self.isSnooze)
            guard snoozes.isEmpty == false else { return }
            // Only a snoozed task's alerts can matter, so with no snooze nothing is built.
            let snoozedTasks = Set(snoozes.compactMap { $0.content.userInfo["taskId"] as? String })
            let alerts = self.eligible(infos)
                .filter { snoozedTasks.contains($0.taskId.uuidString) }
                .flatMap { self.reminderCandidates(for: $0, now: earlier).candidates }
            for request in snoozes {
                guard let fireDate = Self.snoozeFireDate(of: request) else { continue }
                let day = SnoozeDay(request)
                let fireDay = Calendar.current.startOfDay(for: fireDate)
                let standsForFireDay = alerts.contains { alert in
                    let alertDay = SnoozeDay(taskId: alert.info.taskId.uuidString, occurrence: alert.occurrenceDate)
                    return alertDay != day && Self.snooze(
                        of: day,
                        firingAt: fireDate,
                        standsInFor: alertDay,
                        firingAt: alert.fireDate,
                        isFollowUp: alert.isOverdue
                    )
                }
                var says = request.content.userInfo[Self.coveredDayKey] != nil
                if says != standsForFireDay {
                    let openDay = standsForFireDay ? fireDay : nil
                    do {
                        says = try await self.rewrite(request, firingAt: fireDate, openDay: openDay)
                            && standsForFireDay
                    } catch {
                        failure = error
                        says = false
                    }
                }
                refreshed.append(TimedSnooze(day: day, fireDate: fireDate, saysFireDayIsOpen: says))
            }
        }
        return (refreshed, failure)
    }

    /// Replaces a pending snooze with the same one under new text. Returns whether it did.
    private func rewrite(
        _ snooze: UNNotificationRequest,
        firingAt fireDate: Date,
        openDay: Date?
    ) async throws -> Bool {
        let interval = fireDate.timeIntervalSinceNow
        guard interval > 0, let content = snooze.content.mutableCopy() as? UNMutableNotificationContent else {
            return false
        }
        Self.setOpenDay(openDay, in: content)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        try await notificationCenter.add(
            UNNotificationRequest(identifier: snooze.identifier, content: content, trigger: trigger)
        )
        return true
    }

    /// Puts snoozes taken out to make room back, each for the time it was to ring.
    private func putBack(_ snoozes: [UNNotificationRequest]) async {
        for snooze in snoozes {
            var trigger = snooze.trigger
            // Added again as it is, an interval trigger would start its count over.
            // One whose time passed while it was out rings at once.
            if let interval = Self.snoozeFireDate(of: snooze)?.timeIntervalSinceNow {
                trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(interval, 1), repeats: false)
            }
            do {
                try await notificationCenter.add(
                    UNNotificationRequest(identifier: snooze.identifier, content: snooze.content, trigger: trigger)
                )
            } catch {
                debugLog("Could not put back snooze \(snooze.identifier): \(error.localizedDescription)")
            }
        }
    }

    private func reminderRequest(for candidate: CareTaskReminderCandidate) -> UNNotificationRequest {
        UNNotificationRequest(
            identifier: candidate.identifier,
            content: createNotificationContent(
                for: candidate.info,
                firingAt: candidate.fireDate,
                isOverdue: candidate.isOverdue,
                occurrenceDate: candidate.occurrenceDate
            ),
            trigger: calendarTrigger(firedAt: candidate.fireDate)
        )
    }

    /// The single "open the app" request. It carries no `taskId`, so a tap opens the app and nothing
    /// else: `didReceive` has no task to route to and just completes.
    private func nudgeRequest(firedAt fireDate: Date) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = String(localized: .notificationNudgeTitle)
        content.body = String(localized: .notificationNudgeBody)
        content.sound = settings.soundEnabled ? .default : nil
        content.badge = badgeNumber
        return UNNotificationRequest(
            identifier: Self.nudgeIdentifier,
            content: content,
            trigger: calendarTrigger(firedAt: fireDate)
        )
    }

    private func calendarTrigger(firedAt fireDate: Date) -> UNCalendarNotificationTrigger {
        UNCalendarNotificationTrigger(
            dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate),
            repeats: false
        )
    }

    /// Every reminder `info` could schedule: one per upcoming occurrence, plus an overdue follow-up
    /// for each occurrence already due whose follow-up is still ahead and for the next one. An identifier names its occurrence by due date rather than by
    /// position, so it stays the same while earlier occurrences pass.
    private func reminderCandidates(
        for info: NotificationScheduleInfo,
        now: Date
    ) -> (candidates: [CareTaskReminderCandidate], cutEnd: Date?) {
        let identifierPrefix = "\(info.taskId.uuidString)_\(info.scheduleId.uuidString)"
        let series = calculateReminderOccurrences(for: info, offsetMinutes: info.reminderMinutes ?? 0, now: now)
        var candidates = series.occurrences
            .map { occurrence in
                CareTaskReminderCandidate(
                    identifier: "\(identifierPrefix)_\(Int(occurrence.dueDate.timeIntervalSince1970))",
                    fireDate: occurrence.fireDate,
                    info: info,
                    isOverdue: false,
                    occurrenceDate: occurrence.dueDate
                )
            }

        if let delay = settings.overdueReminderDelayMinutes, delay > 0,
           delay.multipliedReportingOverflow(by: 60).overflow == false {
            // Looking back by the delay keeps the follow-up of a day that is already due while its
            // follow-up is still ahead: opening the app must not cancel it. The list ends with the
            // next day not yet due, so that one has its follow-up too without another resync.
            for occurrence in calculateReminderOccurrences(for: info, offsetMinutes: -delay, now: now).occurrences {
                candidates.append(
                    CareTaskReminderCandidate(
                        identifier: "\(identifierPrefix)_overdue_\(Int(occurrence.dueDate.timeIntervalSince1970))",
                        fireDate: occurrence.fireDate,
                        info: info,
                        isOverdue: true,
                        occurrenceDate: occurrence.dueDate
                    )
                )
                if occurrence.dueDate > now { break }
            }
        }
        return (candidates, series.cutEnd)
    }

    /// A pending request the resync owns: it carries a task, and it is neither a snooze nor a debug
    /// test notification, both of which sit outside the reminder budget.
    private static func isCareTaskReminder(_ request: UNNotificationRequest) -> Bool {
        let userInfo = request.content.userInfo
        return userInfo["taskId"] != nil
            && request.identifier.hasPrefix("snooze_") == false
            && userInfo["testNotification"] as? Bool != true
    }

    /// Stable identifier of the one nudge request, so a resync replaces it instead of adding another.
    static let nudgeIdentifier = "app_open_nudge"

    /// The pending "open the app" nudge, which the resync owns like a reminder.
    private static func isNudge(_ request: UNNotificationRequest) -> Bool {
        request.identifier == nudgeIdentifier
    }

    /// A pending snooze for a task, as `scheduleSnoozedNotification` names it.
    private static func isSnooze(_ request: UNNotificationRequest) -> Bool {
        request.identifier.hasPrefix("snooze_") && request.content.userInfo["taskId"] != nil
    }

    /// Whether `pending` already says and fires what `wanted` does, so re-adding it would change
    /// nothing.
    private static func isUnchanged(
        _ pending: UNNotificationRequest,
        comparedWith wanted: UNNotificationRequest
    ) -> Bool {
        guard let pendingTrigger = pending.trigger as? UNCalendarNotificationTrigger,
              let wantedTrigger = wanted.trigger as? UNCalendarNotificationTrigger,
              pendingTrigger.dateComponents == wantedTrigger.dateComponents else { return false }
        let old = pending.content
        let new = wanted.content
        return old.title == new.title
            && old.subtitle == new.subtitle
            && old.body == new.body
            && old.categoryIdentifier == new.categoryIdentifier
            && old.threadIdentifier == new.threadIdentifier
            && old.badge == new.badge
            && (old.sound == nil) == (new.sound == nil)
            && NSDictionary(dictionary: old.userInfo).isEqual(to: new.userInfo)
    }

    /// `userInfo` key of the due date a reminder was made for (seconds since 1970), so its Complete
    /// action completes that occurrence and no other.
    nonisolated static let occurrenceDateKey = "occurrenceDate"

    private func createNotificationContent(
        for info: NotificationScheduleInfo,
        firingAt fireDate: Date,
        isOverdue: Bool = false,
        occurrenceDate: Date? = nil
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        if settings.showTaskDetails {
            let categoryEmoji = emojiForCategory(info.category)
            content.title = isOverdue ? "⚠️ \(String(localized: .notificationOverdueTitle))" : "\(categoryEmoji) \(String(localized: .notificationReminderTitle))"
            content.body = "\(info.taskTitle)\n🐱 \(info.catNames)"
        } else {
            content.title = String(localized: isOverdue ? .notificationOverdueGenericTitle : .notificationReminderGenericTitle)
            content.body = String(localized: .notificationGenericBody)
        }
        if settings.showTaskDetails, let description = info.taskDescription, !description.isEmpty {
            content.subtitle = description
        }
        content.sound = settings.soundEnabled ? .default : nil
        content.badge = badgeNumber
        content.threadIdentifier = info.taskId.uuidString

        // Use proper category identifier to enable notification actions
        let notificationCategory: NotificationCategory
        if info.priority == .urgent && info.category == .medication {
            notificationCategory = .medicationCritical
        } else if isOverdue {
            notificationCategory = .taskOverdue
        } else {
            notificationCategory = .taskReminder
        }
        content.categoryIdentifier = notificationCategory.identifier(for: ReminderDayPart(containing: fireDate))

        if settings.showTaskDetails {
            content.userInfo = [
                "taskId": info.taskId.uuidString,
                "taskTitle": info.taskTitle,
                "categoryIcon": info.iconName,
                "category": info.category.rawValue,
                "priority": info.priority.rawValue,
                "catNames": info.catNames
            ]
        } else {
            content.userInfo = ["taskId": info.taskId.uuidString]
        }
        if let occurrenceDate {
            content.userInfo[Self.occurrenceDateKey] = occurrenceDate.timeIntervalSince1970
        }
        return content
    }

    /// One upcoming occurrence of a series and the moment its reminder fires.
    private struct ReminderOccurrence {
        let dueDate: Date
        let fireDate: Date
    }

    /// The occurrences one series produced, and where something cut it short.
    private struct ReminderOccurrenceSeries {
        let occurrences: [ReminderOccurrence]
        /// Fire date of the last produced reminder when something stopped the series while it goes
        /// on — its own cap or the scheduling horizon; `nil` when it ended on its own.
        let cutEnd: Date?

        static let empty = ReminderOccurrenceSeries(occurrences: [], cutEnd: nil)
    }

    private func calculateReminderOccurrences(
        for info: NotificationScheduleInfo,
        offsetMinutes: Int,
        now: Date
    ) -> ReminderOccurrenceSeries {
        let calendar = Calendar.current
        var baseDate = info.scheduledDate
        if let scheduledTime = info.scheduledTime {
            let timeComponents = calendar.dateComponents([.hour, .minute], from: scheduledTime)
            baseDate = calendar.date(bySettingHour: timeComponents.hour ?? 0, minute: timeComponents.minute ?? 0, second: 0, of: baseDate) ?? baseDate
        }
        guard let occurrenceThreshold = calendar.date(
            byAdding: .minute,
            value: offsetMinutes,
            to: now
        ) else {
            return .empty
        }

        let schedule = CareTaskSchedule(
            scheduledDate: baseDate,
            frequency: info.frequency,
            frequencyInterval: info.frequencyInterval,
            endDate: info.endDate,
            customDays: info.customDays
        )
        let maximumCount: Int
        switch info.frequency {
        case .once:
            maximumCount = 1
        case .daily:
            maximumCount = 30
        case .weekly, .biweekly:
            maximumCount = 12
        case .monthly:
            maximumCount = 6
        case .custom:
            maximumCount = 20
        }

        var occurrences: [ReminderOccurrence] = []
        var occurrence = schedule.nextOccurrence(from: occurrenceThreshold, calendar: calendar)
        // Bound how far the materialized series may span. iOS keeps only the 64 soonest pending
        // requests per app, and this whole set is rebuilt on every resync, so occurrences decades
        // out only crowd out nearer ones without ever being delivered as planned. The repeat sheet
        // allows intervals up to 99 years (`.year` maps to `monthly` × 12), which otherwise placed
        // the six monthly slots centuries apart. Measured from the first occurrence rather than
        // from now, so a legitimately far-future series still gets its leading reminder.
        let horizon = occurrence.flatMap {
            calendar.date(byAdding: .month, value: Self.schedulingHorizonMonths, to: $0)
        }
        var stoppedByHorizon = false
        while let dueDate = occurrence, occurrences.count < maximumCount {
            if let horizon, dueDate > horizon {
                stoppedByHorizon = true
                break
            }
            guard let reminderDate = calendar.date(
                byAdding: .minute,
                value: -offsetMinutes,
                to: dueDate
            ) else {
                break
            }
            if reminderDate > now {
                occurrences.append(ReminderOccurrence(dueDate: dueDate, fireDate: reminderDate))
            }
            occurrence = schedule.followingOccurrence(after: dueDate, calendar: calendar)
        }

        // The loop leaves `occurrence` on the next one it did not take: when the count cap ended it
        // and one exists, the series was cut short. A natural end is not a cut.
        let isCutByCap = occurrences.count == maximumCount && occurrence != nil
        // A horizon stop is a cut too (#93): the series goes on, but nothing past the horizon is
        // scheduled, so reminders would stop silently once the last produced one fires. It counts
        // only when the pass produced more than one reminder: with a single one — an interval longer
        // than the horizon — opening the app cannot schedule more either, so the nudge would only
        // fire before that lone reminder.
        let isCutByHorizon = stoppedByHorizon && occurrences.count > 1
        let cutEnd = isCutByCap || isCutByHorizon ? occurrences.last?.fireDate : nil
        return ReminderOccurrenceSeries(occurrences: occurrences, cutEnd: cutEnd)
    }

    // MARK: - Quick Actions
    func scheduleSnoozedNotification(for info: NotificationScheduleInfo, delayMinutes: Int) async throws {
        let (delaySeconds, didOverflow) = delayMinutes.multipliedReportingOverflow(by: 60)
        guard delayMinutes > 0, didOverflow == false else {
            throw NotificationDelayError.invalidMinutes
        }
        let delayInterval = TimeInterval(delaySeconds)

        if AppLaunchConfiguration.current.disablesRealNotifications {
            await NotificationDebugStore.shared.recordPendingNotification(
                id: "debug_snooze_\(info.taskId.uuidString)",
                taskId: info.taskId,
                taskTitle: info.taskTitle,
                body: info.catNames,
                scheduledDate: info.scheduledDate
            )
            return
        }

        // Read before the first await: a cancel made while the permission check is open and covering
        // this snooze's day means the day was finished or the task deleted.
        snoozeTapCount += 1
        let tap = snoozeTapCount
        let snoozeDay = SnoozeDay(taskId: info.taskId.uuidString, occurrence: info.occurrenceDate)
        let seenCancellations = snoozeCancellations[info.taskId, default: []].count
        let isCurrent = {
            self.snoozeCancellations[info.taskId, default: []]
                .dropFirst(seenCancellations)
                .contains { $0.covers(info.occurrenceDate) } == false
        }

        let refreshedStatus = await refreshAuthorizationStatusFromSystem()
        guard refreshedStatus == .authorized || refreshedStatus == .provisional || refreshedStatus == .ephemeral else {
            throw NotificationSchedulingError.unauthorized
        }
        // A finished occurrence stands down silently. Reminders off means silence too, but the caller
        // is told, so the assistant does not report a postponement that was never scheduled.
        guard isCurrent() else { return }
        guard areRemindersOn else { throw NotificationSchedulingError.remindersOff }

        let requestedDate = Date().addingTimeInterval(delayInterval)
        let identifier = "snooze_\(info.taskId.uuidString)_\(Int(Date().timeIntervalSince1970 * 1_000))"
        var wasScheduled = false
        var madeRoom = false
        let schedule: @MainActor () async throws -> Void = { [notificationCenter, taskTitle = info.taskTitle] in
            guard isCurrent() else { return }
            guard self.areRemindersOn else { throw NotificationSchedulingError.remindersOff }
            // A later tap for the same day was scheduled first: it wins.
            guard tap > self.newestScheduledSnoozeTap[snoozeDay, default: 0] else { return }
            // Four snoozes fit beside 59 reminders and the nudge in iOS's 64 slots; a fifth replaces
            // the oldest, because iOS would otherwise drop the furthest reminder.
            let pending = await notificationCenter.pendingNotificationRequests()
            let pendingSnoozes = pending
                .filter { Self.isSnooze($0) && $0.identifier != identifier }
                .sorted { Self.snoozeCreationStamp($0) < Self.snoozeCreationStamp($1) }
            // Re-check after the read: a snooze that is dropped here must not have cost another task
            // its reminder.
            guard isCurrent() else { return }
            guard self.areRemindersOn else { throw NotificationSchedulingError.remindersOff }
            // The snooze this one replaces frees its slot, so it does not count toward the cap.
            let sameDay = pendingSnoozes.filter { SnoozeDay($0) == snoozeDay }
            let replaced = sameDay.map(\.identifier)
            let others = pendingSnoozes.filter { SnoozeDay($0) != snoozeDay }
            let overflow = others.count - (CareTaskReminderSelection.snoozeSlots - 1)
            // They go only after the add: a failed one must cost nobody an alert.
            let evicted = others.prefix(max(0, overflow)).map(\.identifier)
            // A scheduled alert of this task close to the snooze is the same alert. Only the later of
            // the two times stays, so a later resync never brings the other one back.
            let alerts = pending.compactMap { alert -> (request: UNNotificationRequest, date: Date)? in
                guard info.occurrenceDate != nil, Self.isCareTaskReminder(alert),
                      SnoozeDay(alert).taskId == snoozeDay.taskId,
                      let date = (alert.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() else {
                    return nil
                }
                return (alert, date)
            }
            let close = alerts.filter { alert in
                let day = SnoozeDay(alert.request).day
                return abs(alert.date.timeIntervalSince(requestedDate)) <= Self.sameAlertWindow
                    && (day == snoozeDay.day || day == Calendar.current.startOfDay(for: requestedDate))
            }
            let fireDate = close.map(\.date).reduce(requestedDate, max)
            let covered = alerts.filter { alert in
                Self.snooze(
                    of: snoozeDay,
                    firingAt: fireDate,
                    standsInFor: SnoozeDay(alert.request),
                    firingAt: alert.date,
                    isFollowUp: alert.request.identifier.contains("_overdue_")
                ) || close.contains { $0.request.identifier == alert.request.identifier }
            }
            let content = self.createNotificationContent(
                for: info,
                firingAt: fireDate,
                occurrenceDate: info.occurrenceDate
            )
            // One alert for two days says so. A snooze that replaces one that said it keeps the line.
            let fireDay = Calendar.current.startOfDay(for: fireDate)
            let standsForFireDay = covered.contains {
                let day = SnoozeDay($0.request).day
                return day == fireDay && day != snoozeDay.day
            } || sameDay.contains {
                $0.content.userInfo[Self.coveredDayKey] as? Double == fireDay.timeIntervalSince1970
            }
            if standsForFireDay {
                Self.setOpenDay(fireDay, in: content)
            }
            // Without a day nothing can be matched against it.
            if info.occurrenceDate != nil {
                content.userInfo[Self.snoozeFireDateKey] = fireDate.timeIntervalSince1970
            }
            let interval = fireDate > requestedDate ? fireDate.timeIntervalSinceNow : delayInterval
            // With 64 pending, a snooze that replaces this day's own takes its identifier: the add then
            // swaps the two in one step, and a refused add leaves the old one. The stamp keeps its age
            // right, which the identifier no longer tells.
            let isFull = pending.count >= Self.pendingLimit
            let swapped = isFull ? replaced.last : nil
            if swapped != nil {
                content.userInfo[Self.snoozeStampKey] = Self.creationStamp(ofIdentifier: identifier)
            }
            let request = UNNotificationRequest(
                identifier: swapped ?? identifier,
                content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            )
            // iOS keeps 64 and drops the rest unasked, so at 64 the old snooze makes room first, and
            // comes back if the new one does not get in.
            let takenOut = isFull && swapped == nil
                ? pendingSnoozes.filter { evicted.contains($0.identifier) }
                : []
            if takenOut.isEmpty == false {
                notificationCenter.removePendingNotificationRequests(withIdentifiers: takenOut.map(\.identifier))
                madeRoom = true
            }
            do {
                try await notificationCenter.add(request)
            } catch {
                await self.putBack(takenOut)
                throw error
            }
            // The add may have been slow: if the occurrence finished or reminders went off meanwhile,
            // take the request back out.
            if isCurrent() == false || self.areRemindersOn == false {
                notificationCenter.removePendingNotificationRequests(withIdentifiers: [request.identifier])
                // Another task's snooze that made room for this one has no part in that.
                guard isCurrent() else {
                    await self.putBack(takenOut.filter { evicted.contains($0.identifier) })
                    return
                }
                throw NotificationSchedulingError.remindersOff
            }
            // Only now that the new one is pending do the old ones go.
            self.newestScheduledSnoozeTap[snoozeDay] = tap
            wasScheduled = true
            let gone = (replaced + evicted + covered.map(\.request.identifier)).filter { $0 != request.identifier }
            if gone.isEmpty == false {
                notificationCenter.removePendingNotificationRequests(withIdentifiers: gone)
            }
            self.debugLog("🛌 Snoozed notification for task \(taskTitle) by \(delayMinutes) minutes")
        }
        do {
            try await inSnoozeQueue(schedule)
        } catch {
            // A pass rebuilds what a snooze taken out for room had kept out, if it could not go back.
            if madeRoom { try? await onFullResyncAwaited?() }
            throw error
        }
        // A resync in flight may have read the set before this add, a replaced snooze may have kept a
        // follow-up out, and iOS may have dropped a reminder while five snoozes were pending. One
        // awaited pass settles all three; a notification action has no later chance. A failure here
        // does not undo the snooze, and the next pass rebuilds the set.
        if wasScheduled || madeRoom { try? await onFullResyncAwaited?() }
    }

    /// When a snooze was made: its own stamp, else the one at the end of `snooze_<taskId>_<stamp>`.
    private static func snoozeCreationStamp(_ request: UNNotificationRequest) -> Int {
        request.content.userInfo[snoozeStampKey] as? Int ?? creationStamp(ofIdentifier: request.identifier)
    }

    private static func creationStamp(ofIdentifier identifier: String) -> Int {
        identifier.split(separator: "_").last.flatMap { Int($0) } ?? 0
    }

    // MARK: - Refused completion notice (#141)

    /// Stable identifier of a task's "not recorded" notice, so repeated refusals replace it.
    nonisolated static func completionRefusalNoticeIdentifier(forTaskId taskId: UUID) -> String {
        "completion_refused_\(taskId.uuidString)"
    }

    /// Posts the notice right away: nothing was recorded, and why. It honours the Reminders setting
    /// and the system permission like every other notification. It carries no `taskId`, so a tap opens the app and resyncs,
    /// completions and reminder cleanup never touch it.
    func postCompletionNotRecordedNotice(forTaskId taskId: UUID, reason: CompletionRefusalNoticeReason) async {
        guard AppLaunchConfiguration.current.disablesRealNotifications == false else { return }
        let status = await refreshAuthorizationStatusFromSystem()
        guard settings.isEnabled, status.allowsReminderConfiguration else { return }

        let content = UNMutableNotificationContent()
        switch reason {
        case .alreadyDone:
            content.title = String(localized: .notificationCompletionAlreadyDoneTitle)
            content.body = String(localized: .notificationCompletionAlreadyDoneBody)
        case .notDue:
            content.title = String(localized: .notificationCompletionRefusedTitle)
            content.body = String(localized: .notificationCompletionRefusedBody)
        case .notSaved(let title):
            content.title = title
            content.body = String(localized: .notificationCompletionNotSavedBody)
        case .noCaregiver:
            content.title = String(localized: .notificationCompletionRefusedTitle)
            content.body = String(localized: .errorTaskActionCaregiverUnavailable)
        }
        content.sound = settings.soundEnabled ? .default : nil
        let request = UNNotificationRequest(
            identifier: Self.completionRefusalNoticeIdentifier(forTaskId: taskId),
            content: content,
            trigger: nil
        )
        do {
            try await notificationCenter.add(request)
        } catch {
            print("❌ Failed to post the not-recorded notice for task \(taskId): \(error.localizedDescription)")
        }
    }

    // MARK: - Reminder Buttons

    /// What the "not saved" alert is titled: the task and its cats, which a notification carries only
    /// with task details on, else the tapped notification's own title.
    nonisolated static func notSavedTitle(userInfo: [AnyHashable: Any], fallback: String) -> String {
        guard let task = userInfo["taskTitle"] as? String, task.isEmpty == false else { return fallback }
        guard let cats = userInfo["catNames"] as? String, cats.isEmpty == false else { return task }
        return "\(task) · \(cats)"
    }

    /// `title` names the tapped notification in the alert that says the tap was not saved.
    func performReminderAction(
        _ action: NotificationActionCommand,
        taskId: UUID,
        occurrence: Date?,
        title: String
    ) async {
        guard let actionCoordinator else {
            // The data store did not open, so nothing can be recorded or postponed: say so.
            await postCompletionNotRecordedNotice(forTaskId: taskId, reason: .notSaved(title: title))
            return
        }
        _ = await actionCoordinator.handle(action, taskId: taskId, occurrence: occurrence, alertTitle: title)
    }

    // MARK: - Cancel Notifications
    func cancelAllCareTaskNotifications() async {
        if AppLaunchConfiguration.current.disablesRealNotifications {
            await NotificationDebugStore.shared.removeAllPendingNotifications()
            return
        }

        let pendingRequests = await notificationCenter.pendingNotificationRequests()
        let identifiers = pendingRequests
            .filter { $0.content.userInfo["taskId"] != nil || Self.isNudge($0) }
            .map(\.identifier)
        notificationCenter.removePendingNotificationRequests(withIdentifiers: identifiers)
        await syncBadgeCount()
        debugLog("Cancelled all care task notifications")
    }

    // MARK: - Badge Management
    func syncBadgeCount() async {
        let token = UUID()
        badgeSyncToken = token
        let deliveredNotifications = await notificationCenter.deliveredNotificationSnapshots()
        guard badgeSyncToken == token else { return }
        let badgeCount = NotificationBadgePolicy.badgeCount(
            for: deliveredNotifications,
            badgeEnabled: settings.badgeEnabled
        )

        notificationCenter.setBadgeCount(badgeCount)
    }

    func clearBadge() {
        badgeSyncToken = UUID()
        notificationCenter.setBadgeCount(0)
    }

    func removeDeliveredCareTaskNotifications(forTaskId taskId: UUID) async {
        let deliveredNotifications = await notificationCenter.deliveredNotificationSnapshots()
        let identifiers = deliveredNotifications
            .filter { $0.taskId == taskId && $0.isTestNotification == false }
            .map(\.identifier)

        guard identifiers.isEmpty == false else { return }
        notificationCenter.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    func syncBadgeCountIfNeededOnActivation() async {
        await syncBadgeCount()
    }

    /// Logs only in DEBUG; compiled out of release builds so scheduling/cancel hot paths don't
    /// pay for string interpolation or console I/O in production.
    private func debugLog(_ message: @autoclosure () -> String) {
        #if DEBUG
        print(message())
        #endif
    }

    // MARK: - Debug Helpers
    func printPendingNotifications() async {
        let pendingRequests = await notificationCenter.pendingNotificationRequests()

        print("\n=== PENDING NOTIFICATIONS ===")
        print("Total pending: \(pendingRequests.count)")

        for request in pendingRequests.prefix(10) { // Show first 10
            let taskTitle = request.content.userInfo["taskTitle"] as? String ?? "Unknown"
            print("- \(request.identifier): \(taskTitle)")

            if let trigger = request.trigger as? UNCalendarNotificationTrigger {
                print("  Scheduled for: \(trigger.dateComponents)")
            }
        }
        print("===============================\n")
    }

    #if DEBUG
    /// Lets debug-only UI (`SettingsDebugViews.TestNotificationView`) hand a fully-built
    /// ad-hoc `UNNotificationRequest` to the notification center without reaching past
    /// `NotificationManager` — the one direct `UNUserNotificationCenter` call site this repo
    /// allows lives here, not in the view.
    ///
    /// It bypasses `NotificationSchedulingEligibility`, the `badgeNumber` logic, and the settings
    /// gate, so it is compiled into Debug builds only. Its sole caller,
    /// `SettingsDebugViews.TestNotificationView`, is `#if DEBUG` too, so a release build cannot
    /// reach it at all.
    func scheduleDebugNotification(_ request: UNNotificationRequest) async throws {
        try await notificationCenter.add(request)
    }

    /// Delivered notifications for the debug Notification History screen, read through the
    /// injected client so the view never touches `UNUserNotificationCenter` itself.
    func deliveredNotificationsForHistory() async -> [DeliveredNotificationSnapshot] {
        await notificationCenter.deliveredNotificationSnapshots()
    }

    /// Pending ad-hoc test notifications (`userInfo["testNotification"] == true`) for the debug
    /// Notification History screen; care-task reminders and snoozes are left out.
    func pendingTestNotificationRequests() async -> [UNNotificationRequest] {
        await notificationCenter.pendingNotificationRequests().filter { request in
            request.content.userInfo["testNotification"] as? Bool == true
        }
    }
    #endif

    private var badgeNumber: NSNumber? {
        settings.badgeEnabled ? 1 : nil
    }

    private func removeDeliveredNotification(
        withIdentifier identifier: String,
        syncBadgeAfterRemoval: Bool
    ) async {
        notificationCenter.removeDeliveredNotifications(withIdentifiers: [identifier])

        if syncBadgeAfterRemoval {
            await syncBadgeCount()
        }
    }

    private var presentationOptions: UNNotificationPresentationOptions {
        settings.badgeEnabled ? [.banner, .sound, .badge] : [.banner, .sound]
    }
}

// MARK: - Notification Response Handling
private struct NotificationResponseSnapshot: Sendable {
    let requestIdentifier: String
    let title: String
    let taskId: UUID?
    let occurrenceDate: Date?
    let actionIdentifier: String
    let isTestNotification: Bool

    nonisolated init(response: UNNotificationResponse) {
        let userInfo = response.notification.request.content.userInfo
        requestIdentifier = response.notification.request.identifier
        title = NotificationManager.notSavedTitle(
            userInfo: userInfo,
            fallback: response.notification.request.content.title
        )
        taskId = (userInfo["taskId"] as? String).flatMap(UUID.init(uuidString:))
        occurrenceDate = (userInfo[NotificationManager.occurrenceDateKey] as? Double)
            .map(Date.init(timeIntervalSince1970:))
        actionIdentifier = response.actionIdentifier
        isTestNotification = userInfo["testNotification"] as? Bool == true
    }
}

extension NotificationManager: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        Task { @MainActor [weak self] in
            guard let self else {
                completionHandler([])
                return
            }

            // The delegate callback may arrive off the main actor. Read actor-isolated state only
            // after hopping, then complete the system callback from the same isolated context.
            completionHandler(presentationOptions)
            await syncBadgeCount()
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let snapshot = NotificationResponseSnapshot(response: response)
        Task { @MainActor [weak self] in
            guard let self else {
                completionHandler()
                return
            }

            await handleNotificationResponse(snapshot, completionHandler: completionHandler)
        }
    }

    private func handleNotificationResponse(
        _ snapshot: NotificationResponseSnapshot,
        completionHandler: @escaping @Sendable () -> Void
    ) async {
        if snapshot.isTestNotification {
            await removeDeliveredNotification(
                withIdentifier: snapshot.requestIdentifier,
                syncBadgeAfterRemoval: true
            )
            completionHandler()
            return
        }

        guard let taskId = snapshot.taskId else {
            completionHandler()
            return
        }

        if let action = NotificationActionCommand(identifier: snapshot.actionIdentifier) {
            // Absent on a reminder scheduled before it was added; the action then acts on the open occurrence.
            await performReminderAction(
                action,
                taskId: taskId,
                occurrence: snapshot.occurrenceDate,
                title: snapshot.title
            )
            completionHandler()
            return
        }

        switch snapshot.actionIdentifier {
        case "RESCHEDULE_ACTION":
            NotificationCenter.default.post(
                name: .rescheduleTask,
                object: nil,
                userInfo: ["taskId": taskId]
            )
            completionHandler()

        case "VIEW_ACTION", UNNotificationDefaultActionIdentifier:
            NavigationRouter.shared.handle(.tasks(taskId: taskId, filter: nil))
            NotificationCenter.default.post(
                name: .taskNotificationTapped,
                object: nil,
                userInfo: ["taskId": taskId]
            )
            completionHandler()

        case "EMERGENCY_ACTION":
            NotificationCenter.default.post(
                name: .medicationEmergency,
                object: nil,
                userInfo: ["taskId": taskId]
            )
            completionHandler()

        default:
            debugLog("Unknown notification action: \(snapshot.actionIdentifier)")
            completionHandler()
        }
    }
}

// MARK: - Notification Names
extension Notification.Name {
    static let taskNotificationTapped = Notification.Name("taskNotificationTapped")
    static let checkOverdueTasks = Notification.Name("checkOverdueTasks")
    static let rescheduleTask = Notification.Name("rescheduleTask")
    static let medicationEmergency = Notification.Name("medicationEmergency")
}

extension EnvironmentValues {
    @Entry var notificationManager: NotificationManager = .shared
}
