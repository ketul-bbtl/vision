import Foundation

/// How the orb moves. It knows nothing about drawing, see `Orb.swift` for that.
///
/// Every value eases towards its target on each frame, so any mood can turn into any other
/// halfway through a movement without a jump.
nonisolated struct OrbMotion: Equatable {
    enum Mood: Equatable {
        /// Nothing is going on.
        case idle
        case listening
        /// Waiting for the ERP or for Claude. The orb comes apart into a turning ring of dots.
        case checking
        case speaking
        /// A code is in view.
        case seeing
        /// The ERP has no answer.
        case trouble
        /// Nobody can ask anything.
        case off
    }

    /// Runs faster or slower with the mood, so the clouds never jump.
    private(set) var time = 7.3
    /// How much the orb swells, from 0 to about 1.
    private(set) var level = 0.1
    /// 0 is the whole orb, 1 is the ring of dots.
    private(set) var scatter = 0.0
    /// How yellow, red and grey it is.
    private(set) var mark = 0.0
    private(set) var trouble = 0.0
    private(set) var dim = 0.0

    private var speed = 0.3
    private var clock = 0.0

    init() {}

    /// - Parameters:
    ///   - voice: How loud the wearer is, from 0 to 1.
    ///   - sinceWord: How long ago the app began its latest word.
    ///   - isStill: For people who have asked for less motion. Colours still change, and nothing moves.
    mutating func advance(by step: TimeInterval, mood: Mood, voice: Double = 0, sinceWord: TimeInterval = .infinity, isStill: Bool = false) {
        // After a pause it goes on where it was.
        let step = min(max(step, 0), 0.05)
        clock += step

        func ease(_ value: inout Double, to target: Double, rate: Double) {
            value += (target - value) * (1 - exp(-rate * step))
        }

        ease(&speed, to: Self.speed(of: mood), rate: 3.5)
        ease(&scatter, to: mood == .checking ? 1 : 0, rate: 5)
        ease(&mark, to: mood == .seeing ? 1 : 0, rate: 7)
        ease(&trouble, to: mood == .trouble ? 1 : 0, rate: 3.5)
        ease(&dim, to: mood == .off ? 1 : 0, rate: 3.5)
        guard !isStill else { return ease(&level, to: 0.2, rate: 7) }

        time += step * speed
        let target: Double = switch mood {
        // Jumps with each word and falls away until the next one.
        case .speaking: 0.18 + 0.82 * exp(-max(sinceWord, 0) / 0.26)
        case .listening: 0.14 + 0.03 * sin(clock * 2.2) + 0.75 * min(max(voice, 0), 1)
        case .checking: 0.22 + 0.06 * sin(clock * 3)
        case .seeing: 0.3
        case .idle, .trouble: 0.1 + 0.05 * sin(clock * 1.6)
        case .off: 0
        }
        ease(&level, to: target, rate: mood == .speaking || mood == .listening ? 13 : 7)
    }

    private static func speed(of mood: Mood) -> Double {
        switch mood {
        case .idle: 0.3
        case .listening: 0.45
        case .checking: 1.3
        case .speaking: 0.95
        case .seeing: 0.6
        case .trouble: 0.25
        case .off: 0.04
        }
    }
}
