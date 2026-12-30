import Foundation

/// Amounts and quantities in words and on screen. One place, so both always agree.
nonisolated enum Figures {
    private static let india = Locale(identifier: "en_IN")

    /// "37.5", never "37.5000".
    static func quantity(_ value: Decimal, _ unit: String? = nil) -> String {
        let number = value.formatted(.number.locale(india).precision(.fractionLength(0...4)))
        return unit.map { "\(number) \($0)" } ?? number
    }

    static func spokenQuantity(_ value: Decimal, _ unit: String?) -> String {
        quantity(value, unit == "pcs" ? "pieces" : unit)
    }

    /// "₹780". Without a known currency only the number, because a wrong sign would be a wrong amount.
    static func money(_ amount: Decimal, _ currency: String?) -> String {
        guard let code = known(currency) else { return plain(amount) }
        return amount.formatted(.currency(code: code).locale(india).precision(places(for: amount)))
    }

    /// "780 rupees"
    static func spokenMoney(_ amount: Decimal, _ currency: String?) -> String {
        guard let code = known(currency) else { return plain(amount) }
        if code == "INR" { return "\(plain(amount)) rupees" }
        return amount.formatted(.currency(code: code).locale(india).presentation(.fullName).precision(places(for: amount)))
    }

    private static func plain(_ amount: Decimal) -> String {
        amount.formatted(.number.locale(india).precision(places(for: amount)))
    }

    /// Screws and washers can cost less than a paisa each.
    private static func places(for amount: Decimal) -> NumberFormatStyleConfiguration.Precision {
        .fractionLength(0...(abs(amount) < 1 ? 4 : 2))
    }

    private static func known(_ currency: String?) -> String? {
        guard let code = currency?.uppercased(), code.wholeMatch(of: /[A-Z]{3}/) != nil else { return nil }
        return code
    }
}
