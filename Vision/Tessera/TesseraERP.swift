import Foundation

/// The company's real ERP, read through Tessera.
nonisolated struct TesseraERP: ERPService {
    let client: TesseraClient
    private let chat: TesseraChat

    init(client: TesseraClient) {
        self.client = client
        chat = TesseraChat(client: client)
    }

    func lookUp(_ code: ScanCode) async throws -> Lookup {
        do {
            return try await client.lookUp(code)
        } catch let problem as TesseraProblem where problem.code == .erpBusy {
            // Too many people are reading the ERP at once. It usually passes.
            try await Task.sleep(for: .seconds(3))
            return try await client.lookUp(code)
        }
    }

    func ask(_ question: ChatQuestion, onChecking: @escaping @Sendable () -> Void) async throws -> String {
        try await chat.ask(question, onChecking: onChecking)
    }

    func endConversation() async {
        await chat.startOver()
    }

    func startVoice() async throws -> VoicePass {
        try await chat.startVoice()
    }

    func endVoice(_ session: String) async {
        try? await client.endVoice(session)
    }
}

/// One conversation at Tessera, which answers one question at a time.
///
/// Closing the connection does not stop an answer. So when the task that waits for one is
/// cancelled, this tells Tessera too, and the next question waits until that is done.
actor TesseraChat {
    /// Waits, shorter in tests.
    struct Pace: Sendable {
        var betweenRepeats: Duration = .seconds(10)
        var repeatsFor: Duration = .seconds(60)
        var afterBusy: Duration = .milliseconds(400)
    }

    private struct Open {
        let question: UUID
        let conversation: String
    }

    private let client: TesseraClient
    private let pace: Pace
    private var conversation: String?
    /// The question Tessera may be working on.
    private var open: Open?
    private var dropping: Task<Void, Never>?
    private var failures = 0

    init(client: TesseraClient, pace: Pace = Pace()) {
        self.client = client
        self.pace = pace
    }

    func ask(_ question: ChatQuestion, onChecking: @escaping @Sendable () -> Void) async throws -> String {
        try await withTaskCancellationHandler {
            await dropOpenQuestion()
            try Task.checkCancellation()
            return try await answer(to: question, onChecking: onChecking)
        } onCancel: {
            // In a task of its own, because this one can no longer send anything.
            Task { await self.drop(question.id) }
        }
    }

    /// The next question begins a new conversation.
    func startOver() async {
        await dropOpenQuestion()
        conversation = nil
        failures = 0
    }

    /// The voice service goes on in the same conversation, and the phone's own voice after it.
    func startVoice() async throws -> VoicePass {
        await dropOpenQuestion()
        let pass: VoicePass
        do {
            pass = try await client.startVoice(in: conversation)
        } catch let problem as TesseraProblem where problem.code == .notFound && conversation != nil {
            // Deleted in the meantime.
            pass = try await client.startVoice(in: nil)
        }
        conversation = pass.conversation.id
        return pass
    }

    // MARK: - Asking

    private func answer(to question: ChatQuestion, onChecking: @escaping @Sendable () -> Void) async throws -> String {
        var hasStartedOver = false
        var busyTries = 0
        var giveUp: ContinuousClock.Instant?

        while true {
            let place = try await currentConversation()
            try Task.checkCancellation()
            open = Open(question: question.id, conversation: place)
            do {
                let text = try await client.ask(question, in: place, onChecking: onChecking)
                close(question.id)
                failures = 0
                return text
            } catch let problem as TesseraProblem {
                switch problem.code {
                case .conversationFull, .notFound:
                    guard !hasStartedOver else { throw settle(problem, for: question.id) }
                    hasStartedOver = true
                    close(question.id)
                    conversation = nil

                // An earlier question was cancelled just before it arrived.
                case .answerInProgress where giveUp == nil && busyTries < 3:
                    busyTries += 1
                    _ = try? await client.cancelAnswer(in: place)
                    try await Task.sleep(for: pace.afterBusy)

                // The same id gets the answer that was missed, and Claude is not asked twice.
                case .lost, .answerInProgress,
                     .offline where giveUp != nil,
                     .tooMany where giveUp != nil:
                    let limit = giveUp ?? .now + pace.repeatsFor
                    giveUp = limit
                    guard .now < limit else {
                        throw TesseraProblem(code: .lost, message: "I could not get the answer. Check the connection and ask again.")
                    }
                    try await Task.sleep(for: pace.betweenRepeats)

                default: throw settle(problem, for: question.id)
                }
            }
        }
    }

    private func currentConversation() async throws -> String {
        if let conversation { return conversation }
        let new = try await client.startConversation()
        conversation = new
        return new
    }

    /// Notes what an unanswered question leaves behind, and adds advice when it keeps happening.
    private func settle(_ problem: TesseraProblem, for question: UUID) -> TesseraProblem {
        if !problem.leavesQuestionOpen { close(question) }
        failures = problem.code == .failed ? failures + 1 : 0
        guard failures > 1 else { return problem }
        return TesseraProblem(code: .failed, message: problem.message + " If this goes on, check that the Claude account has credit.")
    }

    private func close(_ question: UUID) {
        if open?.question == question { open = nil }
    }

    // MARK: - Dropping

    private func drop(_ question: UUID) async {
        guard open?.question == question else { return }
        await dropOpenQuestion()
    }

    /// Returns once the conversation is free, or cannot be reached.
    private func dropOpenQuestion() async {
        if let dropped = open {
            open = nil
            let client = client, last = dropping
            dropping = Task {
                await last?.value
                _ = try? await client.cancelAnswer(in: dropped.conversation)
            }
        }
        await dropping?.value
    }
}
