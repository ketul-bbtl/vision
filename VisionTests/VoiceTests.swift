import Foundation
import Synchronization
import Testing
@testable import VisionApp

/// Speaks as told, in place of the model.
private nonisolated final class StandInMaker: SpeechMaker {
    enum Fault: Error { case broken }
    let texts = Mutex<[String]>([])
    let answer: @Sendable (Int, String) throws -> Sound

    init(_ answer: @escaping @Sendable (Int, String) throws -> Sound = { _, _ in tone() }) { self.answer = answer }

    func sound(of text: String) throws -> Sound {
        let count = texts.withLock { $0.append(text); return $0.count }
        return try answer(count, text)
    }

    func cancel() {}
}

private nonisolated func tone(_ length: Double = 0.3, level: Float = 0.2) -> Sound {
    Sound(samples: (0..<Int(length * 24000)).map { $0 % 100 < 50 ? level : -level }, rate: 24000, words: [0, length / 2])
}

private nonisolated func emptySettings() -> UserDefaults {
    let name = "voice-\(UUID().uuidString)"
    let settings = UserDefaults(suiteName: name)!
    settings.removePersistentDomain(forName: name)
    return settings
}

private nonisolated func folder() -> URL { .temporaryDirectory.appending(path: "voice-\(UUID().uuidString)", directoryHint: .isDirectory) }

@MainActor private func wait(for seconds: Double = 5, until isDone: () -> Bool) async -> Bool {
    let end = ContinuousClock.now + .seconds(seconds)
    while !isDone(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(20)) }
    return isDone()
}

private let somewhere = URL(filePath: "/nowhere")

@Suite struct SpokenTextTests {
    @Test(arguments: [
        ("Meridian. 1,25,000 rupees to pay.", "Meridian. one lakh twenty-five thousand rupees to pay."),
        ("The total is ₹2,400.", "The total is two thousand four hundred rupees."),
        ("It costs Rs. 780 each.", "It costs 780 rupees each."),
        ("164 in stock, rack B-14.", "164 in stock, rack B 14."),
        ("Invoice INV-2025-1042 is not in the ERP.", "Invoice INV 2025 1042 is not in the ERP."),
        ("37.5 kg left. Ball valve 25 mm.", "37.5 kilograms left. Ball valve 25 millimetres."),
        ("Paid. Nothing to do.", "Paid. Nothing to do."),
    ])
    func writesOutWhatTheVoiceDoesNotKnow(text: String, spoken: String) {
        #expect(SpokenText.readable(text) == spoken)
    }

    @Test func keepsShortSentencesTogether() {
        #expect(SpokenText.pieces(of: "Checking.") == ["Checking."])
        #expect(SpokenText.pieces(of: "Tape. Rack A-1.") == ["Tape. Rack A-1."])
        let long = "This is the first sentence and it is long enough to stand alone. This is the second one and it is long enough as well. Yes."
        #expect(SpokenText.pieces(of: long) == [
            "This is the first sentence and it is long enough to stand alone.",
            "This is the second one and it is long enough as well. Yes.",
        ])
        #expect(SpokenText.pieces(of: "  ").isEmpty)
    }
}

@Suite struct SoundTests {
    @Test func refusesSilenceAndNoise() {
        #expect(tone().isUsable)
        #expect(!tone(level: 0).isUsable)
        #expect(!Sound(samples: [], rate: 24000).isUsable)
        #expect(!Sound(samples: Array(repeating: .nan, count: 24000), rate: 24000).isUsable)
    }

    @Test func writesAWavFile() {
        let wav = tone(0.5).wav
        #expect(wav.count == 44 + 12000 * 2)
        #expect(String(decoding: wav.prefix(4), as: UTF8.self) == "RIFF")
        #expect(String(decoding: wav[8..<16], as: UTF8.self) == "WAVEfmt ")
    }
}

@Suite struct NaturalVoiceTests {
    private func voice(_ maker: StandInMaker, settings: UserDefaults = emptySettings()) -> NaturalVoice {
        NaturalVoice(loader: { _ in maker }, settings: settings) { _ in }
    }

    @Test func loadsAndSpeaksEachPiece() async {
        let maker = StandInMaker()
        let voice = voice(maker)
        #expect(!voice.canSpeak)
        voice.load(somewhere)
        #expect(await wait { voice.canSpeak })
        let sounds = Mutex(0)
        voice.make(["Costs ₹2,400.", "Yes."], for: UUID()) { sound in sounds.withLock { $0 += sound == nil ? 100 : 1 } }
        #expect(await wait { sounds.withLock { $0 } == 2 })
        #expect(maker.texts.withLock { $0.suffix(2) } == ["Costs two thousand four hundred rupees.", "Yes."])
    }

    @Test func triesOnceMoreThenGivesUp() async {
        let maker = StandInMaker { count, _ in
            if count == 2 || count > 3 { throw StandInMaker.Fault.broken }
            return tone()
        }
        let voice = voice(maker)
        voice.load(somewhere)
        #expect(await wait { voice.canSpeak })
        let news = Mutex<[Bool]>([])
        voice.make(["One.", "Two.", "Three."], for: UUID()) { sound in news.withLock { $0.append(sound != nil) } }
        #expect(await wait { news.withLock { $0.count } == 2 })
        #expect(news.withLock { $0 } == [true, false])
    }

