import Testing
@testable import Purrtine

/// The page dots read out "Step N of 4", so each step's number has to follow the flow's order.
@MainActor
struct OnboardingStepTests {
    @Test
    func stepNumberFollowsTheFlowOrder() {
        #expect(OnboardingStep.welcome.number == 1)
        #expect(OnboardingStep.notificationPermission.number == 2)
        #expect(OnboardingStep.firstCatSetup.number == 3)
        #expect(OnboardingStep.taskSetup.number == 4)
    }

    @Test
    func everyStepHasItsOwnNumberAndTheLastIsTheCount() {
        let numbers = OnboardingStep.allCases.map(\.number)
        #expect(numbers == Array(1...OnboardingStep.allCases.count))
    }
}
