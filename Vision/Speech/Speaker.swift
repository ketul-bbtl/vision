import AVFoundation

/// Speaks through the glasses when they are connected, otherwise through the phone.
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

    private let queue = DispatchQueue(label: "vision.speech", qos: .userInitiated)
    private let report: @Sendable (Event) -> Void
    /// Only touched on `queue`.
    private var engine: Engine?
    /// Only touched on `queue`. Late news about an answer that was cut short is ignored.
    private var current: AVSpeechUtterance?

    init(report: @escaping @Sendable (Event) -> Void) {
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
            let engine = ready()
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = engine.voice
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.06
            current = utterance
            // A new scan matters more than the end of the last answer.
            engine.synthesizer.stopSpeaking(at: .immediate)
            engine.synthesizer.speak(utterance)
        }
    }

    func stop() {
        queue.async { [self] in
            engine?.synthesizer.stopSpeaking(at: .immediate)
            if current != nil { report(.ended) }
            current = nil
        }
    }

    private func ready() -> Engine {
        if let engine { return engine }
        AudioRoute.prepareToSpeak()
        let new = Engine()
        new.synthesizer.delegate = self
        engine = new
        return new
    }

    // MARK: - News from the voice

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
