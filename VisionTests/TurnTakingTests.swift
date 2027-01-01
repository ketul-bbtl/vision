import AVFoundation
import Foundation
import Testing
@testable import VisionApp

@Suite struct TurnTakingTests {
    @Test(arguments: [("Stop", true), ("wait", true), ("Hello", true), ("what about", true), ("no the other one", true), ("yes", false), ("okay", false), ("Yeah okay", false), ("I see", false), ("valve", false), ("", false)])
    func knowsAnInterruption(words: String, isOne: Bool) {
        #expect(TurnTaking.isInterruption(words) == isOne)
    }

    @Test(arguments: [("Stop", true), ("okay stop", true), ("Stop talking please", true), ("wait a minute", true), ("hold on", true), ("okay", false), ("stop and tell me the price", false), ("what is on hold", false), ("no", false)])
    func knowsWhenOnlyQuietIsWanted(words: String, isStop: Bool) {
        #expect(TurnTaking.isOnlyStop(words) == isStop)
    }

    @Test(arguments: [("Price", true), ("yesterday", true), ("again", true), ("valve", false), ("okay", false)])
    func knowsAQuestionOfOneWord(words: String, isOne: Bool) {
        #expect(TurnTaking.isShortQuestion(words) == isOne)
    }

    /// A badly heard echo seldom looks like this.
    @Test(arguments: [("stop", true), ("what is yesterday's sales", true), ("how's the stock", true), ("Is 02", false), ("what is", false), ("was 40,300", false), ("What is 2015", false), ("what is 15 percent of 2000", true)])
    func knowsWordsThatAreClear(words: String, areClear: Bool) {
        #expect(TurnTaking.isClear(words) == areClear)
    }

    @Test(arguments: [("What is mill", false), ("what is 15 2015", false), ("what is yesterday's sales", true), ("how's the stock", true), ("who is the president", true), ("stop", true)])
    func knowsWhenAFewWordsAreEnough(words: String, areEnough: Bool) {
        #expect(TurnTaking.isFull(words) == areEnough)
    }

    /// In a loud room nobody is noticed, and the question comes after a badly heard echo.
    @Test(arguments: [
        ("Please please 45,000 what is yesterday's sales", "what is yesterday's sales"),
        ("Dough what is the price", "what is the price"),
        ("What is 15 mm 37 what is today's sales", "what is today's sales"),
        ("tell me what is the price", nil),
        ("what is the price", nil),
        ("the one from Mumbai what is the price", nil),
        ("45,000 what is", nil),
    ] as [(String, String?)])
    func findsTheQuestionAfterAnEcho(words: String, question: String?) {
        #expect(TurnTaking.question(in: words) == question)
    }

    @Test func leavesOutTheNodsBeforeAQuestion() {
        #expect(TurnTaking.withoutNods("Okay yeah what is the price") == "what is the price")
        #expect(TurnTaking.withoutNods("okay") == "")
    }

    @Test(arguments: [
        "Tell me about the", "what is", "what is today's", "what was the biggest", "who is the president of", "price and", "how's", "how's the", "show me all",
        "what is the last", "how many", "compare today and", "house", "can you tell me",
    ])
    func waitsForTheRestOfASentence(words: String) {
        #expect(TurnTaking.isUnfinished(words))
    }

    @Test(arguments: [
        "What is the price?", "hello", "who is the supplier", "stop", "what is this", "who is it from", "what are you looking at", "how's the business", "how's today's sales",
        "is it available", "what is the biggest sale", "show me all invoices", "tell me about the president of India", "yes", "what is on order",
    ])
    func aWholeSentenceIsAnsweredAtOnce(words: String) {
        #expect(!TurnTaking.isUnfinished(words))
    }

    @Test func aThatAtTheEndMayBeABadlyHeardThe() {
        #expect(TurnTaking.mayGoOn("Tell me about that"))
        #expect(!TurnTaking.mayGoOn("What is that"))
        #expect(!TurnTaking.mayGoOn("that"))
    }

    @Test func whoBeginsAgainInOtherWordsHasAskedOnce() {
        #expect(!TurnTaking.belongsTogether("What is the", "how many do we have", pause: 1, isAnswered: false))
        #expect(TurnTaking.belongsTogether("Can you tell me", "how many do we have", pause: 1, isAnswered: false))
    }

