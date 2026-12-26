import Foundation
import SwiftData
import Testing
@testable import Purrtine

@MainActor
struct TaskCompletionCaregiverPreselectionTests {
    /// A deleted assignment must not stay selected: Complete would then refuse even though
    /// another caregiver is still on the household.
    @Test(.bug("https://github.com/bckizildemir/Purrtine/issues/239"))
    func deletedAssignedCaregiverFallsBackToTheLivePrimary() throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let assigned = Caregiver(name: "Assigned", role: .member)
        let primary = Caregiver(name: "Primary", role: .primary)
        context.insert(assigned)
        context.insert(primary)
        try context.save()

        context.delete(assigned)
        try context.save()
        let live = try context.fetch(FetchDescriptor<Caregiver>())
        try #require(live.map(\.id) == [primary.id])

        let selected = withExtendedLifetime(assigned) {
            TaskCompletionCaregiverPreselection.caregiver(
                assigned: assigned,
                caregivers: live
            )
        }

        #expect(selected?.persistentModelID == primary.persistentModelID)
        #expect(selected?.id == primary.id)
    }

    @Test
    func liveAssignedCaregiverStaysSelected() throws {
        let container = try TestModelContainerFactory.makeInMemoryContainer()
        let context = container.mainContext
        let assigned = Caregiver(name: "Assigned", role: .member)
        let primary = Caregiver(name: "Primary", role: .primary)
        context.insert(assigned)
        context.insert(primary)
        try context.save()

        let live = try context.fetch(FetchDescriptor<Caregiver>())
        let selected = TaskCompletionCaregiverPreselection.caregiver(
            assigned: assigned,
            caregivers: live
        )

        #expect(selected?.persistentModelID == assigned.persistentModelID)
    }
}
