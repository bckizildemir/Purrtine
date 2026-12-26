import Foundation
import SwiftData

/// Which caregiver the completion sheet selects when it opens.
enum TaskCompletionCaregiverPreselection {
    /// Same order the sheet has always used: assigned, then primary, then the only caregiver.
    /// A held assignment can outlive deletion, so a missing live row is treated as unassigned.
    static func caregiver(
        assigned: Caregiver?,
        caregivers: [Caregiver]
    ) -> Caregiver? {
        if let assigned,
           let live = caregivers.first(where: { $0.persistentModelID == assigned.persistentModelID }) {
            return live
        }
        if let primary = caregivers.first(where: { $0.isPrimary }) {
            return primary
        }
        if caregivers.count == 1 {
            return caregivers.first
        }
        return nil
    }
}
