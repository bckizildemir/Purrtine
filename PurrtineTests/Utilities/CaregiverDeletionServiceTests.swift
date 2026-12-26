import SwiftData
import Testing
@testable import Purrtine

@MainActor
struct CaregiverDeletionServiceTests {
    private func makeStore(names: [String]) throws -> (ModelContainer, [Caregiver]) {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let caregivers = names.map { Caregiver(name: $0, role: .member) }
        caregivers.forEach(container.mainContext.insert)
        try container.mainContext.save()
        return (container, caregivers)
    }

    private func storedNames(in container: ModelContainer) throws -> [String] {
        try ModelContext(container).fetch(FetchDescriptor<Caregiver>()).map(\.name).sorted()
    }

    @Test
    func theOnlyCaregiverIsNotDeleted() throws {
        let (container, caregivers) = try makeStore(names: ["Ada"])

        #expect(throws: CaregiverDeletionError.lastCaregiver) {
            try CaregiverDeletionService().delete(caregivers, from: container.mainContext)
        }

        #expect(try storedNames(in: container) == ["Ada"])
        #expect(container.mainContext.hasChanges == false)
    }

    @Test
    func deletingEveryCaregiverAtOnceDeletesNone() throws {
        let (container, caregivers) = try makeStore(names: ["Ada", "Bora"])

        #expect(throws: CaregiverDeletionError.lastCaregiver) {
            try CaregiverDeletionService().delete(caregivers, from: container.mainContext)
        }

        #expect(try storedNames(in: container) == ["Ada", "Bora"])
    }

    @Test
    func oneOfTwoIsDeletedAndTheOneLeftIsKept() throws {
        let (container, caregivers) = try makeStore(names: ["Ada", "Bora"])
        let service = CaregiverDeletionService()

        try service.delete([caregivers[0]], from: container.mainContext)
        #expect(try storedNames(in: container) == ["Bora"])

        #expect(throws: CaregiverDeletionError.lastCaregiver) {
            try service.delete([caregivers[1]], from: container.mainContext)
        }
        #expect(try storedNames(in: container) == ["Bora"])
    }

    @Test
    func aFailedSaveIsReportedAndTheCaregiverStays() throws {
        struct SaveFailed: Error {}
        let (container, caregivers) = try makeStore(names: ["Ada", "Bora"])
        let service = CaregiverDeletionService(saveContext: { _ in throw SaveFailed() })

        #expect(throws: SaveFailed.self) {
            try service.delete([caregivers[0]], from: container.mainContext)
        }

        #expect(container.mainContext.hasChanges == false)
        #expect(try container.mainContext.fetch(FetchDescriptor<Caregiver>()).map(\.name).sorted() == ["Ada", "Bora"])
        #expect(try storedNames(in: container) == ["Ada", "Bora"])
    }
}
