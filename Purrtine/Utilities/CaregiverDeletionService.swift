import SwiftData

/// The one way to delete a caregiver. A store always keeps one, because a completion records who did it.
struct CaregiverDeletionService {
    var saveContext: (ModelContext) throws -> Void = { try $0.save() }

    func delete(_ caregivers: [Caregiver], from context: ModelContext) throws {
        let stored = try context.fetch(FetchDescriptor<Caregiver>())
        let leaving = Set(caregivers.map(\.persistentModelID))
        guard stored.contains(where: { leaving.contains($0.persistentModelID) == false }) else {
            throw CaregiverDeletionError.lastCaregiver
        }
        // Whatever is already waiting goes first, so the rollback below holds only this delete.
        try saveContext(context)
        caregivers.forEach(context.delete)
        do {
            try saveContext(context)
        } catch {
            context.rollback()
            throw error
        }
    }
}
