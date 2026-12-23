import Foundation
import Testing
@testable import VisionApp

private func invoice(dueIn days: Int, paid: Decimal = 0) -> (Invoice, Date) {
    let today = Date(timeIntervalSince1970: 1_765_500_000)
    let due = Calendar.current.date(byAdding: .day, value: days, to: today)!
    return (Invoice(number: "INV-2025-1", supplier: "Meridian", issued: today, due: due, purchaseOrder: "PO-1", tax: 7380, total: 48380, paid: paid, lines: []), today)
}

@Suite struct AnswerTests {
    @Test(arguments: [(6, "due in 6 days"), (1, "due tomorrow"), (0, "due today"), (-1, "overdue by 1 day"), (-3, "overdue by 3 days")])
    func speaksWhenAnInvoiceIsDue(days: Int, phrase: String) {
        let (invoice, today) = invoice(dueIn: days)
        #expect(SpokenAnswer.text(for: .invoice(invoice), today: today) == "Meridian. 48,380 rupees to pay, \(phrase).")
    }

    @Test func speaksOnlyTheBalance() {
        let (invoice, today) = invoice(dueIn: 2, paid: 40000)
        #expect(SpokenAnswer.text(for: .invoice(invoice), today: today).contains("8,380 rupees to pay"))
    }

    @Test func paidInvoiceIsNeverOverdue() {
        let (invoice, today) = invoice(dueIn: -10, paid: 48380)
        #expect(invoice.standing(on: today) == .paid)
        #expect(SpokenAnswer.text(for: .invoice(invoice), today: today) == "Meridian. 48,380 rupees. Paid.")
    }

    @Test func productAnswerLeadsWithStock() {
        #expect(SpokenAnswer.text(for: .product(SampleERP.products[0])) == "Ball valve 25 mm. 164 in stock, rack B-14. Price 780 rupees.")
    }

    @Test func lowStockMentionsWhatIsComing() {
        #expect(SpokenAnswer.text(for: .product(SampleERP.products[1])).contains("15 more on order."))
    }

    @Test func sampleInvoiceAddsUp() {
        for invoice in SampleERP.invoices {
            #expect(invoice.lines.reduce(invoice.tax) { $0 + $1.amount } == invoice.total)
        }
    }

    @Test func unknownCodesAreNotGuessed() async throws {
        let erp = SampleERP(delay: .zero)
        #expect(try await erp.record(for: .barcode("8901234599990")) == nil)
        #expect(try await erp.record(for: .invoice("INV-2025-9999")) == nil)
    }
}

@Suite struct VideoSpaceTests {
    let strip = CGSize(width: 402, height: 336)

    @Test func middleStaysInTheMiddle() {
        let box = VideoSpace(view: strip).place(CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2))
        #expect(abs(box.midX - 201) < 0.01)
        #expect(abs(box.midY - 168) < 0.01)
    }

    @Test func bringsTheCodeIntoTheClearPart() {
        let code = CGRect(x: 0.05, y: 0.37, width: 0.5, height: 0.04)
        let box = VideoSpace(view: strip, keeping: code, in: 118...304).place(code)
        #expect(abs(box.midY - 211) < 0.01)
    }

    @Test(arguments: [0.0, 0.5, 0.96])
    func neverShowsPastTheEdgeOfThePicture(y: Double) {
        let code = CGRect(x: 0.4, y: y, width: 0.2, height: 0.04)
        let space = VideoSpace(view: strip, keeping: code, in: 118...304)
        #expect(space.origin.y <= 0)
        #expect(space.origin.y + space.picture.height >= strip.height - 0.01)
    }
}
