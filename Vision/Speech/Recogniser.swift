import AVFoundation
import Speech
import Synchronization
import os

/// One stretch of listening. Sound goes in, words come out.
nonisolated protocol Recognition: Sendable {
    /// Called on the audio thread.
    func append(_ buffer: AVAudioPCMBuffer)
    /// No more sound. The finished words follow.
    func end()
    func cancel()
}

nonisolated struct Heard: Sendable {
    var text: String?
    /// How sure the recogniser is of these words, from 0 to 1. `nil` when it does not say, which is
    /// usual before the sentence is finished.
    var confidence: Double?
    var isLast = false
    var hasFailed = false
}

/// How sure a recogniser is of several pieces together. Longer pieces count for more.
nonisolated struct Confidence {
    private var sum = 0.0
    private var words = 0

    var mean: Double? { words > 0 ? sum / Double(words) : nil }

    mutating func add(_ confidence: Double, for text: String) {
        let count = HeardText.words(text).count
        sum += confidence * Double(count)
        words += count
    }

    static func + (one: Confidence, other: Confidence) -> Confidence {
        var both = one
        both.sum += other.sum
        both.words += other.words
        return both
    }
}

/// Puts together what the older recogniser says in parts.
///
/// After a pause it can forget what it has heard and begin again, since iOS 18. Without this, "tell
/// me about the... president of India" would only be "president of India".
nonisolated struct Transcript {
    /// All before the last pause but one, the part before the last pause, and the one being said.
    private var before = ""
    private var ended = ""
    private var part = ""

    /// - Parameter endsPart: The recogniser says that there is a pause.
    /// - Returns: All that was said so far.
    mutating func add(_ text: String, endsPart: Bool) -> String {
        let past = Self.joined(before, ended)
        if !past.isEmpty, Self.repeats(past, in: text) {
            // This one remembers by itself.
            (before, ended) = ("", "")
        } else if !ended.isEmpty, Self.repeats(ended, in: text) {
            // The same part once more, now with the last corrections.
            ended = ""
        } else if Self.beginsAgain(text, after: part) {
            (before, ended) = (past, part)
        }
        part = text
        let all = Self.joined(Self.joined(before, ended), part)
        if endsPart { (before, ended, part) = (Self.joined(before, ended), part, "") }
        return all
    }

    private static func joined(_ first: String, _ second: String) -> String {
        first.isEmpty ? second : second.isEmpty ? first : "\(first) \(second)"
    }

    /// Nearly the same words, perhaps with more after them.
    private static func repeats(_ old: String, in new: String) -> Bool {
        let (old, new) = (HeardText.words(old), HeardText.words(new))
        guard !old.isEmpty, new.count >= old.count else { return false }
        return zip(old, new).count { $0 == $1 } * 10 >= old.count * 6
    }

    /// A recogniser changes its mind about words, but it never takes most of them back.
    private static func beginsAgain(_ new: String, after old: String) -> Bool {
        let (old, new) = (HeardText.words(old), HeardText.words(new))
        return old.count > 2 && !new.isEmpty && new.count * 2 <= old.count && old.first != new.first
    }
}

