import Foundation
import SwiftData
import Testing
@testable import Purrtine

@MainActor
struct StoreLauncherTests {
    private struct StoreClosed: Error {}

    @MainActor
    private final class Store {
        var failures: Int
        private(set) var attempts = 0
        private(set) var launched: [ModelContainer] = []
        private(set) var retrySuccesses = 0

        init(failures: Int) {
            self.failures = failures
        }

        func makeLauncher() -> StoreLauncher {
            StoreLauncher(
                openStore: {
                    self.attempts += 1
                    if self.attempts <= self.failures { throw StoreClosed() }
                    return try TestModelContainerFactory.makeInMemoryContainer()
                },
                onOpen: { self.launched.append($0) },
                onRetrySuccess: { self.retrySuccesses += 1 }
            )
        }
    }

    @Test
    func failedOpenRunsNoLaunchWorkAndOffersNoStore() {
        let store = Store(failures: 1)
        let launcher = store.makeLauncher()

        launcher.open()

        #expect(store.attempts == 1)
        #expect(launcher.container == nil)
        #expect(store.launched.isEmpty)
    }

    @Test
    func everyRetryOpensTheStoreAgainUntilOneSucceeds() throws {
        let store = Store(failures: 3)
        let launcher = store.makeLauncher()

        for _ in 1...3 { launcher.open() }
        #expect(launcher.container == nil)
        launcher.open()

        #expect(store.attempts == 4)
        let container = try #require(launcher.container)
        #expect(store.launched.count == 1)
        #expect(store.launched.first === container)
    }

    @Test
    func openingAnOpenStoreDoesNothing() {
        let store = Store(failures: 0)
        let launcher = store.makeLauncher()

        launcher.open()
        launcher.open()

        #expect(store.attempts == 1)
        #expect(store.launched.count == 1)
    }

    @Test
    func onlyTheRetryThatOpensTheStoreReportsSuccess() {
        let store = Store(failures: 2)
        let launcher = store.makeLauncher()

        launcher.open()
        launcher.retry()
        #expect(store.retrySuccesses == 0)
        launcher.retry()
        launcher.retry()

        #expect(store.retrySuccesses == 1)
    }

    @Test
    func openingAtLaunchIsNotARetry() {
        let store = Store(failures: 0)

        store.makeLauncher().open()

        #expect(store.retrySuccesses == 0)
    }

    @Test
    func unreadableStoreFileIsLeftExactlyAsItWas() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let storeURL = folder.appending(path: "broken.store")
        let bytes = Data(repeating: 0x5A, count: 8192)
        try bytes.write(to: storeURL)
        var attempts = 0
        let launcher = StoreLauncher(
            openStore: {
                attempts += 1
                return try ModelContainer(
                    for: CatCareSchemaV2.schema,
                    migrationPlan: CatCareMigrationPlan.self,
                    configurations: ModelConfiguration(schema: CatCareSchemaV2.schema, url: storeURL)
                )
            },
            onOpen: { _ in }
        )

        launcher.open()
        launcher.open()

        #expect(attempts == 2)
        #expect(launcher.container == nil)
        #expect(try Data(contentsOf: storeURL) == bytes)
    }
}
