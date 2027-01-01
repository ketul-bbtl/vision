import Foundation

/// Something went wrong at Tessera or on the way there, in words ready to be shown or spoken.
nonisolated struct TesseraProblem: LocalizedError, Equatable {
    enum Code: String {
        // Tessera's own codes.
        case lookupNotSetUp = "lookup_not_set_up"
        case erpUnavailable = "erp_unavailable"
        case erpBusy = "erp_busy"
        case noClaudeKey = "no_claude_key"
        case keyRejected = "key_rejected"
        case conversationFull = "conversation_full"
        case answerInProgress = "answer_in_progress"
        case cancelled
        case clientIDUsed = "client_id_used"
        case rateLimited = "rate_limited"
        case refused, busy, unreachable, failed
        case voiceOff = "voice_off"
        case voiceNotSetUp = "voice_not_set_up"

        // What the app finds out itself.
        /// Nothing was sent, because there is no way to the server.
        case offline
        /// The connection broke, so nobody knows whether the request arrived.
        case lost
        case signedOut
        case notFound
        case tooLarge
        case tooMany
        case server
        case other
    }

    let code: Code
    let message: String
    /// How long Tessera asks the app to wait.
    var retryAfter: Int?

    var errorDescription: String? { message }

    static let offline = TesseraProblem(code: .offline, message: "There is no internet connection.")
    static let lost = TesseraProblem(code: .lost, message: "The connection to Tessera was lost. Try again.")

    /// Whether Tessera may still be working on a question that ended this way.
    var leavesQuestionOpen: Bool {
        switch code {
        case .lost, .server, .answerInProgress: true
        default: false
        }
    }
}

nonisolated extension TesseraProblem {
    private struct Body: Decodable {
        let error: String?
        let message: String?
    }

    /// Reads an answer that is not a success. The body can be HTML from the web server, so
    /// nothing here depends on it. `showsMessage` is for the calls whose messages are written
    /// for people even without a code: sign-in and the Claude key.
    init(status: Int, body: Data, retryAfter: Int?, showsMessage: Bool) {
        let body = try? JSONDecoder().decode(Body.self, from: body)
        if let code = body?.error {
            self.init(code: Code(rawValue: code) ?? .other, message: body?.message ?? Self.words(for: status), retryAfter: retryAfter)
            return
        }
        let code: Code = switch status {
        case 401, 403: .signedOut
        case 404: .notFound
        case 413: .tooLarge
        case 429: .tooMany
        case 500...: .server
        default: .other
        }
        var message = Self.words(for: status, retryAfter: retryAfter)
        if status == 403 || showsMessage && [422, 503].contains(status), let theirs = body?.message { message = theirs }
        self.init(code: code, message: message, retryAfter: retryAfter)
    }

    init(event code: String?, message: String?) {
        self.init(code: code.flatMap(Code.init) ?? .other, message: message ?? "No answer came back. Ask again.")
    }

    init(_ error: URLError) {
        self = switch error.code {
        case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff: .offline
        case .timedOut: TesseraProblem(code: .lost, message: "Tessera took too long to answer. Try again.")
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
            TesseraProblem(code: .offline, message: "This network does not allow a safe connection to Tessera.")
        default: .lost
        }
    }

    private static func words(for status: Int, retryAfter: Int? = nil) -> String {
        switch status {
        case 401: "Your sign-in has ended. Sign in again."
        case 403: "This account can no longer use the app."
        case 404: "Tessera could not find that."
        case 413: "The picture is too large to send."
        case 429:
            if let retryAfter, retryAfter > 1 { "Too many tries. Wait \(retryAfter) seconds." } else { "Too many tries. Wait a moment." }
        case 500...: "Tessera has a problem. Try again in a minute."
        default: "Tessera did not understand the app. Error \(status)."
        }
    }
}
