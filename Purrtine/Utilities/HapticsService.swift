import SwiftUI
import UIKit

// MARK: - Haptics Protocol

/// Haptic feedback is UI feedback. Every call site is a SwiftUI view, and the
/// UIKit feedback generators are main-actor types, so the protocol is declared
/// on the main actor. The compiler now enforces at every call site what the
/// implementations used to check with `Thread.isMainThread` at runtime.
@MainActor
protocol Haptics {
    func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle)
    func notify(_ type: UINotificationFeedbackGenerator.FeedbackType)
    func selection()
}

// MARK: - Default Haptics Service
final class DefaultHapticsService: Haptics {
    private let userDefaults: UserDefaults
    // Kept and re-prepared after each use, so the next tap answers without a delay.
    private var impactGenerators: [UIImpactFeedbackGenerator.FeedbackStyle: UIImpactFeedbackGenerator] = [:]
    private let notificationGenerator = UINotificationFeedbackGenerator()
    private let selectionGenerator = UISelectionFeedbackGenerator()

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        guard isHapticFeedbackEnabled else {
            #if DEBUG
            print("(Haptics disabled) impact(\(style))")
            #endif
            return
        }

        let generator = impactGenerators[style] ?? UIImpactFeedbackGenerator(style: style)
        impactGenerators[style] = generator
        generator.impactOccurred()
        generator.prepare()
    }

    func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard isHapticFeedbackEnabled else {
            #if DEBUG
            print("(Haptics disabled) notify(\(type))")
            #endif
            return
        }

        notificationGenerator.notificationOccurred(type)
        notificationGenerator.prepare()
    }

    func selection() {
        guard isHapticFeedbackEnabled else {
            #if DEBUG
            print("(Haptics disabled) selection()")
            #endif
            return
        }

        selectionGenerator.selectionChanged()
        selectionGenerator.prepare()
    }

    private var isHapticFeedbackEnabled: Bool {
        SettingsPreferences.isHapticFeedbackEnabled(in: userDefaults)
    }
}

// MARK: - Dummy Haptics Service (for fallback)
private final class DummyHapticsService: Haptics {
    nonisolated init() { }

    func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        // No-op implementation for fallback
    }

    func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        // No-op implementation for fallback
    }

    func selection() {
        // No-op implementation for fallback
    }
}

extension EnvironmentValues {
    @Entry var haptics: Haptics = DummyHapticsService()
}
