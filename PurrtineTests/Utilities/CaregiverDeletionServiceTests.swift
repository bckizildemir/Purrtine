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

    private struct SaveFailed: Error {}

    private func serviceFailingTheDeleteSave() -> CaregiverDeletionService {
        CaregiverDeletionService(saveContext: { context in
            guard context.deletedModelsArray.isEmpty else { throw SaveFailed() }
            try context.save()
        })
    }

    @Test
    func aFailedSaveIsReportedAndTheCaregiverStays() throws {
        let (container, caregivers) = try makeStore(names: ["Ada", "Bora"])

        #expect(throws: SaveFailed.self) {
            try serviceFailingTheDeleteSave().delete([caregivers[0]], from: container.mainContext)
        }

        #expect(container.mainContext.hasChanges == false)
        #expect(try container.mainContext.fetch(FetchDescriptor<Caregiver>()).map(\.name).sorted() == ["Ada", "Bora"])
        #expect(try storedNames(in: container) == ["Ada", "Bora"])
    }

    @Test
    func aFailedDeleteKeepsTheChangesThatWereWaiting() throws {
        let (container, caregivers) = try makeStore(names: ["Ada", "Bora"])
        container.mainContext.insert(Caregiver(name: "Cem", role: .member))
        caregivers[1].name = "Bade"

        #expect(throws: SaveFailed.self) {
            try serviceFailingTheDeleteSave().delete([caregivers[0]], from: container.mainContext)
        }

        #expect(try storedNames(in: container) == ["Ada", "Bade", "Cem"])
    }

    @Test
    func nothingIsDeletedWhenTheWaitingChangesCannotBeSaved() throws {
        let (container, caregivers) = try makeStore(names: ["Ada", "Bora"])
        caregivers[1].name = "Bade"
        let service = CaregiverDeletionService(saveContext: { _ in throw SaveFailed() })

        #expect(throws: SaveFailed.self) {
            try service.delete([caregivers[0]], from: container.mainContext)
        }

        #expect(container.mainContext.deletedModelsArray.isEmpty)
        #expect(caregivers[1].name == "Bade")
        #expect(container.mainContext.hasChanges)
    }
}
