import Foundation
import Testing
@testable import VisionApp

/// What is on screen while the wearer talks with the voice service.
@Suite struct LiveTalkTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func showsTheWordsThenTheQuestionThenTheAnswer() {
        var talk = LiveTalk(at: start)
        talk.take(.hearing("What is", part: "a", isFinal: false), at: start)
        talk.take(.hearing("What is the stock", part: "a", isFinal: true), at: start)
        talk.take(.hearing("of the blue one", part: "b", isFinal: false), at: start)
        #expect(talk.heard == "What is the stock of the blue one")
        #expect(talk.exchange == nil)

        // The voice service can have joined it to an earlier part.
        talk.asks("And what is the stock of the blue one", at: start)
        #expect(talk.heard.isEmpty)
        #expect(talk.exchange == Exchange(question: "And what is the stock of the blue one"))
        // These words come late, and are not the next question.
        talk.take(.hearing("of the blue one", part: "b", isFinal: true), at: start)
        #expect(talk.heard.isEmpty)

        talk.take(.turn(.working))
        talk.take(.saying("Let me check.", part: "1"))
        #expect(talk.exchange?.answer == nil && !talk.isIdle)
        talk.take(.saying("There are", part: "2"))
        talk.take(.saying("There are 164.", part: "2"))
        talk.take(.saying("They are in rack B-14.", part: "3"))
        #expect(talk.exchange?.answer == "There are 164. They are in rack B-14.")
        talk.take(.turn(.listening))
        #expect(talk.isIdle)
    }

    @Test func whatTheAppHasSpokenIsNoAnswer() {
        var talk = LiveTalk(at: start)
        talk.take(.saying("Ball valve 25 mm. 164 in stock.", part: "1"))
        #expect(talk.exchange == nil && talk.answer == nil)
        talk.asks("What is this", at: start)
        talk.take(.saying("A valve.", part: "2"))
        talk.forget()
        talk.take(.saying("A valve. It is made of brass.", part: "2"))
        #expect(talk.exchange == nil)
    }

    @Test func aNewQuestionBeginsWithoutTheLastAnswer() {
        var talk = LiveTalk(at: start)
        talk.asks("What is the price", at: start)
        talk.take(.saying("780 rupees.", part: "1"))
        talk.asks("Who is the supplier", at: start)
        #expect(talk.exchange == Exchange(question: "Who is the supplier"))
    }

    /// Only then does the microphone stay off after the voice service has closed the call.
    @Test func knowsWhenNobodyHasSpokenForLong() {
        var talk = LiveTalk(at: start)
        talk.take(.hearing("Hello", part: "a", isFinal: true), at: start + 100)
        #expect(!talk.wasSilent(at: start + 300))
        // Its goodbye is not the wearer.
        talk.take(.saying("I will stop listening now.", part: "1"), at: start + 390)
        #expect(talk.wasSilent(at: start + 400))
    }

    @Test func isBusyWhileSomeoneSpeaksOrWaits() {
        var talk = LiveTalk(at: start)
        #expect(talk.isIdle)
        talk.take(.hearing("What", part: "a", isFinal: false))
        #expect(!talk.isIdle)
        talk.forgetHeard()
        #expect(talk.isIdle)
        talk.take(.turn(.speaking))
        #expect(!talk.isIdle)
        talk.take(.ended(.lost))
        #expect(talk.isIdle)
    }
}
