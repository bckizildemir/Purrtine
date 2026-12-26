import SwiftUI

/// The line-art Whiskers cat, drawn in code: one stroke weight, round caps, the app accent.
/// A placeholder until an illustrator draws it (stage 2 decisions 5 to 8).
struct WhiskersCatView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @ScaledMetric private var scaledHeight: CGFloat
    @State private var eyeOpenness: CGFloat = 1
    @State private var tailAngle: Double = 0

    private let swaysTail: Bool

    init(height: CGFloat = 96, swaysTail: Bool = false) {
        _scaledHeight = ScaledMetric(wrappedValue: height, relativeTo: .body)
        self.swaysTail = swaysTail
    }

    private var height: CGFloat { WhiskersCatMotion.height(forScaled: scaledHeight) }

    private var motion: WhiskersCatMotion {
        WhiskersCatMotion(
            height: height,
            reduceMotion: reduceMotion,
            swaysTail: swaysTail,
            isAppActive: scenePhase == .active
        )
    }

    private var style: StrokeStyle {
        StrokeStyle(lineWidth: max(1.5, height * 0.028), lineCap: .round, lineJoin: .round)
    }

    var body: some View {
        ZStack {
            WhiskersCatShape(part: .tail)
                .stroke(Theme.accent, style: style)
                .rotationEffect(.degrees(tailAngle), anchor: UnitPoint(x: 0.66, y: 0.82))
            WhiskersCatShape(part: .outline)
                .stroke(Theme.accent, style: style)
            WhiskersCatShape(part: .eyes)
                .fill(Theme.accent)
                .scaleEffect(x: 1, y: eyeOpenness, anchor: UnitPoint(x: 0.5, y: 0.32))
        }
        .frame(width: height * 5 / 6, height: height)
        // Both loops are cancelled when the view disappears or the app stops being active,
        // and start again from rest.
        .task(id: motion.blinks) { await blink() }
        .task(id: motion.swaysTail) { await swayTail() }
        .accessibilityHidden(true)
    }

    private func blink() async {
        eyeOpenness = 1
        guard motion.blinks else { return }
        await WhiskersCatMotion.repeatUntilCancelled {
            // The pause between two blinks is the animation itself, not a wait for something to happen.
            // swiftlint:disable:next no_sleep_in_app
            try await Task.sleep(for: .seconds(Double.random(in: 3...4)))
            withAnimation(.easeIn(duration: 0.05)) { eyeOpenness = 0.1 }
            // swiftlint:disable:next no_sleep_in_app
            try await Task.sleep(for: .milliseconds(120))
            withAnimation(.easeOut(duration: 0.08)) { eyeOpenness = 1 }
        }
    }

    private func swayTail() async {
        tailAngle = 0
        guard motion.swaysTail else { return }
        await WhiskersCatMotion.repeatUntilCancelled {
            let next: Double = tailAngle < 0 ? 9 : -9
            withAnimation(.easeInOut(duration: 1.3)) { tailAngle = next }
            // One swing lasts as long as its animation.
            // swiftlint:disable:next no_sleep_in_app
            try await Task.sleep(for: .seconds(1.3))
        }
    }
}

#if DEBUG
#Preview("Whiskers cat") {
    HStack(spacing: 24) {
        WhiskersCatView(height: 56)
        WhiskersCatView(swaysTail: true)
    }
    .padding()
}
#endif
