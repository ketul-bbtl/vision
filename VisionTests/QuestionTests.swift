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

    @Test func machineNoiseIsNotAQuestion() {
        #expect(Question.isNoise("glad ruin glad ruin glad ruin"))
        #expect(Question.isNoise(Array(repeating: "we were talking about the match", count: 5).joined(separator: " ")))
        #expect(!Question.isNoise("how many how many ball valves do we have"))
        #expect(!Question.isNoise("what is the total and when is it due"))
    }

    @Test func repeatsOnRequest() {
        #expect(Question.reply(to: "say that again", about: valve) == .sayAgain)
    }
}
