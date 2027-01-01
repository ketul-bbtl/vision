import Foundation
import Testing
@testable import VisionApp

@Suite struct QuestionTests {
    let valve = ERPRecord.product(SampleERP.products[0])
    let invoice = ERPRecord.invoice(SampleERP.invoices[0])

    @Test(arguments: [
        ("What is the price", "The price is 780 rupees."),
        ("how much does it cost", "The price is 780 rupees."),
        ("how many do we have", "164 pieces in stock."),
        ("How many are left?", "164 pieces in stock."),
        ("where is it kept", "It is in rack B-14."),
        ("how many are on order", "40 pieces on order."),
        ("who is the supplier", "The supplier is Meridian Industrial Supplies."),
        ("price and stock please", "164 pieces in stock. The price is 780 rupees."),
        ("what is this", "Ball valve 25 mm. Brass, full bore, BSP."),
    ])
    func answersAboutAProduct(question: String, answer: String) {
        #expect(Question.reply(to: question, about: valve) == .answer(answer))
    }

    @Test func buyingPriceIsNotSellingPrice() {
        guard case .answer(let answer) = Question.reply(to: "what was the last purchase price", about: valve) else {
            Issue.record("Not understood")
            return
        }
        #expect(answer.contains("620 rupees"))
        #expect(!answer.contains("780"))
    }

    @Test(arguments: [
        ("what is the total", "The total is 48,380 rupees."),
        ("what is the price", "The total is 48,380 rupees."),
        ("how much GST", "GST is 7,380 rupees."),
        ("how many ball valves", "40 of Ball valve, brass, 25 mm, 24,800 rupees."),
        ("what is the amount for pressure gauges", "15 of Pressure gauge, 0–10 bar, 11,250 rupees."),
        ("who is the supplier", "It is from Meridian Industrial Supplies."),
        ("what is the purchase order number", "The purchase order is PO-3318."),
    ])
    func answersAboutAnInvoice(question: String, answer: String) {
        #expect(Question.reply(to: question, about: invoice) == .answer(answer))
    }

    @Test(arguments: ["when is it due", "how much to pay", "is it paid", "what is the balance"])
    func answersWhatIsLeftToPay(question: String) {
        guard case .answer(let answer) = Question.reply(to: question, about: invoice) else {
            Issue.record("Not understood: \(question)")
            return
        }
        #expect(answer.hasPrefix("48,380 rupees to pay, due in 6 days"))
    }

    /// Otherwise a missing price would be spoken as 0.
    @Test(arguments: ["what is the price", "how many do we have", "which rack is it in", "who is the supplier", "what was the last purchase price", "price and stock please"])
    func aMissingValueIsNeverAnswered(question: String) {
        #expect(Question.reply(to: question, about: .product(Product(sku: "TP-01", name: "Tape"))) == .notInRecord)
    }

    @Test func aMissingPaymentIsNotCalledUnpaid() {
        let invoice = ERPRecord.invoice(Invoice(number: "B-1", due: Date(timeIntervalSince1970: 1_765_500_000), total: 100, currency: "INR"))
        #expect(Question.reply(to: "how much do we have to pay", about: invoice) == .notInRecord)
        #expect(Question.reply(to: "what is the total", about: invoice) == .answer("The total is 100 rupees."))
        guard case .answer(let answer) = Question.reply(to: "when is it due", about: invoice) else {
            Issue.record("Not understood")
            return
        }
        #expect(answer.hasPrefix("The due date is"))
    }

    @Test func answersWithDecimals() {
        let elbow = ERPRecord.product(Product(name: "Copper elbow", stock: 37.5, unit: "kg", lastCost: 71, currency: "INR"))
        #expect(Question.reply(to: "how many do we have", about: elbow) == .answer("37.5 kg in stock."))
        #expect(Question.reply(to: "what was the last purchase price", about: elbow) == .answer("The last cost was 71 rupees."))
        #expect(Question.reply(to: "when did we last buy this", about: elbow) == .notInRecord)
    }

