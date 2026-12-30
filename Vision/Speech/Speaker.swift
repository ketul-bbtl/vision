import AVFoundation

/// Speaks through the glasses when they are connected, otherwise through the phone.
///
/// Uses the natural voice when it is ready, and the iPhone's own voice for everything else,
/// including the rest of an answer that the natural voice could not finish.
///
/// Opening the audio route and loading a voice can take half a second, so all of it happens
/// on its own queue. On the main thread it would freeze the result as it arrives.
nonisolated final class Speaker: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    enum Event: Sendable {
        case started
        /// A new word is being spoken now.
        case word
        case ended
    }

    private struct Engine {
        let synthesizer = AVSpeechSynthesizer()
        let voice = AVSpeechSynthesisVoice(language: "en-IN")
    }

    /// An answer spoken by the natural voice, piece by piece.
    private struct Reading {
        let id = UUID()
        /// Not heard yet.
        var pieces: [String]
        var sounds: [Sound] = []
        var player: AVAudioPlayer?
        /// Counts the sounds played, so that news about an earlier one is ignored.
        var plays = 0
        /// The natural voice has stopped. The iPhone's voice says what is left.
        var isBroken = false
        /// Counts the times there was nothing to play, so that only the latest wait can run out.
        var waits = 0
    }

    /// How long a silence may last before the iPhone's voice takes over.
    private let patience: TimeInterval
    private let natural: NaturalVoice?
    private let queue = DispatchQueue(label: "vision.speech", qos: .userInitiated)
    private let report: @Sendable (Event) -> Void

    // Only touched on `queue`.
    private var engine: Engine?
    /// Late news about an answer that was cut short is ignored.
    private var current: AVSpeechUtterance?
    private var reading: Reading?

    init(natural: NaturalVoice? = nil, patience: TimeInterval = 2.5, report: @escaping @Sendable (Event) -> Void) {
        self.natural = natural
        self.patience = patience
        self.report = report
    }

    /// Call before the first answer is needed.
    func warmUp() {
        queue.async { [self] in
            let engine = ready()
            let silence = AVSpeechUtterance(string: " ")
            silence.voice = engine.voice
            silence.volume = 0
            engine.synthesizer.speak(silence)
        }
    }

    func say(_ text: String) {
        queue.async { [self] in
            // A new scan matters more than the end of the last answer.
            cutShort()
            let pieces = SpokenText.pieces(of: text)
            if let natural, natural.canSpeak, !pieces.isEmpty {
                read(pieces, with: natural)
            } else {
                speakPlainly(text)
            }
        }
    }

    func stop() {
        queue.async { [self] in
            let wasSpeaking = current != nil || reading != nil
            cutShort()
            if wasSpeaking { report(.ended) }
        }
    }

    private func cutShort() {
        if let reading {
            natural?.cancel(reading.id)
            reading.player?.stop()
        }
        reading = nil
        current = nil
        engine?.synthesizer.stopSpeaking(at: .immediate)
    }

    private func ready() -> Engine {
        if let engine { return engine }
        AudioRoute.prepareToSpeak()
        let new = Engine()
        new.synthesizer.delegate = self
        engine = new
        return new
    }

    // MARK: - The natural voice

    private func read(_ pieces: [String], with natural: NaturalVoice) {
        _ = ready()
        let new = Reading(pieces: pieces)
        let id = new.id
        reading = new
        natural.make(pieces, for: id) { [weak self] sound in
            self?.queue.async { [weak self] in self?.take(sound, for: id) }
        }
        waitForSound()
    }

    private func take(_ sound: Sound?, for id: UUID) {
        guard reading?.id == id else { return }
        if let sound { reading?.sounds.append(sound) } else { reading?.isBroken = true }
        if reading?.player == nil { playNext() }
    }

    private func waitForSound() {
        reading?.waits += 1
        guard let id = reading?.id, let wait = reading?.waits else { return }
        queue.asyncAfter(deadline: .now() + patience) { [weak self] in
            guard let self, let reading, reading.id == id, reading.waits == wait, reading.player == nil else { return }
            natural?.note(wasLate: true)
            giveUp()
        }
    }

    private func playNext() {
        guard let now = reading else { return }
        guard !now.pieces.isEmpty else {
            reading = nil
            return report(.ended)
        }
        guard !now.sounds.isEmpty else {
            if now.isBroken { giveUp() } else { waitForSound() }
            return
        }
        guard let sound = reading?.sounds.removeFirst() else { return }
        // `play` also says no during a phone call.
        guard let player = try? AVAudioPlayer(data: sound.wav), player.play() else { return giveUp() }
        natural?.note(wasLate: false)
        reading?.pieces.removeFirst()
        reading?.player = player
        reading?.plays += 1
        report(.started)
        let id = now.id
        let play = now.plays + 1
        for word in sound.words where word >= 0 && word < sound.length {
            queue.asyncAfter(deadline: .now() + word) { [weak self] in
                guard let self, reading?.id == id, reading?.plays == play else { return }
                report(.word)
            }
        }
        watch(play, of: id, until: .now() + sound.length + 2, after: sound.length)
    }

    /// A phone call or a change of Bluetooth mode can stop the sound early, or hold it up.
    private func watch(_ play: Int, of id: UUID, until limit: DispatchTime, after delay: TimeInterval) {
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, reading?.id == id, reading?.plays == play, let player = reading?.player else { return }
            guard !player.isPlaying || .now() > limit else { return watch(play, of: id, until: limit, after: 0.04) }
            player.stop()
            reading?.player = nil
            playNext()
        }
    }

    /// The iPhone's voice says what the natural one has not.
    private func giveUp() {
        guard let reading else { return }
        natural?.cancel(reading.id)
        self.reading = nil
        speakPlainly(reading.pieces.joined(separator: " "))
    }

    // MARK: - The iPhone's voice

    private func speakPlainly(_ text: String) {
        let engine = ready()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = engine.voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.06
        current = utterance
        engine.synthesizer.speak(utterance)
    }

    func speechSynthesizer(_: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        pass(.started, about: utterance)
    }

    func speechSynthesizer(_: AVSpeechSynthesizer, willSpeakRangeOfSpeechString _: NSRange, utterance: AVSpeechUtterance) {
        pass(.word, about: utterance)
    }

    func speechSynthesizer(_: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        pass(.ended, about: utterance)
    }

    func speechSynthesizer(_: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        pass(.ended, about: utterance)
    }

    private func pass(_ event: Event, about utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        queue.async { [self] in
            guard let current, ObjectIdentifier(current) == id else { return }
            if case .ended = event { self.current = nil }
            report(event)
        }
    }
}
