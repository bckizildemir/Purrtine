import Testing
@testable import Purrtine

struct OnboardingStepDirectionTests {
    @Test
    func forwardComesInFromTheTrailingSideAndLeavesToTheLeadingSide() {
        #expect(OnboardingStepDirection.forward.insertionOffset == 24)
        #expect(OnboardingStepDirection.forward.removalOffset == -24)
    }

    @Test
    func backReversesTheDrift() {
        #expect(OnboardingStepDirection.back.insertionOffset == -24)
        #expect(OnboardingStepDirection.back.removalOffset == 24)
    }
}
