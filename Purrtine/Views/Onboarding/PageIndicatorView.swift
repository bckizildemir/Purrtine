import SwiftUI

/// Onboarding's step indicator: one dot per step, the current one drawn as a wider capsule so it does not
/// rely on colour alone.
struct PageIndicatorView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let currentStep: OnboardingStep

    var body: some View {
        HStack(spacing: 8) {
            ForEach(OnboardingStep.allCases, id: \.self) { step in
                Capsule()
                    .fill(step == currentStep ? Theme.accent : Theme.fill)
                    .frame(width: step == currentStep ? 20 : 8, height: 8)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: currentStep)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(currentStep.title))
        .accessibilityValue(
            Text(.onboardingStepPosition(Int32(currentStep.number), Int32(OnboardingStep.allCases.count)))
        )
        .accessibilityIdentifier("onboarding.pageIndicator")
    }
}

#Preview {
    VStack(spacing: 20) {
        PageIndicatorView(currentStep: .welcome)
        PageIndicatorView(currentStep: .notificationPermission)
        PageIndicatorView(currentStep: .firstCatSetup)
        PageIndicatorView(currentStep: .taskSetup)
    }
    .frame(width: 240)
    .padding()
    .background(Theme.background)
}
