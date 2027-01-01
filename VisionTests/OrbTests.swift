import Foundation
import Testing
@testable import VisionApp

/// How the orb moves from one mood to another.
@Suite struct OrbTests {
    private func run(_ motion: inout OrbMotion, _ mood: OrbMotion.Mood, seconds: Double = 3, voice: Double = 0, sinceWord: Double = .infinity, isStill: Bool = false) {
        for _ in 0..<Int(seconds * 60) { motion.advance(by: 1 / 60, mood: mood, voice: voice, sinceWord: sinceWord, isStill: isStill) }
    }

    @Test func comesApartOnlyWhileChecking() {
        var motion = OrbMotion()
        run(&motion, .checking)
        #expect(motion.scatter > 0.99)
        run(&motion, .speaking)
        #expect(motion.scatter < 0.01)
    }

    @Test func changesWithoutAJump() {
        var motion = OrbMotion()
        run(&motion, .listening, voice: 1)
        var before = motion
        for mood in [OrbMotion.Mood.checking, .speaking, .seeing, .trouble, .off, .idle] {
            for _ in 0..<12 {
                motion.advance(by: 1 / 60, mood: mood, sinceWord: 0)
                #expect(abs(motion.scatter - before.scatter) < 0.1)
                #expect(abs(motion.level - before.level) < 0.25)
                #expect(motion.time >= before.time)
                before = motion
            }
        }
    }

    @Test func swellsWithTheVoice() {
        var quiet = OrbMotion(), loud = OrbMotion()
        run(&quiet, .listening)
        run(&loud, .listening, voice: 1)
        #expect(loud.level > quiet.level + 0.5)

        var word = OrbMotion(), pause = OrbMotion()
        run(&word, .speaking, sinceWord: 0)
        run(&pause, .speaking, sinceWord: 2)
        #expect(word.level > pause.level + 0.5)
    }

    @Test func aLongPauseIsNotCaughtUpWith() {
        var motion = OrbMotion()
        let before = motion.time
        motion.advance(by: 600, mood: .checking)
        #expect(motion.time - before < 0.1)
        motion.advance(by: -5, mood: .checking)
        #expect(motion.time >= before)
    }

    @Test func standsStillWithReducedMotion() {
        var motion = OrbMotion()
        let before = motion.time
        run(&motion, .checking, voice: 1, sinceWord: 0, isStill: true)
        #expect(motion.time == before)
        #expect(motion.scatter > 0.99)
        #expect(abs(motion.level - 0.2) < 0.01)
    }
}
