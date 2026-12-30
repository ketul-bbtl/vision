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

    /// A QR code can hold a whole web address. Tessera takes at most 128 characters.
    var canBeLookedUp: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.unicodeScalars.count <= 128
    }
}

/// A code in one video frame. `box` runs from 0 to 1 with the origin at the top left.
nonisolated struct Sighting: Sendable, Equatable {
    let code: ScanCode
    let box: CGRect
}

/// What the user's ERP can look up, and so what is worth looking for.
nonisolated struct ScanRules: Sendable, Equatable {
    var barcodes = false
    /// `nil` when the ERP has no invoices, or does not say what their numbers look like.
    var invoices: InvoicePattern?

    var findsSomething: Bool { barcodes || invoices != nil }
}

/// Finds an invoice number in recognised text, by the pattern the ERP gives.
nonisolated struct InvoicePattern: Sendable, Equatable {
    private let expression: NSRegularExpression

    /// `nil` when there is no pattern or it is not a valid one.
    init?(_ pattern: String?) {
        guard let pattern, !pattern.isEmpty,
              let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        self.expression = expression
    }

    /// The number is returned as printed, separators included, because the ERP compares it whole.
    func find(in text: String) -> (value: String, range: Range<String.Index>)? {
        if let range = match(in: text) { return (String(text[range]), range) }
        // Only a second choice: these letters may really belong to the number.
        let corrected = Self.correctingDigits(in: text)
        guard corrected != text, let found = match(in: corrected) else { return nil }
        // One letter is swapped for one digit, so places are the same in both texts.
        let start = corrected.distance(from: corrected.startIndex, to: found.lowerBound)
        let length = corrected.distance(from: found.lowerBound, to: found.upperBound)
        let from = text.index(text.startIndex, offsetBy: start)
        return (String(corrected[found]), from..<text.index(from, offsetBy: length))
    }

    private func match(in text: String) -> Range<String.Index>? {
        for result in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(result.range, in: text), !range.isEmpty else { continue }
            // Part of a longer number is a different number.
            let before = range.lowerBound > text.startIndex ? text[text.index(before: range.lowerBound)] : " "
            let after = range.upperBound < text.endIndex ? text[range.upperBound] : " "
            if !Self.belongsToWord(before), !Self.belongsToWord(after) { return range }
        }
        return nil
    }

    private static func belongsToWord(_ character: Character) -> Bool { character.isLetter || character.isNumber }

    /// Text recognition often returns the letters O, I and l in place of 0 and 1. Only those next
    /// to a digit are changed, and then those next to them.
    private static func correctingDigits(in text: String) -> String {
        var characters = Array(text)
        var hasChanged = true
        while hasChanged {
            hasChanged = false
            for index in characters.indices {
                let digit: Character
                switch characters[index] {
                case "O", "o": digit = "0"
                case "I", "i", "l", "L": digit = "1"
                default: continue
                }
                let neighbours = [index - 1, index + 1].filter(characters.indices.contains).map { characters[$0] }
                guard neighbours.contains(where: \.isWholeNumber) else { continue }
                characters[index] = digit
                hasChanged = true
            }
        }
        return String(characters)
    }
}
