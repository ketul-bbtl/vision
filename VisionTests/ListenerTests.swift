import AVFoundation
import Foundation
import Synchronization
import Testing
@testable import VisionApp

/// Hears what the test tells it to, in place of Apple's recogniser.
private nonisolated final class StandInRecogniser: Sendable {
    private final class One: Recognition {
        let heard: @Sendable (Heard) -> Void
        let text = Mutex("")
        init(_ heard: @escaping @Sendable (Heard) -> Void) { self.heard = heard }

        func say(_ words: String, confidence: Double?) {
            text.withLock { $0 = words }
            heard(Heard(text: words, confidence: confidence))
        }
        func append(_: AVAudioPCMBuffer) {}
        func end() { heard(Heard(text: text.withLock { $0 }, isLast: true)) }
        func cancel() {}
    }

    private let rounds = Mutex<[One]>([])
    var count: Int { rounds.withLock { $0.count } }

    func make(_: [String], _ heard: @escaping @Sendable (Heard) -> Void) -> any Recognition {
        let one = One(heard)
        rounds.withLock { $0.append(one) }
        return one
    }

    /// All words since this round began, as Apple's recogniser gives them.
    func hears(_ words: String, confidence: Double? = nil) { rounds.withLock { $0.last }?.say(words, confidence: confidence) }
}

/// The whole way from the microphone to the question, with real voices and at real speed.
@Suite(.serialized) struct ListenerTests {
    private nonisolated final class Setup: Sendable {
        private final class Log: Sendable { let events = Mutex<[Listener.Event]>([]) }

        let recogniser = StandInRecogniser()
        let microphone = PretendMicrophone()
        let listener: Listener
        private let log = Log()

        init() async {
            listener = Listener(recogniser: { [recogniser] in recogniser.make($0, $1) }) { [log] event in log.events.withLock { $0.append(event) } }
            listener.pretend(with: microphone)
            listener.openWithoutSound()
            listener.listen(for: [])
            try? await Task.sleep(for: .seconds(0.3))
        }

        var all: [Listener.Event] { log.events.withLock { $0 } }
        var question: String? { all.compactMap { if case .question(let words) = $0 { words } else { nil } }.last }

        /// The app says this, and has for two seconds.
        func appSays(_ text: String) async {
            listener.appWillSpeak()
            listener.appSays(text, length: 6)
            try? await Task.sleep(for: .seconds(2))
        }

        /// Apple's check has listened long enough to tell a voice from a noise.
        func canTellVoices() async -> Bool { await wait(for: 20) { listener.tellsVoices } }

        func close() {
            microphone.stop()
            listener.close()
        }
    }

    private static let sales = "Today's sales are 45,230 rupees from 18 orders. The biggest order is 12,400 rupees."

    private func voice(_ words: String) async throws -> Sound {
        try await Task.detached { try PhoneVoice().sound(of: words) }.value
    }

    @Test func aVoiceStopsTheAppBeforeThereAreAnyWords() async throws {
        let sound = try await voice("What is yesterday's sales?")
        let setup = await Setup()
        defer { setup.close() }
        await setup.appSays(Self.sales)
        setup.recogniser.hears("Today's sales are 45,230")
        #expect(setup.all.isEmpty)
        let rounds = setup.recogniser.count
        async let said: Void = setup.microphone.say(sound)
        #expect(await wait(for: 2) { setup.all == [.voice] })
        setup.listener.appHolds()
        // It begins to recognise afresh, with the wearer and without the app.
        #expect(await wait(for: 1) { setup.recogniser.count == rounds + 1 })
        setup.recogniser.hears("What is")
        #expect(await wait(for: 1) { setup.all.last == .hearing("What is") })
        await said
        setup.recogniser.hears("What is yesterday's sales")
        #expect(await wait(for: 3) { setup.question == "What is yesterday's sales" })
    }

    @Test func aVoiceWithoutWordsLetsTheAppGoOn() async throws {
        let sound = try await voice("Hmm, so.")
        let setup = await Setup()
        defer { setup.close() }
        await setup.appSays(Self.sales)
        await setup.microphone.say(sound)
        #expect(await wait(for: 2) { setup.all == [.voice] })
        setup.listener.appHolds()
        #expect(await wait(for: 5) { setup.all == [.voice, .hearing("")] })
    }

    @Test func okayLetsTheAppGoOn() async throws {
        let sound = try await voice("Okay, okay.")
        let setup = await Setup()
        defer { setup.close() }
        await setup.appSays(Self.sales)
        await setup.microphone.say(sound)
        #expect(await wait(for: 2) { setup.all == [.voice] })
        setup.listener.appHolds()
        setup.recogniser.hears("Okay okay")
        #expect(await wait(for: 2.5) { setup.all == [.voice, .hearing("")] })
        #expect(setup.question == nil)
    }

    @Test func theAppsOwnVoiceIsNoQuestion() async {
        let setup = await Setup()
        defer { setup.close() }
        await setup.appSays(Self.sales)
        for words in ["Today's", "Today's sales are 45,230 rupees", "Today's sales are 45,230 rupees from eating orders", "Today's sales are 45,230 rupees from eating or does the big"] {
            setup.recogniser.hears(words)
            try? await Task.sleep(for: .seconds(0.3))
        }
        try? await Task.sleep(for: .seconds(2))
        #expect(setup.all.isEmpty)
        // Its last words come after it has ended, and are badly heard.
        setup.listener.appIsQuiet()
        setup.recogniser.hears("Is 02")
        try? await Task.sleep(for: .seconds(1.5))
        #expect(setup.all.isEmpty)
    }

