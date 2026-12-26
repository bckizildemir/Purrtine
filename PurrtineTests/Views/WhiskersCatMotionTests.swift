import CoreGraphics
import Testing
@testable import Purrtine

struct WhiskersCatMotionTests {
    @Test
    func blinksAndSwaysWhereTheTailIsAllowed() {
        let motion = WhiskersCatMotion(height: 96, reduceMotion: false, swaysTail: true)
        #expect(motion.blinks)
        #expect(motion.swaysTail)
    }

    @Test
    func tailStaysStillWhereItIsNotAsked() {
        let motion = WhiskersCatMotion(height: 96, reduceMotion: false, swaysTail: false)
        #expect(motion.blinks)
        #expect(motion.swaysTail == false)
    }

    @Test
    func reduceMotionKeepsTheCatStill() {
        let motion = WhiskersCatMotion(height: 96, reduceMotion: true, swaysTail: true)
        #expect(motion.blinks == false)
        #expect(motion.swaysTail == false)
    }

    @Test
    func theCatRestsWhileTheAppIsNotActive() {
        let motion = WhiskersCatMotion(height: 96, reduceMotion: false, swaysTail: true, isAppActive: false)
        #expect(motion.blinks == false)
        #expect(motion.swaysTail == false)
    }

    @Test(arguments: [(CGFloat(28), false), (55, false), (56, true)])
    func aSmallCatDoesNotAnimate(height: CGFloat, animates: Bool) {
        let motion = WhiskersCatMotion(height: height, reduceMotion: false, swaysTail: true)
        #expect(motion.blinks == animates)
        #expect(motion.swaysTail == animates)
    }

    @Test
    func largeTextStopsGrowingTheCatAtTheCap() {
        #expect(WhiskersCatMotion.height(forScaled: 96) == 96)
        #expect(WhiskersCatMotion.height(forScaled: 300) == 144)
    }

    @Test @MainActor
    func theLoopEndsWhenItsTaskIsCancelled() async {
        var beats = 0
        let loop = Task {
            await WhiskersCatMotion.repeatUntilCancelled {
                beats += 1
                try Task.checkCancellation()
                await Task.yield()
            }
        }
        while beats < 3 { await Task.yield() }
        loop.cancel()
        await loop.value
        let beatsAtEnd = beats
        await Task.yield()
        #expect(beats == beatsAtEnd)
    }
}