    @Test func joinsTwoPartsOfOneQuestion() {
        #expect(TurnTaking.belongsTogether("tell me about the", "president of India", pause: 4, isAnswered: false))
        #expect(TurnTaking.belongsTogether("what is the price", "of the blue one", pause: 0.5, isAnswered: false))
        #expect(!TurnTaking.belongsTogether("what is the price", "who is the supplier", pause: 0.5, isAnswered: false))
        #expect(!TurnTaking.belongsTogether("what is the price", "of the blue one", pause: 12, isAnswered: false))
        // Once the app has begun to answer, only words that go on with the question do.
        #expect(TurnTaking.belongsTogether("what is today's sales", "in Mumbai", pause: 6, isAnswered: true))
        #expect(TurnTaking.belongsTogether("what is today's sales", "only cash", pause: 6, isAnswered: true))
        #expect(!TurnTaking.belongsTogether("what is today's sales", "very good", pause: 2, isAnswered: true))
        #expect(!TurnTaking.belongsTogether("what is today's sales", "that is good", pause: 6, isAnswered: true))
        #expect(!TurnTaking.belongsTogether("how many", "what is the price", pause: 4, isAnswered: true))
    }

    @Test(arguments: [
        ("he said the truck comes in the morning", true), ("I think they went for lunch", true), ("yeah okay", true), ("Mumbai branch", true),
        ("who is the biggest customer", false), ("open the page of Acme Traders", false), ("please delete the last payment", false), ("I want the one from yesterday", false),
        ("no the other one from Mumbai", false), ("price", false),
    ])
    func knowsTalkThatWantsNothing(words: String, isTalk: Bool) {
        #expect(TurnTaking.isOnlyTalk(words) == isTalk)
    }

    @Test func aCorrectionBelongsToTheQuestionAndLongTalkDoesNot() {
        #expect(TurnTaking.belongsTogether("what is the price", "I meant the blue one from last week", pause: 3, isAnswered: false))
        #expect(TurnTaking.belongsTogether("what is the price", "no the other one on the left", pause: 3, isAnswered: false))
        #expect(!TurnTaking.belongsTogether("what is the price", "he said the truck comes tomorrow", pause: 3, isAnswered: false))
    }

    /// Claude can need a while. What comes in that time would make no sense to it without the first part.
    @Test(arguments: ["in Mumbai", "Mumbai branch", "and who is the biggest customer"])
    func moreWordsBeforeTheAnswerAreStillTheSameQuestion(words: String) {
        #expect(TurnTaking.belongsTogether("what is today's sales", words, pause: 7, isAnswered: false))
    }
}

