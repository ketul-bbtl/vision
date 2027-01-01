import AVFoundation
import Synchronization

/// The iPhone's own voice as sound, so that it can be played through the same engine as the
/// microphone. Only used while the microphone is on.
nonisolated final class PhoneVoice: SpeechMaker, @unchecked Sendable {
    static let rate = AVSpeechUtteranceDefaultSpeechRate * 1.06
    static var voice: AVSpeechSynthesisVoice? { AVSpeechSynthesisVoice(language: "en-IN") }

    private struct Recording {
        var samples: [Float] = []
        var rate = 0
    }

    private let synthesizer = AVSpeechSynthesizer()
    private let queue = DispatchQueue(label: "vision.phonevoice", qos: .userInitiated)
    private let job = Mutex<UUID?>(nil)

    /// Waits until the sound is ready.
    func sound(of text: String) throws -> Sound {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice
        utterance.rate = Self.rate
        let isDone = DispatchSemaphore(value: 0)
        // The callback can outlive this call.
        let box = Box()
        synthesizer.write(utterance) { buffer in
            guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 else { return _ = isDone.signal() }
            box.recording.withLock {
                $0.rate = Int(buffer.format.sampleRate)
                $0.samples += buffer.mono
            }
        }
        guard isDone.wait(timeout: .now() + 15) == .success else {
            cancel()
            throw CocoaError(.userCancelled)
        }
        let made = box.recording.withLock { $0 }
        return Sound(samples: made.samples, rate: made.rate).withGuessedWords(of: text)
    }

    func cancel() { synthesizer.stopSpeaking(at: .immediate) }

    /// The first words take seconds, because the voice has to be loaded.
    func warmUp() {
        queue.async { [self] in _ = try? sound(of: "Ready.") }
    }

    /// Makes one piece after another. `made` gets each sound, or nil once the rest cannot be made.
    func make(_ pieces: [String], for id: UUID, made: @escaping @Sendable (Sound?) -> Void) {
        job.withLock { $0 = id }
        queue.async { [self] in
            for piece in pieces {
                guard job.withLock({ $0 == id }) else { return }
                guard let sound = try? sound(of: piece), sound.isUsable else { return made(nil) }
                made(sound)
            }
        }
    }

    func cancel(_ id: UUID) {
        job.withLock { if $0 == id { $0 = nil } }
    }

    private final class Box: Sendable {
        let recording = Mutex(Recording())
    }
}

nonisolated extension AVAudioPCMBuffer {
    /// The first channel, as numbers from -1 to 1.
    var mono: [Float] {
        let count = Int(frameLength)
        if let samples = floatChannelData?[0] { return (0..<count).map { samples[$0 * stride] } }
        if let samples = int16ChannelData?[0] { return (0..<count).map { Float(samples[$0 * stride]) / 32768 } }
        return []
    }
}