    /// In noise the app's "Copper elbow 15 mm" can come back as the beginning of a question.
    @Test func aBadlyHeardEchoIsNoQuestion() async {
        let setup = await Setup()
        defer { setup.close() }
        await setup.appSays("Copper elbow 15 mm. 37.5 kg in stock, rack A-02.")
        for words in ["What is", "What is 15 mill", "What is 15 mm", "What is 15 mm 37"] {
            setup.recogniser.hears(words)
            try? await Task.sleep(for: .seconds(0.3))
        }
        #expect(setup.all.isEmpty)
        // A real one after it is still heard.
        setup.recogniser.hears("What is 15 mm 37 what is today's sales")
        #expect(await wait(for: 3) { setup.question == "What is today's sales" })
    }

    /// The app stops for it, and goes on when the next words show what it was.
    @Test func goesOnWhenItOnlyHeardItself() async {
        let setup = await Setup()
        defer { setup.close() }
        await setup.appSays("Copper elbow 15 mm. 37.5 kg in stock, rack A-02.")
        setup.recogniser.hears("What is mill")
        #expect(await wait(for: 1) { setup.all == [.hearing("What is mill")] })
        setup.listener.appHolds()
        setup.recogniser.hears("What is mill millimetre")
        #expect(await wait(for: 1) { setup.all == [.hearing("What is mill"), .hearing("")] })
        setup.listener.appCarriesOn()
        setup.recogniser.hears("What is 15 mm 37 point")
        try? await Task.sleep(for: .seconds(2))
        #expect(setup.all.count == 2)
        // The next round has nothing else, and nobody was there.
        setup.recogniser.hears("What is mill")
        #expect(await wait(for: 1) { setup.all.count == 3 })
        #expect(await wait(for: 3) { setup.all.count == 4 })
        #expect(setup.all.last == .hearing("") && setup.question == nil)
    }

    /// The voice was too quiet to be noticed, but there is no doubt about the words.
    @Test func aClearQuestionStopsTheAppByItself() async {
        let setup = await Setup()
        defer { setup.close() }
        await setup.appSays(Self.sales)
        setup.recogniser.hears("Today's sales are what is yesterday's sales")
        #expect(await wait(for: 1) { setup.all == [.hearing("What is yesterday's sales")] })
        #expect(await wait(for: 3) { setup.question == "What is yesterday's sales" })
    }

    /// In the noise of a workshop the recogniser finds words where nobody speaks.
    @Test func wordsWithoutAVoiceAreNoQuestion() async throws {
        let sound = try await voice("What is today's sales?")
        let setup = await Setup()
        defer { setup.close() }
        #expect(await setup.canTellVoices())
        try? await Task.sleep(for: .seconds(1))
        setup.recogniser.hears("What is the valve today")
        try? await Task.sleep(for: .seconds(2))
        #expect(setup.all.isEmpty)
        // It still hears whoever speaks next.
        await setup.microphone.say(sound)
        setup.recogniser.hears("What is today's sales")
        #expect(await wait(for: 3) { setup.question == "What is today's sales" })
    }

    @Test func wordsThatAreMostlyGuessedAreNoQuestion() async throws {
        let sound = try await voice("What is today's sales?")
        let setup = await Setup()
        defer { setup.close() }
        await setup.microphone.say(sound)
        setup.recogniser.hears("Water day sale", confidence: 0.2)
        #expect(await wait(for: 3) { setup.all.last == .hearing("") })
        #expect(setup.question == nil)
        await setup.microphone.say(sound)
        setup.recogniser.hears("What is today's sales", confidence: 0.8)
        #expect(await wait(for: 3) { setup.question == "What is today's sales" })
    }

    @Test func waitsForTheRestOfASentence() async throws {
        let sound = try await voice("Tell me about the")
        let setup = await Setup()
        defer { setup.close() }
        await setup.microphone.say(sound)
        setup.recogniser.hears("Tell me about the")
        try? await Task.sleep(for: .seconds(1.8))
        #expect(setup.question == nil)
        setup.recogniser.hears("Tell me about the. President of India.")
        #expect(await wait(for: 3) { setup.question == "Tell me about the President of India." })
    }

    @Test func waitsALittleWhenItMayGoOn() async throws {
        let sound = try await voice("Tell me about that.")
        let setup = await Setup()
        defer { setup.close() }
        await setup.microphone.say(sound)
        setup.recogniser.hears("Tell me about that")
        try? await Task.sleep(for: .seconds(1.2))
        #expect(setup.question == nil)
        #expect(await wait(for: 2) { setup.question == "Tell me about that" })
    }

    @Test func aWholeQuestionIsAnsweredSoon() async throws {
        let sound = try await voice("How's the stock?")
        let setup = await Setup()
        defer { setup.close() }
        await setup.microphone.say(sound)
        setup.recogniser.hears("house the stock")
        let asked = ContinuousClock.now
        #expect(await wait(for: 2) { setup.question == "How's the stock" })
        #expect(ContinuousClock.now - asked < .seconds(1.6))
    }

    @Test func aYesAfterTheAppHasAskedIsAnAnswer() async throws {
        let sound = try await voice("Yes, yes.")
        let setup = await Setup()
        defer { setup.close() }
        await setup.appSays("Is it this one?")
        setup.listener.appIsQuiet()
        try? await Task.sleep(for: .seconds(1))
        await setup.microphone.say(sound)
        setup.recogniser.hears("Yes yes")
        #expect(await wait(for: 3) { setup.question == "Yes yes" })
    }
}

@MainActor private func wait(for seconds: Double = 5, until isDone: () -> Bool) async -> Bool {
    let end = ContinuousClock.now + .seconds(seconds)
    while !isDone(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(20)) }
    return isDone()
}
