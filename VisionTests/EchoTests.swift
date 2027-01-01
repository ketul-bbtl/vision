import Foundation
import Testing
@testable import VisionApp

/// The app's own voice comes back through the microphone. It must not answer itself, and it must
/// not take a word from the wearer.
@Suite struct EchoTests {
    private let stock = "Ball valve 25 mm. 164 pieces in stock, rack B-14. The price is 1,250 rupees."
    private let sales = "Today's sales are 45,230 rupees from 12 invoices. The biggest one is 18,400 rupees to Meridian Industrial Supplies. Cash sales were 9,100 rupees."
    private let question = "what is yesterday's sales"

    @Test(arguments: [
        "ball valve 25 mm 164 pieces in stock",
        "164 pieces in stock rack B14",
        "the price is 1250 rupees",
        "stock",
        // Badly heard, as it usually is.
        "ball valve 25 millimeter 164 pieces in stock rack b14 the prices 1250 rupees",
        "all valve twenty five mm hundred and 64 pieces in stock wreck b 14",
        // The recogniser is not done with the last word.
        "ball valve 25 mm 164 pie",
    ])
    func theAppsOwnVoiceIsNotTheWearer(heard: String) {
        #expect(Echo.removed(from: heard, said: stock) == "")
    }

    /// With the filter before this one, most of these were taken for the app's own voice.
    @Test(arguments: [
        "what is yesterday's sales", "what about last month sales", "who is the biggest customer", "how many invoices are pending",
        "tell me the cash sales", "show me the card sales", "how's the stock", "is it more than yesterday", "stop", "no I want last week",
    ])
    func aQuestionOverTheAppIsKeptWhole(question: String) {
        for echo in ["", "today's sales are 45230", "today's sales are 45000 rupees from 12 in voices", "today's sales are 45230 rupees from 12 invoices the biggest one is 18400 rupees"] {
            #expect(Echo.removed(from: "\(echo) \(question)".trimmed, said: sales) == question, "after \"\(echo)\"")
        }
    }

    @Test(arguments: ["what is the price", "Hello how are you", "how many pieces do we have", "stop"])
    func wordsTheAppHasJustUsedAreStillTheWearers(question: String) {
        #expect(Echo.removed(from: question, said: stock) == question)
    }

    /// Only one figure can be this close.
    @Test(arguments: [("Was 40,300", ""), ("was 40,300 rupees what is the stock", "what is the stock")])
    func aFigureThatIsNearlyRightIsTheApps(heard: String, left: String) {
        #expect(Echo.removed(from: heard, said: "Yesterday's sales were 40,380 rupees from 15 orders.") == left)
    }

    @Test func whenTheAppIsQuietAWordOrTwoAreTheWearers() {
        let said = "Today's sales are 45,230 rupees."
        #expect(Echo.removed(from: "today's purchase", said: said, isLikely: false) == "today's purchase")
        #expect(Echo.removed(from: "today's sales are 45230 rupees what is the stock", said: said, isLikely: false) == "what is the stock")
        // Only the end of what it said can still come then.
        #expect(Echo.removed(from: "45230 rupees", said: said, isLikely: false) == "")
    }

    /// A word or two of the app are often left in front of the wearer's.
    @Test(arguments: ["rupees", "from 12", "45,230 rupees", "is"])
    func aLeftoverOfTheAppIsTakenOut(leftover: String) {
        #expect(Echo.removed(from: "\(leftover) \(question)", said: sales) == question)
    }

    /// What is given to the recogniser can begin in the middle of a figure.
    @Test(arguments: [
        ("Thousand what is the total sale", "what is the total sale"),
        ("130 what is the price", "what is the price"),
        ("45 in Mumbai", "in Mumbai"),
        ("30 rupees what is the stock", "what is the stock"),
        ("5 what is the stock", "what is the stock"),
        // One small figure can be the wearer's, and so can one that the app did not say.
        ("5 ball valves", "5 ball valves"),
        ("80 ball valves", "80 ball valves"),
    ])
    func aPieceOfAFigureIsALeftoverToo(heard: String, left: String) {
        #expect(Echo.removed(from: heard, said: "are 45,230 rupees from 18 orders.") == left)
    }

    @Test func theLettersOfACodeAreOftenMisheard() {
        #expect(Echo.removed(from: "in stock rack is 02 what is today's sales", said: "37.5 kg in stock, rack A-02.") == "what is today's sales")
    }

    @Test func knowsTheAppsOwnFigures() {
        let said = "Copper elbow 15 mm. 37.5 kg in stock, rack A-02."
        #expect(Echo.sharesAFigure("What is 15 mill", with: said))
        #expect(Echo.sharesAFigure("what is fifteen", with: said))
        #expect(Echo.sharesAFigure("What is mill millimetre", with: said))
        #expect(!Echo.sharesAFigure("what is the stock of 25 pieces", with: said))
        #expect(!Echo.sharesAFigure("what is the stock", with: said))
    }

    @Test func nothingSaidMeansNoEcho() {
        #expect(Echo.removed(from: "what is the price", said: "") == "what is the price")
    }
}

/// Only what the app has said at about that time can be an echo.
@Suite struct ScriptTests {
    private let start = ContinuousClock.now

    private func words(_ script: Script, from: Double, to: Double) -> String {
        script.said(from: start + .seconds(from), to: start + .seconds(to))
    }

    @Test func forgetsWhatIsOver() {
        var script = Script()
        script.add("One two three four.", length: 4, at: start)
        script.add("Five six.", length: 2, at: start + .seconds(4))
        #expect(words(script, from: 0, to: 1).hasPrefix("One two"))
        #expect(!words(script, from: 0, to: 1).contains("Five"))
        #expect(words(script, from: 5.5, to: 6) == "six.")
        #expect(words(script, from: 9, to: 12) == "")
    }

    @Test func nothingIsSaidWhileItWaits() {
        var script = Script()
        script.add("One two three four five six seven eight.", length: 8, at: start)
        script.hold(at: start + .seconds(1))
        #expect(!words(script, from: 0, to: 60).contains("five"))
        // Five seconds later it goes on, so the rest comes five seconds later too.
        script.carryOn(at: start + .seconds(6))
        #expect(words(script, from: 9.3, to: 20).hasPrefix("five"))
        #expect(words(script, from: 12.2, to: 20) == "eight.")
    }

    @Test func remembersAFigureThatIsOnlyHalfSaid() {
        var script = Script()
        script.add("Sales are 45,230 rupees.", length: 4, at: start)
        #expect(words(script, from: 2.5, to: 3) == "45,230 rupees.")
    }
}
