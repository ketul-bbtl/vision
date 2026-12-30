import Foundation

/// Made-up records that match the labels in SampleFeed.mp4, for trying the app without a sign-in.
nonisolated struct SampleERP: ERPService {
    static let rules = ScanRules(barcodes: true, invoices: InvoicePattern(#"INV-\d{4}-\d{3,6}"#))

    var delay: Duration = .milliseconds(120)

    func lookUp(_ code: ScanCode) async throws -> Lookup {
        try await Task.sleep(for: delay)
        return switch code {
        case .barcode(let value): Lookup(Self.products.first { $0.barcode == value }.map(ERPRecord.product))
        case .invoice(let value): Lookup(Self.invoices.first { $0.number == value.uppercased() }.map(ERPRecord.invoice))
        }
    }

    func ask(_ question: ChatQuestion, onChecking: @escaping @Sendable () -> Void) async throws -> String {
        "The sample data cannot answer that. Sign in to ask Claude."
    }

    func endConversation() async {}

    private static func day(_ offset: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now
    }

    static let products = [
        Product(barcode: "8901234500019", sku: "BV-025-BR", name: "Ball valve 25 mm", detail: "Brass, full bore, BSP",
                stock: 164, unit: "pcs", rack: "B-14", onOrder: 40, price: 780, lastCost: 620,
                lastBought: day(-23), supplier: "Meridian Industrial Supplies", currency: "INR"),
        Product(barcode: "8901234500026", sku: "PG-010-63", name: "Pressure gauge", detail: "0–10 bar, 63 mm dial",
                stock: 6, unit: "pcs", rack: "C-02", onOrder: 15, price: 940, lastCost: 750,
                lastBought: day(-41), supplier: "Meridian Industrial Supplies", currency: "INR"),
    ]

    static let invoices = [
        Invoice(number: "INV-2025-1042", supplier: "Meridian Industrial Supplies", issued: day(-24), due: day(6),
                purchaseOrder: "PO-3318", tax: 7380, total: 48380, paid: 0, currency: "INR",
                lines: [
                    .init(id: "1", name: "Ball valve, brass, 25 mm", quantity: 40, amount: 24800),
                    .init(id: "2", name: "Pressure gauge, 0–10 bar", quantity: 15, amount: 11250),
                    .init(id: "3", name: "PTFE thread tape, 19 mm", quantity: 110, amount: 4950),
                ]),
    ]
}
