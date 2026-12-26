import SwiftData
import SwiftUI
import UIKit

/// The window's content: the app once the data store is open, the retry screen until then.
struct AppRootView: View {
    let storeLauncher: StoreLauncher

    var body: some View {
        if let container = storeLauncher.container {
            ContentView()
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                    // The unit-test host skips this, as it skips the launch-time permission check,
                    // so a test run never schedules real reminders from the host app's store.
                    guard AppLaunchConfiguration.current.isUnitTesting == false else { return }
                    Task {
                        await NotificationManager.shared.handleAppActivation()
                    }
                }
                .modelContainer(container)
        } else {
            StoreUnavailableView(retry: storeLauncher.retry)
        }
    }
}
