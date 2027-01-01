import Foundation

/// Whose turn it is. Decides what the app does when the wearer speaks: be quiet, go on or answer.
nonisolated struct Conversation {
    /// What the app was doing when the wearer began.
    enum App {
        case quiet
        /// The answer is on its way, or has only just begun.
        case working
        /// Some of the answer was heard, and it goes on or has just ended.
        case speaking
    }

    enum Step: Equatable {
        /// Be quiet at once, but keep the place.
        case hold
        /// It was nothing, only "okay", or talk that was not for the app.
        case carryOn
        /// The wearer said "stop", so there is nothing to answer.
        case beQuiet
        case answer(String)
    }

    /// The question so far, while it is being asked.
    private(set) var heard = ""
    /// Someone speaks, perhaps without any words yet. Until that is clear the app says nothing.
    private(set) var isWaiting = false

    private var app = App.quiet
    /// The last question, when it ended and when the wearer spoke again. Someone who stops for a
    /// moment in the middle of a question has not asked two.
    private var question: String?
    private var askedAt = Date.distantPast
    private var spokeAgainAt = Date.distantPast

    mutating func hear(_ event: Listener.Event, while app: App, at now: Date = .now) -> Step {
        if !isWaiting {
            self.app = app
            spokeAgainAt = now
        }
        switch event {
        case .voice:
            isWaiting = true
            return .hold
        case .hearing(let words) where !words.isEmpty:
            isWaiting = true
            heard = whole(words)
            return .hold
        case .hearing, .stopped:
            end()
            return .carryOn
        case .question(let words):
            end()
            // "Okay, take your time."
            if self.app == .working, TurnTaking.isOnlyNod(words) { return .carryOn }
            if self.app != .quiet, TurnTaking.isOnlyStop(words) {
                question = nil
                return .beQuiet
            }
            // The first question keeps its answer, which is on its way already.
            if self.app == .working, question != nil, !goesOn(with: words), TurnTaking.isOnlyTalk(words) { return .carryOn }
            let all = whole(words)
            question = all
            askedAt = now
            return .answer(all)
        }
    }

    /// Nothing said from now on belongs to what was said before.
    mutating func startOver() {
        end()
        question = nil
    }

    private mutating func end() {
        isWaiting = false
        heard = ""
    }

    /// With the first part of the question, if this is the second.
    private func whole(_ words: String) -> String {
        guard let question, goesOn(with: words) else { return words }
        return HeardText.joined(question, words)
    }

    /// Whether these words are more of the last question.
    private func goesOn(with words: String) -> Bool {
        guard let question else { return false }
        return TurnTaking.belongsTogether(question, words, pause: spokeAgainAt.timeIntervalSince(askedAt), isAnswered: app != .working)
    }
}
