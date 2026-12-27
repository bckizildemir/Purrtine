import SwiftUI

/// An action area that keeps onboarding controls aligned across every step. It grows only with large text.
struct OnboardingActionFooter<PrimaryAction: View, SecondaryAction: View>: View {
    private let primaryAction: PrimaryAction
    private let secondaryAction: SecondaryAction

    init(
        @ViewBuilder primaryAction: () -> PrimaryAction,
        @ViewBuilder secondaryAction: () -> SecondaryAction = { Color.clear }
    ) {
        self.primaryAction = primaryAction()
        self.secondaryAction = secondaryAction()
    }

    var body: some View {
        VStack(spacing: 16) {
            primaryAction
                .frame(maxWidth: .infinity)

            secondaryAction
                .frame(minHeight: 18)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 40)
        .padding(.bottom, 40)
        .background(Theme.background)
    }
}
