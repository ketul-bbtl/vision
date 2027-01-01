import Foundation

/// A product as the ERP keeps it. Not every ERP keeps every value, so any of them can be
/// missing. A missing value is never shown or spoken as 0.
nonisolated struct Product: Sendable, Equatable {
    var barcode: String?
    var sku: String?
    var name: String?
    var detail: String?
    var stock: Decimal?
    var unit: String?
    var rack: String?
    var onOrder: Decimal?
    var price: Decimal?
    var lastCost: Decimal?
    var lastBought: Date?
    var supplier: String?
    /// The ISO code of the amounts, such as "INR".
    var currency: String?
}

nonisolated struct Invoice: Sendable, Equatable {
    struct Line: Sendable, Equatable, Identifiable {
        let id: String
        var name: String?
        var quantity: Decimal?
        var amount: Decimal?
    }

    enum Standing: Equatable {
        case paid
        case due(inDays: Int)
        case overdue(byDays: Int)
        /// Not paid, and the ERP has no due date.
        case unpaid
    }

    var number: String?
    var supplier: String?
    var issued: Date?
    var due: Date?
    var purchaseOrder: String?
    var tax: Decimal?
    var total: Decimal?
    var paid: Decimal?
    var currency: String?
    var lines: [Line] = []
    /// The ERP has more lines than were sent.
    var hasMoreLines = false

    /// Unknown unless the ERP keeps both the total and what was paid.
    var balance: Decimal? {
        guard let total, let paid else { return nil }
        return total - paid
    }

    /// What the tax is called where the invoice comes from.
    var taxName: String { currency == "INR" ? "GST" : "Tax" }

    /// `nil` when the ERP does not say what was paid, so nothing can be called due or overdue.
    func standing(on today: Date, calendar: Calendar = .current) -> Standing? {
        guard let balance else { return nil }
        guard balance > 0 else { return .paid }
        guard let due else { return .unpaid }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: due)).day ?? 0
        return days >= 0 ? .due(inDays: days) : .overdue(byDays: -days)
    }
}

nonisolated enum ERPRecord: Sendable, Equatable {
    case product(Product)
    case invoice(Invoice)
}

/// What the ERP has for one code.
nonisolated struct Lookup: Sendable, Equatable {
    /// `nil` when the ERP has no such record. The newest one when several share the code.
    let record: ERPRecord?
    /// How many records share the code. The count stops at 20.
    let matches: Int
}

nonisolated extension Lookup {
    init(_ record: ERPRecord?) {
        self.init(record: record, matches: record == nil ? 0 : 1)
    }
}

/// Where records and answers come from. Every figure the app shows or speaks passes through here.
/// `TesseraERP` is the real one. `SampleERP` is for trying the app without a sign-in.
nonisolated protocol ERPService: Sendable {
    func lookUp(_ code: ScanCode) async throws -> Lookup

    /// Answers a question the phone could not, in words ready to be spoken. Cancelling the task
    /// also stops the answer at the server. `onChecking` is called when it starts to read the ERP.
    func ask(_ question: ChatQuestion, onChecking: @escaping @Sendable () -> Void) async throws -> String

    /// Later questions no longer know about the earlier ones.
    func endConversation() async

    /// Lets the voice service ask in the user's name, in the same conversation.
    func startVoice() async throws -> VoicePass
    func endVoice(_ session: String) async
}

nonisolated extension ERPService {
    func startVoice() async throws -> VoicePass { throw TesseraProblem(code: .voiceOff, message: "Voice needs a sign-in.") }
    func endVoice(_: String) async {}
}
