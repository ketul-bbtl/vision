import Foundation

/// What goes with a question to the voice service.
nonisolated struct LiveContext: Sendable, Equatable {
    /// Read from the record on screen, so Claude is not needed.
    var answer: String?
    var scan: ScanCode?
    var pictures: [ChatQuestion.Picture] = []
}

/// What is on screen while the wearer talks with the voice service. `LiveVoice` brings the news.
nonisolated struct LiveTalk {
    enum Turn: Equatable {
        case listening
        /// The answer is on its way.
        case working
        case speaking
    }

    enum Ending: Equatable {
        /// The voice service has closed the call: nobody spoke, or Tessera has ended the session.
        case closed
        /// The connection broke, or the voice service is gone.
        case lost
    }

    enum Event: Sendable, Equatable {
        /// Some of what the wearer says.
        case hearing(String, part: String, isFinal: Bool)
        /// Some of what the voice service says. The same part comes again with more words.
        case saying(String, part: String)
        case turn(Turn)
        case ended(Ending)
    }

    private struct Part: Equatable {
        let id: String
        var text: String
    }

    /// The voice service says it while it waits, so it is no answer.
    private static let waiting = "let me check"
    /// It closes the call after five minutes without a word. A little less, because its clock and
    /// this one do not begin at the same moment.
    private static let silence: TimeInterval = 4.5 * 60

    private(set) var turn = Turn.listening
    private(set) var question: String?
    private var heardParts: [Part] = []
    private var answerParts: [Part] = []
    /// Parts of questions that were asked already. Their last words can come late.
    private var asked: Set<String> = []
    private var lastWord: Date

    init(at now: Date = .now) { lastWord = now }

    /// What the wearer is saying now. It stays until the voice service asks for the context of it.
    var heard: String { Self.joined(heardParts) }

    /// `nil` while there is no word of it yet.
    var answer: String? {
        let text = Self.joined(answerParts.filter { HeardText.words($0.text).joined(separator: " ") != Self.waiting })
        return text.isEmpty ? nil : text
    }

    var exchange: Exchange? { question.map { Exchange(question: $0, answer: answer) } }

    /// Nobody is speaking, and nobody waits for anything.
    var isIdle: Bool { turn == .listening && heardParts.isEmpty && (question == nil || answer != nil) }

    /// Long enough for the voice service to have closed the call because of it.
    func wasSilent(at now: Date = .now) -> Bool { now.timeIntervalSince(lastWord) >= Self.silence }

    /// The wearer has finished a question.
    mutating func asks(_ text: String, at now: Date = .now) {
        question = text
        asked.formUnion(heardParts.map(\.id))
        heardParts = []
        answerParts = []
        lastWord = now
    }

    /// What is said from now on is not the answer to a question.
    mutating func forget() {
        question = nil
        answerParts = []
    }

    /// Nothing came of these words.
    mutating func forgetHeard() { heardParts = [] }

    mutating func take(_ event: Event, at now: Date = .now) {
        switch event {
        case .hearing(let text, let part, _):
            lastWord = now
            if !asked.contains(part) { Self.put(text, part, in: &heardParts) }
        case .saying(let text, let part):
            // Otherwise it is the result of a scan, which has a card of its own.
            if question != nil { Self.put(text, part, in: &answerParts) }
        case .turn(let turn):
            self.turn = turn
        case .ended:
            turn = .listening
            heardParts = []
        }
    }

    private static func put(_ text: String, _ id: String, in parts: inout [Part]) {
        if let index = parts.firstIndex(where: { $0.id == id }) { parts[index].text = text } else { parts.append(Part(id: id, text: text)) }
    }

    private static func joined(_ parts: [Part]) -> String {
        parts.map(\.text.trimmed).filter { !$0.isEmpty }.joined(separator: " ")
    }
}
