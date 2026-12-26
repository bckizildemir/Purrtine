import SwiftUI

/// Press feedback for standalone calls to action and cards.
///
/// Do not use it on toolbar buttons, or on rows in `List` or `Form`: the system gives those their own feedback.
struct PressScaleButtonStyle: ButtonStyle {
    /// How the label looks for one press state. Reduce Motion drops the shrink and keeps the dim.
    nonisolated struct Appearance {
        let scale: Double
        let opacity: Double

        init(isPressed: Bool, reduceMotion: Bool) {
            scale = isPressed && reduceMotion == false ? 0.97 : 1
            opacity = isPressed ? 0.9 : 1
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let appearance = Appearance(isPressed: configuration.isPressed, reduceMotion: reduceMotion)

        configuration.label
            .scaleEffect(appearance.scale)
            .opacity(appearance.opacity)
            .animation(configuration.isPressed ? Motion.pressDown : Motion.pressUp, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressScaleButtonStyle {
    static var pressScale: PressScaleButtonStyle { PressScaleButtonStyle() }
}
