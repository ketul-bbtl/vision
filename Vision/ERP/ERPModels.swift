import Foundation

nonisolated struct Product: Sendable, Equatable {
    let barcode: String
    let sku: String
    let name: String
    let detail: String
    let stock: Int
    let unit: String
    let rack: String
    let onOrder: Int
    let price: Decimal
    let lastCost: Decimal
    let lastBought: Date
    let supplier: String
}

nonisolated struct Invoice: Sendable, Equatable {
    struct Line: Sendable, Equatable, Identifiable {
        let id: Int
        let name: String
        let quantity: Int
        let amount: Decimal
    }

    enum Standing: Equatable {
        case paid
        case due(inDays: Int)
        case overdue(byDays: Int)
    }

    let number: String
    let supplier: String
    let issued: Date
    let due: Date
    let purchaseOrder: String
    let tax: Decimal
    let total: Decimal
    let paid: Decimal
    let lines: [Line]

    var balance: Decimal { total - paid }

    func standing(on today: Date, calendar: Calendar = .current) -> Standing {
        guard balance > 0 else { return .paid }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: due)).day ?? 0
        return days >= 0 ? .due(inDays: days) : .overdue(byDays: -days)
    }
}

nonisolated enum ERPRecord: Sendable, Equatable {
    case product(Product)
    case invoice(Invoice)
}

/// Where answers come from. Every figure the app shows or speaks passes through here.
/// `SampleERP` stands in until the Laravel API is ready.
nonisolated protocol ERPService: Sendable {
    /// Returns `nil` when the ERP has no such record.
    func record(for code: ScanCode) async throws -> ERPRecord?

    /// Answers a question the phone could not, in words ready to be spoken. Returns `nil` when
    /// there is no answer. In Laravel this is the place to call Claude. `picture` is a JPEG of
    /// what the wearer is looking at.
    func ask(_ question: String, about record: ERPRecord?, picture: Data?) async throws -> String?
}

extension ERPService {
    nonisolated func ask(_ question: String, about record: ERPRecord?, picture: Data?) async throws -> String? { nil }
}
