import Foundation
import Synchronization
import Testing
import UIKit
@testable import VisionApp

/// Speaks as told, in place of the model.
private nonisolated final class StandInMaker: SpeechMaker {
    enum Fault: Error { case broken }
    let texts = Mutex<[String]>([])
    let answer: @Sendable (Int, String) throws -> Sound

    init(_ answer: @escaping @Sendable (Int, String) throws -> Sound = { _, _ in tone() }) { self.answer = answer }

    /// - Note: The first two are only for finding out how fast the voice is.
    func sound(of text: String) throws -> Sound {
        let count = texts.withLock { $0.append(text); return $0.count }
        return try answer(count - 2, text)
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

    /// The first words should come soon, and not in the middle of a thought.
    @Test func breaksALongSentenceAtAComma() {
        let text = "The biggest order is 12,400 rupees, from Meridian Industrial Supplies in Ahmedabad. Today's sales are 45,230 rupees from 18 orders."
        #expect(SpokenText.pieces(of: text, first: 42, others: 140) == [
            "The biggest order is 12,400 rupees,",
            "from Meridian Industrial Supplies in Ahmedabad.",
            "Today's sales are 45,230 rupees from 18 orders.",
        ])
        // A little too long, and no comma: better late than broken.
        #expect(SpokenText.pieces(of: "Today's sales are 45,230 rupees from 18 orders.", first: 42, others: 140).count == 1)
        #expect(SpokenText.pieces(of: text).count == 2)
    }

    /// The model takes ten seconds at a time, and amounts take longer than they look.
    @Test func anAmountIsLongerThanItLooks() {
        #expect(abs(SpokenText.length(of: "45,230 rupees") - "forty-five thousand two hundred thirty rupees".count) < 10)
        let text = "Cash 45,230, card 12,400, bank transfer 1,25,000, cheque 9,100, credit 18,400 and the rest 2,750 rupees."
        #expect(text.count < 140)
        #expect(SpokenText.pieces(of: text, first: 140, others: 140).count == 2)
    }

    @Test func breaksAnEndlessSentenceBetweenWords() {
        let text = String(repeating: "one two three four five ", count: 20).trimmed
        let pieces = SpokenText.pieces(of: text, first: 60, others: 140)
        #expect(pieces.count > 3 && pieces.allSatisfy { $0.count <= 140 })
        #expect(pieces.joined(separator: " ") == text)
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
    /// Seconds are a hundredth of a second here.
    private func voice(_ maker: StandInMaker, settings: UserDefaults = emptySettings(), room: @escaping @Sendable () -> Int = { 0 }, center: NotificationCenter = .default, report: @escaping @Sendable (NaturalVoice.News) -> Void = { _ in }) -> NaturalVoice {
        NaturalVoice(loader: { _ in maker }, settings: settings, room: room, timeScale: 0.01, center: center, report: report)
    }

    @Test func loadsAndSpeaksEachPiece() async {
        let maker = StandInMaker()
        let voice = voice(maker)
        #expect(!voice.canSpeak)
        voice.load(somewhere)
        #expect(await wait { voice.status == .ready })
        let sounds = Mutex(0)
        voice.make(["Costs ₹2,400.", "Yes."], for: UUID()) { sound in sounds.withLock { $0 += sound == nil ? 100 : 1 } }
        #expect(await wait { sounds.withLock { $0 } == 2 })
        #expect(maker.texts.withLock { $0.suffix(2) } == ["Costs two thousand four hundred rupees.", "Yes."])
    }

    @Test func triesOnceMoreThenGivesUp() async {
        let maker = StandInMaker { count, _ in
            if count == 1 || count > 2 { throw StandInMaker.Fault.broken }
            return tone()
        }
        let voice = voice(maker)
        voice.load(somewhere)
        #expect(await wait { voice.status == .ready })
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
    }

    /// The wearer chose this voice, and should not have to choose it again after every problem.
    @Test func comesBackByItselfAfterAFault() async {
        let voice = voice(StandInMaker { count, _ in
            if count < 0 { throw StandInMaker.Fault.broken }
            return tone()
        })
        voice.load(somewhere)
        #expect(await wait { voice.status == .ready })
    }

    @Test(arguments: [(NaturalVoice.Excuse.slow, NaturalVoice.Status.tooSlow), (.failed, .failed)])
    func startsAfreshWhenItIsStuck(reason: NaturalVoice.Excuse, status: NaturalVoice.Status) async {
        let voice = voice(StandInMaker())
        voice.load(somewhere)
        #expect(await wait { voice.status == .ready })
        voice.wasMissed(because: reason)
        voice.wasHeard()
        voice.wasMissed(because: reason)
        #expect(voice.status == .ready)
        voice.wasMissed(because: reason)
        #expect(voice.status == status && !voice.canSpeak)
        #expect(await wait { voice.status == .ready })
    }

    /// Speech that takes longer to make than to hear would have holes in it.
    @Test func restsForLongerOnAnIPhoneThatIsTooSlow() async {
        let voice = voice(StandInMaker { count, _ in
            if count > 0 { Thread.sleep(forTimeInterval: 0.4) }
            return tone()
        })
        voice.load(somewhere)
        #expect(await wait { voice.status == .ready })
        voice.make(["One.", "Two.", "Three."], for: UUID()) { _ in }
        #expect(await wait { voice.status == .tooSlow })
        try? await Task.sleep(for: .seconds(0.5))
        #expect(voice.status == .tooSlow)
        #expect(await wait { voice.status == .ready })
    }

    @Test func aLongSentenceGetsMoreTime() async {
        let voice = voice(StandInMaker { _, _ in
            Thread.sleep(forTimeInterval: 0.15)
            return tone()
        })
        voice.load(somewhere)
        #expect(await wait { voice.status == .ready })
        let long = String(repeating: "and one more ", count: 10)
        #expect(voice.patience(for: "Out of stock.") == 4)
        #expect(voice.patience(for: long) > 7)
    }

    /// Without this, a slow iPhone would be silent for seconds before a long sentence.
    @Test func aSlowIPhoneBeginsWithAShorterPiece() async {
        let text = "The biggest order is 12,400 rupees, from Meridian Industrial Supplies in Ahmedabad, and it was paid yesterday."
        for (delay, count) in [(0.0, 1), (0.18, 2)] {
            let voice = voice(StandInMaker { _, _ in
                Thread.sleep(forTimeInterval: delay)
                return tone()
            })
            voice.load(somewhere)
            #expect(await wait { voice.status == .ready })
            #expect(voice.pieces(of: text).count == count)
        }
    }

    @Test func makesRoomForTheRestAndComesBack() async {
        let free = Mutex(2_000_000_000)
        let news = Mutex<[NaturalVoice.News]>([])
        // Its own, or the warning would reach the voices of the other tests too.
        let center = NotificationCenter()
        let voice = voice(StandInMaker(), room: { free.withLock { $0 } }, center: center, report: { item in news.withLock { $0.append(item) } })
        voice.load(somewhere)
        #expect(await wait { voice.status == .ready })
        let warn = { center.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil) }
        // iOS warns every app, but this one has plenty.
        warn()
        #expect(voice.status == .ready)
        free.withLock { $0 = 100_000_000 }
        warn()
        #expect(voice.status == .off)
        voice.wasMissed()
        #expect(news.withLock { $0.last } == .excuse(.noMemory))
        // Enough to load it, but then the next warning would come at once.
        free.withLock { $0 = 500_000_000 }
        try? await Task.sleep(for: .seconds(0.35))
        #expect(voice.status == .off)
        free.withLock { $0 = 2_000_000_000 }
        #expect(await wait { voice.status == .ready })
        voice.wasHeard()
        #expect(news.withLock { $0.last } == .excuse(nil))
    }

    /// iOS lets no app use the graphics chip then.
    @Test func restsWhileThePhoneIsLocked() async {
        let news = Mutex<[NaturalVoice.News]>([])
        let center = NotificationCenter()
        let voice = voice(StandInMaker(), center: center, report: { item in news.withLock { $0.append(item) } })
        voice.load(somewhere)
        #expect(await wait { voice.status == .ready })
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        #expect(!voice.canSpeak)
        voice.wasMissed()
        #expect(news.withLock { $0.last } == .excuse(.away))
        center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        #expect(voice.canSpeak)
    }

    @Test func saysWhyTheIPhonesVoiceSpoke() async {
        let news = Mutex<[NaturalVoice.News]>([])
        let voice = voice(StandInMaker(), report: { item in news.withLock { $0.append(item) } })
        // Nobody has chosen this voice.
        voice.wasMissed()
        #expect(news.withLock { $0.isEmpty })
        voice.load(somewhere)
        #expect(await wait { voice.status == .ready })
        voice.wasMissed(because: .failed)
        #expect(news.withLock { $0.last } == .excuse(.failed))
        voice.unload()
        #expect(news.withLock { $0.last } == .excuse(nil))
    }

    /// The wearer may have closed the app just then. But twice in a row is the voice's fault.
    @Test func doesNotLoadAgainAfterTwoCrashes() async {
        let settings = emptySettings(), mark = "natural voice is loading"
        settings.set(1, forKey: mark)
        let first = voice(StandInMaker(), settings: settings)
        first.load(somewhere)
        #expect(await wait { first.status == .ready })
        #expect(settings.integer(forKey: mark) == 0)

        settings.set(2, forKey: mark)
        let maker = StandInMaker()
        let second = voice(maker, settings: settings)
        second.load(somewhere)
        #expect(second.status == .failed && !second.canSpeak)
        try? await Task.sleep(for: .seconds(0.3))
        #expect(maker.texts.withLock { $0.isEmpty })
        second.load(somewhere, again: true)
        #expect(await wait { second.status == .ready })
        #expect(settings.integer(forKey: mark) == 0)
    }

    /// Otherwise every answer would be late.
    @Test func isNotWaitedForWhenItNeverGetsReady() async {
        let voice = NaturalVoice(loader: { _ in Thread.sleep(forTimeInterval: 0.6); return StandInMaker() }, settings: emptySettings(), timeScale: 0.03) { _ in }
        voice.load(somewhere)
        #expect(voice.canSpeak)
        try? await Task.sleep(for: .seconds(0.35))
        #expect(voice.status == .loading && !voice.canSpeak)
        #expect(await wait { voice.canSpeak })
    }
}

