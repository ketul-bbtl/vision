#if DEBUG
import Foundation
import Synchronization

/// Answers web requests inside the app, so everything up to the real network code can be tried
/// and tested without a server.
nonisolated final class StandInServer: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable {
        var status = 200
        var type = "application/json"
        var headers: [String: String] = [:]
        /// Sent one after another, each after `delay`.
        var parts: [String]
        var delay: Duration = .zero
        /// How the connection ends, if not well.
        var breaks: URLError.Code?

        static func json(_ body: String, status: Int = 200, headers: [String: String] = [:]) -> Reply {
            Reply(status: status, headers: headers, parts: [body])
        }

        static func stream(_ events: [String], delay: Duration = .zero, breaks: URLError.Code? = nil) -> Reply {
            Reply(type: "text/event-stream", parts: events.map { "event: x\ndata: \($0)\n\n" }, delay: delay, breaks: breaks)
        }
    }

    typealias Answer = @Sendable (URLRequest, Data) -> Reply

    private static let answers = Mutex<[String: Answer]>([:])
    private static let name = "X-Stand-In"
    private let work = Mutex<Task<Void, Never>?>(nil)

    static func session(_ answer: @escaping Answer) -> URLSession {
        let id = UUID().uuidString
        answers.withLock { $0[id] = answer }
        let setup = URLSessionConfiguration.ephemeral
        setup.protocolClasses = [StandInServer.self]
        setup.httpAdditionalHeaders = [name: id]
        return URLSession(configuration: setup)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let request = request
        let answer = Self.answers.withLock { $0[request.value(forHTTPHeaderField: Self.name) ?? ""] }
        guard let reply = answer?(request, Self.body(of: request)), let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers.merging(["Content-Type": reply.type]) { $1 })
        else { return }
        let task = Task { @Sendable [self] in
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            for part in reply.parts {
                if reply.delay > .zero { try? await Task.sleep(for: reply.delay) }
                guard !Task.isCancelled else { return }
                client?.urlProtocol(self, didLoad: Data(part.utf8))
            }
            if let code = reply.breaks {
                client?.urlProtocol(self, didFailWithError: URLError(code))
            } else {
                client?.urlProtocolDidFinishLoading(self)
            }
        }
        work.withLock { $0 = task }
    }

    override func stopLoading() { work.withLock { $0?.cancel() } }

    private static func body(of request: URLRequest) -> Data {
        guard let stream = request.httpBodyStream else { return request.httpBody ?? Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        return data
    }
}

