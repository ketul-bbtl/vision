import Foundation

nonisolated extension ScanCode {
    /// How Tessera wants to be told about a code.
    var sent: [String: String] {
        switch self {
        case .barcode(let value): ["type": "barcode", "value": value]
        case .invoice(let value): ["type": "invoice", "value": value]
        }
    }
}

/// Reads Tessera's records. Any value can be missing, and amounts and dates come as text, so
/// each one is checked here once and the rest of the app only sees real numbers and days.
nonisolated extension Lookup: Decodable {
    private struct Reply: Decodable {
        struct Line: Decodable {
            let id: String
            let name, quantity, amount: String?
        }

        let type: String
        let id: String
        let barcode, sku, name, detail, stock, unit, rack, onOrder, price, lastCost, lastBought: String?
        let number, issuedOn, dueOn, purchaseOrder, tax, total, paid: String?
        let supplier, currency: String?
        let lines: [Line]?
        let moreLines: Bool?
    }

    private enum Keys: CodingKey { case record, matches }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        matches = try values.decodeIfPresent(Int.self, forKey: .matches) ?? 1
        guard let reply = try values.decodeIfPresent(Reply.self, forKey: .record) else {
            record = nil
            return
        }
        switch reply.type {
        case "product":
            record = .product(Product(
                barcode: reply.barcode.given, sku: reply.sku.given, name: reply.name.given, detail: reply.detail.given,
                stock: .sent(reply.stock), unit: reply.unit.given, rack: reply.rack.given, onOrder: .sent(reply.onOrder),
                price: .sent(reply.price), lastCost: .sent(reply.lastCost), lastBought: .sent(reply.lastBought),
                supplier: reply.supplier.given, currency: reply.currency.given
            ))
        case "invoice":
            record = .invoice(Invoice(
                number: reply.number.given, supplier: reply.supplier.given, issued: .sent(reply.issuedOn), due: .sent(reply.dueOn),
                purchaseOrder: reply.purchaseOrder.given, tax: .sent(reply.tax), total: .sent(reply.total), paid: .sent(reply.paid),
                currency: reply.currency.given,
                lines: (reply.lines ?? []).map { .init(id: $0.id, name: $0.name.given, quantity: .sent($0.quantity), amount: .sent($0.amount)) },
                hasMoreLines: reply.moreLines ?? false
            ))
        default:
            throw DecodingError.dataCorruptedError(forKey: .record, in: values, debugDescription: "Unknown record type")
        }
    }
}

nonisolated private extension String? {
    /// An empty text in the ERP is the same as none.
    var given: String? {
        guard let text = self?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}

nonisolated extension Decimal {
    /// `Decimal(string:)` reads "12abc" as 12, so the text is checked first.
    static func sent(_ text: String?) -> Decimal? {
        guard let text = text?.trimmingCharacters(in: .whitespaces), text.wholeMatch(of: /-?\d+(\.\d+)?/) != nil else { return nil }
        return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
    }
}

nonisolated extension Date {
    /// A calendar day, the same day wherever the phone is.
    static func sent(_ text: String?) -> Date? {
        guard let parts = text?.wholeMatch(of: /(\d{4})-(\d{2})-(\d{2})/)?.output,
              let year = Int(parts.1), let month = Int(parts.2), let day = Int(parts.3) else { return nil }
        let days = Calendar(identifier: .gregorian)
        let date = DateComponents(calendar: days, year: year, month: month, day: day)
        // Refuses days that do not exist, such as 2026-02-31 or 0000-00-00.
        return date.isValidDate ? date.date : nil
    }
}
