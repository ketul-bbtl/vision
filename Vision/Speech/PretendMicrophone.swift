#if DEBUG
import AVFoundation

/// A make-believe microphone for the simulator and the tests. It hears recordings, the noise of a
/// room and the app's own voice as an echo, at the speed of a real one.
nonisolated final class PretendMicrophone: @unchecked Sendable {
    private static let format = TalkAudio.format
    /// How much sound a real one gives at a time, here 20 ms.
    private static let step = 480
    /// The way from the loudspeaker to the microphone. The sound comes in larger pieces than it is heard.
    private static let wayOfEcho = 2880

    private let queue = DispatchQueue(label: "vision.pretendmicrophone", qos: .userInteractive)
    private let echoGain: Float?
    private let noise: Float

    // Only touched on `queue`.
    private var timer: (any DispatchSourceTimer)?
    private var began = ContinuousClock.now
    private var given = 0
    private var voice: ArraySlice<Float> = []
    private var echo: ArraySlice<Float> = []

    /// - Parameter echo: How much of the app's own voice is left, in decibels. `nil` for none.
    /// - Parameter noise: How loud the room is, in decibels.
    init(echo: Double? = nil, noise: Double = -65) {
        echoGain = echo.map { Float(pow(10, $0 / 20)) }
        self.noise = Float(pow(10, noise / 20) * 3.0.squareRoot())
    }

    deinit { timer?.cancel() }

    func start(_ take: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        queue.async { [self] in
            began = .now
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(20))
            timer.setEventHandler { [weak self] in self?.give(to: take) }
            timer.resume()
            self.timer = timer
        }
    }

    func stop() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
        }
    }

    private func give(to take: (AVAudioPCMBuffer) -> Void) {
        let due = Int((ContinuousClock.now - began).seconds * Self.format.sampleRate)
        while given + Self.step <= due {
            given += Self.step
            guard let buffer = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(Self.step)), let samples = buffer.floatChannelData?[0] else { return }
            buffer.frameLength = AVAudioFrameCount(Self.step)
            for index in 0..<Self.step {
                samples[index] = Float.random(in: -noise...noise) + (voice.popFirst() ?? 0) + (echo.popFirst() ?? 0) * (echoGain ?? 0)
            }
            take(buffer)
        }
    }

    /// The app plays this now.
    func hearAgain(_ buffer: AVAudioPCMBuffer) {
        guard echoGain != nil else { return }
        let samples = buffer.mono
        queue.async { [self] in
            if echo.isEmpty { echo = ArraySlice(repeating: 0, count: Self.wayOfEcho) }
            echo += samples
        }
    }

    // MARK: - The wearer

    /// Returns once all of it has been said.
    /// - Parameter loudness: In decibels, for the whole of it.
    func say(_ sound: Sound, loudness: Double = -24) async {
        guard let buffer = sound.buffer(in: Self.format) else { return }
        let samples = buffer.mono
        let gain = Float(pow(10, (loudness - buffer.decibels) / 20))
        queue.async { [self] in voice += samples.map { $0 * gain } }
        try? await Task.sleep(for: .seconds(buffer.length))
    }

    func say(_ recording: URL, loudness: Double = -24) async throws {
        let file = try AVAudioFile(forReading: recording)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { return }
        try file.read(into: buffer)
        Self.note("wearer begins \(recording.deletingPathExtension().lastPathComponent)")
        await say(Sound(samples: buffer.mono, rate: Int(file.processingFormat.sampleRate)), loudness: loudness)
        Self.note("wearer ends")
    }

    // MARK: - What happened when

    private static let start = ContinuousClock.now

    /// Shown by `simctl launch --console-pty`.
    static func note(_ text: String) {
        guard ProcessInfo.processInfo.arguments.contains("-ask") else { return }
        print(String(format: "%7.2f  %@", (ContinuousClock.now - start).seconds, text))
    }
}
#endif
