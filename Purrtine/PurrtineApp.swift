import SwiftUI
import SwiftData
import UserNotifications
import OSLog

@main
struct PurrtineApp: App {
    private static let logger = Logger(subsystem: "com.berkecankizildemir.CatCareCalendar", category: "Launch")

    let modelContainer: ModelContainer?
    @AppStorage(SettingsPreferences.appearanceModeKey) private var appearanceModeRawValue = AppearanceMode.system.rawValue
    private let notificationActionCoordinator: NotificationActionCoordinator?
    private let notificationResyncCoordinator: NotificationResyncCoordinator?
    private let careTaskWriter: any CareTaskWriting
    private let didFailToOpenStore: Bool

    init() {
        let configuration = AppLaunchConfiguration.current
        AppLaunchBootstrapper.prepareProcessState(using: configuration)

        let notificationManager = NotificationManager.shared
        let taskWriter = CareTaskWriter(scheduler: notificationManager)
        careTaskWriter = taskWriter

        var openedContainer: ModelContainer?
        var actionCoordinator: NotificationActionCoordinator?
        var resyncCoordinator: NotificationResyncCoordinator?
        var didFailToOpenStore = false

        // Initialize model container
        do {
            let container = try AppLaunchBootstrapper.makeModelContainer(using: configuration)

            // Create default caregiver synchronously on first launch
            // This prevents race conditions when creating tasks
            CaregiverBootstrapper.ensureDefaultCaregiverExists(in: container.mainContext)

            // A kill after onboarding's first commit left a cat but no flag (#140): the store wins.
            // Must run after `prepareProcessState` (which applies `-reset-onboarding`) and before
            // `seedInitialDataIfNeeded`. Safe for `-reset-onboarding` only because UI tests use an
            // in-memory store, so no cat is there to undo the reset.
            OnboardingManager.shared.completeIfStoreHoldsCat(in: container.mainContext)

            // First launch of a build with schema V2: History's old-row cat fallback ends here.
            HistoryCatFallbackCutoff().recordIfNeeded()
            AppLaunchBootstrapper.seedInitialDataIfNeeded(in: container.mainContext, using: configuration)

            #if DEBUG
            Self.sanitizeInvalidCatAges(in: container.mainContext)
            #endif

            let refusalNotice: CompletionRefusalNoticePosting =
                configuration.disablesRealNotifications || configuration.isUnitTesting
                ? SilentCompletionRefusalNotice()
                : notificationManager
            let coordinator = NotificationActionCoordinator(
                modelContainer: container,
                taskWriter: taskWriter,
                refusalNotice: refusalNotice
            )

            openedContainer = container
            actionCoordinator = coordinator
            notificationManager.actionCoordinator = coordinator
            let coordinatorForResync = NotificationResyncCoordinator(
                modelContainer: container,
                notificationManager: notificationManager
            )
            resyncCoordinator = coordinatorForResync
            notificationManager.onFullResyncRequested = { coordinatorForResync.scheduleResync() }
            notificationManager.onFullResyncAwaited = { try await coordinatorForResync.resync() }

            if configuration.isUnitTesting == false {
                Task { @MainActor in
                    await notificationManager.checkAuthorizationStatus()
                }
            }

            if configuration.simulatedNotificationAction != nil {
                Task { @MainActor in
                    await AppLaunchBootstrapper.performSimulatedNotificationActionIfNeeded(
                        using: configuration,
                        modelContainer: container,
                        coordinator: coordinator
                    )
                }
            }
        } catch {
            didFailToOpenStore = true
            Self.logger.error("Failed to initialize model container: \(String(describing: error), privacy: .public)")
        }

        modelContainer = openedContainer
        notificationActionCoordinator = actionCoordinator
        notificationResyncCoordinator = resyncCoordinator
        self.didFailToOpenStore = didFailToOpenStore
    }

    var body: some Scene {
        WindowGroup {
            if let modelContainer, didFailToOpenStore == false {
                ContentView()
                    .preferredColorScheme(
                        SettingsPreferences.resolvedAppearanceMode(from: appearanceModeRawValue).preferredColorScheme
                    )
                    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                        // The unit-test host skips this, as it skips the launch-time permission check,
                        // so a test run never schedules real reminders from the host app's store.
                        guard AppLaunchConfiguration.current.isUnitTesting == false else { return }
                        Task {
                            await NotificationManager.shared.handleAppActivation()
                        }
                    }
                    .modelContainer(modelContainer)
            } else {
                ContentUnavailableView(
                    String(localized: .errorDataLoad),
                    systemImage: "externaldrive.badge.exclamationmark",
                    description: Text(String(localized: .errorGeneric))
                )
                .accessibilityIdentifier("store-recovery-view")
            }
        }
        .environment(\.navigationRouter, NavigationRouter.shared)
        .environment(\.haptics, DefaultHapticsService())
        .environment(\.careTaskWriter, careTaskWriter)
    }

    #if DEBUG
    private static func sanitizeInvalidCatAges(in context: ModelContext) {
        let descriptor = FetchDescriptor<Cat>()
        do {
            var sanitizedCount = 0
            let cats = try context.fetch(descriptor)
            for cat in cats where (cat.age ?? 0) <= 0 {
                print("[Sanitizer] Resetting invalid age for cat '\\(cat.name)' (stored: \(String(describing: cat.age)))")
                cat.age = nil
                sanitizedCount += 1
            }
            if sanitizedCount > 0 {
                try context.save()
                print("[Sanitizer] Completed age cleanup for \(sanitizedCount) cats")
            }
        } catch {
            print("[Sanitizer] Failed to sanitize cat ages: \(error)")
        }
    }
    #endif
}