    @Test func understandsAFollowUp() {
        #expect(Question.reply(to: "And who supplied it?", about: valve) == .answer("The supplier is Meridian Industrial Supplies."))
        #expect(Question.reply(to: "and what does it weigh", about: nil) == .unknown)
    }

    @Test func missingNamesAreNoHints() {
        #expect(!Question.vocabulary(for: .product(Product())).contains(""))
        #expect(Question.vocabulary(for: .product(Product(name: "Tape"))).contains("Tape"))
    }

    @Test(arguments: [("Which box did I just move?", true), ("what changed", true), ("what just happened", true), ("what is the price", false), ("he moved to Pune", false), ("when did we last buy this", false)])
    func knowsWhenToSendAShortVideo(heard: String, isMovement: Bool) {
        #expect(Question.isAboutMovement(heard) == isMovement)
    }

    @Test(arguments: [("is it damaged", true), ("what colour is it", true), ("read this for me", true), ("when did we last buy this", false), ("who else supplies it", false)])
    func knowsWhenAPictureHelps(heard: String, helps: Bool) {
        #expect(Question.isAboutLooks(heard) == helps)
    }

    @Test func leavesOtherTalkAlone() {
        #expect(Question.reply(to: "bring that box over here", about: valve) == .notAQuestion)
        #expect(Question.reply(to: "okay", about: nil) == .notAQuestion)
    }

    @Test(arguments: [
        ("what is this", true),
        ("what is this on table", true),
        ("my earphone is on my table tell me the details", true),
        ("what is the price of the earphone in my hand", true),
        ("what can you see", true),
        ("what is the price", false),
        ("what is this price", false),
        ("how many do we have", false),
        ("put it on the table", false),
    ])
    func knowsWhenToLookAtThePicture(heard: String, looks: Bool) {
        #expect(Question.isAboutTheView(heard) == looks)
    }

    @Test func neverInventsAnAnswer() {
        #expect(Question.reply(to: "what is the weight", about: valve) == .unknown)
        #expect(Question.reply(to: "what is the price", about: nil) == .needsScan)
    }

    @Test(arguments: ["Hello, when did we last speak to them", "Hey, who made this", "Please tell me who made this", "Hi, is there a cheaper one"])
    func aPoliteStartIsStillAQuestion(heard: String) {
        #expect(Question.reply(to: heard, about: valve) == .unknown)
    }

    @Test func onlyAskingTakesAPictureAlong() {
        #expect(Question.isAsking("I want to know what this thing is"))
        #expect(Question.isAsking("Who is the president of India"))
        for talk in ["Hello", "Hello, how are you", "Good morning", "Thank you", "Bring that box over here"] {
            #expect(!Question.isAsking(talk), "\(talk)")
        }
    }

    @Test(arguments: ["Tell me about the president of India", "how many states are there in India", "where is Delhi", "what is your name", "what is the price of gold"])
    func otherQuestionsAreNotAboutTheRecord(heard: String) {
        #expect(Question.isAboutMore(heard, than: valve) || Question.reply(to: heard, about: valve) == .unknown, "\(heard)")
    }

    @Test(arguments: ["What is the price", "how many do we have", "How many are left?", "where is it kept", "who is the supplier", "price and stock please", "what is this", "what was the last purchase price", "when did we last buy this", "what is the price of the ball valve", "tell me about this item"])
    func usualQuestionsStayOnThePhone(heard: String) {
        #expect(!Question.isAboutMore(heard, than: valve), "\(heard)")
    }

    @Test func machineNoiseIsNotAQuestion() {
        #expect(Question.isNoise("glad ruin glad ruin glad ruin"))
        #expect(Question.isNoise("Glad ruin, glad, ruin, glad, ruin"))
        #expect(Question.isNoise(Array(repeating: "we were talking about the match", count: 14).joined(separator: " ")))
        // A long question is still a question.
        #expect(!Question.isNoise(Array(repeating: "we were talking about the match", count: 7).joined(separator: " ")))
        #expect(!Question.isNoise("how many how many ball valves do we have"))
        #expect(!Question.isNoise("what is the total and when is it due"))
    }

    @Test func repeatsOnRequest() {
        #expect(Question.reply(to: "say that again", about: valve) == .sayAgain)
    }
}
