import Testing
@testable import Purrtine

struct PressScaleButtonStyleTests {
    @Test
    func pressingShrinksAndDims() {
        let appearance = PressScaleButtonStyle.Appearance(isPressed: true, reduceMotion: false)

        #expect(appearance.scale == 0.97)
        #expect(appearance.opacity == 0.9)
    }

    @Test
    func reduceMotionKeepsTheSizeAndStillDims() {
        let appearance = PressScaleButtonStyle.Appearance(isPressed: true, reduceMotion: true)

        #expect(appearance.scale == 1)
        #expect(appearance.opacity == 0.9)
    }

    @Test(arguments: [false, true])
    func restingButtonIsUnchanged(reduceMotion: Bool) {
        let appearance = PressScaleButtonStyle.Appearance(isPressed: false, reduceMotion: reduceMotion)

        #expect(appearance.scale == 1)
        #expect(appearance.opacity == 1)
    }
}
