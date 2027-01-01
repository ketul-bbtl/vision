import Foundation
import Testing
@testable import VisionApp

/// From what a recogniser writes to what was meant.
@Suite struct HeardTextTests {
    @Test(arguments: [
        ("house the sales today", "How's the sales today"),
        ("house today's sales", "How's today's sales"),
        ("House the business", "How's the business"),
        ("house business today", "How's business today"),
        ("hello house everything", "Hello how's everything"),
        ("tell me house the stock", "Tell me how's the stock"),
        ("hows the stock", "How's the stock"),
        ("whose the supplier", "Who's the supplier"),
        ("wears the ball valve", "Where's the ball valve"),
        ("watts the price", "What's the price"),
        ("Who is the supply", "Who is the supplier"),
        ("whose the supply for this?", "Who's the supplier for this?"),
        ("What is the day sales", "What is today's sales"),
        ("7000 today's sales", "How's today's sales"),
        ("7,000 days sales", "How's today's sales"),
        ("okay seven thousand the stock", "Okay how's the stock"),
        ("Thousand our business", "How's our business"),
    ])
    func writesTheWordThatWasMeant(heard: String, meant: String) {
        #expect(HeardText.tidy(heard) == meant)
    }

    @Test(arguments: [
        "House wire 2.5 mm price", "House number 12", "What is the price of house wire", "Send it to the warehouse", "Put it in the house today",
        "Who is the supply manager", "What is the supply of copper", "What was the day sales went up",
        "Whose invoice is this", "Whose business is it", "How many watts the bulb has", "We build a house the customer wants", "House",
    ])
    func aRealHouseStaysAHouse(sentence: String) {
        #expect(HeardText.tidy(sentence) == sentence)
    }

    @Test(arguments: [
        "7000 rupees for the valve", "7000 today", "7000 this month", "7000 a month", "1000 days", "Item 7000 the stock", "No 7000 the stock", "501 the stock",
        "7000. The stock", "Is it 7000 the same as yesterday", "What is 7000",
    ])
    func aFigureStaysAFigure(sentence: String) {
        #expect(HeardText.tidy(sentence) == sentence)
    }

    @Test(arguments: [
        ("um what is uh the price", "What is the price"),
        ("what is what is the price", "What is the price"),
        ("what is the price of the the ball valve", "What is the price of the ball valve"),
        ("Tell me about the. President of India.", "Tell me about the President of India."),
        // These are said twice on purpose.
        ("double five five zero", "Double five five zero"),
        ("5 5 0 1", "5 5 0 1"),
        ("no no the other one", "No no the other one"),
    ])
    func takesOutSlipsAndNothingElse(heard: String, tidied: String) {
        #expect(HeardText.tidy(heard) == tidied)
    }

    @Test(arguments: [
        ("What is today's", "sales", "What is today's sales"),
        ("Tell me about the", "President of India", "Tell me about the President of India"),
        ("What is the price.", "Of the blue one?", "What is the price of the blue one?"),
        ("What is the price of", "of the ball valve", "What is the price of the ball valve"),
        // "The" before a stop is often heard as "that".
        ("Tell me about that", "President of India", "Tell me about the President of India"),
        ("Tell me about that", "in detail", "Tell me about that in detail"),
        // Begun again from the start.
        ("What is the", "what is the price", "What is the price"),
        ("house", "the sales today", "How's the sales today"),
        ("", "hello", "Hello"),
        ("hello", "", "Hello"),
    ])
    func joinsTwoParts(first: String, second: String, whole: String) {
        #expect(HeardText.joined(first, second) == whole)
    }
}

/// The older recogniser can forget what came before a pause.
@Suite struct TranscriptTests {
    @Test func keepsTheWordsFromBeforeAPause() {
        var transcript = Transcript()
        _ = transcript.add("Tell me", endsPart: false)
        #expect(transcript.add("Tell me about the", endsPart: true) == "Tell me about the")
        #expect(transcript.add("President", endsPart: false) == "Tell me about the President")
        #expect(transcript.add("President of India", endsPart: true) == "Tell me about the President of India")
        #expect(transcript.add("please", endsPart: false) == "Tell me about the President of India please")
    }

    @Test func aRecogniserThatRemembersIsNotRepeated() {
        var transcript = Transcript()
        _ = transcript.add("Tell me about the", endsPart: true)
        #expect(transcript.add("Tell me about the President", endsPart: false) == "Tell me about the President")
        #expect(transcript.add("Tell me about the President of India", endsPart: true) == "Tell me about the President of India")
    }

    /// It does not always say that there was a pause.
    @Test func noticesThatItHasBegunAgain() {
        var transcript = Transcript()
        _ = transcript.add("Tell me about the new", endsPart: false)
        #expect(transcript.add("President", endsPart: false) == "Tell me about the new President")
    }

    @Test func aBetterGuessIsNotANewPart() {
        var transcript = Transcript()
        _ = transcript.add("House", endsPart: false)
        _ = transcript.add("How is the", endsPart: false)
        #expect(transcript.add("How's the stock", endsPart: false) == "How's the stock")
    }
}
