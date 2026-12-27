import SwiftUI

struct TaskSetupView: View {
    let onContinue: () -> Void
    var reminderPrompt: OnboardingTaskSetupModel.ReminderPrompt = .none
    var onAllowNotifications: () -> Void = {}
    var onOpenNotificationSettings: () -> Void = {}

    private static let reminderRowID = "reminderRow"

    let onboardingManager = OnboardingManager.shared
    @Environment(\.haptics) private var haptics
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pendingTasks: [TaskType]
    @State private var tickedTasks: Set<TaskType> = []

    init(
        reminderPrompt: OnboardingTaskSetupModel.ReminderPrompt = .none,
        onAllowNotifications: @escaping () -> Void = {},
        onOpenNotificationSettings: @escaping () -> Void = {},
        onContinue: @escaping () -> Void
    ) {
        self.onContinue = onContinue
        self.reminderPrompt = reminderPrompt
        self.onAllowNotifications = onAllowNotifications
        self.onOpenNotificationSettings = onOpenNotificationSettings
        self._pendingTasks = State(
            initialValue: TaskType.allCases.filter {
                OnboardingManager.shared.selectedTasks.contains($0) == false
            }
        )
    }

    private var catName: String {
        let name = onboardingManager.tempCatData.name
        return name.isEmpty ? String(localized: .onboardingDefaultCatPossessive) : name
    }

    var body: some View {
        VStack(spacing: 0) {
            // Scrollable content
            ScrollViewReader { scrollView in
                ScrollView {
                    VStack(spacing: 20) {
                        // Header
                        VStack(spacing: 12) {
                            Text(.onboardingTaskSetupTitle(catName))
                                .font(.system(.title2, design: .rounded, weight: .semibold))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.center)

                            Text(.onboardingTaskSetupSubtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, 24)
                        .padding(.horizontal, 20)

                        // Pinned below, a row this large would leave no room for the tasks.
                        if dynamicTypeSize.isAccessibilitySize {
                            reminderRow
                                .id(Self.reminderRowID)
                        }

                        // Task Demo Rows
                        VStack(spacing: 12) {
                            ForEach(pendingTasks, id: \.self) { taskType in
                                TaskDemoRow(
                                    taskType: taskType,
                                    isTicked: tickedTasks.contains(taskType)
                                ) {
                                    tick(taskType)
                                }
                                .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                            }
                        }
                        .padding(.horizontal, 20)

                        // Bottom padding to ensure content doesn't hide behind buttons
                        Spacer().frame(height: 140)
                    }
                }
                .onChange(of: reminderPrompt) { old, new in
                    if old == .none, new != .none { bringReminderRowIntoView(scrollView) }
                }
            }

            if dynamicTypeSize.isAccessibilitySize == false {
                reminderRow
            }

            OnboardingActionFooter {
                Button(action: onContinue) {
                    Text(.onboardingTaskSetupStart)
                        .font(.headline)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .frame(minHeight: 50)
                        .background(
                            RoundedRectangle(cornerRadius: 25)
                                .fill(Color.blue)
                        )
                }
                .accessibilityIdentifier("onboarding.taskSetup.continueButton")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }

    @ViewBuilder
    private var reminderRow: some View {
        if reminderPrompt != .none {
            ReminderPermissionRow(
                prompt: reminderPrompt,
                onAllowNotifications: onAllowNotifications,
                onOpenNotificationSettings: onOpenNotificationSettings
            )
            .padding(.horizontal, 20)
            .padding(.top, 12)
        }
    }

    /// The row can come in above what is on screen, so the list moves to it.
    private func bringReminderRowIntoView(_ scrollView: ScrollViewProxy) {
        withAnimation(Motion.resolve(Motion.standard, reduceMotion: reduceMotion)) {
            scrollView.scrollTo(Self.reminderRowID, anchor: .top)
        }
        AccessibilityNotification.Announcement(String(localized: .onboardingTaskSetupReminderRowMessage)).post()
    }

    // MARK: - Tick Interaction
    private func tick(_ taskType: TaskType) {
        guard !tickedTasks.contains(taskType) else { return }

        haptics.impact(.light)
        onboardingManager.selectedTasks.insert(taskType)
        _ = withAnimation(Motion.resolve(Motion.delight, reduceMotion: reduceMotion)) {
            tickedTasks.insert(taskType)
        }

        Task {
            try? await Task.sleep(for: .seconds(reduceMotion ? 0.05 : 0.35))
            withAnimation(Motion.resolve(Motion.standard, reduceMotion: reduceMotion)) {
                pendingTasks.removeAll { $0 == taskType }
            }
        }
    }
}

// MARK: - Task Demo Row
private struct TaskDemoRow: View {
    let taskType: TaskType
    let isTicked: Bool
    let onTap: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title) private var iconSize = 26

    /// Beside the icons, text this large would break inside its words.
    private var layout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(spacing: 14))
    }

    var body: some View {
        Button(action: onTap) {
            layout {
                HStack(spacing: 14) {
                    Image(systemName: isTicked ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(isTicked ? Color.blue : Color.gray.opacity(0.5))
                        .contentTransition(.symbolEffect(.replace))

                    Text(taskType.icon)
                        .font(.system(size: iconSize))
                }

                // Content
                VStack(alignment: .leading, spacing: 3) {
                    Text(taskType.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)

                    Text(taskType.description)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(isTicked ? Color.blue.opacity(0.1) : Color.gray.opacity(0.1))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(isTicked ? Color.blue.opacity(0.3) : Color.clear, lineWidth: 2)
                    )
            )
        }
        .disabled(isTicked)
        .accessibilityIdentifier("onboarding.taskDemo.\(taskType.rawValue)")
        .accessibilityValue(Text(isTicked ? .taskStatusCompleted : .taskStatusPending))
    }
}

