import CoreGraphics
import Foundation

/// Something the glasses read that can be looked up in the ERP.
nonisolated enum ScanCode: Hashable, Sendable {
    case barcode(String)
    case invoice(String)

    var text: String {
        switch self {
        case .barcode(let value), .invoice(let value): value
        }
    }
}

/// A code in one video frame. `box` runs from 0 to 1 with the origin at the top left.
nonisolated struct Sighting: Sendable, Equatable {
    let code: ScanCode
    let box: CGRect
}

/// Finds an invoice number in recognised text.
/// Change `pattern` and `normalise` to match the numbers your ERP issues.
nonisolated enum InvoiceNumber {
    static func find(in text: String) -> (value: String, range: Range<String.Index>)? {
        let pattern = /(?i)\bINV[-\s\/]?([0-9OIl]{4})[-\s\/]?([0-9OIl]{3,6})\b/
        guard let match = text.firstMatch(of: pattern) else { return nil }
        return ("INV-\(digits(match.1))-\(digits(match.2))", match.range)
    }

    /// Text recognition often returns the letters O, I and l in place of 0 and 1.
    private static func digits(_ text: Substring) -> String {
        String(text.map { character in
            switch character {
            case "O", "o": "0"
            case "I", "i", "l", "L": "1"
            default: character
            }
        })
    }
}
