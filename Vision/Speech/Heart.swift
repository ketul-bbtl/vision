import Foundation

#if !targetEnvironment(simulator)
import MediaPipeTasksAudio
#endif

/// Makes speech from text. Both calls take a while and run on `NaturalVoice`'s own queue.
nonisolated protocol SpeechMaker: Sendable {
    func sound(of text: String) throws -> Sound
    /// Ends a call to `sound(of:)` that is under way. May be called from any thread.
    func cancel()
}

/// "Heart", a voice of the open Kokoro-82M model, run on the iPhone by Google's MediaPipe.
nonisolated enum Heart {
    /// Google's files have no part for the simulator of a Mac with an Intel processor.
    static var isSupported: Bool {
        #if targetEnvironment(simulator)
        false
        #else
        true
        #endif
    }

    /// Takes a second or more, and longer the very first time.
    static func load(_ file: URL) throws -> any SpeechMaker {
        #if targetEnvironment(simulator)
        throw CocoaError(.featureUnsupported)
        #else
        try MediaPipeVoice(file: file)
        #endif
    }
}

#if !targetEnvironment(simulator)
private nonisolated final class MediaPipeVoice: SpeechMaker {
    private let task: TextToSpeech

    init(file: URL) throws {
        // Kept between launches, so the voice starts faster next time.
        let cache = URL.cachesDirectory.appending(path: "Voice", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        task = try TextToSpeech(options: TextToSpeechOptions(
            baseOptions: TTSBaseOptions(modelAssetPath: file.path, delegate: .gpu),
            defaultVoiceId: "af_heart",
            cacheDirectory: cache.path
        ))
    }

    func sound(of text: String) throws -> Sound {
        let result = try task.synthesize(text)
        return Sound(samples: result.samples, rate: result.sampleRateHz, words: result.wordTimestamps.map { TimeInterval($0.startSec) })
    }

    func cancel() { task.cancel() }
}
#endif
