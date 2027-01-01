import Foundation

/// The signed-in user, and what their ERP is set up for.
nonisolated struct TesseraUser: Codable, Sendable, Equatable {
    struct ERP: Codable, Sendable, Equatable {
        let name: String
        let baseUrl: String
        /// "barcode", "invoice", both or neither.
        let lookups: [String]
        let invoiceNumberPattern: String?
        /// Whether people can talk through LiveKit. Missing in sign-ins from before that, and then the
        /// saved sign-in must still be readable.
        var voice: Bool?
    }

    let id: Int
    let username: String
    let name: String?
    let email: String?
    let hasClaudeKey: Bool
    let claudeKeyLast4: String?
    let erp: ERP
}

/// A question on its way to Claude, by way of Tessera.
nonisolated struct ChatQuestion: Sendable, Equatable {
    struct Picture: Sendable, Equatable {
        let jpeg: Data
        /// Seconds since the camera began. Only stills from a short video carry one.
        var time: Double?
    }

    let text: String
    /// The code of the result on screen, so that "this" means something.
    var scan: ScanCode?
    var pictures: [Picture] = []
    /// The same for every try, so Tessera never answers one question twice.
    var id = UUID()
}

/// Lets the app into one LiveKit room, where the voice service waits.
nonisolated struct VoicePass: Decodable, Sendable {
    struct Session: Decodable, Sendable {
        let id: String
        let expiresAt: String
    }

    struct Conversation: Decodable, Sendable { let id: String }

    let session: Session
    let url: String
    let token: String
    let conversation: Conversation

    /// After this the voice service can ask nothing more.
    var end: Date? { try? Date(session.expiresAt, strategy: .iso8601) }
}

