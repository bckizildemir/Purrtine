import SwiftUI

extension CareTaskCategory {
    var tint: Color {
        switch self {
        case .feeding: .orange
        case .water: .blue
        case .medication: .red
        case .grooming: Color(red: 0.25, green: 0.78, blue: 0.88)
        case .health: .pink
        case .exercise: .green
        case .litter: .brown
        case .vet: .purple
        case .general: .gray
        }
    }
}
