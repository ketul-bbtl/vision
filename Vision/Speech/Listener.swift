import AVFoundation
import Speech
import Synchronization
import os

/// Turns speech into questions with Apple's recogniser, on the phone itself where it can.
///
/// Once opened, the microphone stays ready until `close()`, so the wearer can ask one question
/// after another without touching the phone. Sound is only recognised between `listen()` and
/// `pause()`, never while the app itself is speaking.
nonisolated final class Listener: @unchecked Sendable {
    enum Event: Sendable {
        /// What has been understood so far. Empty when a new question can begin.
        case hearing(String)
        /// The wearer has finished speaking.
        case question(String)
        case stopped(String)
    }

    /// How long a silence ends a question.
    private static let silence: TimeInterval = 0.8
    /// The last word often comes only with the finished sentence. This is how long to wait for it.
    private static let patience: TimeInterval = 1.5

    /// How long a voice may go without a single word coming back. Doubles with each try, so a
    /// noisy room does not cause one restart after another.
    private static let deafness: TimeInterval = 3

    /// Sound that has not led to any words yet.
    private struct Unheard {
        var sound: [AVAudioPCMBuffer] = []
        var length: TimeInterval = 0
        var voiceBegan: ContinuousClock.Instant?

        mutating func add(_ buffer: AVAudioPCMBuffer, isVoice: Bool) {
            sound.append(buffer)
            length += Self.length(of: buffer)
            while length > 8, sound.count > 1 { length -= Self.length(of: sound.removeFirst()) }
            if isVoice, voiceBegan == nil { voiceBegan = .now }
        }

        private static func length(of buffer: AVAudioPCMBuffer) -> TimeInterval {
            Double(buffer.frameLength) / buffer.format.sampleRate
        }
    }

    private let queue = DispatchQueue(label: "vision.listen", qos: .userInitiated)
    private let report: @Sendable (Event) -> Void
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-IN"))
    private let loudness = Mutex(0.0)
    /// Where the microphone's sound goes. Read on the audio thread.
    private let request = OSAllocatedUnfairLock<SFSpeechAudioBufferRecognitionRequest?>(uncheckedState: nil)
    private let unheard = OSAllocatedUnfairLock(uncheckedState: Unheard())

    // Only touched on `queue`.
    private var engine: AVAudioEngine?
    private var task: SFSpeechRecognitionTask?
    private var round = 0
    private var latest = ""
    /// The wearer has stopped, and the finished sentence is on its way.
    private var isEnding = false
    private var vocabulary: [String] = []
    private var failures = 0
    /// How often the sound has been sent again since words last came back.
    private var retries = 0
    /// After noise, a few different words are needed before anything is shown.
    private var isNoisy = false
    private var observers: [any NSObjectProtocol] = []

    /// Speech stays on the phone where the phone can do it. Otherwise Apple's servers do.
    private var isOnPhone: Bool {
        #if targetEnvironment(simulator)
        // The simulator's own recogniser hears the same two words in everything, even silence.
        false
        #else
        recognizer?.supportsOnDeviceRecognition ?? false
        #endif
    }

    /// 0 to 1, for the picture of the voice.
    var level: Double { loudness.withLock { $0 } }

    init(report: @escaping @Sendable (Event) -> Void) {
        self.report = report
    }

    // MARK: - Open and close

    /// Returns once sound is arriving from the right microphone.
    func open() async throws {
        guard await AVAudioApplication.requestRecordPermission() else {
            throw ConnectionProblem("Allow the microphone for Brainbean Lens in the iPhone's Settings.")
        }
        guard await Self.askToRecognise() == .authorized else {
            throw ConnectionProblem("Allow speech recognition for Brainbean Lens in the iPhone's Settings.")
        }
        guard let recognizer, recognizer.isAvailable else {
            throw ConnectionProblem("Speech recognition is not available right now.")
        }
        do {
            try await onQueue { [self] in
                try AudioRoute.openForTalk()
                try startEngine()
            }
            // The glasses take a moment to switch their Bluetooth mode.
            let deadline = ContinuousClock.now + .seconds(4)
            while !AudioRoute.isTalkReady {
                guard ContinuousClock.now < deadline else {
                    throw ConnectionProblem("The glasses microphone did not start. Try again.")
                }
                try await Task.sleep(for: .milliseconds(80))
            }
        } catch {
            close()
            throw error
        }
    }

    func close() {
        queue.async { [self] in
            endRound()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            if let engine {
                engine.inputNode.removeTap(onBus: 0)
                engine.stop()
                AudioRoute.closeTalk()
            }
            engine = nil
            loudness.withLock { $0 = 0 }
        }
    }

    private static func askToRecognise() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { answer in
            SFSpeechRecognizer.requestAuthorization { answer.resume(returning: $0) }
        }
    }

    private func onQueue(_ work: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            queue.async { done.resume(with: Result(catching: work)) }
        }
    }

    private func startEngine() throws {
        guard engine == nil else { return }
        let new = AVAudioEngine()
        engine = new
        try startTap(on: new)
        // The sound format changes when the glasses switch mode, and calls stop the engine.
        for name in [Notification.Name.AVAudioEngineConfigurationChange, AVAudioSession.interruptionNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                let hasJustBegun = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
                if !hasJustBegun { self?.restartTap() }
            })
        }
    }

    private func startTap(on engine: AVAudioEngine) throws {
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw ConnectionProblem("No microphone was found.")
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            #if DEBUG
            if self?.isRehearsing.withLock({ $0 }) == true { return }
            #endif
            self?.take(buffer)
        }
        engine.prepare()
        try engine.start()
    }

    private func restartTap() {
        queue.async { [self] in
            guard let engine, !engine.isRunning else { return }
            do {
                try AVAudioSession.sharedInstance().setActive(true)
                try startTap(on: engine)
            } catch {
                report(.stopped("The microphone stopped. Turn it on again."))
            }
        }
    }

    /// Runs on the audio thread.
    private func take(_ buffer: AVAudioPCMBuffer) {
        let isListening = request.withLockUnchecked { current in
            current?.append(buffer)
            return current != nil
        }
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += samples[index] * samples[index] }
        let decibels = 10 * log10(max(sum / Float(buffer.frameLength), 1e-7))
        // Quiet room to a clear voice.
        let now = Double(min(max((decibels + 50) / 35, 0), 1))
        loudness.withLock { $0 = max(now, $0 * 0.8) }
        if isListening { unheard.withLockUnchecked { $0.add(buffer, isVoice: now > 0.4) } }
    }

    // MARK: - One question at a time

    func listen(for vocabulary: [String]) {
        queue.async { [self] in
            self.vocabulary = vocabulary
            startRound()
        }
    }

    func pause() {
        queue.async { [self] in endRound() }
    }

    private func startRound(repeating sound: [AVAudioPCMBuffer] = []) {
        endRound()
        guard engine != nil, let recognizer else { return }
        let new = SFSpeechAudioBufferRecognitionRequest()
        new.shouldReportPartialResults = true
        new.requiresOnDeviceRecognition = isOnPhone
        new.contextualStrings = vocabulary
        new.taskHint = .search
        let id = round
        let start = ContinuousClock.now
        task = recognizer.recognitionTask(with: new) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isLast = result?.isFinal ?? false
            let hasFailed = error != nil
            guard let self else { return }
            queue.async { self.heard(text, isLast: isLast, hasFailed: hasFailed, in: id, since: start) }
        }
        request.withLockUnchecked { current in
            sound.forEach(new.append)
            current = new
        }
        watch(id)

        // Apple's servers end a request after a minute. Start afresh before that, if nobody is speaking.
        if !isOnPhone {
            queue.asyncAfter(deadline: .now() + 50) { [weak self] in
                guard let self, round == id, latest.isEmpty else { return }
                startRound()
            }
        }
    }

    /// Now and then a request is accepted and then never answered. The wearer should not have to
    /// ask twice, so the same sound goes into a new request.
    private func watch(_ id: Int) {
        queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, round == id, latest.isEmpty else { return }
            let missed = unheard.withLockUnchecked { $0 }
            let limit = Self.deafness * pow(2, Double(min(retries, 4)))
            guard let began = missed.voiceBegan, ContinuousClock.now - began > .seconds(limit) else { return watch(id) }
            retries += 1
            startRound(repeating: missed.sound)
        }
    }

    private func endRound() {
        round += 1
        latest = ""
        isEnding = false
        unheard.withLockUnchecked { $0 = Unheard() }
        request.withLockUnchecked { current in
            current?.endAudio()
            current = nil
        }
        task?.cancel()
        task = nil
    }

    private func heard(_ text: String?, isLast: Bool, hasFailed: Bool, in id: Int, since start: ContinuousClock.Instant) {
        guard id == round else { return }
        if let text, !text.isEmpty, text != latest {
            failures = 0
            retries = 0
            unheard.withLockUnchecked { $0 = Unheard() }
            if Question.isNoise(text) {
                endRound()
                isNoisy = true
                report(.hearing(""))
                return startRound(after: 0.5)
            }
            latest = text
            if !isNoisy || Set(text.lowercased().split(separator: " ")).count > 2 { report(.hearing(text)) }
            queue.asyncAfter(deadline: .now() + Self.silence) { [weak self] in
                guard let self, round == id, latest == text, !isEnding else { return }
                endQuestion()
            }
        }
        guard isLast || hasFailed else { return }
        if !latest.isEmpty { return finish() }

        // Silence also ends a request, so begin again. Failing over and over at once is a real fault.
        failures = ContinuousClock.now - start < .seconds(1) ? failures + 1 : 0
        guard failures < 5 else {
            failures = 0
            endRound()
            report(.stopped("Speech recognition stopped. Check the phone's connection."))
            return
        }
        startRound(after: 0.3)
    }

    private func startRound(after delay: TimeInterval) {
        let id = round
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, round == id else { return }
            startRound()
        }
    }

    private func endQuestion() {
        isEnding = true
        request.withLockUnchecked { current in
            current?.endAudio()
            current = nil
        }
        let id = round
        queue.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
            guard let self, round == id else { return }
            finish()
        }
    }

    private func finish() {
        let question = latest
        isNoisy = false
        endRound()
        report(.question(question))
    }

    #if DEBUG
    /// While true the real microphone is ignored.
    let isRehearsing = Mutex(false)

    /// Plays a recording in place of the microphone, at the speed it was spoken.
    func hear(_ recording: URL) async throws {
        let file = try AVAudioFile(forReading: recording)
        let size = AVAudioFrameCount(file.processingFormat.sampleRate / 20)
        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: size) else { return }
            try file.read(into: buffer)
            take(buffer)
            try await Task.sleep(for: .milliseconds(50))
        }
        // The quiet that follows a question.
        guard let quiet = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: size) else { return }
        quiet.frameLength = size
        for _ in 0..<30 {
            take(quiet)
            try await Task.sleep(for: .milliseconds(50))
        }
    }
    #endif
}
