import CoreGraphics

/// What the Whiskers cat is allowed to do (stage 2 decisions 6 to 8).
nonisolated struct WhiskersCatMotion: Equatable {
    /// Below this height the cat does not animate.
    static let animationMinimumHeight: CGFloat = 56
    /// Large text grows the cat up to here.
    static let maximumHeight: CGFloat = 144

    let blinks: Bool
    let swaysTail: Bool

    /// Under Reduce Motion the cat is still: no blink, no sway (HIG: reduce repetitive animation).
    init(height: CGFloat, reduceMotion: Bool, swaysTail: Bool, isAppActive: Bool = true) {
        let moves = isAppActive && reduceMotion == false && height >= Self.animationMinimumHeight
        self.blinks = moves
        self.swaysTail = moves && swaysTail
    }

    static func height(forScaled scaled: CGFloat) -> CGFloat {
        min(scaled, maximumHeight)
    }

    /// Runs `beat` again and again until the surrounding task is cancelled, so nothing runs once the
    /// cat leaves the screen.
    @MainActor
    static func repeatUntilCancelled(_ beat: () async throws -> Void) async {
        while Task.isCancelled == false {
            do {
                try await beat()
            } catch {
                return
            }
        }
    }
}
