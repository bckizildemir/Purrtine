import SwiftUI
import SwiftData
import UserNotifications

@main
struct PurrtineApp: App {
    @AppStorage(SettingsPreferences.appearanceModeKey) private var appearanceModeRawValue = AppearanceMode.system.rawValue
    @State private var storeLauncher: StoreLauncher
    private let careTaskWriter: any CareTaskWriting

    init() {
        let configuration = AppLaunchConfiguration.current
        AppLaunchBootstrapper.prepareProcessState(using: configuration)

        let notificationManager = NotificationManager.shared
        let taskWriter = CareTaskWriter(scheduler: notificationManager)
        careTaskWriter = taskWriter

        let launcher = StoreLauncher(
            openStore: { try AppLaunchBootstrapper.makeModelContainer(using: configuration) },
            onOpen: { container in
                Self.startStoreServices(
                    container: container,
                    configuration: configuration,
                    notificationManager: notificationManager,
                    taskWriter: taskWriter
                )
            },
            onRetrySuccess: {
                Task {
                    await notificationManager.handleAppActivation()
                }
            }
        )
        launcher.open()
        _storeLauncher = State(initialValue: launcher)
    }

    var body: some Scene {
        WindowGroup {
            AppRootView(storeLauncher: storeLauncher)
                .preferredColorScheme(
                    SettingsPreferences.resolvedAppearanceMode(from: appearanceModeRawValue).preferredColorScheme
                )
        }
        .environment(\.navigationRouter, NavigationRouter.shared)
        .environment(\.haptics, DefaultHapticsService())
        .environment(\.careTaskWriter, careTaskWriter)
    }

    private static func startStoreServices(
        container: ModelContainer,
        configuration: AppLaunchConfiguration,
        notificationManager: NotificationManager,
        taskWriter: any CareTaskWriting
    ) {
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

        notificationManager.actionCoordinator = coordinator
        let resyncCoordinator = NotificationResyncCoordinator(
            modelContainer: container,
            notificationManager: notificationManager
        )
        notificationManager.onFullResyncRequested = { resyncCoordinator.scheduleResync() }
        notificationManager.onFullResyncAwaited = { try await resyncCoordinator.resync() }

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
