import Foundation

/// Answers spoken questions about a record straight from its own fields, on the phone.
///
/// This is the fast lane: no network and no guessing, because every figure is read from the
/// record. Whatever it does not understand goes on to `ERPService.ask`, where Laravel and Claude
/// will answer.
nonisolated enum Question {
    enum Reply: Equatable {
        case answer(String)
        /// A clear question about a record, but nothing has been scanned.
        case needsScan
        case sayAgain
        /// A question, but not one this can answer.
        case unknown
        /// Other talk near the microphone. Best left alone.
        case notAQuestion
    }

    static func reply(to heard: String, about record: ERPRecord?, today: Date = .now) -> Reply {
        let words = Words(heard)
        if words.has("say again", "say that again", "repeat", "once more") { return .sayAgain }

        let answer: String? = switch record {
        case .product(let product): about(product, words)
        case .invoice(let invoice): about(invoice, words, today: today)
        case nil: nil
        }
        if let answer { return .answer(answer) }
        if record == nil, words.namesATopic { return .needsScan }
        return words.soundLikeAQuestion ? .unknown : .notAQuestion
    }

    /// Asks about whatever is in front of the wearer, which may not be the thing last scanned.
    /// Only someone who can see the picture can answer that.
    static func isAboutTheView(_ heard: String) -> Bool {
        let words = Words(heard)
        // "Put it on the table" is only talk.
        guard words.has("what", "what's", "which", "who", "how", "tell me", "describe", "explain", "identify", "can you", "do you", "is there") else { return false }
        if words.has("on table", "on the table", "on this table", "on my table", "on desk", "on the desk", "on my desk", "in front of me", "in my hand", "looking at", "can you see", "do you see", "in the picture") { return true }
        // "What is this price" is still about the record.
        return !words.namesATopic && words.has("what is this", "what's this", "what is that", "what's that", "what are these", "what are those", "identify")
    }

    /// Words the recogniser should expect, so part names and codes come out right.
    static func vocabulary(for record: ERPRecord?) -> [String] {
        let general = ["GST", "SKU", "rack", "in stock", "on order", "purchase order", "supplier", "due date", "invoice"]
        return switch record {
        case .product(let product): general + [product.name, product.sku, product.supplier, product.rack]
        case .invoice(let invoice): general + [invoice.supplier, invoice.number, invoice.purchaseOrder] + invoice.lines.map(\.name)
        case nil: general
        }
    }

    /// A fan or a machine can be heard as a few words over and over, and talk nearby as one
    /// endless sentence. Neither is a question.
    static func isNoise(_ heard: String) -> Bool {
        let words = heard.lowercased().split(separator: " ")
        return words.count > 28 || (words.count >= 6 && Set(words.suffix(6)).count <= 2)
    }

    // MARK: - Product

    private static func about(_ product: Product, _ words: Words) -> String? {
        var parts: [String] = []
        let isOnOrder = words.has("on order", "ordered", "coming", "incoming", "arriving", "on the way")
        let isLastBought = words.has("last bought", "last buy", "last purchase", "last purchased", "bought", "cost price", "purchase price", "buying price", "we pay", "we paid", "last cost")

        if !isOnOrder, words.has("stock", "available", "availability", "left", "quantity", "how many", "how much stock", "do we have") {
            parts.append(product.stock == 0 ? "Out of stock." : "\(product.stock) \(spoken(product.unit)) in stock.")
        }
        if isOnOrder {
            parts.append(product.onOrder == 0 ? "None on order." : "\(product.onOrder) \(spoken(product.unit)) on order.")
        }
        if !isLastBought, words.has("price", "rate", "mrp", "cost", "how much is", "how much does", "sell", "selling") {
            parts.append("The price is \(rupees(product.price)).")
        }
        if isLastBought {
            parts.append("Last bought on \(day(product.lastBought)) at \(rupees(product.lastCost)).")
        }
        if words.has("rack", "where", "location", "shelf", "bin", "kept") {
            parts.append("It is in rack \(product.rack).")
        }
        if words.has("supplier", "vendor", "supplies", "who sells", "from whom", "which company") {
            parts.append("The supplier is \(product.supplier).")
        }
        if words.has("sku", "item code", "product code", "part number") {
            parts.append("The SKU is \(product.sku).")
        }
        if parts.isEmpty, words.has("detail", "details", "describe", "tell me about", "what is this", "what's this", "specification", "size", "material", "name") {
            parts.append("\(product.name). \(product.detail).")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    // MARK: - Invoice

    private static func about(_ invoice: Invoice, _ words: Words, today: Date) -> String? {
        // "How many ball valves" is about one line, not the whole invoice.
        if let line = line(in: invoice, named: words) {
            return "\(line.quantity) of \(line.name), \(rupees(line.amount))."
        }

        var parts: [String] = []
        if words.has("gst", "tax") { parts.append("GST is \(rupees(invoice.tax)).") }
        if words.has("purchase order", "po", "p o", "order number") { parts.append("The purchase order is \(invoice.purchaseOrder).") }
        if words.has("supplier", "vendor", "who is it from", "who sent", "from whom", "which company") { parts.append("It is from \(invoice.supplier).") }
        if words.has("invoice date", "issued", "date of invoice", "billed") { parts.append("It was issued on \(day(invoice.issued)).") }
        if words.has("total", "full amount", "invoice amount", "bill amount", "price", "cost") { parts.append("The total is \(rupees(invoice.total)).") }

        let asksForDue = words.has("due", "overdue", "deadline", "last date", "when do we pay", "when to pay")
        let asksForBalance = words.has("to pay", "pending", "owe", "remaining", "balance", "outstanding", "left", "paid", "payment", "status")
        if asksForBalance || asksForDue || (parts.isEmpty && words.has("how much", "amount")) {
            parts.append(standing(of: invoice, today: today))
        }
        if parts.isEmpty, words.has("items", "item", "products", "lines", "what is in", "what's in", "list", "bought", "details", "detail", "tell me about") {
            let names = invoice.lines.map { "\($0.quantity) \($0.name)" }
            parts.append(names.isEmpty ? "It lists no items." : names.joined(separator: ". ") + ".")
        }
        if parts.isEmpty, words.has("invoice number", "bill number") { parts.append("The number is \(invoice.number).") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private static func standing(of invoice: Invoice, today: Date) -> String {
        let amount = rupees(invoice.balance)
        return switch invoice.standing(on: today) {
        case .paid: "It is paid in full."
        case .due(0): "\(amount) to pay, due today."
        case .due(1): "\(amount) to pay, due tomorrow."
        case .due(let days): "\(amount) to pay, due in \(days) days, on \(day(invoice.due))."
        case .overdue(1): "\(amount) to pay, 1 day overdue."
        case .overdue(let days): "\(amount) to pay, \(days) days overdue."
        }
    }

    /// The one line whose name is in the question. Two equally good matches count as none.
    private static func line(in invoice: Invoice, named words: Words) -> Invoice.Line? {
        let scored = invoice.lines.map { line in
            (line, Set(Words(line.name).list.filter { $0.count > 3 }).intersection(words.list).count)
        }
        guard let best = scored.map(\.1).max(), best > 0 else { return nil }
        let matches = scored.filter { $0.1 == best }
        return matches.count == 1 ? matches[0].0 : nil
    }

    // MARK: - Words

    private struct Words {
        let list: [String]
        private let text: String

        init(_ sentence: String) {
            list = sentence.lowercased()
                .replacingOccurrences(of: "’", with: "'")
                .split { !($0.isLetter || $0.isNumber || $0 == "'") }
                .map { Self.singular(String($0)) }
            text = " " + list.joined(separator: " ") + " "
        }

        func has(_ phrases: String...) -> Bool {
            phrases.contains { phrase in
                text.contains(" " + phrase.split(separator: " ").map { Self.singular(String($0)) }.joined(separator: " ") + " ")
            }
        }

        var namesATopic: Bool {
            has("stock", "price", "rate", "rack", "supplier", "on order", "total", "gst", "due", "to pay", "invoice", "balance", "sku", "cost", "how many", "how much")
        }

        var soundLikeAQuestion: Bool {
            guard let first = list.first, list.count > 1 else { return false }
            return ["what", "what'", "what's", "who", "when", "where", "which", "why", "how", "is", "are", "do", "doe", "does", "did", "can", "could", "should", "will", "would", "has", "have", "was", "were", "tell", "show", "give", "read", "describe", "compare", "explain"].contains(first)
        }

        /// "valves" and "valve" should match, and so should "items" and "item".
        private static func singular(_ word: String) -> String {
            word.count > 3 && word.hasSuffix("s") && !word.hasSuffix("ss") && !word.hasSuffix("'s") ? String(word.dropLast()) : word
        }
    }

    private static func spoken(_ unit: String) -> String { unit == "pcs" ? "pieces" : unit }

    private static func day(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "en_IN")))
    }

    private static func rupees(_ amount: Decimal) -> String { SpokenAnswer.rupees(amount) }
}