/// Apple's recogniser of iOS 18 and before. It can be given names to expect.
nonisolated final class ClassicRecognition: Recognition, @unchecked Sendable {
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private var task: SFSpeechRecognitionTask?

    init(_ recognizer: SFSpeechRecognizer, onPhone: Bool, expecting vocabulary: [String], heard: @escaping @Sendable (Heard) -> Void) {
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = onPhone
        request.contextualStrings = vocabulary
        // Whole sentences, not the two or three words of a search.
        request.taskHint = .dictation
        let transcript = Mutex(Transcript())
        task = recognizer.recognitionTask(with: request) { result, error in
            let text = result.map { result in
                // Only known at the end of a part.
                transcript.withLock { $0.add(result.bestTranscription.formattedString, endsPart: result.speechRecognitionMetadata != nil) }
            }
            var confidence = Confidence()
            // 0 only means that it does not know yet.
            for segment in result?.bestTranscription.segments ?? [] where segment.confidence > 0 {
                confidence.add(Double(segment.confidence), for: segment.substring)
            }
            heard(Heard(text: text, confidence: confidence.mean, isLast: result?.isFinal ?? false, hasFailed: error != nil))
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) { request.append(buffer) }
    func end() { request.endAudio() }

    func cancel() {
        request.endAudio()
        task?.cancel()
    }
}

/// Apple's newer recogniser, from iOS 26. It is made for talk from a distance and understands
/// more, always on the phone itself. It has to be downloaded once by iOS.
@available(iOS 26.0, *)
nonisolated final class NewRecognition: Recognition, @unchecked Sendable {
    /// What a phone needs to know once.
    struct Model: Sendable {
        let locale: Locale
        let format: AVAudioFormat

        fileprivate var module: any SpeechModule { Self.module(for: locale) }

        private static func module(for locale: Locale) -> any SpeechModule {
            if isStandIn { return DictationTranscriber(locale: locale, preset: .progressiveShortDictation) }
            var preset = SpeechTranscriber.Preset.progressiveTranscription
            preset.attributeOptions.insert(.transcriptionConfidence)
            return SpeechTranscriber(locale: locale, preset: preset)
        }

        /// The simulator has no speech model. This one only proves that sound and words get through.
        private static var isStandIn: Bool {
            #if DEBUG
            ProcessInfo.processInfo.arguments.contains("-new-recogniser")
            #else
            false
            #endif
        }

        /// `nil` when this iPhone cannot use it. Downloads it the first time, which can take minutes.
        static func prepare() async -> Model? {
            let indian = Locale(identifier: "en-IN")
            guard isStandIn || SpeechTranscriber.isAvailable else { return nil }
            let found = isStandIn ? await DictationTranscriber.supportedLocale(equivalentTo: indian) : await SpeechTranscriber.supportedLocale(equivalentTo: indian)
            guard let locale = found, locale.language.languageCode == .english else { return nil }
            let module = module(for: locale)
            do {
                if let download = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                    try await download.downloadAndInstall()
                }
            } catch {
                return nil
            }
            guard await AssetInventory.status(forModules: [module]) == .installed,
                  let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { return nil }
            return Model(locale: locale, format: format)
        }
    }

    private let format: AVAudioFormat
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let converter = OSAllocatedUnfairLock<AVAudioConverter?>(uncheckedState: nil)
    private let work: [Task<Void, Never>]

    init(_ model: Model, expecting vocabulary: [String], heard: @escaping @Sendable (Heard) -> Void) {
        format = model.format
        let module = model.module
        // Kept in memory between questions, so the next one does not wait for it.
        let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        self.analyzer = analyzer
        let (sound, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.input = input
        let reading = Task {
            do {
                if let module = module as? SpeechTranscriber {
                    try await Self.read(module.results, text: \.text, heard: heard)
                } else if let module = module as? DictationTranscriber {
                    try await Self.read(module.results, text: \.text, heard: heard)
                }
            } catch {
                if !Task.isCancelled { heard(Heard(hasFailed: true)) }
            }
        }
        let feeding = Task {
            do {
                let context = AnalysisContext()
                context.contextualStrings[.general] = vocabulary
                try await analyzer.setContext(context)
                _ = try await analyzer.analyzeSequence(sound)
                try Task.checkCancellation()
                try await analyzer.finalizeAndFinishThroughEndOfInput()
            } catch {
                if !Task.isCancelled { heard(Heard(hasFailed: true)) }
            }
        }
        work = [reading, feeding]
    }

    /// Finished parts come once. The part after them comes again and again until it is finished.
    private static func read<Results: AsyncSequence>(
        _ results: Results, text: (Results.Element) -> AttributedString, heard: @Sendable (Heard) -> Void
    ) async throws where Results.Element: SpeechModuleResult {
        var finished = ""
        var confidence = Confidence()
        for try await result in results {
            let part = String(text(result).characters), confidenceOfPart = Self.confidence(in: text(result))
            heard(Heard(text: (finished + part).trimmed, confidence: (confidence + confidenceOfPart).mean))
            if result.isFinal {
                finished += part
                confidence = confidence + confidenceOfPart
            }
        }
        heard(Heard(text: finished.trimmed, confidence: confidence.mean, isLast: true))
    }

    private static func confidence(in text: AttributedString) -> Confidence {
        var all = Confidence()
        for run in text.runs {
            guard let confidence = run[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self] else { continue }
            all.add(Double(confidence), for: String(text[run.range].characters))
        }
        return all
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let ready = converted(buffer) else { return }
        input.yield(AnalyzerInput(buffer: ready))
    }

    private func converted(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        converter.withLockUnchecked { converter in
            if converter == nil || converter?.inputFormat != buffer.format {
                converter = AVAudioConverter(from: buffer.format, to: format)
                // Otherwise the first sounds come out late.
                converter?.primeMethod = .none
            }
            return converter?.convert(buffer, isLast: false)
        }
    }

    func end() { input.finish() }

    func cancel() {
        work.forEach { $0.cancel() }
        input.finish()
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }
}
