import AVFoundation
import UIKit
import os

/// The microphone and the voice in one place, while the microphone is on.
///
/// Apple's voice processing takes out of the microphone's sound what the app itself is playing.
/// It can only do that well when both go through the same engine. That is what lets the wearer
/// speak while the app speaks.
nonisolated final class TalkAudio: @unchecked Sendable {
    /// Something that is being played. Used on the speaker's queue only.
    nonisolated protocol Playing: AnyObject {
        var isPlaying: Bool { get }
        func stop()
        /// Keeps its place.
        func pause()
        /// False when it cannot go on.
        func resume() -> Bool
    }

    private struct Parts {
        let engine: AVAudioEngine
        let player: AVAudioPlayerNode
        /// What the microphone gave and the loudspeaker took when it was built.
        let formats: [AVAudioFormat]

        /// It can go on where it stopped.
        var fits: Bool { formats == Self.formats(of: engine) }

        static func formats(of engine: AVAudioEngine) -> [AVAudioFormat] {
            [engine.inputNode.outputFormat(forBus: 0), engine.outputNode.outputFormat(forBus: 0)]
        }
    }

    static let format = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!
    private static let log = Logger(subsystem: "in.brainbean.vision", category: "talk")

    private let lock = NSLock()
    // Only touched under the lock.
    private var parts: Parts?
    private var take: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private var observers: [any NSObjectProtocol] = []
    /// How often it was started again because no sound came, and since when it cannot be started.
    private var deafStarts = 0
    private var failsSince: ContinuousClock.Instant?

    /// The same without the lock, which can be busy for half a second.
    private let cancelsEcho = OSAllocatedUnfairLock(initialState: false)
    /// When the microphone last gave any sound, silence included.
    private let lastSound = OSAllocatedUnfairLock(initialState: (time: ContinuousClock.now, isReal: false))
    /// A call, Siri or music has the sound, and must not be disturbed.
    private let isInterrupted = OSAllocatedUnfairLock(initialState: false)

    var isRunning: Bool { lock.withLock { parts?.engine.isRunning ?? false } }

    /// The microphone can stay open while the app speaks: the echo is taken out, or the sound goes
    /// to the wearer's ears only.
    var hearsWhileSpeaking: Bool { cancelsEcho.withLock { $0 } || AudioRoute.isAtTheEar }

    /// - Parameter take: Gets the microphone's sound, on the audio thread.
    /// - Parameter changed: The engine has stopped by itself, such as after a call. Call `restart`.
    func open(changed: @escaping @Sendable () -> Void, take: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws {
        try lock.withLock {
            guard parts == nil else { return }
            self.take = take
            parts = try start()
            deafStarts = 0
            failsSince = nil
            isInterrupted.withLock { $0 = false }
            // The sound format changes when the glasses switch mode, and calls stop the engine. That
            // a call is over is not always told, but then the wearer comes back to the app.
            for name in [Notification.Name.AVAudioEngineConfigurationChange, AVAudioSession.interruptionNotification, UIApplication.didBecomeActiveNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [isInterrupted] note in
                    let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                    let isGoing = isInterrupted.withLock { isInterrupted in
                        if name != .AVAudioEngineConfigurationChange { isInterrupted = type == AVAudioSession.InterruptionType.began.rawValue }
                        return isInterrupted
                    }
                    if !isGoing { changed() }
                })
            }
        }
    }

    /// - Parameter isDeaf: It runs, but gives no sound.
    /// - Returns: False when that was not needed.
    @discardableResult func restart(isDeaf: Bool = false) throws -> Bool {
        try lock.withLock {
            guard let old = parts, isDeaf || !old.engine.isRunning else { return false }
            old.player.stop()
            try AVAudioSession.sharedInstance().setActive(true)
            // With voice processing, iOS stops a new engine once more soon after its start. The old
            // one goes on at once, as long as the sound has kept its format.
            if !isDeaf, old.fits, (try? old.engine.start()) != nil { return true }
            stop(old)
            // The old engine is kept on failure, so that a later try is possible.
            parts = try start()
            return true
        }
    }

    enum Health { case good, restarted, waiting, lost }

    /// Starts the sound again if it has stopped. Call this now and then.
    @discardableResult func checkUp() -> Health {
        guard !isInterrupted.withLock({ $0 }) else { return .waiting }
        let now = ContinuousClock.now
        let (isDeaf, isRunning) = lock.withLock {
            guard let parts else { return (false, true) }
            let sound = lastSound.withLock { $0 }
            if sound.isReal { deafStarts = 0 }
            // If that does not help, it is tried less and less often, because it stops the voice too.
            return (now - sound.time > .seconds(3 * pow(2, Double(min(deafStarts, 6)))), parts.engine.isRunning)
        }
        guard isDeaf || !isRunning else { return .good }
        do {
            let hasRestarted = try restart(isDeaf: isDeaf)
            lock.withLock {
                failsSince = nil
                if isDeaf { deafStarts += 1 }
            }
            Self.log.notice("The microphone had stopped. Deaf: \(isDeaf)")
            return hasRestarted ? .restarted : .good
        } catch {
            return lock.withLock {
                let since = failsSince ?? now
                failsSince = since
                return now - since > .seconds(12) ? .lost : .waiting
            }
        }
    }

    /// Returns false if it was not open.
    @discardableResult func close() -> Bool {
        lock.withLock {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            take = nil
            guard let old = parts else { return false }
            stop(old)
            parts = nil
            return true
        }
    }

    private func stop(_ old: Parts) {
        old.player.stop()
        old.engine.inputNode.removeTap(onBus: 0)
        old.engine.stop()
    }

    private func start() throws -> Parts {
        // While the glasses or a headset are still switching their mode it can fail once.
        for _ in 1...2 {
            do { return try start(cancellingEcho: true) } catch { Self.log.error("No voice processing: \(error)") }
            Thread.sleep(forTimeInterval: 0.15)
        }
        // Some routes refuse it. A microphone with an echo is better than none.
        return try start(cancellingEcho: false)
    }

    private func start(cancellingEcho: Bool) throws -> Parts {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if cancellingEcho {
            try input.setVoiceProcessingEnabled(true)
            // Sound that does not come through this engine should stay easy to hear.
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: Self.format)

        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw ConnectionProblem("No microphone was found.")
        }
        lastSound.withLock { $0 = (.now, false) }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [take, lastSound] buffer, _ in
            lastSound.withLock { $0 = (.now, true) }
            take?(buffer)
        }
        #if DEBUG
        if let heardAgain { player.installTap(onBus: 0, bufferSize: 1024, format: Self.format) { buffer, _ in heardAgain(buffer) } }
        #endif
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        cancelsEcho.withLock { $0 = cancellingEcho }
        return Parts(engine: engine, player: player, formats: Parts.formats(of: engine))
    }

    // MARK: - Play

    /// `nil` when the microphone is off or its engine is not running. Then play it another way.
    func play(_ sound: Sound) -> (any Playing)? {
        guard let buffer = sound.buffer(in: Self.format) else { return nil }
        return lock.withLock {
            guard let parts, parts.engine.isRunning else { return nil }
            let playing = NodePlaying(parts.player, in: self)
            parts.player.stop()
            parts.player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak playing] _ in playing?.finish() }
            parts.player.play()
            return playing
        }
    }

    /// Playing on an engine that has stopped would end the app.
    private func resume(_ player: AVAudioPlayerNode) -> Bool {
        lock.withLock {
            guard let parts, parts.player === player, parts.engine.isRunning else { return false }
            player.play()
            return true
        }
    }

    private final class NodePlaying: Playing, @unchecked Sendable {
        private let node: AVAudioPlayerNode
        private weak var talk: TalkAudio?
        private let hasFinished = OSAllocatedUnfairLock(initialState: false)

        init(_ node: AVAudioPlayerNode, in talk: TalkAudio) {
            self.node = node
            self.talk = talk
        }

        var isPlaying: Bool { !hasFinished.withLock { $0 } }
        func finish() { hasFinished.withLock { $0 = true } }
        func pause() { node.pause() }
        func resume() -> Bool { isPlaying && talk?.resume(node) == true }

        func stop() {
            finish()
            node.stop()
        }
    }

    #if DEBUG
    /// Gets what the app plays, so that a make-believe microphone can hear it. Set it before `open`.
    var heardAgain: (@Sendable (AVAudioPCMBuffer) -> Void)?
    #endif
}

nonisolated extension AVAudioPlayer: TalkAudio.Playing {
    func resume() -> Bool { play() }
}