/// What the app does when the wearer speaks.
@Suite struct ConversationTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aVoiceStopsTheAppAndAQuestionIsAnswered() {
        var talk = Conversation()
        #expect(talk.hear(.voice, while: .speaking, at: start) == .hold)
        #expect(talk.isWaiting && talk.heard.isEmpty)
        #expect(talk.hear(.hearing("What is"), while: .speaking, at: start + 0.4) == .hold)
        #expect(talk.heard == "What is")
        #expect(talk.hear(.question("What is yesterday's sales"), while: .speaking, at: start + 2) == .answer("What is yesterday's sales"))
        #expect(!talk.isWaiting && talk.heard.isEmpty)
    }

    @Test func afterANoiseTheAppGoesOn() {
        var talk = Conversation()
        #expect(talk.hear(.voice, while: .speaking, at: start) == .hold)
        #expect(talk.hear(.hearing(""), while: .speaking, at: start + 2) == .carryOn)
        #expect(!talk.isWaiting)
    }

    @Test func stopNeedsNoAnswer() {
        var talk = Conversation()
        _ = talk.hear(.voice, while: .speaking, at: start)
        #expect(talk.hear(.question("Stop"), while: .speaking, at: start + 1) == .beQuiet)
        // With nothing to stop, it is a word like any other.
        #expect(talk.hear(.question("Stop"), while: .quiet, at: start + 9) == .answer("Stop"))
    }

    @Test func okayDoesNotStopAnAnswerOnItsWay() {
        var talk = Conversation()
        _ = talk.hear(.question("What is today's sales"), while: .quiet, at: start)
        #expect(talk.hear(.question("Okay"), while: .working, at: start + 1) == .carryOn)
        #expect(talk.hear(.question("Yes"), while: .quiet, at: start + 30) == .answer("Yes"))
    }

    @Test func aPauseInTheMiddleMakesOneQuestion() {
        var talk = Conversation()
        #expect(talk.hear(.question("Tell me about the"), while: .quiet, at: start) == .answer("Tell me about the"))
        #expect(talk.hear(.hearing("President"), while: .working, at: start + 1) == .hold)
        #expect(talk.heard == "Tell me about the President")
        #expect(talk.hear(.question("President of India"), while: .working, at: start + 3) == .answer("Tell me about the President of India"))
    }

    @Test func moreWordsGoOnWithTheQuestion() {
        var talk = Conversation()
        _ = talk.hear(.question("What is today's sales"), while: .quiet, at: start)
        #expect(talk.hear(.question("In Mumbai"), while: .speaking, at: start + 2) == .answer("What is today's sales in Mumbai"))
        #expect(talk.hear(.question("Only cash"), while: .working, at: start + 4) == .answer("What is today's sales in Mumbai only cash"))
    }

    @Test func aNewQuestionStandsAlone() {
        var talk = Conversation()
        _ = talk.hear(.question("What is today's sales"), while: .quiet, at: start)
        #expect(talk.hear(.question("Who is the supplier"), while: .speaking, at: start + 1) == .answer("Who is the supplier"))
        // Much later "in Mumbai" is no second part.
        #expect(talk.hear(.question("In Mumbai"), while: .quiet, at: start + 20) == .answer("In Mumbai"))
    }

    /// Without this every word nearby would cancel the question and ask another one.
    @Test func talkNearbyDoesNotDropTheAnswer() {
        var talk = Conversation()
        _ = talk.hear(.question("What is today's sales"), while: .quiet, at: start)
        #expect(talk.hear(.hearing("He said the truck"), while: .working, at: start + 2) == .hold)
        #expect(talk.hear(.question("He said the truck comes in the morning"), while: .working, at: start + 4) == .carryOn)
        #expect(!talk.isWaiting && talk.heard.isEmpty)
        // A few words are only part of the question while they come soon enough.
        #expect(talk.hear(.question("Mumbai branch"), while: .working, at: start + 15) == .carryOn)
        // The wearer can still change their mind.
        #expect(talk.hear(.question("Open the page of Acme"), while: .working, at: start + 16) == .answer("Open the page of Acme"))
    }

    @Test func theQuestionCanGoOnAfterTalkNearby() {
        var talk = Conversation()
        _ = talk.hear(.question("What is today's sales"), while: .quiet, at: start)
        _ = talk.hear(.question("He said the truck comes in the morning"), while: .working, at: start + 2)
        #expect(talk.hear(.question("In Mumbai"), while: .working, at: start + 5) == .answer("What is today's sales in Mumbai"))
    }

    @Test func aNewPictureStartsOver() {
        var talk = Conversation()
        _ = talk.hear(.question("What is today's sales"), while: .quiet, at: start)
        talk.startOver()
        #expect(talk.hear(.question("In Mumbai"), while: .quiet, at: start + 1) == .answer("In Mumbai"))
    }
}

@Suite struct PlayedSoundTests {
    @Test func changesTheRateForTheEngine() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1))
        let sound = Sound(samples: (0..<22050).map { Float(sin(Double($0) / 10)) * 0.5 }, rate: 22050)
        let buffer = try #require(sound.buffer(in: format))
        #expect(abs(Int(buffer.frameLength) - 24000) < 100)
        #expect(Sound(samples: buffer.mono, rate: 24000).isUsable)
        #expect(Sound(samples: [], rate: 22050).buffer(in: format) == nil)
    }

    @Test func thePhonesVoiceBecomesSound() async throws {
        let voice = PhoneVoice()
        _ = try await Task.detached { try voice.sound(of: "Ready.") }.value
        let sound = try await Task.detached { try voice.sound(of: "164 pieces in stock.") }.value
        #expect(sound.isUsable)
        #expect(sound.length > 1 && sound.length < 5)
        #expect(sound.words.count == 4 && sound.words.first == 0)
    }

    @Test func withoutTheMicrophoneNothingIsPlayedThroughIt() {
        let talk = TalkAudio()
        #expect(!talk.isRunning)
        #expect(talk.checkUp() == .good)
        #expect(talk.play(Sound(samples: [0.1, 0.2], rate: 24000)) == nil)
        #expect(!talk.close())
    }
}
