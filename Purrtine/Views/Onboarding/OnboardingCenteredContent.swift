import SwiftUI

/// A step's icon and texts: centred, and scrollable when large text no longer fits.
struct OnboardingCenteredContent<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            stack
            ScrollView { stack }
        }
        .frame(maxHeight: .infinity)
    }

    private var stack: some View {
        VStack(spacing: 24) { content }
            .padding(.vertical, 16)
    }
}
