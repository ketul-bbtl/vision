import Foundation

/// Turns a record into what the wearer hears: the fact they most likely need, first.
nonisolated enum SpokenAnswer {
    static func text(for record: ERPRecord, today: Date = .now) -> String {
        switch record {
        case .product(let product):
            var parts = ["\(product.name).", product.stock == 0 ? "Out of stock." : "\(product.stock) in stock, rack \(product.rack)."]
            if product.stock < 10, product.onOrder > 0 { parts.append("\(product.onOrder) more on order.") }
            parts.append("Price \(rupees(product.price)).")
            return parts.joined(separator: " ")
        case .invoice(let invoice):
            switch invoice.standing(on: today) {
            case .paid:
                return "\(invoice.supplier). \(rupees(invoice.total)). Paid."
            case .due(let days):
                return "\(invoice.supplier). \(rupees(invoice.balance)) to pay, due \(days == 0 ? "today" : days == 1 ? "tomorrow" : "in \(days) days")."
            case .overdue(let days):
                return "\(invoice.supplier). \(rupees(invoice.balance)) to pay, overdue by \(days) \(days == 1 ? "day" : "days")."
            }
        }
    }

    static func notFound(_ code: ScanCode) -> String {
        switch code {
        case .barcode: "This product is not in the ERP."
        case .invoice(let number): "Invoice \(number) is not in the ERP."
        }
    }

    static func rupees(_ amount: Decimal) -> String {
        "\(amount.formatted(.number.locale(Locale(identifier: "en_IN")))) rupees"
    }
}