// MARK: - Reminder Permission Row
/// Tells the caregiver the selected tasks can't remind them yet, with the one button their
/// current authorization status calls for. Shown only while that is true — see
/// `OnboardingTaskSetupModel.reminderPrompt`.
private struct ReminderPermissionRow: View {
    let prompt: OnboardingTaskSetupModel.ReminderPrompt
    let onAllowNotifications: () -> Void
    let onOpenNotificationSettings: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let messageLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))

        VStack(alignment: .leading, spacing: 12) {
            messageLayout {
                Image(systemName: "bell.slash.fill")
                    .foregroundStyle(Theme.iconReminder)
                    .accessibilityHidden(true)

                Text(.onboardingTaskSetupReminderRowMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            ReminderPermissionActionButton(
                prompt: prompt,
                onAllowNotifications: onAllowNotifications,
                onOpenNotificationSettings: onOpenNotificationSettings
            )
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(16)
        .background(Theme.backgroundGroupedSecondary, in: .rect(cornerRadius: 12))
    }
}

/// The reminder row's one button: which action it takes depends on the prompt case.
private struct ReminderPermissionActionButton: View {
    let prompt: OnboardingTaskSetupModel.ReminderPrompt
    let onAllowNotifications: () -> Void
    let onOpenNotificationSettings: () -> Void

    var body: some View {
        switch prompt {
        case .none:
            EmptyView()
        case .askAgain:
            Button(String(localized: .onboardingTaskSetupReminderRowAllow), systemImage: "bell.badge", action: onAllowNotifications)
                .font(.footnote.bold())
        case .openSettings:
            Button(String(localized: .onboardingTaskSetupReminderRowOpenSettings), systemImage: "gearshape", action: onOpenNotificationSettings)
                .font(.footnote.bold())
        }
    }
}

#Preview {
    TaskSetupView(onContinue: { print("Continue") })
}

#Preview("Reminder row — allow") {
    TaskSetupView(reminderPrompt: .askAgain, onContinue: {})
}

#Preview("Reminder row — settings") {
    TaskSetupView(reminderPrompt: .openSettings, onContinue: {})
}
