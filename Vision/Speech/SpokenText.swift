import Foundation

/// Gets an answer ready for the natural voice.
nonisolated enum SpokenText {
    /// The model speaks one piece at a time, so the first can be heard while the next is made.
    /// It is weak at very short texts, so short sentences stay together.
    static func pieces(of text: String, atLeast length: Int = 40) -> [String] {
        var pieces: [String] = []
        var piece = ""
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, _ in
            piece += sentence ?? ""
            if piece.trimmed.count >= length {
                pieces.append(piece.trimmed)
                piece = ""
            }
        }
        let rest = piece.trimmed
        guard !rest.isEmpty else { return pieces }
        if rest.count < length, let last = pieces.popLast() {
            pieces.append("\(last) \(rest)")
        } else {
            pieces.append(rest)
        }
        return pieces
    }

    /// The voice learned American English. It does not know "1,25,000", "₹" or "rack B-14".
    static func readable(_ text: String) -> String {
        var text = text
        // "₹1,250.50" and "Rs. 1,250.50" become "1,250.50 rupees".
        text.replace(/(?:₹|\bRs\.?|\bINR)\s*(\d[\d,]*(?:\.\d+)?)(?:\s*rupees\b)?/) { "\($0.output.1) rupees" }
        // "1,25,000" becomes "one lakh twenty-five thousand".
        text.replace(/\b\d{1,3}(?:,\d{2,3})+(?:\.\d+)?\b/) { inWords($0.output) ?? String($0.output) }
        text.replace(/(\d)\s?(kg|mm|cm|km|ml)\b/) { "\($0.output.1) \(units[String($0.output.2)] ?? String($0.output.2))" }
        // Codes: the dash is not a minus, and is not read.
        text.replace(/\b([A-Z]{1,5})-(?=[A-Z\d])/) { "\($0.output.1) " }
        text.replace(/(\d)-(?=\d)/) { "\($0.output.1) " }
        return text
    }

    private static let units = ["kg": "kilograms", "mm": "millimetres", "cm": "centimetres", "km": "kilometres", "ml": "millilitres"]

    private static func inWords(_ number: Substring) -> String? {
        guard let value = Decimal(string: String(number.filter { $0 != "," }), locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let speller = NumberFormatter()
        speller.locale = Locale(identifier: "en_IN")
        speller.numberStyle = .spellOut
        return speller.string(from: value as NSDecimalNumber)
    }
}
