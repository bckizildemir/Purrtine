import SwiftData

/// The one way to delete a caregiver. A store always keeps one, because a completion records who did it.
struct CaregiverDeletionService {
    func delete(_ caregivers: [Caregiver], from context: ModelContext) throws {
        let stored = try context.fetch(FetchDescriptor<Caregiver>())
        let leaving = Set(caregivers.map(\.persistentModelID))
        guard stored.contains(where: { leaving.contains($0.persistentModelID) == false }) else {
            throw CaregiverDeletionError.lastCaregiver
        }
        caregivers.forEach(context.delete)
        try? context.save()
    }
}
