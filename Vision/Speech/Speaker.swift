import AVFoundation

/// Speaks through the glasses when they are connected, otherwise through the phone.
///
/// Uses the natural voice when it is ready, and the iPhone's own voice for everything else,
/// including the rest of an answer that the natural voice could not finish.
///
/// While the microphone is on, all of it is played through the microphone's own engine, see `TalkAudio`.
///
/// When someone speaks over it, `hold` makes it quiet at once. Then either `stop` ends the answer, or
/// `carryOn` goes on from the same place, because it was nothing.
///
/// Opening the audio route and loading a voice can take half a second, so all of it happens
/// on its own queue. On the main thread it would freeze the result as it arrives.
nonisolated final class Speaker: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    enum Event: Sendable {
        /// There is something to say. Its sound is being made, and nothing can be heard yet.
        case preparing
        /// These words begin now. How long they take is not known for the iPhone's own player.
        case started(String, length: TimeInterval?)
        /// A new word is being spoken now.
        case word
        case ended
    }

    private struct Engine {
        let synthesizer = AVSpeechSynthesizer()
        let voice = PhoneVoice.voice
    }

    /// An answer spoken piece by piece.
    private struct Reading {
        let id = UUID()
        let isNatural: Bool
        /// Not heard yet.
        var pieces: [String]
        var sounds: [Sound] = []
        /// The sound being played, how much of it was heard before, and since when it plays now.
        var player: (any TalkAudio.Playing)?
        var sound: Sound?
        var place: TimeInterval = 0
        var playsSince = ContinuousClock.now
        /// Counts the times something began to play, so that news about an earlier one is ignored.
        var plays = 0
        /// The voice has stopped. The iPhone's voice says what is left.
        var isBroken = false
        /// Counts the times there was nothing to play, so that only the latest wait can run out.
        var waits = 0
    }

    /// How long a silence may last before something else is tried. Tests are in a hurry.
    private let patience: TimeInterval?
    private let natural: NaturalVoice?
    private let phone = PhoneVoice()
    private let talk: TalkAudio?
    private let queue = DispatchQueue(label: "vision.speech", qos: .userInitiated)
    private let report: @Sendable (Event) -> Void

    // Only touched on `queue`.
    private var engine: Engine?
    /// Late news about an answer that was cut short is ignored.
    private var current: AVSpeechUtterance?
    private var reading: Reading?
    private var isHeld = false

    init(natural: NaturalVoice? = nil, talk: TalkAudio? = nil, patience: TimeInterval? = nil, report: @escaping @Sendable (Event) -> Void) {
        self.natural = natural
        self.talk = talk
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
            phone.warmUp()
        }
    }

    func say(_ text: String) {
        queue.async { [self] in
            // A new scan matters more than the end of the last answer.
            cutShort()
            report(.preparing)
            talk?.checkUp()
            let pieces = SpokenText.pieces(of: text)
            if let natural, natural.canSpeak, !pieces.isEmpty { return read(natural.pieces(of: text), with: natural) }
            if !pieces.isEmpty { natural?.wasMissed() }
            if let talk, talk.isRunning, !pieces.isEmpty {
                readWithThePhone(pieces)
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

    /// Quiet at once, without losing the place. What is about to be said waits too.
    func hold() {
        queue.async { [self] in
            guard !isHeld else { return }
            isHeld = true
            if current != nil { engine?.synthesizer.pauseSpeaking(at: .immediate) }
            guard let now = reading, let player = now.player else { return }
            player.pause()
            reading?.place += (ContinuousClock.now - now.playsSince).seconds
            reading?.plays += 1
        }
    }

    func carryOn() {
        queue.async { [self] in
            guard isHeld else { return }
            isHeld = false
            if current != nil { engine?.synthesizer.continueSpeaking() }
            guard let player = reading?.player else { return playNext() }
            // It cannot after the microphone was turned off in the meantime.
            if player.resume() { return follow() }
            reading?.player = nil
            playNext()
        }
    }

    private func cutShort() {
        isHeld = false
        if let reading {
            cancel(reading)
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

    private func cancel(_ reading: Reading) {
        if reading.isNatural { natural?.cancel(reading.id) } else { phone.cancel(reading.id) }
    }

    // MARK: - Piece by piece

    private func read(_ pieces: [String], with natural: NaturalVoice) {
        _ = ready()
        let new = Reading(isNatural: true, pieces: pieces)
        let id = new.id
        reading = new
        natural.make(pieces, for: id) { [weak self] sound in
            self?.queue.async { [weak self] in self?.take(sound, for: id) }
        }
        waitForSound()
    }

    private func readWithThePhone(_ pieces: [String]) {
        let new = Reading(isNatural: false, pieces: pieces)
        let id = new.id
        reading = new
        phone.make(pieces, for: id) { [weak self] sound in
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
        guard let now = reading, let piece = now.pieces.first else { return }
        let (id, wait) = (now.id, now.waits)
        let limit = patience ?? (now.isNatural ? natural?.patience(for: piece) : nil) ?? 2.5
        queue.asyncAfter(deadline: .now() + limit) { [weak self] in
            guard let self, !isHeld, let reading, reading.id == id, reading.waits == wait, reading.player == nil else { return }
            giveUp(because: .slow)
        }
    }

    private func playNext() {
        guard let now = reading, !isHeld else { return }
        guard !now.pieces.isEmpty else {
            reading = nil
            return report(.ended)
        }
        guard !now.sounds.isEmpty else {
            if now.isBroken { giveUp(because: .failed) } else { waitForSound() }
            return
        }
        guard let sound = reading?.sounds.removeFirst() else { return }
        guard let player = play(sound) else { return giveUp(because: nil) }
        if now.isNatural { natural?.wasHeard() }
        reading?.pieces.removeFirst()
        reading?.player = player
        reading?.sound = sound
        reading?.place = 0
        report(.started(now.pieces[0], length: sound.length))
        follow()
    }

    /// Tells of each word as it is heard, and goes on at the end.
    private func follow() {
        reading?.plays += 1
        reading?.playsSince = .now
        guard let now = reading, let sound = now.sound else { return }
        let (id, play) = (now.id, now.plays)
        for word in sound.words where word >= now.place && word < sound.length {
            queue.asyncAfter(deadline: .now() + word - now.place) { [weak self] in
                guard let self, reading?.id == id, reading?.plays == play else { return }
                report(.word)
            }
        }
        let rest = max(sound.length - now.place, 0)
        watch(play, of: id, until: .now() + rest + 2, after: rest)
    }

    private func play(_ sound: Sound) -> (any TalkAudio.Playing)? {
        if let playing = talk?.play(sound) { return playing }
        // `play` says no during a phone call.
        guard let player = try? AVAudioPlayer(data: sound.wav), player.play() else { return nil }
        return player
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
    /// - Parameter reason: What is wrong with the natural voice, if anything is.
    private func giveUp(because reason: NaturalVoice.Excuse?) {
        guard let reading else { return }
        cancel(reading)
        self.reading = nil
        if reading.isNatural, let reason { natural?.wasMissed(because: reason) }
        if reading.isNatural, let talk, talk.isRunning {
            readWithThePhone(reading.pieces)
        } else {
            speakPlainly(reading.pieces.joined(separator: " "))
        }
    }

    // MARK: - The iPhone's voice

    private func speakPlainly(_ text: String) {
        let engine = ready()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = engine.voice
        utterance.rate = PhoneVoice.rate
        current = utterance
        engine.synthesizer.speak(utterance)
    }

    func speechSynthesizer(_: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        pass(.started(utterance.speechString, length: nil), about: utterance)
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
            switch event {
            case .ended: self.current = nil
            // It was asked to be quiet before it had begun.
            case .started where isHeld: engine?.synthesizer.pauseSpeaking(at: .immediate)
            default: break
            }
            report(event)
        }
    }
}

nonisolated extension Duration {
    var seconds: TimeInterval { self / .seconds(1) }
}
