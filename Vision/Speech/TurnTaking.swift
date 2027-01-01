import Foundation
import NaturalLanguage

/// Whether someone interrupts, and whether they have finished. Apple's recogniser only gives the words.
nonisolated enum TurnTaking {
    // MARK: - Interrupting

    /// Words that stop the app on their own. Any two words do too. One other word may be a cough,
    /// or only "yes" or "okay" from someone who is listening.
    static let calls: Set<String> = ["stop", "wait", "hold", "no", "hello", "hey", "hi", "listen", "enough", "quiet", "sorry", "cancel", "pause", "excuse"]
    /// Words that begin a question, and are seldom misheard.
    static let asks: Set<String> = ["what", "whats", "who", "whos", "when", "which", "why", "how", "hows", "tell", "show", "give"]
    private static let stops: Set<String> = ["stop", "wait", "quiet", "enough", "cancel", "pause"]
    private static let nods: Set<String> = ["yes", "yeah", "yep", "ok", "okay", "right", "hmm", "mm", "mhm", "uh", "um", "huh", "ah", "oh", "sure", "good", "nice", "i", "see"]

    static func isInterruption(_ words: String) -> Bool {
        let list = HeardText.words(words)
        if list.contains(where: calls.contains) { return true }
        return list.count >= 2 && !list.allSatisfy(nods.contains)
    }

    /// Too clear to be the app's own voice, badly heard. In noise "15 mm" can come back as "what is
    /// 2015", so figures do not count.
    static func isClear(_ words: String) -> Bool {
        let list = HeardText.words(words)
        if list.contains(where: { stops.contains($0) || $0 == "hello" }) { return true }
        return list.first.map(asks.contains) == true && list.count { !$0.contains(where: \.isNumber) } > 2
    }

    /// More than a few words that were misheard. In a noisy room "what is mill" can be the app's own "15 mm".
    static func isFull(_ words: String) -> Bool {
        let list = HeardText.words(words)
        return list.contains { calls.contains($0) || topics.contains($0) && !asks.contains($0) } || list.count { !$0.contains(where: \.isNumber) } > 3
    }

    /// What follows an echo that was heard too badly to be taken off: "please 45,000 what is
    /// yesterday's sales". Only figures and one or two other words can be such a rest.
    static func question(in words: String) -> String? {
        let all = words.split(whereSeparator: \.isWhitespace), plain = all.map { HeardText.plain($0) }
        let start = all.indices.dropFirst().first { place in
            guard asks.contains(plain[place]), all.count - place > 2 else { return false }
            return place <= 2 && !asks.contains(plain[0]) || plain[..<place].contains { $0.contains(where: \.isNumber) }
        }
        return start.map { all[$0...].joined(separator: " ") }
    }

    static func beginsClearly(_ words: String) -> Bool {
        HeardText.words(words).first.map { asks.contains($0) || calls.contains($0) } ?? false
    }

    /// One word that is a question by itself.
    static func isShortQuestion(_ words: String) -> Bool {
        HeardText.words(words).contains(where: topics.contains)
    }

    private static let topics: Set<String> = [
        "price", "stock", "supplier", "rack", "total", "tax", "gst", "due", "balance", "cost", "rate", "quantity", "invoice", "customer", "sales", "purchase", "profit", "cash",
        "today", "yesterday", "tomorrow", "why", "how", "what", "who", "where", "when", "repeat", "again", "more", "next",
    ]

    /// Only shows that someone is listening.
    static func isOnlyNod(_ words: String) -> Bool {
        HeardText.words(words).allSatisfy(nods.contains)
    }

    /// "Okay what is the price" becomes "what is the price".
    static func withoutNods(_ words: String) -> String {
        words.split(whereSeparator: \.isWhitespace).drop { nods.contains(HeardText.plain($0)) }.joined(separator: " ")
    }

    /// Only asks for quiet, so there is nothing to answer.
    static func isOnlyStop(_ words: String) -> Bool {
        let list = HeardText.words(words)
        let fillers: Set<String> = ["ok", "okay", "please", "now", "it", "be", "no", "just", "hey", "thats", "that", "is", "a", "minute", "second", "talking", "speaking", "hold", "on"]
        let isHold = list.starts(with: ["hold", "on"])
        return list.count <= 5 && (isHold || list.contains(where: stops.contains)) && list.allSatisfy { stops.contains($0) || fillers.contains($0) }
    }

    // MARK: - Finished or not

    /// The sentence stops in the middle, so the wearer is only thinking.
    static func isUnfinished(_ sentence: String) -> Bool {
        let list = HeardText.words(sentence)
        guard let last = list.last else { return false }
        if openings.contains(list.joined(separator: " ")) { return true }
        let kinds = kinds(of: sentence)
        let (kind, before) = (kinds.last, kinds.dropLast().last)
        // "Who is it from" and "what are you looking at" are finished. "What is the price of" is not.
        if links.contains(last) { return !(asking.contains(list[0]) && list.count > 3 && (before == .pronoun || before == .verb) && !forms.contains(list[list.count - 2])) }
        if dangling.contains(last) { return true }
        // "What was the biggest" still wants its noun, and so does "show me all".
        guard list.count > 1 else { return false }
        let previous = list[list.count - 2]
        if ["last", "next", "top", "all"].contains(last) { return ["the", "me", "our", "my", "us"].contains(previous) }
        return kind == .adjective && (before == .determiner && !["this", "that", "these", "those"].contains(previous) || ["todays", "yesterdays"].contains(previous))
    }

    /// It may be all, but "the" before a stop is often heard as "that": "tell me about the... president".
    static func mayGoOn(_ sentence: String) -> Bool {
        let end = HeardText.words(sentence).suffix(2)
        return end.count == 2 && end.last == "that" && links.contains(end[end.startIndex])
    }

    /// Nouns, verbs and so on, as Apple's language tagger sees them.
    private static func kinds(of sentence: String) -> [NLTag] {
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = sentence
        let all = sentence.startIndex..<sentence.endIndex
        tagger.setLanguage(.english, range: all)
        return tagger.tags(in: all, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation, .joinContractions]).map { $0.0 ?? .otherWord }
    }

    /// Something has to follow this word.
    static func hangs(_ word: String) -> Bool { dangling.contains(word) || links.contains(word) }

    /// A sentence can go on with this word.
    static func goesOn(with word: String) -> Bool { links.contains(word) || additions.contains(word) }

    /// Nobody ends with these on purpose.
    private static let dangling: Set<String> = [
        "the", "a", "an", "and", "or", "but", "my", "our", "your", "their", "its", "if", "because", "than", "every", "versus", "compare",
        "what", "whats", "which", "who", "whos", "whose", "how", "hows", "when", "where", "wheres", "todays", "yesterdays", "tomorrows",
        "was", "were", "will", "would", "should", "could", "can", "um", "uh", "like", "also", "then", "we", "i",
    ]
    /// After these only a name or a thing can follow, and no question.
    private static let articles: Set<String> = ["the", "a", "an", "my", "our", "your", "their", "its", "every", "todays", "yesterdays", "tomorrows"]
    private static let links: Set<String> = ["of", "for", "to", "with", "from", "at", "about", "in", "on", "by", "between", "into", "per"]
    private static let asking: Set<String> = ["what", "whats", "who", "whos", "where", "which"]
    private static let forms: Set<String> = ["is", "are", "was", "were", "do", "does", "did"]
    /// The whole of what was said so far.
    private static let openings: Set<String> = [
        "tell me", "show me", "give me", "can you", "could you", "can you tell me", "can you show me", "what is", "what are", "who is", "who are", "where is", "when is",
        "how is", "how many", "how much", "what about", "how about", "i want", "i want to know", "i need", "do you", "is there", "are there", "is", "are", "please",
        "please show", "please tell", "show", "tell", "give", "find", "house",
    ]

    /// Two parts of one question, because the wearer stopped for a moment in the middle.
    /// - Parameter pause: From the end of the first to the start of the second.
    /// - Parameter isAnswered: Some of the answer was heard. Then "good" is about the answer. Before
    ///   that, a few words more are still about the question. Longer ones have to go on with it or
    ///   correct it, because people nearby talk too.
    static func belongsTogether(_ first: String, _ second: String, pause: TimeInterval, isAnswered: Bool) -> Bool {
        guard pause < 10, let end = HeardText.words(first).last, let start = HeardText.words(second).first else { return false }
        let isNewQuestion = Question.standsAlone(second)
        // "What is the... how many do we have": begun again, in other words.
        if isUnfinished(first) { return !isNewQuestion || !isAnswered && !articles.contains(end) }
        // "And who is the biggest customer" asks for both.
        if isNewQuestion { return !isAnswered && start == "and" }
        if !isAnswered { return HeardText.words(second).count <= 4 || goesOn(with: start) || isCorrection(second) }
        return details.contains(start) || links.contains(start) || goesOn(with: start) && pause < (mayGoOn(first) ? 6 : 3)
    }

    /// "I meant the blue one", said before there was an answer.
    private static func isCorrection(_ words: String) -> Bool {
        HeardText.words(withoutNods(words)).first.map { corrections.contains($0) || calls.contains($0) } ?? false
    }

    /// Neither asks nor wants anything, so while an answer is on its way it is no reason to drop that.
    static func isOnlyTalk(_ words: String) -> Bool {
        let list = HeardText.words(withoutNods(words)).drop { $0 == "please" }
        guard let first = list.first else { return true }
        return !Question.isAsking(words) && !calls.contains(first) && !requests.contains(first) && !(list.count <= 3 && isShortQuestion(words))
    }

    private static let corrections: Set<String> = ["actually", "meant", "mean", "instead", "rather", "make"]
    /// Claude can also do things, such as open a page of the ERP.
    private static let requests: Set<String> = [
        "open", "close", "go", "add", "create", "make", "new", "delete", "remove", "change", "update", "edit", "fill", "set", "save", "press", "click", "scroll", "send", "print",
        "find", "search", "look", "check", "list", "get", "take", "count", "calculate", "translate", "say", "read", "tell", "show", "give", "want", "need", "let",
    ]

    /// "Only cash" says more about a question, and nothing about its answer.
    private static let details: Set<String> = ["and", "or", "only", "since", "until", "before", "after", "during", "without", "including", "per", "as"]
    /// These can also begin something about the answer, such as "that is good".
    private static let additions: Set<String> = details.union([
        "but", "not", "this", "last", "next", "today", "yesterday", "tomorrow", "todays", "yesterdays", "that", "which", "who", "than",
    ])
}
