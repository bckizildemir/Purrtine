import SwiftUI

/// The quiet way past a step. The tap area is 44 points high; the text sits where it would without it.
struct OnboardingSkipButton: View {
    /// What the tap area adds above and below the text. `OnboardingActionFooter` takes it off its spacing.
    static let tapPadding: CGFloat = 13

    let title: LocalizedStringResource
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.vertical, Self.tapPadding)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
    }
}
