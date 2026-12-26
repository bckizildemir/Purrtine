import SwiftUI

extension View {
    /// The surface of task rows in the Tasks list, so any other task card (e.g. the assistant's
    /// suggestion picker) can look identical. No glass: glass is for chrome only.
    func taskCardSurface(cornerRadius: CGFloat = 20) -> some View {
        background(Theme.backgroundGroupedSecondary, in: .rect(cornerRadius: cornerRadius))
    }
}
