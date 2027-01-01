import Foundation

/// Gets an answer ready for the natural voice.
nonisolated enum SpokenText {
    /// The model speaks one piece at a time, so the first can be heard while the next is made.
    /// It is weak at very short texts, so short sentences stay together.
    ///
    /// - Parameter first: The most letters in the first piece. The longer it is, the later it can be heard.
    /// - Parameter others: The same for the rest.
    static func pieces(of text: String, first: Int = .max, others: Int = .max) -> [String] {
        var pieces: [String] = []
        var piece = ""
        var limit: Int { pieces.isEmpty ? first : others }
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, _ in
            piece += sentence ?? ""
            while length(of: piece.trimmed) > limit, let end = stop(in: piece, before: limit, atMost: others) {
                pieces.append(String(piece[..<end]).trimmed)
                piece = String(piece[end...])
            }
            if piece.trimmed.count >= short {
                pieces.append(piece.trimmed)
                piece = ""
            }
        }
        let rest = piece.trimmed
        guard !rest.isEmpty else { return pieces }
        let most = pieces.count == 1 ? first : others
        if rest.count < short, let last = pieces.last, rest.count < tiny || length(of: last) + length(of: rest) < most {
            pieces[pieces.count - 1] = "\(last) \(rest)"
        } else {
            pieces.append(rest)
        }
        return pieces
    }

    private static let short = 40
    private static let tiny = 15

    /// About how many letters are spoken. "45,230" is longer than it looks.
    static func length(of text: String) -> Int { text.reduce(0) { $0 + letters(in: $1) } }

    private static func letters(in character: Character) -> Int { character.isNumber ? 6 : 1 }

    /// Where to break a long sentence: after a comma, even if that comes a little late. Only when it
    /// is far too long also between two words, because that can be heard.
    private static func stop(in text: String, before limit: Int, atMost most: Int) -> String.Index? {
        let places = Array(text.indices)
        /// How much is spoken before each place.
        var spoken = [0]
        for place in places { spoken.append(spoken[spoken.count - 1] + letters(in: text[place])) }
        let spaces = places.indices.dropFirst(tiny).dropLast(tiny).filter { text[places[$0]].isWhitespace }
        let commas = spaces.filter { ".,;:!?".contains(text[places[$0 - 1]]) }
        let stop = commas.last { spoken[$0] <= limit } ?? commas.first { spoken[$0] <= most }
            ?? (spoken[places.count] > most ? spaces.last { spoken[$0] <= most } : nil)
        return stop.map { places[$0] }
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
