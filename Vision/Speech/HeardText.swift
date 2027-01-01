import Foundation

/// Turns what a recogniser writes into what the wearer meant to say.
///
/// Only slips that are certain are corrected. Names, codes and numbers stay as they were heard.
nonisolated enum HeardText {
    /// "Um house the the sales today" becomes "How's the sales today".
    static func tidy(_ text: String) -> String {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        words.removeAll { fillers.contains(plain($0)) }
        joinSentences(&words)
        correct(&words)
        correctThousand(&words)
        complete(&words)
        dropFalseStarts(&words)
        let sentence = words.joined(separator: " ")
        return sentence.prefix(1).uppercased() + sentence.dropFirst()
    }

    /// One sentence from two parts, because the wearer stopped for a moment in the middle.
    static func joined(_ first: String, _ second: String) -> String {
        let (before, after) = (words(first), words(second))
        guard !before.isEmpty else { return tidy(second) }
        guard !after.isEmpty else { return tidy(first) }
        // Whoever begins again has said it all in the second part: "what is the... what is the price".
        if after.count > before.count, after.starts(with: before) { return tidy(second) }
        // The stop was not the end of a sentence.
        var start = first.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: ".?!,…"))
        if TurnTaking.mayGoOn(start), !TurnTaking.goesOn(with: after[0]) { start = start.dropLast(4) + "the" }
        var rest = second.trimmed
        if let word = rest.split(separator: " ").first, common.contains(plain(word)) {
            rest = rest.prefix(1).lowercased() + rest.dropFirst()
        }
        return tidy("\(start) \(rest)")
    }

    /// Small letters and figures only, so that "Today's" and "todays" are the same.
    static func plain(_ word: some StringProtocol) -> String {
        String(word.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    static func words(_ sentence: String) -> [String] {
        sentence.split(whereSeparator: \.isWhitespace).map { plain($0) }.filter { !$0.isEmpty }
    }

    /// The recogniser ends a sentence at every pause: "Tell me about the. President of India."
    private static func joinSentences(_ words: inout [String]) {
        for index in words.indices.dropLast() where words[index].last.map(".?!…".contains) == true && TurnTaking.hangs(plain(words[index])) {
            words[index].removeLast()
            if common.contains(plain(words[index + 1])) { words[index + 1] = words[index + 1].prefix(1).lowercased() + words[index + 1].dropFirst() }
        }
    }

    // MARK: - Words that sound the same

    private static let fillers: Set<String> = ["um", "umm", "uh", "uhh", "uhm", "erm", "hmm", "hm"]

    /// "How's the stock" is often heard as "house the stock". No house can be followed by "the".
    private static let soundalikes = ["house": "how's", "hows": "how's", "whose": "who's", "whos": "who's", "wears": "where's", "wares": "where's", "wheres": "where's", "watts": "what's", "whats": "what's"]
    /// Right at the start, or after one of these.
    private static let leads: Set<String> = ["and", "so", "ok", "okay", "hey", "hello", "hi", "please", "then", "but", "now", "also", "well", "yes", "no", "me", "know", "see", "lens", "claude", "sir", "madam"]
    private static let followers: Set<String> = [
        "the", "my", "our", "your", "his", "her", "its", "their", "this", "that", "these", "those", "it", "he", "she", "a", "an",
        "today", "todays", "yesterday", "yesterdays", "tomorrow", "tomorrows", "everything", "everyone", "everybody", "things", "life", "going",
    ]
    /// These can follow "how's", but not the others: "whose business" is right.
    private static let states: Set<String> = ["business", "work", "sales", "sale", "stock", "trade", "production", "cash", "profit", "performance"]

    private static func correct(_ words: inout [String]) {
        for index in words.indices {
            let word = plain(words[index])
            guard let meant = soundalikes[word] else { continue }
            // Written without its mark, there is no doubt.
            if !["hows", "whos", "wheres", "whats"].contains(word) {
                guard index == 0 || leads.contains(plain(words[index - 1])), index + 1 < words.count else { continue }
                let next = plain(words[index + 1])
                guard followers.contains(next) || word == "house" && states.contains(next) else { continue }
            }
            words[index] = words[index].first?.isUppercase == true ? meant.prefix(1).uppercased() + meant.dropFirst() : meant
        }
    }

    /// None of these can follow a figure.
    private static let owners: Set<String> = ["the", "my", "our", "your", "his", "her", "its", "their", "todays", "yesterdays", "tomorrows"]

    /// "How's today's sales" can sound like "thousand days sales", and that is written as "7000 today's sales".
    private static func correctThousand(_ words: inout [String]) {
        for index in words.indices.dropLast() {
            let word = plain(words[index])
            guard word == "thousand" || word.count > 3 && word.hasSuffix("000") && word.allSatisfy(\.isNumber), words[index].last?.isPunctuation == false else { continue }
            let start = index > 0 && isFigure(plain(words[index - 1])) ? index - 1 : index
            let before = start > 0 ? plain(words[start - 1]) : nil
            // "No 7000" is the number of something.
            guard before.map({ leads.contains($0) && $0 != "no" }) ?? true else { continue }
            if plain(words[index + 1]) == "days", index + 2 < words.count, states.contains(plain(words[index + 2])) { words[index + 1] = "today's" }
            guard owners.contains(plain(words[index + 1])) else { continue }
            return words.replaceSubrange(start...index, with: ["how's"])
        }
    }

    /// The recogniser lost a syllable: "who is the supply" asks for the supplier, and "what is the day
    /// sales" for today's sales.
    private static func complete(_ words: inout [String]) {
        for index in words.indices.dropFirst(2) {
            let before = words[max(index - 3, 0)..<index].map { plain($0) }
            let next = index + 1 < words.count ? plain(words[index + 1]) : nil
            switch plain(words[index]) {
            case "supply" where before.contains("who") || before.contains("whos"):
                if next.map(TurnTaking.goesOn) ?? true { words[index] = words[index].replacing("upply", with: "upplier") }
            case "day" where before.last == "the" && ["is", "are", "hows", "whats"].contains(before[before.count - 2]):
                if let next, states.contains(next) { (words[index - 1], words[index]) = ("today's", "") }
            default: break
            }
        }
        words.removeAll(where: \.isEmpty)
    }

    // MARK: - False starts

    /// "What is what is the price" and "the the price". Figures can be meant twice, as in a code.
    private static func dropFalseStarts(_ words: inout [String]) {
        var index = 0
        while index < words.count {
            let longest = min(4, (words.count - index) / 2)
            let size = longest < 1 ? nil : (1...longest).reversed().first { size in
                let first = words[index..<index + size].map { plain($0) }
                guard first == words[index + size..<index + 2 * size].map({ plain($0) }), !first.contains(where: isFigure) else { return false }
                return size > 1 || common.contains(first[0])
            }
            if let size { words.removeSubrange(index + size..<index + 2 * size) } else { index += 1 }
        }
    }

    private static func isFigure(_ word: String) -> Bool {
        word.contains(where: \.isNumber) || ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "double", "triple"].contains(word)
    }

    /// Words nobody says twice on purpose, and no names.
    private static let common: Set<String> = [
        "the", "a", "an", "and", "or", "but", "of", "for", "to", "with", "from", "at", "in", "on", "by", "my", "our", "your", "their", "his", "her", "its",
        "what", "whats", "who", "whos", "how", "hows", "when", "where", "which", "why", "is", "are", "was", "were", "do", "does", "did", "can", "could", "will", "would",
        "i", "we", "you", "it", "this", "these", "those", "me", "tell", "show", "give", "if", "about", "than", "today", "todays", "yesterday", "yesterdays",
        "last", "next", "per", "between", "only", "all", "any", "more", "please",
    ]
}
