import Foundation

/// Tells the app's own voice from the wearer's in what the recogniser heard.
///
/// Apple's echo cancelling takes out most of the app's voice, but not always all of it. This is for
/// the rest, so that the app never interrupts itself or answers its own words. It must not take a
/// word from the wearer either, or the app seems deaf while it speaks.
nonisolated enum Echo {
    /// What the wearer said.
    ///
    /// The app is followed word by word from the start of what was heard, because the wearer
    /// interrupts it and not the other way round. The usual mistakes of a recogniser are forgiven:
    /// wrong letters, "in voices" for "invoices", words left out. Where the two part for good, the
    /// wearer has begun, and from there on every word is theirs.
    ///
    /// - Parameter said: What the app said at about that time and no more, see `Script`. Something in
    ///   a long answer fits almost any question.
    /// - Parameter isLikely: False when the app is quiet, or is not heard by the microphone at all.
    ///   Then a word or two at the start are the wearer's: "today's purchase" is a question, also
    ///   right after "Today's sales are 500 rupees".
    /// - Parameter patience: How many letters at the start may be something else.
    static func removed(from heard: String, said: String, isLikely: Bool = true, patience: Double = firstPatience) -> String {
        let words = tokens(in: heard), own = tokens(in: said)
        let echo = echoed(words.map(\.letters), of: own.map(\.letters), patience)
        guard echo.count > 0 else { return heard }
        // One "is" says nothing: "is it paid" is a question. Before "what" it is a leftover.
        if echo.points < enough, echo.count < words.count, !clear.contains(words[echo.count].letters) { return heard }
        let isTheEndOfIt = echo.count == words.count && echo.place == own.count
        guard isLikely || echo.count > 2 || isTheEndOfIt else { return heard }
        return heard.split(whereSeparator: \.isWhitespace).dropFirst(words[echo.count - 1].end).joined(separator: " ")
    }

    /// In noise "copper elbow 15 mm" can come back as "what is 15 mm", which begins like a question.
    /// But hardly anyone else says the app's figure or its unit just then.
    static func sharesAFigure(_ heard: String, with said: String) -> Bool {
        let figures = Set(tokens(in: said).map(\.letters).filter { weighsDouble($0) || units.contains($0) })
        return tokens(in: heard).contains { figures.contains($0.letters) }
    }

    private static let units = Set(["mm", "cm", "km", "kg", "ml"].map { Array($0.utf8) })

    // MARK: - Following the app

    // Points are letters: one for each that fits, less one for each that does not. Figures count
    // double, because "40,300" can only be a badly heard "40,380".

    /// A word of the app that was not heard, and any number of them.
    private static let skip = 1.5
    private static let leap = 6.0
    /// How far it may fall behind before it is someone else. At the start, before anything has
    /// fitted, one short word is the most.
    private static let patience = 7.0
    static let firstPatience = 4.0
    /// The least that shows it was the app.
    private static let enough = 4.0
    /// "What" and "stop" begin something new, unless the app said just that.
    private static let surprise = 5.0

    /// How many of the first words are the app's own, and how far it had come with them.
    private static func echoed(_ heard: [[UInt8]], of said: [[UInt8]], _ firstPatience: Double) -> (count: Int, place: Int, points: Double) {
        guard !said.isEmpty else { return (0, 0, 0) }
        // One row for each word heard: the best score that ends at each word of the app. What was
        // heard can begin anywhere in what was said.
        var rows = [Array(repeating: 0.0, count: said.count + 1)]
        var best = 0.0
        var echo = (count: 0, place: 0)
        for index in heard.indices {
            let word = heard[index]
            let isLast = index == heard.count - 1
            // Not a word of the app.
            let isClear = clear.contains(word)
            let loss = Double(word.count) + (isClear ? surprise : 0)
            var row = rows[index].map { $0 - loss }
            for place in 1...said.count {
                let own = said[place - 1]
                row[place] = max(row[place], rows[index][place - 1] + fit(word, own, isLast: isLast))
                if index == 0, Number.isPiece(word, of: own) { row[place] = max(row[place], Double(word.count) * weight(word)) }
                // Two or three words heard for one, and one for two.
                if isClear { continue }
                if index > 0, !clear.contains(heard[index - 1]), let joined = likeness(heard[index - 1] + word, own) { row[place] = max(row[place], rows[index - 1][place - 1] + joined) }
                if index > 1, !clear.contains(heard[index - 1]), !clear.contains(heard[index - 2]), let joined = likeness(heard[index - 2] + heard[index - 1] + word, own) { row[place] = max(row[place], rows[index - 2][place - 1] + joined) }
                if place > 1, let joined = likeness(word, said[place - 2] + own) { row[place] = max(row[place], rows[index][place - 2] + joined) }
            }
            var highest = row[0]
            for place in 1...said.count {
                row[place] = max(row[place], row[place - 1] - skip, highest - leap)
                highest = max(highest, row[place])
            }
            if highest > best {
                best = highest
                echo = (index + 1, row.firstIndex(of: highest) ?? 0)
            }
            let limit = echo.count == 0 ? -firstPatience : best - patience
            for place in row.indices where row[place] <= limit { row[place] = -.infinity }
            guard row.contains(where: \.isFinite) else { break }
            rows.append(row)
        }
        return (echo.count, echo.place, best)
    }

    private static func fit(_ heard: [UInt8], _ said: [UInt8], isLast: Bool) -> Double {
        if heard == said { return Double(heard.count) * weight(heard) }
        // "Stop" is not a badly heard "stock", nor "what" a "that".
        if clear.contains(heard) { return -Double(heard.count) - surprise }
        // The letters of a code can sound like anything: "rack A-02" is heard as "rack is 02".
        if said.count == 1, !weighsDouble(said), heard.count < 4 { return -1 }
        // The last word may still be on its way.
        if isLast, heard.count > 1, said.starts(with: heard) { return Double(heard.count) * 0.8 }
        return likeness(heard, said) ?? -Double(heard.count)
    }

    /// `nil` when less than half of it fits.
    private static func likeness(_ heard: [UInt8], _ said: [UInt8]) -> Double? {
        let size = max(heard.count, said.count)
        guard min(heard.count, said.count) * 2 >= size else { return nil }
        let points = size - 2 * distance(heard, said)
        return points > 0 ? Double(points) * weight(heard) : nil
    }

    private static func weight(_ word: [UInt8]) -> Double { weighsDouble(word) ? 2 : 1 }
    private static func weighsDouble(_ word: [UInt8]) -> Bool { word.allSatisfy { (48...57).contains($0) } }

    /// How many letters have to change to get from one to the other.
    private static func distance(_ a: [UInt8], _ b: [UInt8]) -> Int {
        var row = Array(0...b.count)
        for (index, letter) in a.enumerated() {
            var corner = row[0]
            row[0] = index + 1
            for (place, other) in b.enumerated() {
                let above = row[place + 1]
                row[place + 1] = min(above + 1, row[place] + 1, corner + (letter == other ? 0 : 1))
                corner = above
            }
        }
        return row[b.count]
    }

    /// Words that begin an interruption. They only count as the app's when it said just that.
    private static let clear = Set(
        TurnTaking.calls.union(TurnTaking.asks).map { Array($0.utf8) }
    )

    // MARK: - Words and numbers

    private struct Token {
        let letters: [UInt8]
        /// How many words of the sentence are behind it.
        let end: Int
    }

    /// A recogniser writes "25", "twenty five" or "18 thousand 400" as it likes, so a number is one
    /// word here, always in figures.
    private static func tokens(in sentence: String) -> [Token] {
        let words = sentence.split(whereSeparator: \.isWhitespace)
        var result: [Token] = []
        var number: Number?
        func close() {
            if let number { result.append(Token(letters: Array(String(number.value).utf8), end: number.end)) }
            number = nil
        }
        for (index, word) in words.enumerated() {
            for part in word.split(separator: "-") {
                let text = String(part.lowercased().filter { $0.isLetter || $0.isNumber })
                if let power = Number.powers[text] {
                    if number?.multiply(by: power) != true {
                        close()
                        number = Number(power)
                    }
                } else if let value = Number.values[text] ?? (text.count < 10 ? Int(text) : nil) {
                    if number?.add(value) != true {
                        close()
                        number = Number(value)
                    }
                } else if text == "and", number?.canGoOn == true, index + 1 < words.count, words[index + 1].first?.isNumber == true || Number.values[words[index + 1].lowercased()] != nil {
                    continue
                } else {
                    close()
                    if !text.isEmpty { result.append(Token(letters: Array((spellings[text] ?? text).utf8), end: index + 1)) }
                    continue
                }
                number?.end = index + 1
            }
        }
        close()
        return result
    }

    private struct Number {
        static let values = [
            "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
            "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
            "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
        ]
        static let powers = ["hundred": 100, "thousand": 1000, "lakh": 100_000, "lakhs": 100_000, "crore": 10_000_000, "crores": 10_000_000]

        var end = 0
        private var whole = 0
        private var rest: Int

        init(_ value: Int) { rest = value }

        var value: Int { whole &+ rest }
        /// "Hundred and" and "18 thousand" can have more to come.
        var canGoOn: Bool { rest % 100 == 0 && value > 0 }

        /// False when it is the next number, as in "12 9100".
        mutating func add(_ value: Int) -> Bool {
            let isRest = rest == 0 ? whole > 0 : rest % 100 == 0 ? value < 100 : rest < 100 && rest >= 20 && rest % 10 == 0 && value < 10
            if isRest { rest += value }
            return isRest
        }

        /// The sound can begin in the middle of a figure: "thousand", "130" and "30" are all in "45,230".
        static func isPiece(_ heard: [UInt8], of said: [UInt8]) -> Bool {
            guard let heard = Int(String(decoding: heard, as: UTF8.self)), let said = Int(String(decoding: said, as: UTF8.self)), heard != said else { return false }
            var piece = spoken(heard)[...]
            // "Hundred thirty" is written as "130".
            if piece.count > 1, piece.first == 1 { piece.removeFirst() }
            let all = spoken(said)
            return !piece.isEmpty && all.indices.contains { all[$0...].starts(with: piece) }
        }

        /// 45,230 is said as 40, 5, 1000, 2, 100, 30.
        private static func spoken(_ value: Int) -> [Int] {
            var rest = value, parts: [Int] = []
            for power in [10_000_000, 100_000, 1000, 100] where rest >= power {
                parts += spoken(rest / power) + [power]
                rest %= power
            }
            if rest >= 20 {
                parts.append(rest / 10 * 10)
                rest %= 10
            }
            if rest > 0 { parts.append(rest) }
            return parts
        }

        mutating func multiply(by power: Int) -> Bool {
            if power == 100 {
                guard rest < 100 else { return false }
                rest = max(rest, 1) * 100
            } else {
                whole = whole &+ max(rest, 1) * power
                rest = 0
            }
            return true
        }
    }

    /// What a recogniser writes in more than one way. "Were" and "where" sound the same.
    private static let spellings = [
        "millimetre": "mm", "millimetres": "mm", "millimeter": "mm", "millimeters": "mm",
        "kilogram": "kg", "kilograms": "kg", "kilo": "kg", "kilos": "kg", "pcs": "pieces", "where": "were",
        "first": "1st", "second": "2nd", "third": "3rd", "fourth": "4th", "fifth": "5th",
        "sixth": "6th", "seventh": "7th", "eighth": "8th", "ninth": "9th", "tenth": "10th",
    ]
}

