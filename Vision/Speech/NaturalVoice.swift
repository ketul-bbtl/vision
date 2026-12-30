import Foundation
import Synchronization
import UIKit

/// Runs the natural voice, and knows when not to.
///
/// It must never cost the wearer an answer. Whenever it is not loaded, is too slow or fails,
/// `Speaker` uses the iPhone's own voice.
nonisolated final class NaturalVoice: @unchecked Sendable {
    enum Status: Equatable, Sendable {
        case off
        case loading
        case ready
        /// Not used again until the wearer asks for it.
        case tooSlow
        case failed
    }

    private struct State {
        var status = Status.off
        var maker: (any SpeechMaker)?
        /// The voice to load again after iOS has taken its memory back.
        var wanted: URL?
        /// The text being made into speech. Anything else is out of date.
        var job: UUID?
        var isMaking = false
        /// How often in a row the wearer waited too long.
        var delays = 0
        /// iOS lets no app use the graphics chip while the phone is locked.
        var isInFront = true
        /// Counts loads, so that a late one cannot undo a newer choice.
        var round = 0
    }

    private let state = Mutex(State())
    private let queue = DispatchQueue(label: "vision.natural", qos: .userInitiated)
    private let loader: @Sendable (URL) throws -> any SpeechMaker
    private let settings: UserDefaults
    private let report: @Sendable (Status) -> Void
    private var observers: [any NSObjectProtocol] = []

    /// Left behind when the app dies while the voice loads. Then the next launch does not try again,
    /// or the app might never open.
    private static let mark = "natural voice is loading"

    init(
        loader: @escaping @Sendable (URL) throws -> any SpeechMaker = Heart.load,
        settings: UserDefaults = .standard,
        report: @escaping @Sendable (Status) -> Void
    ) {
        self.loader = loader
        self.settings = settings
        self.report = report
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in self?.moved(toFront: false) },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { [weak self] _ in self?.moved(toFront: true) },
            // The camera and the answers matter more than the voice.
            center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [weak self] _ in self?.letGo() },
        ]
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    var status: Status { state.withLock { $0.status } }

    var canSpeak: Bool { state.withLock { $0.status == .ready && $0.isInFront } }

    // MARK: - Load

    /// - Parameter again: True when the wearer asks for it, so an earlier failure does not count.
    func load(_ file: URL, again: Bool = false) {
        let round: Int? = state.withLock {
            $0.wanted = file
            guard $0.status != .loading, $0.status != .ready else { return nil }
            guard again || $0.status == .off else { return nil }
            $0.status = .loading
            $0.delays = 0
            $0.round += 1
            return $0.round
        }
        guard let round else { return }
        guard again || !settings.bool(forKey: Self.mark) else {
            settings.removeObject(forKey: Self.mark)
            return finish(round, .failed)
        }
        report(.loading)
        queue.async { [self] in
            settings.set(true, forKey: Self.mark)
            defer { settings.removeObject(forKey: Self.mark) }
            do {
                let maker = try loader(file)
                // The first words are always the slowest. Nobody is waiting for these.
                guard try maker.sound(of: "The voice is ready to speak now.").isUsable else { return finish(round, .failed) }
                finish(round, .ready, with: maker)
            } catch {
                // Locking the phone during the load is not the voice's fault.
                finish(round, state.withLock { $0.isInFront } ? .failed : .off)
            }
        }
    }

    func unload() {
        state.withLock { $0.wanted = nil }
        letGo()
    }

    private func letGo() {
        let hasChanged = state.withLock {
            guard $0.status != .off else { return false }
            if $0.isMaking { $0.maker?.cancel() }
            $0.round += 1
            $0.status = .off
            $0.maker = nil
            $0.job = nil
            return true
        }
        if hasChanged { report(.off) }
    }

    private func finish(_ round: Int, _ status: Status, with maker: (any SpeechMaker)? = nil) {
        let isCurrent = state.withLock {
            guard $0.round == round else { return false }
            $0.status = status
            $0.maker = maker
            return true
        }
        if isCurrent { report(status) }
    }

    private func moved(toFront: Bool) {
        let wanted = state.withLock {
            $0.isInFront = toFront
            if !toFront, $0.isMaking { $0.maker?.cancel() }
            return $0.status == .off ? $0.wanted : nil
        }
        // iOS often ends apps in the background. That says nothing about the voice.
        if !toFront { settings.removeObject(forKey: Self.mark) }
        if toFront, let wanted { load(wanted) }
    }

    // MARK: - Speak

    /// Makes one piece after another. `made` gets each sound, or nil once the rest cannot be made.
    func make(_ pieces: [String], for job: UUID, made: @escaping @Sendable (Sound?) -> Void) {
        state.withLock {
            if $0.isMaking { $0.maker?.cancel() }
            $0.job = job
        }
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
        let sound = try? maker.sound(of: SpokenText.readable(piece))
        let isStillWanted = state.withLock {
            $0.isMaking = false
            return $0.job == job && $0.isInFront
        }
        guard isStillWanted, let sound, sound.isUsable else { return nil }
        return sound
    }

    func cancel(_ job: UUID) {
        state.withLock {
            guard $0.job == job else { return }
            $0.job = nil
            if $0.isMaking { $0.maker?.cancel() }
        }
    }

    /// Two long waits in a row mean this iPhone is too slow for it.
    func note(wasLate: Bool) {
        let hasGivenUp = state.withLock {
            $0.delays = wasLate ? $0.delays + 1 : 0
            guard $0.delays >= 2, $0.status == .ready else { return false }
            $0.status = .tooSlow
            $0.maker = nil
            return true
        }
        if hasGivenUp { report(.tooSlow) }
    }
}