/// These play real sound, one at a time.
@Suite(.serialized) struct SpeakerTests {
    private nonisolated final class Log: Sendable {
        let events = Mutex<[String]>([])
        /// How long the sounds were, as far as that was known.
        let lengths = Mutex<[TimeInterval]>([])
        func add(_ event: Speaker.Event) {
            if case .started(_, let length?) = event { lengths.withLock { $0.append(length) } }
            let name = switch event {
            case .preparing: "preparing"
            case .started: "started"
            case .word: "word"
            case .ended: "ended"
            }
            events.withLock { $0.append(name) }
        }
        func count(_ name: String) -> Int { events.withLock { $0.filter { $0 == name }.count } }
        var hasEnded: Bool { events.withLock { $0.last == "ended" } }
    }

    private func ready(_ maker: StandInMaker) async -> NaturalVoice {
        let voice = NaturalVoice(loader: { _ in maker }, settings: emptySettings()) { _ in }
        voice.load(somewhere)
        _ = await wait { voice.status == .ready }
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
        #expect(log.count("started") == 2)
        #expect(log.events.withLock { $0.contains("word") })
        #expect(maker.texts.withLock { $0.count } == 4)
    }

    /// It used to be the iPhone's voice after 2.5 seconds, however long the sentence was.
    @Test func aLongSentenceIsStillSpokenByTheNaturalVoice() async {
        let natural = await ready(StandInMaker { count, _ in
            if count > 0 { Thread.sleep(forTimeInterval: 3) }
            return tone()
        })
        let log = Log()
        let speaker = Speaker(natural: natural) { log.add($0) }
        speaker.say("The most sold item of this month is the ball valve of 25 millimetres with 40 pieces.")
        #expect(await wait(for: 10) { log.hasEnded })
        #expect(log.lengths.withLock { $0 } == [0.3])
    }

