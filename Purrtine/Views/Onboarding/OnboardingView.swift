import SwiftUI
import SwiftData

struct OnboardingView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.careTaskWriter) private var careTaskWriter
    @Environment(\.notificationManager) private var notificationManager
    let onboardingManager = OnboardingManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var currentStep: OnboardingStep = .welcome
    @State private var direction: OnboardingStepDirection = .forward
    /// Built on first appearance, because its dependencies come from the environment.
    @State private var taskSetupModel: OnboardingTaskSetupModel?
    
    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            
            VStack(spacing: 0) {
                // Header with back button and page indicator
                OnboardingHeaderView(currentStep: currentStep, onBack: goBack)
                
                // Main content. A ZStack, so the leaving and the arriving step overlap while they fade.
                ZStack {
                    Group {
                        switch currentStep {
                        case .welcome:
                            WelcomeView(onContinue: {
                                go(to: .notificationPermission, direction: .forward)
                            })
                        
                        case .notificationPermission:
                            NotificationPermissionView(
                                onContinue: {
                                    go(to: .firstCatSetup, direction: .forward)
                                },
                                onSkip: {
                                    go(to: .firstCatSetup, direction: .forward)
                                }
                            )
                        
                        case .firstCatSetup:
                            FirstCatSetupView(
                                onContinue: {
                                    go(to: .taskSetup, direction: .forward)
                                },
                                onSkip: {
                                    go(to: .taskSetup, direction: .forward)
                                }
                            )
                        
                        case .taskSetup:
                            if let taskSetupModel {
                                OnboardingTaskSetupStep(model: taskSetupModel)
                            } else {
                                // Only before the first `onAppear` builds the model; a Continue tap here does nothing.
                                TaskSetupView(onContinue: {})
                            }
                        }
                    }
                    .transition(stepTransition)
                }
            }
        }
        .onAppear {
            currentStep = onboardingManager.currentStep
            if taskSetupModel == nil {
                taskSetupModel = OnboardingTaskSetupModel(
                    notificationManager: notificationManager,
                    taskWriter: careTaskWriter,
                    modelContext: modelContext,
                    onboardingManager: onboardingManager
                )
            }
        }
    }
    
    // MARK: - Navigation
    private var stepTransition: AnyTransition {
        guard reduceMotion == false else { return .opacity }
        return .asymmetric(
            insertion: .offset(x: direction.insertionOffset).combined(with: .opacity),
            removal: .offset(x: direction.removalOffset).combined(with: .opacity)
        )
    }

    private func goBack() {
        switch currentStep {
        case .welcome:
            break // No back from welcome
        case .notificationPermission:
            go(to: .welcome, direction: .back)
        case .firstCatSetup:
            go(to: .notificationPermission, direction: .back)
        case .taskSetup:
            go(to: .firstCatSetup, direction: .back)
        }
    }

    private func go(to step: OnboardingStep, direction newDirection: OnboardingStepDirection) {
        let move = {
            withAnimation(Motion.resolve(Motion.screen, reduceMotion: reduceMotion)) {
                currentStep = step
                onboardingManager.currentStep = step
            }
        }
        guard newDirection != direction else {
            move()
            return
        }
        // The leaving step keeps the removal transition of its last render, so a turn has to be
        // rendered before the step changes.
        direction = newDirection
        Task { move() }
    }
}

#if DEBUG
#Preview("Onboarding") {
    PreviewHost(scenario: .empty) {
        OnboardingView()
    }
}
#endif
