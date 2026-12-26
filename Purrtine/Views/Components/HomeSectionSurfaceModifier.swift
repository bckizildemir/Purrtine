import SwiftUI

extension View {
    /// A Home section's card: the secondary grouped background over the screen's grouped background.
    func homeSectionSurface(cornerRadius: CGFloat = 16) -> some View {
        background(Theme.backgroundGroupedSecondary, in: .rect(cornerRadius: cornerRadius))
    }
}