/// Every call the app makes to Tessera, the company's server. The full description is at
/// `/api/v1/openapi.yaml` on that server.
///
/// Nothing here is ever logged: the token, password, Claude key, questions and pictures are private.
nonisolated struct TesseraClient: Sendable {
    struct SignIn: Decodable, Sendable {
        let token: String
        let user: TesseraUser
    }

    struct Page: Decodable, Sendable {
        struct Item: Decodable, Sendable { let id: String }
        struct Meta: Decodable, Sendable { let total: Int }

        let data: [Item]
        let meta: Meta
    }

    let base: URL
    var token: String?
    var session: URLSession = .tessera
    /// Tessera no longer accepts the token. The message says why, if Tessera gave a reason.
    var onSignedOut: @Sendable (String?) -> Void = { _ in }

    /// The server's address from `Info.plist`. Only the host name is kept there, so that it can
    /// never be anything but `https`.
    static var address: URL {
        let host = Bundle.main.object(forInfoDictionaryKey: "TesseraHost") as? String ?? ""
        return URL(string: "https://\(host)/api/v1/")!
    }

    // MARK: - The user

    func signIn(erp: String, username: String, password: String, device: String) async throws -> SignIn {
        let body = ["erp_url": erp, "username": username, "password": password, "device_name": device]
        return try decode(await send("POST", "auth/login", json: body, showsMessage: true))
    }

    func signOut() async throws {
        _ = try await send("POST", "auth/logout")
    }

    func me() async throws -> TesseraUser {
        try user(from: await send("GET", "me"))
    }

    func saveClaudeKey(_ key: String) async throws -> TesseraUser {
        try user(from: await send("PUT", "me/claude-key", json: ["api_key": key], showsMessage: true))
    }

    func removeClaudeKey() async throws -> TesseraUser {
        try user(from: await send("DELETE", "me/claude-key"))
    }

    // MARK: - Records

    func lookUp(_ code: ScanCode) async throws -> Lookup {
        try decode(await send("POST", "lookups", json: code.sent))
    }

    // MARK: - Conversations

    func startConversation() async throws -> String {
        struct Reply: Decodable {
            struct Conversation: Decodable { let id: String }
            let conversation: Conversation
        }
        let reply: Reply = try decode(await send("POST", "conversations", json: ["style": "spoken"]))
        return reply.conversation.id
    }

    func conversations() async throws -> Page {
        try decode(await send("GET", "conversations?page=1"))
    }

    func deleteConversation(_ id: String) async throws {
        _ = try await send("DELETE", "conversations/\(id)")
    }

    /// Returns false when nothing was being answered.
    func cancelAnswer(in conversation: String) async throws -> Bool {
        struct Reply: Decodable { let cancelled: Bool }
        let reply: Reply = try decode(await send("POST", "conversations/\(conversation)/cancel"))
        return reply.cancelled
    }

    /// Goes on in `conversation`, or begins a new one.
    func startVoice(in conversation: String?) async throws -> VoicePass {
        try decode(await send("POST", "voice/sessions", json: conversation.map { ["conversation_id": $0] } ?? [:]))
    }

    func endVoice(_ session: String) async throws {
        _ = try await send("DELETE", "voice/sessions/\(session)")
    }

    /// Sends one question and returns the whole answer. `onChecking` is called when Claude
    /// starts to read the ERP.
    func ask(_ question: ChatQuestion, in conversation: String, onChecking: @Sendable () -> Void) async throws -> String {
        var request = try request("POST", "conversations/\(conversation)/messages")
        // Claude can read the ERP for minutes without a word.
        request.timeoutInterval = 330
        fill(&request, with: question)

        do {
            let (bytes, response) = try await session.bytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                var body = Data()
                for try await byte in bytes where body.count < 20_000 { body.append(byte) }
                throw problem(status, body, response)
            }
            // Each `data:` line holds one whole event with its own type, so the other lines can be skipped.
            for try await line in bytes.lines where line.hasPrefix("data:") {
                guard let event = try? Self.decoder.decode(Event.self, from: Data(line.dropFirst(5).utf8)) else { continue }
                switch event.type {
                case "tool_start": onChecking()
                case "done": return event.text ?? ""
                case "error": throw TesseraProblem(event: event.code, message: event.message)
                // `text_delta` can hold words like "Let me look that up", so it is never spoken.
                default: break
                }
            }
        } catch let error as URLError {
            throw Self.explain(error)
        }
        try Task.checkCancellation()
        throw TesseraProblem.lost
    }

    private struct Event: Decodable {
        let type: String
        let text: String?
        let code: String?
        let message: String?
    }

    private func fill(_ request: inout URLRequest, with question: ChatQuestion) {
        guard !question.pictures.isEmpty else {
            var body: [String: Any] = ["content": question.text, "client_id": question.id.uuidString, "stream": true]
            if let scan = question.scan { body["scan"] = scan.sent }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
            return
        }
        var form = FormUpload()
        form.add("content", question.text)
        form.add("client_id", question.id.uuidString)
        form.add("stream", "true")
        if let scan = question.scan {
            for (name, value) in scan.sent.sorted(by: { $0.key < $1.key }) { form.add("scan[\(name)]", value) }
        }
        for (index, picture) in question.pictures.enumerated() {
            form.add("photos[]", jpeg: picture.jpeg, name: "picture-\(index + 1).jpg")
        }
        for time in question.pictures.compactMap(\.time) {
            form.add("photo_times[]", String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), time))
        }
        request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = form.finished
    }

    // MARK: - Sending

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private func request(_ method: String, _ path: String) throws -> URLRequest {
        guard let url = URL(string: path, relativeTo: base) else { throw TesseraProblem(code: .other, message: "The app has a wrong address for Tessera.") }
        // A slow ERP can take 20 seconds or a little more.
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    private func send(_ method: String, _ path: String, json: [String: String]? = nil, showsMessage: Bool = false) async throws -> Data {
        var request = try request(method, path)
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else { throw problem(status, data, response, showsMessage: showsMessage) }
            return data
        } catch let error as URLError {
            throw Self.explain(error)
        }
    }

    private static func explain(_ error: URLError) -> any Error {
        error.code == .cancelled ? CancellationError() : TesseraProblem(error)
    }

    /// The one place that notices when a sign-in has ended, whatever the app was doing.
    private func problem(_ status: Int, _ body: Data, _ response: URLResponse, showsMessage: Bool = false) -> TesseraProblem {
        let wait = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
        let problem = TesseraProblem(status: status, body: body, retryAfter: wait, showsMessage: showsMessage)
        if token != nil, status == 401 || status == 403 { onSignedOut(problem.message) }
        return problem
    }

    private func decode<Reply: Decodable>(_ data: Data) throws -> Reply {
        do {
            return try Self.decoder.decode(Reply.self, from: data)
        } catch {
            throw TesseraProblem(code: .other, message: "Tessera gave an answer the app does not understand.")
        }
    }

    private func user(from data: Data) throws -> TesseraUser {
        struct Reply: Decodable { let user: TesseraUser }
        return try (decode(data) as Reply).user
    }
}

nonisolated extension URLSession {
    /// Keeps nothing on the phone: no cache and no cookies.
    static let tessera: URLSession = {
        let setup = URLSessionConfiguration.ephemeral
        setup.urlCache = nil
        setup.httpCookieStorage = nil
        setup.httpShouldSetCookies = false
        return URLSession(configuration: setup)
    }()
}

/// The body of a form upload with pictures.
nonisolated struct FormUpload {
    private let boundary = "lens-\(UUID().uuidString)"
    private var body = Data()

    var contentType: String { "multipart/form-data; boundary=\(boundary)" }
    var finished: Data { body + Data("--\(boundary)--\r\n".utf8) }

    mutating func add(_ field: String, _ value: String) {
        body += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(field)\"\r\n\r\n\(value)\r\n".utf8)
    }

    mutating func add(_ field: String, jpeg: Data, name: String) {
        body += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(field)\"; filename=\"\(name)\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8)
        body += jpeg
        body += Data("\r\n".utf8)
    }
}
