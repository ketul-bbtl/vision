import Foundation
import Synchronization
import UIKit
import os

/// Runs the natural voice, and knows when not to.
///
/// It must never cost the wearer an answer: when it cannot speak, `Speaker` uses the iPhone's own
/// voice. But whoever has chosen this voice wants to hear it and not a change of voices. So it gets
/// as long as a sentence needs, and comes back by itself after a problem.
nonisolated final class NaturalVoice: @unchecked Sendable {
    enum Status: Equatable, Sendable {
        case off
        case loading
        case ready
        /// Both are tried again after a while, or when the wearer asks for it.
        case tooSlow
        case failed
    }

    /// Why the iPhone's voice spoke, although the wearer has chosen this one.
    enum Excuse: Sendable {
        /// The phone was locked or showed another app. iOS lets nobody use the graphics chip then.
        case away
        case loading
        case slow
        case failed
        case noMemory
    }

    enum News: Equatable, Sendable {
        case status(Status)
        /// `nil` once it speaks again.
        case excuse(Excuse?)
    }

    private struct State {
        var status = Status.off
        var maker: (any SpeechMaker)?
        /// The voice the wearer has chosen.
        var wanted: URL?
        /// The text being made into speech. Anything else is out of date.
        var job: UUID?
        var isMaking = false
        var isInFront = true
        /// How long the last pieces took, as a share of their length.
        var work: [Double] = []
        /// How often in a row it was late or could not say something.
        var misses = 0
        /// How often it was loaded again by itself, when that was last needed, and whether the next
        /// time has come while the phone was locked.
        var retries = 0
        var failedAt = ContinuousClock.now
        var isDue = false
        /// Why it is not there, and what the wearer has been told.
        var problem = Excuse.loading
        var excuse: Excuse?
        /// Counts loads, so that a late one cannot undo a newer choice.
        var round = 0
        var loadsSince = ContinuousClock.now
    }

    /// The least and the most to wait for a piece, and how much longer while the voice still loads.
    private static let patience: TimeInterval = 4
    private static let longestPatience: TimeInterval = 8
    private static let loading: TimeInterval = 4
    /// A load that takes longer than this has a problem, and is not waited for.
    private static let longestLoad: TimeInterval = 8
    /// How much of the time a usual iPhone needs, before that is known.
    private static let usualWork = 0.4
    /// How many letters are spoken in a second.
    private static let pace = 14.0
    /// The first piece is short enough to be made in this time, so that the answer begins soon.
    private static let start: TimeInterval = 1.2
    /// The model takes ten seconds of speech at a time.
    private static let longest = 140
    private static let shortest = 40
    /// The room in memory that the voice needs, and what has to stay free for the camera and the rest.
    private static let need = 350_000_000
    private static let reserve = 250_000_000
    /// The first wait before it is tried again, which doubles each time, and the longest.
    private static let rest: TimeInterval = 10
    private static let longestRest: TimeInterval = 300

    private let state = Mutex(State())
    private let queue = DispatchQueue(label: "vision.natural", qos: .userInitiated)
    private let loader: @Sendable (URL) throws -> any SpeechMaker
    private let settings: UserDefaults
    private let room: @Sendable () -> Int
    private let timeScale: Double
    private let report: @Sendable (News) -> Void
    private let center: NotificationCenter
    private var observers: [any NSObjectProtocol] = []

    /// Counts how often in a row the app died while the voice was loading. Once can be chance, such as
    /// when the wearer closes the app just then. After the second time it is not tried again until the
    /// wearer asks for it, or the app might never open.
    private static let mark = "natural voice is loading"

    /// - Parameter room: How much memory iOS still gives to this app. 0 when that is not known.
    /// - Parameter timeScale: For tests, which cannot wait for minutes.
    init(
        loader: @escaping @Sendable (URL) throws -> any SpeechMaker = Heart.load,
        settings: UserDefaults = .standard,
        room: @escaping @Sendable () -> Int = { os_proc_available_memory() },
        timeScale: Double = 1,
        center: NotificationCenter = .default,
        report: @escaping @Sendable (News) -> Void
    ) {
        self.loader = loader
        self.settings = settings
        self.room = room
        self.timeScale = timeScale
        self.center = center
        self.report = report
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in self?.moved(toFront: false) },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { [weak self] _ in self?.moved(toFront: true) },
            center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [weak self] _ in self?.makeRoom() },
        ]
    }

    deinit { observers.forEach(center.removeObserver) }

    var status: Status { state.withLock { $0.status } }

    /// Also true while it loads, because then it is worth a short wait.
    var canSpeak: Bool {
        state.withLock {
            let isComing = $0.status == .loading && ContinuousClock.now - $0.loadsSince < .seconds(Self.longestLoad * timeScale)
            return $0.isInFront && ($0.status == .ready || isComing)
        }
    }

    // MARK: - Load

    /// - Parameter again: True when the wearer asks for it, so an earlier failure does not count.
    func load(_ file: URL, again: Bool = false) {
        if again { settings.removeObject(forKey: Self.mark) }
        let isWaiting = state.withLock {
            $0.wanted = file
            if again { $0.retries = 0 }
            return again || $0.status == .off
        }
        guard isWaiting else { return }
        guard settings.integer(forKey: Self.mark) < 2 else {
            state.withLock {
                $0.status = .failed
                $0.problem = .failed
            }
            return report(.status(.failed))
        }
        load()
    }

    private func load() {
        let free = room()
        let next: (file: URL, round: Int, fits: Bool)? = state.withLock {
            guard let file = $0.wanted, $0.status != .loading, $0.status != .ready else { return nil }
            // Once it had to make room, it only comes back when there is enough for everything.
            let fits = free == 0 || free > Self.need + ($0.problem == .noMemory ? Self.reserve : 0)
            $0.status = fits ? .loading : .off
            $0.problem = fits ? .loading : .noMemory
            $0.isDue = false
            $0.misses = 0
            $0.work = []
            $0.round += 1
            $0.loadsSince = .now
            return (file, $0.round, fits)
        }
        guard let next else { return }
        report(.status(next.fits ? .loading : .off))
        guard next.fits else { return tryAgain() }
        queue.async { [self] in
            settings.set(settings.integer(forKey: Self.mark) + 1, forKey: Self.mark)
            defer { settings.removeObject(forKey: Self.mark) }
            do {
                let maker = try loader(next.file)
                // The first words are always the slowest, and nobody is waiting for these. The next
                // ones show how fast this iPhone is.
                _ = try maker.sound(of: "The voice is ready to speak now.")
                let (sound, work) = try measured("How can I help you with your work today?", by: maker)
                guard sound.isUsable else { throw CocoaError(.featureUnsupported) }
                state.withLock { if $0.round == next.round { $0.work = [work] } }
                finish(next.round, .ready, with: maker)
            } catch {
                // Locking the phone during the load is not the voice's fault.
                guard state.withLock({ $0.isInFront }) else { return finish(next.round, .off, because: .loading) }
                finish(next.round, .failed, because: .failed)
                tryAgain()
            }
        }
    }

    func unload() {
        state.withLock {
            $0.wanted = nil
            $0.excuse = nil
        }
        letGo(as: .off, because: .loading)
        report(.excuse(nil))
    }

    private func letGo(as status: Status, because problem: Excuse) {
        let hasChanged = state.withLock {
            guard $0.status == .ready || $0.status == .loading || status == .off && $0.status != .off else { return false }
            if $0.isMaking { $0.maker?.cancel() }
            $0.round += 1
            $0.status = status
            $0.problem = problem
            $0.maker = nil
            return true
        }
        if hasChanged { report(.status(status)) }
    }

    private func finish(_ round: Int, _ status: Status, because problem: Excuse = .loading, with maker: (any SpeechMaker)? = nil) {
        let isCurrent = state.withLock {
            guard $0.round == round else { return false }
            $0.status = status
            $0.problem = problem
            $0.maker = maker
            return true
        }
        if isCurrent { report(.status(status)) }
    }

    private func moved(toFront: Bool) {
        let (isLoading, isWanted) = state.withLock {
            $0.isInFront = toFront
            if !toFront, $0.isMaking { $0.maker?.cancel() }
            return ($0.status == .loading, $0.wanted != nil && ($0.status == .off || $0.isDue))
        }
        // iOS often ends apps in the background. That says nothing about the voice.
        if !toFront, isLoading { settings.removeObject(forKey: Self.mark) }
        if toFront, isWanted { load() }
    }

    /// The camera and the answers matter more than the voice. But iOS warns every app, also the one
    /// in front with plenty of room.
    private func makeRoom() {
        let free = room()
        let hasToGo = state.withLock { ($0.status == .ready || $0.status == .loading) && (!$0.isInFront || free < Self.reserve) }
        guard hasToGo else { return }
        letGo(as: .off, because: .noMemory)
        tryAgain()
    }

    /// What was wrong is often over after a while. Each try comes later than the one before, unless
    /// the voice has worked for long in between.
    private func tryAgain(after least: TimeInterval = rest) {
        let (round, wait) = state.withLock { state in
            let now = ContinuousClock.now
            if now - state.failedAt > .seconds(2 * Self.longestRest * timeScale) { state.retries = 0 }
            state.failedAt = now
            state.retries += 1
            return (state.round, min(max(Self.rest * pow(2, Double(state.retries - 1)), least), Self.longestRest))
        }
        queue.asyncAfter(deadline: .now() + wait * timeScale) { [weak self] in
            guard let self else { return }
            let isNow = state.withLock {
                guard $0.round == round else { return false }
                $0.isDue = !$0.isInFront
                return $0.isInFront
            }
            if isNow { load() }
        }
    }

    // MARK: - Speak

    /// Parts of an answer, short enough for this iPhone to begin soon.
    func pieces(of text: String) -> [String] {
        let letters = state.withLock { Self.start / ($0.work.max() ?? Self.usualWork) * Self.pace }
        return SpokenText.pieces(of: text, first: Int(min(max(letters, Double(Self.shortest)), Double(Self.longest))), others: Self.longest)
    }

    /// How long to wait for this piece before the iPhone's voice says it. A long sentence takes
    /// longer, and a moment of silence is better than another voice.
    func patience(for piece: String) -> TimeInterval {
        state.withLock {
            let expected = Double(SpokenText.length(of: piece)) / Self.pace * ($0.work.max() ?? Self.usualWork)
            return min(max(3 * expected, Self.patience), Self.longestPatience) + ($0.status == .loading ? Self.loading : 0)
        }
    }

    /// Makes one piece after another. `made` gets each sound, or nil once the rest cannot be made.
    func make(_ pieces: [String], for job: UUID, made: @escaping @Sendable (Sound?) -> Void) {
        state.withLock {
            if $0.isMaking { $0.maker?.cancel() }
            $0.job = job
        }
        // While the voice loads, this waits behind it.
        queue.async { [self] in
            for piece in pieces {
                // A cancelled text can take the next one with it, so that one gets a second try.
                guard let sound = attempt(piece, for: job) ?? attempt(piece, for: job) else {
                    if state.withLock({ $0.job == job }) { made(nil) }
                    return
                }
                made(sound)
            }
        }
    }

    private func attempt(_ piece: String, for job: UUID) -> Sound? {
        let maker: (any SpeechMaker)? = state.withLock {
            guard $0.job == job, $0.isInFront, let maker = $0.maker else { return nil }
            $0.isMaking = true
            return maker
        }
        guard let maker else { return nil }
        let made = try? measured(SpokenText.readable(piece), by: maker)
        let isStillWanted = state.withLock {
            $0.isMaking = false
            return $0.job == job && $0.isInFront
        }
        guard isStillWanted, let made, made.sound.isUsable else { return nil }
        learn(made.work)
        return made.sound
    }

    private func measured(_ text: String, by maker: any SpeechMaker) throws -> (sound: Sound, work: Double) {
        let start = ContinuousClock.now
        let sound = try maker.sound(of: text)
        return (sound, (ContinuousClock.now - start).seconds / max(sound.length, 0.1))
    }

    /// Speech that takes longer to make than to hear has holes in it, and nobody wants to hear that.
    private func learn(_ work: Double) {
        let isTooSlow = state.withLock {
            $0.work = ($0.work + [work]).suffix(3)
            return $0.work.count == 3 && $0.work.allSatisfy { $0 > 1.1 }
        }
        guard isTooSlow else { return }
        letGo(as: .tooSlow, because: .slow)
        tryAgain(after: Self.longestRest)
    }

    func cancel(_ job: UUID) {
        state.withLock {
            guard $0.job == job else { return }
            $0.job = nil
            if $0.isMaking { $0.maker?.cancel() }
        }
    }

    // MARK: - What the wearer heard

    func wasHeard() {
        state.withLock { $0.misses = 0 }
        tell(nil)
    }

    /// The iPhone's voice had to speak. Without a reason it was not even tried.
    func wasMissed(because reason: Excuse? = nil) {
        let (excuse, hasGivenUp) = state.withLock { state -> (Excuse?, Bool) in
            guard state.wanted != nil else { return (nil, false) }
            guard state.isInFront else { return (.away, false) }
            guard let reason, state.status == .ready else { return (state.problem, false) }
            state.misses += 1
            return (reason, state.misses >= 2)
        }
        tell(excuse)
        // Something is stuck or broken, perhaps since the phone was locked in the middle of a word.
        // A fresh start helps more than trying it again and again.
        guard hasGivenUp, let reason else { return }
        letGo(as: reason == .slow ? .tooSlow : .failed, because: reason)
        tryAgain()
    }

    private func tell(_ excuse: Excuse?) {
        let isNew = state.withLock { state in
            defer { state.excuse = excuse }
            return state.excuse != excuse
        }
        if isNew { report(.excuse(excuse)) }
    }
}
