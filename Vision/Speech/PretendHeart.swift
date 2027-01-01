#if DEBUG
import CryptoKit
import Foundation

/// Hums in place of the natural voice, because Google's files do not run in this Mac's simulator.
///
///     xcrun simctl launch booted in.brainbean.vision -sample-video -pretend-heart
///
/// `-heart-work 0.6` makes it as slow as an old iPhone: a second of speech takes 0.6 seconds to make.
nonisolated struct PretendHeart: SpeechMaker {
    /// How long it takes, as a share of the sound's own length.
    var work = 0.1

    func sound(of text: String) throws -> Sound {
        let words = text.split(separator: " ")
        Thread.sleep(forTimeInterval: Double(words.count) / 4 * work)
        let rate = 24000
        let samples = (0..<max(words.count, 1) * rate / 4).map { index -> Float in
            let time = Double(index) / Double(rate)
            // One soft pulse for each word.
            return Float(0.2 * sin(time * 2 * .pi * 180) * abs(sin(time * 4 * .pi)))
        }
        return Sound(samples: samples, rate: rate, words: words.indices.map { Double($0) / 4 })
    }

    func cancel() {}

    /// A small file that stands in for the 295 MB one.
    static func file(in folder: URL) throws -> VoiceFile {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = folder.appending(path: "pretend.litertlm")
        let data = Data(repeating: 7, count: 3_000_000)
        try data.write(to: source)
        let checksum = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return VoiceFile(source: source, size: Int64(data.count), sha256: checksum, folder: folder.appending(path: "Voice", directoryHint: .isDirectory))
    }

    @MainActor static var choice: VoiceChoice? {
        guard ProcessInfo.processInfo.arguments.contains("-pretend-heart"),
              let file = try? file(in: .temporaryDirectory.appending(path: "pretend-heart", directoryHint: .isDirectory)) else { return nil }
        let arguments = ProcessInfo.processInfo.arguments
        let work = arguments.firstIndex(of: "-heart-work").flatMap { Double(arguments[$0 + 1]) } ?? 0.1
        return VoiceChoice(file: file, isSupported: true, loader: { _ in PretendHeart(work: work) })
    }
}
#endif
