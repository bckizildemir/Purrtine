import CoreGraphics

/// Which way onboarding is moving, so a step drifts in from the side the person is heading to.
nonisolated enum OnboardingStepDirection: CGFloat {
    case forward = 1
    case back = -1

    private static let drift: CGFloat = 24

    var insertionOffset: CGFloat { Self.drift * rawValue }
    var removalOffset: CGFloat { -insertionOffset }
}