/// What the app has said and when, because only that can come back as an echo.
nonisolated struct Script {
    private struct Line {
        let words: [(text: Substring, start: TimeInterval, end: TimeInterval)]
        var began: ContinuousClock.Instant
        let length: TimeInterval
    }

    /// The pace within a sentence is a guess, and the echo of a word must never come before it here.
    private static let margin: Duration = .milliseconds(1500)
    /// How late an echo can be.
    private static let delay: Duration = .milliseconds(500)

    private var lines: [Line] = []
    private var heldAt: ContinuousClock.Instant?

    /// The app begins a sentence now.
    /// - Parameter length: How long it takes to say. A usual pace is assumed without it.
    mutating func add(_ text: String, length: TimeInterval?, at now: ContinuousClock.Instant = .now) {
        heldAt = nil
        let length = length ?? Double(text.count) / 14
        let letters = Double(max(text.count, 1))
        func time(_ place: String.Index) -> TimeInterval { length * Double(text.distance(from: text.startIndex, to: place)) / letters }
        let words = text.split(whereSeparator: \.isWhitespace).map { (text: $0, start: time($0.startIndex), end: time($0.endIndex)) }
        lines.append(Line(words: words, began: now, length: length))
        // Nothing older than a minute is still in any sound.
        lines.removeAll { now - $0.began > .seconds(60 + $0.length) }
    }

    /// The app stops in the middle, and may go on later.
    mutating func hold(at now: ContinuousClock.Instant = .now) {
        if heldAt == nil { heldAt = now }
    }

    mutating func carryOn(at now: ContinuousClock.Instant = .now) {
        guard let heldAt, let last = lines.last else { return self.heldAt = nil }
        self.heldAt = nil
        // The part before the stop keeps its place in time only roughly, which is good enough.
        if last.began + .seconds(last.length) > heldAt { lines[lines.count - 1].began += now - heldAt }
    }

    /// The words said between the two, also those that were only half said then. "45,230" takes two seconds.
    func said(from start: ContinuousClock.Instant, to end: ContinuousClock.Instant = .now) -> String {
        let end = min(end, heldAt ?? end) + Self.margin
        return lines.flatMap { line in
            line.words.filter { line.began + .seconds($0.end) >= start - Self.delay && line.began + .seconds($0.start) <= end }.map(\.text)
        }.joined(separator: " ")
    }
}
