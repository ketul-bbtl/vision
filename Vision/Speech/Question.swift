import Foundation

/// Answers spoken questions about a record straight from its own fields, on the phone.
///
/// This is the fast lane: no network and no guessing, because every figure is read from the
/// record. Whatever it does not understand, or the record does not hold, goes on to
/// `ERPService.ask`, where Tessera and Claude answer.
nonisolated enum Question {
    enum Reply: Equatable {
        case answer(String)
        /// A clear question about a record, but nothing has been scanned.
        case needsScan
        case sayAgain
        /// Understood, but the record has no such value. Never answered with 0 or a guess.
        case notInRecord
        /// A question, but not one this can answer.
        case unknown
        /// A greeting or other talk. Claude answers it. Without Claude it is best left alone.
        case notAQuestion
    }

    static func reply(to heard: String, about record: ERPRecord?, today: Date = .now) -> Reply {
        let words = Words(heard)
        if words.has("say again", "say that again", "repeat", "once more") { return .sayAgain }

        let found: Found = switch record {
        case .product(let product): about(product, words)
        case .invoice(let invoice): about(invoice, words, today: today)
        case nil: Found()
        }
        if found.isMissing {
            // Long talk nearby that only happens to hold such a word is not worth sending on.
            return words.soundLikeAQuestion || words.list.count <= 5 ? .notInRecord : .notAQuestion
        }
        if !found.parts.isEmpty { return .answer(found.parts.joined(separator: " ")) }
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

    /// Wants to know something, wherever in the sentence that is said. With nothing scanned, only
    /// this takes a picture along: a greeting or talk nearby should not.
    static func isAsking(_ heard: String) -> Bool {
        let words = Words(heard)
        if words.has("how are you", "how do you do", "how's it going", "how's life", "how's everything") { return false }
        return words.soundLikeAQuestion || words.has("what", "what's", "which", "who", "who's", "where", "where's", "when", "when's", "why", "how", "how's", "tell me", "show me", "can you", "could you", "explain", "describe", "identify", "check")
    }

    /// Has words that are neither on the record nor usual in a question about one. "Tell me about
    /// the president of India" and "how many states are there" are not about the part on screen,
    /// although they begin like it.
    static func isAboutMore(_ heard: String, than record: ERPRecord?) -> Bool {
        let names: [String?] = switch record {
        case .product(let product): [product.name, product.sku, product.detail, product.supplier]
        case .invoice(let invoice): [invoice.supplier, invoice.number] + invoice.lines.map(\.name)
        case nil: []
        }
        let known = usual.union(names.compactMap(\.self).flatMap { Words($0).list })
        return !Words(heard).list.allSatisfy(known.contains)
    }

    private static let usual = Set(Words("""
        a about again all also am amount an and any are arriving as at available availability balance bill billed bin bought \
        buy buying by can check code coming company cost could current currently date day deadline describe detail did do does \
        due each for from full get give go got gst had has have hello hey how i in incoming invoice is issued it item its kept \
        know last left like line list location look lot many material me money more mrp much my name need new now number of ok okay on \
        one or order ordered our outstanding overdue owe paid part pay payment pending per piece please po price product \
        purchase purchased quantity rack rate remaining right see sell selling sells sent shelf show size sku so specification \
        status still stock supplied supplier supplies supply tax tell that the their them there these they thing this those to \
        today total unit us vendor want was way we were what what's when when's where where's which who who's whom how's will with would you
        """).list)

    /// Begins like a question of its own, not like the rest of another one.
    static func standsAlone(_ heard: String) -> Bool { Words(heard).soundLikeAQuestion }

    /// Asks how something looks or what is written on it, which only a picture can answer.
    static func isAboutLooks(_ heard: String) -> Bool {
        let words = Words(heard)
        return words.soundLikeAQuestion && words.has("look", "looks like", "damaged", "broken", "cracked", "scratched", "rusty", "dirty", "leaking", "bent", "wet", "colour", "color", "condition", "read this", "read that", "read the", "say on", "written", "printed", "picture", "see")
    }

    /// Asks about something that just happened, which takes more than one picture.
    static func isAboutMovement(_ heard: String) -> Bool {
        let words = Words(heard)
        guard words.soundLikeAQuestion, !words.namesATopic else { return false }
        return words.has("did i just", "i just", "just moved", "just move", "moved", "just happened", "what happened", "what changed", "has changed", "just now", "just put", "just took", "just picked")
    }

    /// Words the recogniser should expect, so part names and codes come out right.
    static func vocabulary(for record: ERPRecord?) -> [String] {
        let general = [
            "GST", "SKU", "rack", "in stock", "on order", "purchase order", "supplier", "due date", "invoice",
            // Otherwise "how's" comes out as "house".
            "how's", "how's the", "how's today's sales", "how's business", "who's", "today's sales", "yesterday's sales",
        ]
        let own: [String?] = switch record {
        case .product(let product): [product.name, product.sku, product.supplier, product.rack]
        case .invoice(let invoice): [invoice.supplier, invoice.number, invoice.purchaseOrder] + invoice.lines.map(\.name)
        case nil: []
        }
        // Apple asks for no more than a hundred.
        return Array((general + own.compactMap(\.self)).prefix(100))
    }

    /// A fan or a machine can be heard as a few words over and over, and a radio as one endless
    /// sentence. Neither is meant for the app.
    static func isNoise(_ heard: String) -> Bool {
        let words = heard.lowercased().split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "’") }
        return words.count > 80 || (words.count >= 6 && Set(words.suffix(6)).count <= 2)
    }

    /// The parts of an answer, and whether one of them is missing from the record.
    private struct Found {
        var parts: [String] = []
        var isMissing = false

        mutating func add(_ part: String?) {
            if let part { parts.append(part) } else { isMissing = true }
        }
    }

    // MARK: - Product

    private static func about(_ product: Product, _ words: Words) -> Found {
        var found = Found()
        let money = { Figures.spokenMoney($0, product.currency) }
        let isOnOrder = words.has("on order", "ordered", "coming", "incoming", "arriving", "on the way")
        let isLastBought = words.has("last bought", "last buy", "last purchase", "last purchased", "bought", "cost price", "purchase price", "buying price", "we pay", "we paid", "last cost")

        if !isOnOrder, words.has("stock", "available", "availability", "left", "quantity", "how many", "how much stock", "do we have") {
            found.add(product.stock.map { $0 == 0 ? "Out of stock." : "\(Figures.spokenQuantity($0, product.unit)) in stock." })
        }
        if isOnOrder {
            found.add(product.onOrder.map { $0 == 0 ? "None on order." : "\(Figures.spokenQuantity($0, product.unit)) on order." })
        }
        if !isLastBought, words.has("price", "rate", "mrp", "cost", "how much is", "how much does", "sell", "selling") {
            found.add(product.price.map { "The price is \(money($0))." })
        }
        if isLastBought {
            // One without the other is still an answer, unless the other was asked for.
            let asksForCost = words.has("price", "cost", "rate", "how much", "pay", "paid")
            switch (product.lastBought, product.lastCost) {
            case let (date?, cost?): found.add("Last bought on \(SpokenAnswer.day(date)) at \(money(cost)).")
            case let (nil, cost?) where asksForCost: found.add("The last cost was \(money(cost)).")
            case let (date?, nil) where !asksForCost: found.add("Last bought on \(SpokenAnswer.day(date)).")
            default: found.add(nil)
            }
        }
        if words.has("rack", "where", "where's", "location", "shelf", "bin", "kept") {
            found.add(product.rack.map { "It is in rack \($0)." })
        }
        if words.has("supplier", "vendor", "supplies", "who sells", "who supplied", "from whom", "which company") {
            found.add(product.supplier.map { "The supplier is \($0)." })
        }
        if words.has("sku", "item code", "product code", "part number") {
            found.add(product.sku.map { "The SKU is \($0)." })
        }
        if found.parts.isEmpty, !found.isMissing, words.has("detail", "details", "describe", "tell me about", "what is this", "what's this", "specification", "size", "material", "name") {
            let known = [product.name, product.detail].compactMap(\.self)
            found.add(known.isEmpty ? nil : known.map { "\($0)." }.joined(separator: " "))
        }
        return found
    }

    // MARK: - Invoice

    private static func about(_ invoice: Invoice, _ words: Words, today: Date) -> Found {
        var found = Found()
        let money = { Figures.spokenMoney($0, invoice.currency) }
        // "How many ball valves" is about one line, not the whole invoice.
        if let line = line(in: invoice, named: words), let name = line.name {
            let quantity = line.quantity.map { "\(Figures.quantity($0)) of \(name)" }
            let known = [quantity ?? name, line.amount.map(money)].compactMap(\.self)
            found.add(quantity == nil && line.amount == nil ? nil : known.joined(separator: ", ") + ".")
            return found
        }

        if words.has("gst", "tax") { found.add(invoice.tax.map { "\(invoice.taxName) is \(money($0))." }) }
        if words.has("purchase order", "po", "p o", "order number") { found.add(invoice.purchaseOrder.map { "The purchase order is \($0)." }) }
        if words.has("supplier", "vendor", "who is it from", "who sent", "who supplied", "from whom", "which company") { found.add(invoice.supplier.map { "It is from \($0)." }) }
        if words.has("invoice date", "issued", "date of invoice", "billed") { found.add(invoice.issued.map { "It was issued on \(SpokenAnswer.day($0))." }) }
        if words.has("total", "full amount", "invoice amount", "bill amount", "price", "cost") { found.add(invoice.total.map { "The total is \(money($0))." }) }

        let asksForDue = words.has("due", "overdue", "deadline", "last date", "when do we pay", "when to pay")
        let asksForBalance = words.has("to pay", "pending", "owe", "remaining", "balance", "outstanding", "left", "paid", "payment", "status")
        if asksForBalance || asksForDue || (found.parts.isEmpty && !found.isMissing && words.has("how much", "amount")) {
            found.add(standing(of: invoice, asksOnlyForDue: asksForDue && !asksForBalance, today: today))
        }
        if found.parts.isEmpty, !found.isMissing, words.has("items", "item", "products", "lines", "what is in", "what's in", "list", "bought", "details", "detail", "tell me about") {
            let names = invoice.lines.compactMap { line in
                line.name.map { name in line.quantity.map { "\(Figures.quantity($0)) \(name)" } ?? name }
            }
            // Nobody wants to hear a hundred lines.
            let more = invoice.hasMoreLines || names.count > 8 ? " And more." : ""
            found.add(names.isEmpty ? nil : names.prefix(8).joined(separator: ". ") + "." + more)
        }
        if found.parts.isEmpty, !found.isMissing, words.has("invoice number", "bill number") { found.add(invoice.number.map { "The number is \($0)." }) }
        return found
    }

    /// `nil` when the ERP does not say enough. Then nothing is called paid, due or overdue.
    private static func standing(of invoice: Invoice, asksOnlyForDue: Bool, today: Date) -> String? {
        guard let balance = invoice.balance, let standing = invoice.standing(on: today) else {
            guard asksOnlyForDue, let due = invoice.due else { return nil }
            return "The due date is \(SpokenAnswer.day(due))."
        }
        let amount = Figures.spokenMoney(balance, invoice.currency)
        return switch standing {
        case .paid: "It is paid in full."
        case .due(0): "\(amount) to pay, due today."
        case .due(1): "\(amount) to pay, due tomorrow."
        case .due(let days): "\(amount) to pay, due in \(days) days\(invoice.due.map { ", on \(SpokenAnswer.day($0))" } ?? "")."
        case .overdue(1): "\(amount) to pay, 1 day overdue."
        case .overdue(let days): "\(amount) to pay, \(days) days overdue."
        case .unpaid: asksOnlyForDue ? nil : "\(amount) to pay."
        }
    }

    /// The one line whose name is in the question. Two equally good matches count as none.
    private static func line(in invoice: Invoice, named words: Words) -> Invoice.Line? {
        let scored = invoice.lines.map { line in
            (line, Set(Words(line.name ?? "").list.filter { $0.count > 3 }).intersection(words.list).count)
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
            let all = sentence.lowercased()
                .replacingOccurrences(of: "’", with: "'")
                .split { !($0.isLetter || $0.isNumber || $0 == "'") }
                .map { Self.singular(String($0)) }
            // "And who supplied it?" and "Hello, who supplied it?" are questions too.
            list = Array(all.drop { ["and", "so", "ok", "okay", "then", "also", "but", "now", "hello", "hi", "hey", "please"].contains($0) })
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
            return ["what", "what'", "what's", "who", "who's", "when", "when's", "where", "where's", "which", "why", "how", "how's", "is", "are", "do", "doe", "does", "did", "can", "could", "should", "will", "would", "has", "have", "was", "were", "tell", "show", "give", "read", "describe", "compare", "explain"].contains(first)
        }

        /// "valves" and "valve" should match, and so should "items" and "item".
        private static func singular(_ word: String) -> String {
            word.count > 3 && word.hasSuffix("s") && !word.hasSuffix("ss") && !word.hasSuffix("'s") ? String(word.dropLast()) : word
        }
    }
}
