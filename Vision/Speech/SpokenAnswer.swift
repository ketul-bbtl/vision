import Foundation

/// Turns a record into what the wearer hears: the fact they most likely need, first. It only
/// says what the ERP has.
nonisolated enum SpokenAnswer {
    static func text(for record: ERPRecord, matches: Int = 1, today: Date = .now) -> String {
        var parts = switch record {
        case .product(let product): about(product)
        case .invoice(let invoice): about(invoice, today: today)
        }
        if matches > 1 { parts.append("\(count(matches)) records share this code. This is the newest.") }
        return parts.joined(separator: " ")
    }

    private static func about(_ product: Product) -> [String] {
        var parts = ["\(product.name ?? "This product")."]
        // Pieces go without saying. Kilograms and metres do not.
        let unit = product.unit == "pcs" ? nil : product.unit
        let rack = product.rack.map { ", rack \($0)" } ?? ""
        switch product.stock {
        case 0?: parts.append("Out of stock.")
        case let stock?: parts.append("\(Figures.quantity(stock, unit)) in stock\(rack).")
        case nil: if let rack = product.rack { parts.append("Rack \(rack).") }
        }
        if let stock = product.stock, stock < 10, let onOrder = product.onOrder, onOrder > 0 {
            parts.append("\(Figures.quantity(onOrder, unit)) more on order.")
        }
        if let price = product.price { parts.append("Price \(Figures.spokenMoney(price, product.currency)).") }
        return parts
    }

    private static func about(_ invoice: Invoice, today: Date) -> [String] {
        let name = "\(invoice.supplier ?? invoice.number.map { "Invoice \($0)" } ?? "This invoice")."
        let money = { (amount: Decimal?) in Figures.spokenMoney(amount ?? 0, invoice.currency) }
        switch invoice.standing(on: today) {
        case .paid:
            return [name, "\(money(invoice.total)). Paid."]
        case .due(let days):
            return [name, "\(money(invoice.balance)) to pay, due \(days == 0 ? "today" : days == 1 ? "tomorrow" : "in \(days) days")."]
        case .overdue(let days):
            return [name, "\(money(invoice.balance)) to pay, overdue by \(days) \(days == 1 ? "day" : "days")."]
        case .unpaid:
            return [name, "\(money(invoice.balance)) to pay."]
        case nil:
            var parts = [name]
            if let total = invoice.total { parts.append("Total \(money(total)).") }
            if let due = invoice.due { parts.append("The due date is \(day(due)).") }
            return parts
        }
    }

    static func notFound(_ code: ScanCode) -> String {
        switch code {
        case .barcode: "This product is not in the ERP."
        case .invoice(let number): "Invoice \(number) is not in the ERP."
        }
    }

    /// Tessera stops counting at 20.
    static func count(_ matches: Int) -> String { matches >= 20 ? "20 or more" : "\(matches)" }

    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "en_IN")))
    }
}