    /// The first answer comes soon after the app was opened.
    @Test func waitsForTheNaturalVoiceWhileItLoads() async {
        let natural = NaturalVoice(loader: { _ in Thread.sleep(forTimeInterval: 1); return StandInMaker() }, settings: emptySettings()) { _ in }
        natural.load(somewhere)
        let log = Log()
        let speaker = Speaker(natural: natural) { log.add($0) }
        speaker.say("Out of stock.")
        #expect(await wait(for: 10) { log.hasEnded })
        #expect(log.lengths.withLock { $0 } == [0.3])
    }

    @Test func thePhonesVoiceSaysWhatIsLeft() async {
        let natural = await ready(StandInMaker { count, _ in
            if count > 1 { throw StandInMaker.Fault.broken }
            return tone()
        })
        let log = Log()
        let speaker = Speaker(natural: natural) { log.add($0) }
        speaker.say("This is the first sentence and it is long enough to stand alone. This is the second one, and it is long as well.")
        #expect(await wait(for: 15) { log.hasEnded })
        #expect(log.count("started") == 2)
        #expect(log.count("ended") == 1)
    }

    @Test func aSlowVoiceNeverHoldsUpTheAnswer() async {
        let natural = await ready(StandInMaker { count, _ in
            if count > 0 { Thread.sleep(forTimeInterval: 1.5) }
            return tone()
        })
        let log = Log()
        let speaker = Speaker(natural: natural, patience: 0.2) { log.add($0) }
        speaker.say("Out of stock.")
        #expect(await wait(for: 15) { log.hasEnded })
        #expect(log.count("started") == 1)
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

    /// Someone spoke over it, and it was nothing.
    @Test func goesOnWhereItStopped() async {
        let natural = await ready(StandInMaker { _, _ in tone(1.2) })
        let log = Log()
        let speaker = Speaker(natural: natural) { log.add($0) }
        speaker.say("Out of stock.")
        #expect(await wait { log.count("started") == 1 })
        let began = ContinuousClock.now
        try? await Task.sleep(for: .seconds(0.4))
        speaker.hold()
        try? await Task.sleep(for: .seconds(1.5))
        #expect(!log.hasEnded)
        speaker.carryOn()
        #expect(await wait(for: 3) { log.hasEnded })
        // Neither from the start again nor only the end of it.
        let took = ContinuousClock.now - began
        #expect(took > .seconds(2.5) && took < .seconds(3.4))
        #expect(log.count("started") == 1 && log.count("ended") == 1)
    }

    @Test func beginsOnlyWhenTheWearerIsDone() async {
        let natural = await ready(StandInMaker())
        let log = Log()
        let speaker = Speaker(natural: natural) { log.add($0) }
        speaker.say("Out of stock.")
        speaker.hold()
        try? await Task.sleep(for: .seconds(0.6))
        #expect(log.count("preparing") == 1 && log.count("started") == 0)
        speaker.carryOn()
        #expect(await wait { log.hasEnded })
        #expect(log.count("started") == 1)
    }

    @Test func stoppingWhileItWaitsIsForGood() async {
        let natural = await ready(StandInMaker { _, _ in tone(1) })
        let log = Log()
        let speaker = Speaker(natural: natural) { log.add($0) }
        speaker.say("Out of stock.")
        #expect(await wait { log.count("started") == 1 })
        speaker.hold()
        speaker.stop()
        #expect(await wait(for: 0.5) { log.hasEnded })
        speaker.carryOn()
        try? await Task.sleep(for: .seconds(1.2))
        #expect(log.count("started") == 1 && log.count("ended") == 1)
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