    @Test func aBadModelIsNotUsed() async {
        let voice = voice(StandInMaker { _, _ in tone(level: 0) })
        voice.load(somewhere)
        #expect(await wait { voice.status == .failed })
        #expect(!voice.canSpeak)
        voice.load(somewhere)
        #expect(voice.status == .failed)
    }

    @Test func stopsAfterTwoLongWaits() async {
        let voice = voice(StandInMaker())
        voice.load(somewhere)
        #expect(await wait { voice.canSpeak })
        voice.note(wasLate: true)
        voice.note(wasLate: false)
        voice.note(wasLate: true)
        #expect(voice.canSpeak)
        voice.note(wasLate: true)
        #expect(voice.status == .tooSlow)
    }

    @Test func doesNotLoadAgainAfterACrash() async {
        let settings = emptySettings()
        settings.set(true, forKey: "natural voice is loading")
        let maker = StandInMaker()
        let voice = voice(maker, settings: settings)
        voice.load(somewhere)
        #expect(voice.status == .failed)
        #expect(maker.texts.withLock { $0.isEmpty })
        voice.load(somewhere, again: true)
        #expect(await wait { voice.canSpeak })
        #expect(!settings.bool(forKey: "natural voice is loading"))
    }
}

/// These play real sound, one at a time.
@Suite(.serialized) struct SpeakerTests {
    private nonisolated final class Log: Sendable {
        let events = Mutex<[String]>([])
        func add(_ event: Speaker.Event) {
            events.withLock { $0.append("\(event)") }
        }
        var hasEnded: Bool { events.withLock { $0.last == "ended" } }
    }

    private func ready(_ maker: StandInMaker) async -> NaturalVoice {
        let voice = NaturalVoice(loader: { _ in maker }, settings: emptySettings()) { _ in }
        voice.load(somewhere)
        _ = await wait { voice.canSpeak }
        return voice
    }

    private let long = "This is the first sentence and it is long enough to stand alone. This is the second one and it is long enough as well."

    @Test func theNaturalVoiceSpeaksAllPieces() async {
        let maker = StandInMaker()
        let natural = await ready(maker)
        let log = Log()
        let speaker = Speaker(natural: natural) { log.add($0) }
        speaker.say(long)
        #expect(await wait { log.hasEnded })
        #expect(log.events.withLock { $0.filter { $0 == "started" }.count } == 2)
        #expect(log.events.withLock { $0.contains("word") })
        #expect(maker.texts.withLock { $0.count } == 3)
    }

    @Test func thePhonesVoiceSaysWhatIsLeft() async {
        let natural = await ready(StandInMaker { count, _ in
            if count > 2 { throw StandInMaker.Fault.broken }
            return tone()
        })
        let log = Log()
        let speaker = Speaker(natural: natural) { log.add($0) }
        speaker.say("This is the first sentence and it is long enough to stand alone. This is the second one, and it is long as well.")
        #expect(await wait(for: 15) { log.hasEnded })
        #expect(log.events.withLock { $0.filter { $0 == "started" }.count } == 2)
        #expect(log.events.withLock { $0.filter { $0 == "ended" }.count } == 1)
    }

    @Test func aSlowVoiceNeverHoldsUpTheAnswer() async {
        let natural = await ready(StandInMaker { count, _ in
            if count > 1 { Thread.sleep(forTimeInterval: 1.5) }
            return tone()
        })
        let log = Log()
        let speaker = Speaker(natural: natural, patience: 0.2) { log.add($0) }
        speaker.say("Out of stock.")
        #expect(await wait(for: 15) { log.hasEnded })
        #expect(log.events.withLock { $0.filter { $0 == "started" }.count } == 1)
    }

    @Test func stoppingEndsAtOnce() async {
        let natural = await ready(StandInMaker { _, _ in tone(3) })
        let log = Log()
        let speaker = Speaker(natural: natural) { log.add($0) }
        speaker.say("Out of stock.")
        #expect(await wait { log.events.withLock { $0.contains("started") } })
        speaker.stop()
        #expect(await wait(for: 0.5) { log.hasEnded })
    }
}

@MainActor @Suite struct VoiceDownloadTests {
    @Test func downloadsChecksAndRemoves() async throws {
        let file = try PretendHeart.file(in: folder())
        let settings = emptySettings()
        let voice = VoiceChoice(file: file, isSupported: true, settings: settings, loader: { _ in StandInMaker() })
        #expect(voice.download == .none && !voice.isHeartOn)
        voice.startDownload()
        #expect(await wait { voice.download == .here && voice.status == .ready })
        #expect(voice.isHeartOn)
        #expect(try file.place.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)

        voice.useThePhonesVoice()
        #expect(await wait { voice.status == .off })
        // Remembered after a new start of the app.
        let later = VoiceChoice(file: file, isSupported: true, settings: settings, loader: { _ in StandInMaker() })
        #expect(later.download == .here && !later.isHeartOn)

        voice.removeDownload()
        #expect(voice.download == .none && !file.isHere)
    }

    @Test func refusesADamagedFile() async throws {
        let good = try PretendHeart.file(in: folder())
        let file = VoiceFile(source: good.source, size: good.size, sha256: "wrong", folder: good.folder)
        let voice = VoiceChoice(file: file, isSupported: true, settings: emptySettings(), loader: { _ in StandInMaker() })
        voice.startDownload()
        #expect(await wait { voice.problem != nil })
        #expect(voice.problem == "The download was damaged. Try again.")
        #expect(voice.download == .none && !file.isHere)
    }
}
