import Observation
import OSLog
import SwiftData

/// Opens the data store at launch and again on each retry. A failed open leaves the files on disk
/// alone: there is no reset and no empty stand-in store.
@Observable
@MainActor
final class StoreLauncher {
    private(set) var container: ModelContainer?

    private let openStore: () throws -> ModelContainer
    private let onOpen: (ModelContainer) -> Void
    private let logger = Logger(subsystem: "com.berkecankizildemir.CatCareCalendar", category: "Launch")

    /// - Parameter onOpen: The launch work that needs a store. Runs once, before any view reads the store.
    init(openStore: @escaping () throws -> ModelContainer, onOpen: @escaping (ModelContainer) -> Void) {
        self.openStore = openStore
        self.onOpen = onOpen
    }

    func open() {
        guard container == nil else { return }
        do {
            let opened = try openStore()
            onOpen(opened)
            container = opened
        } catch {
            logger.error("Failed to open the data store: \(String(describing: error), privacy: .public)")
        }
    }
}