/// A make-believe Tessera for looking at the signed-in screens in the simulator.
///
///     xcrun simctl launch booted in.brainbean.vision -pretend-tessera [-signed-in] [-with-key]
///
/// The password "wrong" is refused, and a Claude key must begin with "good".
nonisolated enum PretendTessera {
    @MainActor static var session: Session? {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-pretend-tessera") else { return nil }
        let hasKey = Mutex(arguments.contains("-with-key"))
        let server = StandInServer.session { request, body in
            answer(request, String(decoding: body, as: UTF8.self), hasKey: hasKey)
        }
        let name = "in.brainbean.vision.pretend"
        let settings = UserDefaults(suiteName: name)!
        settings.removePersistentDomain(forName: name)
        let client = TesseraClient(base: URL(string: "https://pretend.invalid/api/v1/")!, session: server)
        let session = Session(client: client, settings: settings, vault: Vault(service: name))
        if arguments.contains("-signed-in") {
            Task {
                try? await session.signIn(erp: "erp.example.com", username: "priya@example.com", password: "right", device: "Simulator")
                if arguments.contains("-with-key") { session.agreeToClaude() }
            }
        }
        return session
    }

    private static func user(hasKey: Bool) -> String {
        """
        {"id":12,"username":"priya@example.com","name":"Priya","email":"priya@example.com","company_id":"7","has_claude_key":\(hasKey),\
        "claude_key_last4":\(hasKey ? "\"wxyz\"" : "null"),"erp":{"name":"Example ERP","base_url":"https://erp.example.com",\
        "lookups":["barcode","invoice"],"invoice_number_pattern":"INV-\\\\d{4}-\\\\d{3,6}"}}
        """
    }

    private static let records = [
        "8901234500019": #"{"type":"product","id":"512","barcode":"8901234500019","sku":"CE-15","name":"Copper elbow 15 mm","detail":null,"stock":"37.5000","unit":"kg","rack":"A-02","on_order":"20","price":null,"last_cost":"71.00","last_bought":"2026-12-01","supplier":"Example Metals","currency":"INR"}"#,
        "8901234500026": #"{"type":"product","id":"9","barcode":"8901234500026","sku":"PG-1","name":"Pressure gauge","detail":"0-10 bar","stock":"0.0000","unit":"pcs","rack":null,"on_order":null,"price":"95.50","last_cost":null,"last_bought":null,"supplier":null,"currency":"USD"}"#,
        "INV-2025-1042": #"{"type":"invoice","id":"88","number":"INV-2025-1042","supplier":"Example Metals","issued_on":"2026-12-01","due_on":"2026-12-31","purchase_order":"PO-118","tax":"180.00","total":"1180.00","paid":null,"currency":"INR","lines":[{"id":"301","name":"Copper elbow 15 mm","quantity":"10.0000","amount":"1000.00"}],"more_lines":true}"#,
    ]

    private static func answer(_ request: URLRequest, _ body: String, hasKey: borrowing Mutex<Bool>) -> StandInServer.Reply {
        let path = request.url?.path() ?? ""
        switch (request.httpMethod ?? "", path.replacingOccurrences(of: "/api/v1/", with: "")) {
        case ("POST", "auth/login"):
            if body.contains("wrong") { return .json(#"{"message":"The ERP address, user name or password is not right."}"#, status: 422) }
            return .json("{\"token\":\"pretend\",\"token_type\":\"Bearer\",\"expires_at\":null,\"user\":\(user(hasKey: hasKey.withLock { $0 }))}")
        case ("GET", "me"): return .json("{\"user\":\(user(hasKey: hasKey.withLock { $0 }))}")
        case ("PUT", "me/claude-key"):
            guard body.contains("good") else { return .json(#"{"message":"Claude didn’t accept this API key.","errors":{"api_key":["No."]}}"#, status: 422) }
            hasKey.withLock { $0 = true }
            return .json("{\"user\":\(user(hasKey: true))}")
        case ("DELETE", "me/claude-key"):
            hasKey.withLock { $0 = false }
            return .json("{\"user\":\(user(hasKey: false))}")
        case ("POST", "lookups"):
            let record = records.first { body.contains($0.key) }?.value
            return .json("{\"record\":\(record ?? "null"),\"matches\":\(record == nil ? 0 : body.contains("0026") ? 3 : 1)}")
        case ("POST", "conversations"): return .json(#"{"conversation":{"id":"01pretend"}}"#, status: 201)
        case ("GET", "conversations"): return .json(#"{"data":[],"meta":{"current_page":1,"last_page":1,"total":0}}"#)
        case ("POST", let path) where path.hasSuffix("cancel"): return .json(#"{"cancelled":true}"#)
        case ("POST", let path) where path.hasSuffix("messages") && body.localizedCaseInsensitiveContains("hello"):
            return .stream([#"{"type":"done","message_id":41,"text":"Hello Priya. I am well, thank you. What can I look up for you?"}"#], delay: .milliseconds(1500))
        // Long enough to speak over it.
        case ("POST", let path) where path.hasSuffix("messages") && body.localizedCaseInsensitiveContains("yesterday"):
            return .stream([#"{"type":"done","message_id":44,"text":"Yesterday's sales were 40,380 rupees from 15 orders. The biggest customer was Example Metals, with 9,100 rupees."}"#], delay: .milliseconds(1500))
        case ("POST", let path) where path.hasSuffix("messages") && body.localizedCaseInsensitiveContains("sale"):
            return .stream([#"{"type":"done","message_id":43,"text":"Today's sales are 45,230 rupees from 18 orders. The biggest order is 12,400 rupees, from Meridian Industrial Supplies. That is 12 percent more than yesterday. The most sold item is the ball valve 25 mm, with 40 pieces. Three invoices are still waiting to be paid."}"#], delay: .milliseconds(1500))
        case ("POST", let path) where path.hasSuffix("messages"):
            return .stream([
                #"{"type":"text_delta","text":"Let me look that up."}"#,
                #"{"type":"tool_start","name":"search_records"}"#,
                #"{"type":"tool_end","name":"search_records","rows":1,"failed":false}"#,
                #"{"type":"done","message_id":42,"text":"You last bought it on the 1st of December, at 71 rupees each."}"#,
            ], delay: .milliseconds(1500))
        default: return .json(#"{"message":"Done."}"#)
        }
    }
}
#endif
