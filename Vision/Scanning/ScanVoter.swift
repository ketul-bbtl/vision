import Foundation

/// Decides when a code has been read reliably enough to act on.
///
/// One read can be wrong, so a code needs two votes in a short time. Once answered it
/// stays quiet until it has been out of view for a while, so staring at a box gives one answer.
nonisolated struct ScanVoter: Sendable {
    var votesNeeded = 2
    var window: Duration = .seconds(2.5)
    var forgetAfter: Duration = .seconds(3)

    private struct Tally {
        var count: Int
        var first: ContinuousClock.Instant
        var last: ContinuousClock.Instant
    }

    private var tallies: [ScanCode: Tally] = [:]
    private var answered: [ScanCode: ContinuousClock.Instant] = [:]

    /// True while a code that was already answered stays in view.
    mutating func isAnswered(_ code: ScanCode, at now: ContinuousClock.Instant) -> Bool {
        answered = answered.filter { now - $0.value < forgetAfter }
        guard answered[code] != nil else { return false }
        answered[code] = now
        return true
    }

    /// Returns the moment the code was first seen, on the one read that confirms it.
    mutating func see(_ code: ScanCode, votes: Int = 1, at now: ContinuousClock.Instant) -> ContinuousClock.Instant? {
        tallies = tallies.filter { now - $0.value.last < window }
        guard !isAnswered(code, at: now) else { return nil }
        var tally = tallies[code] ?? Tally(count: 0, first: now, last: now)
        tally.count += votes
        tally.last = now
        guard tally.count >= votesNeeded else {
            tallies[code] = tally
            return nil
        }
        tallies[code] = nil
        answered[code] = now
        return tally.first
    }
}
