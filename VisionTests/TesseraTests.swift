import CoreImage
import Foundation
import ImageIO
import Synchronization
import Testing
@testable import VisionApp

private let base = URL(string: "https://tessera.test/api/v1/")!
private let userJSON = #"{"id":12,"username":"priya","name":null,"email":null,"company_id":"7","has_claude_key":false,"claude_key_last4":null,"erp":{"name":"Example ERP","base_url":"https://erp.example.com","lookups":["barcode"],"invoice_number_pattern":null},"new_field":1}"#
private let done = #"{"type":"done","message_id":42,"text":"At 71 rupees each."}"#

/// Everything the app sent, in order.
private final class Log: Sendable {
    struct Entry: Sendable {
        let method, path, body: String
        let headers: [String: String]
    }

    private let entries = Mutex<[Entry]>([])
    var all: [Entry] { entries.withLock { $0 } }
    var paths: [String] { all.map { "\($0.method) \($0.path)" } }

    func add(_ request: URLRequest, _ body: Data) -> Entry {
        let path = (request.url?.absoluteString ?? "").replacingOccurrences(of: base.absoluteString, with: "")
        let entry = Entry(method: request.httpMethod ?? "", path: path, body: String(decoding: body, as: UTF8.self), headers: request.allHTTPHeaderFields ?? [:])
        entries.withLock { $0.append(entry) }
        return entry
    }
}

private func client(_ log: Log = Log(), token: String? = "secret", _ answer: @escaping @Sendable (Log.Entry) -> StandInServer.Reply) -> TesseraClient {
    TesseraClient(base: base, token: token, session: StandInServer.session { answer(log.add($0, $1)) })
}

private let quick = TesseraChat.Pace(betweenRepeats: .milliseconds(30), repeatsFor: .milliseconds(400), afterBusy: .milliseconds(10))

/// Hands out answers to `messages` one after another. Everything else goes well.
private func chat(_ log: Log, _ answers: [StandInServer.Reply]) -> TesseraChat {
    let left = Mutex(answers)
    let started = Mutex(0)
    return TesseraChat(client: client(log) { entry in
        if entry.path.hasSuffix("/messages") { return left.withLock { $0.isEmpty ? .stream([done]) : $0.removeFirst() } }
        if entry.path.hasSuffix("/cancel") { return .json(#"{"cancelled":true}"#) }
        return .json("{\"conversation\":{\"id\":\"c\(started.withLock { $0 += 1; return $0 })\"}}", status: 201)
    }, pace: quick)
}

private func error(_ code: String) -> StandInServer.Reply {
    .stream([#"{"type":"error","code":"\#(code)","message":"Sorry about \#(code)."}"#])
}

@Suite struct TesseraClientTests {
    @Test func signsIn() async throws {
        let log = Log()
        let answer = try await client(log, token: nil) { _ in .json("{\"token\":\"abc\",\"token_type\":\"Bearer\",\"expires_at\":null,\"user\":\(userJSON)}") }
            .signIn(erp: "erp.example.com/login", username: "priya", password: "p\"w", device: "iPhone")
        #expect(answer.token == "abc")
        #expect(answer.user.erp.lookups == ["barcode"])
        #expect(answer.user.claudeKeyLast4 == nil)
        let sent = try #require(log.all.first)
        #expect(sent.path == "auth/login")
        #expect(sent.headers["Accept"] == "application/json")
        #expect(sent.headers["Authorization"] == nil)
        let body = try JSONDecoder().decode([String: String].self, from: Data(sent.body.utf8))
        #expect(body == ["erp_url": "erp.example.com/login", "username": "priya", "password": "p\"w", "device_name": "iPhone"])
    }

    @Test(arguments: [
        (422, #"{"message":"Not right."}"#, "Not right."),
        (403, #"{"message":"Blocked."}"#, "Blocked."),
        (503, #"{"message":"ERP is down."}"#, "ERP is down."),
        (429, #"{"message":"Too Many Attempts."}"#, "Too many tries. Wait 42 seconds."),
        (502, "<html>Bad gateway</html>", "Tessera has a problem. Try again in a minute."),
        (200, "<html>Welcome</html>", "Tessera gave an answer the app does not understand."),
    ])
    func explainsAFailedSignIn(status: Int, body: String, message: String) async {
        let ended = Mutex(false)
        var client = client(token: nil) { _ in .json(body, status: status, headers: ["Retry-After": "42"]) }
        client.onSignedOut = { _ in ended.withLock { $0 = true } }
        do {
            _ = try await client.signIn(erp: "a", username: "b", password: "c", device: "d")
            Issue.record("Should not work")
        } catch { #expect(error.localizedDescription == message) }
        #expect(!ended.withLock { $0 })
    }

    @Test func technicalMessagesAreNotShown() async {
        do {
            _ = try await client { _ in .json(#"{"message":"The value field is required.","errors":{"value":["x"]}}"#, status: 422) }.lookUp(.barcode("1"))
            Issue.record("Should not work")
        } catch { #expect(!error.localizedDescription.contains("field")) }
    }

    @Test(arguments: [(401, "Your sign-in has ended. Sign in again."), (403, "Blocked.")])
    func noticesWhenASignInHasEnded(status: Int, reason: String) async {
        let heard = Mutex<String?>(nil)
        var client = client { _ in .json(#"{"message":"Blocked."}"#, status: status) }
        client.onSignedOut = { text in heard.withLock { $0 = text } }
        _ = try? await client.lookUp(.barcode("1"))
        #expect(heard.withLock { $0 } == reason)
    }

    @Test func readsAProduct() async throws {
        let log = Log()
        let found = try await client(log) { _ in .json(#"{"record":{"type":"product","id":"512","barcode":"0012","sku":"CE-15","name":"Copper elbow","detail":"","stock":"37.5000","unit":"kg","rack":null,"on_order":"20","price":"95.00","last_cost":"abc","last_bought":"2026-12-01","supplier":"Example Metals","currency":"INR"},"matches":3}"#) }
            .lookUp(.barcode("0012"))
        #expect(found.matches == 3)
        guard case .product(let product) = found.record else { return #expect(Bool(false)) }
        #expect(product.stock == 37.5)
        #expect(product.price == 95)
        #expect(product.lastCost == nil)
        #expect(product.rack == nil)
        #expect(product.detail == nil)
        let day = Calendar.current.dateComponents([.year, .month, .day], from: try #require(product.lastBought))
        #expect(day.year == 2026 && day.month == 12 && day.day == 1)
        #expect(log.all.first?.headers["Authorization"] == "Bearer secret")
        #expect(try JSONDecoder().decode([String: String].self, from: Data(log.all[0].body.utf8)) == ["type": "barcode", "value": "0012"])
    }

    @Test func readsAnInvoiceWithGaps() async throws {
        let found = try await client { _ in .json(#"{"record":{"type":"invoice","id":"88","number":"INV-1","supplier":null,"issued_on":"0000-00-00","due_on":null,"purchase_order":null,"tax":null,"total":"1180.00","paid":"500.00","currency":null,"lines":[{"id":"301","name":null,"quantity":"2.5000","amount":null}],"more_lines":true},"matches":1}"#) }
            .lookUp(.invoice("INV-1"))
        guard case .invoice(let invoice) = found.record else { return #expect(Bool(false)) }
        #expect(invoice.balance == 680)
        #expect(invoice.issued == nil)
        #expect(invoice.standing(on: .now) == .unpaid)
        #expect(invoice.lines.first?.quantity == 2.5)
        #expect(invoice.hasMoreLines)
    }

    @Test func notFoundIsNoError() async throws {
        #expect(try await client { _ in .json(#"{"record":null,"matches":0}"#) }.lookUp(.barcode("1")).record == nil)
    }

    @Test func triesOnceMoreWhenTheERPIsBusy() async throws {
        let log = Log()
        let erp = TesseraERP(client: client(log) { _ in
            log.all.count == 1 ? .json(#"{"error":"erp_busy","message":"Busy."}"#, status: 503) : .json(#"{"record":null,"matches":0}"#)
        })
        #expect(try await erp.lookUp(.barcode("1")).record == nil)
        #expect(log.all.count == 2)
    }

    @Test func sendsPicturesAsAForm() async throws {
        let log = Log()
        let question = ChatQuestion(text: "Which box?", scan: .barcode("0012"), pictures: [.init(jpeg: Data("one".utf8), time: 0), .init(jpeg: Data("two".utf8), time: 1.256)])
        _ = try await client(log) { _ in .stream([done]) }.ask(question, in: "c1") {}
        let sent = try #require(log.all.first)
        #expect(sent.headers["Content-Type"]?.hasPrefix("multipart/form-data; boundary=") == true)
        #expect(sent.body.components(separatedBy: "name=\"photos[]\"; filename=\"picture-").count == 3)
        for part in ["name=\"content\"\r\n\r\nWhich box?\r\n", "name=\"scan[type]\"\r\n\r\nbarcode\r\n", "name=\"scan[value]\"\r\n\r\n0012\r\n", "name=\"photo_times[]\"\r\n\r\n0.00\r\n", "name=\"photo_times[]\"\r\n\r\n1.26\r\n", question.id.uuidString, "Content-Type: image/jpeg\r\n\r\ntwo\r\n"] {
            #expect(sent.body.contains(part), "\(part)")
        }
    }
}

@Suite struct TesseraChatTests {
    @Test func answersWithTheFinalTextOnly() async throws {
        let log = Log(), checks = Mutex(0)
        let chat = chat(log, [.stream([
            #"{"type":"text_delta","text":"Let me look that up."}"#, #"{"type":"tool_start","name":"x"}"#,
            #"{"type":"something_new"}"#, #"{"type":"tool_end","name":"x","rows":null,"failed":false}"#, done,
        ])])
        #expect(try await chat.ask(ChatQuestion(text: "When?", scan: .barcode("1"))) { checks.withLock { $0 += 1 } } == "At 71 rupees each.")
        #expect(checks.withLock { $0 } == 1)
        _ = try await chat.ask(ChatQuestion(text: "And who?")) {}
        #expect(log.paths == ["POST conversations", "POST conversations/c1/messages", "POST conversations/c1/messages"])
        #expect(log.all[0].body.contains("spoken"))
    }

    @Test func startsOverOnceWhenTheConversationIsFull() async throws {
        let log = Log()
        #expect(try await chat(log, [error("conversation_full")]).ask(ChatQuestion(text: "a")) {} == "At 71 rupees each.")
        #expect(log.paths == ["POST conversations", "POST conversations/c1/messages", "POST conversations", "POST conversations/c2/messages"])
    }

    @Test func startsOverWhenTheConversationIsGone() async throws {
        #expect(try await chat(Log(), [.json("<html>", status: 404)]).ask(ChatQuestion(text: "a")) {} == "At 71 rupees each.")
    }

    @Test(arguments: [URLError.Code?.none, .networkConnectionLost])
    func repeatsTheSameQuestionAfterALostConnection(breaks: URLError.Code?) async throws {
        let log = Log()
        let busy = StandInServer.Reply.json(#"{"error":"answer_in_progress","message":"Busy."}"#, status: 409)
        let answer = try await chat(log, [.stream([#"{"type":"tool_start","name":"x"}"#], breaks: breaks), busy]).ask(ChatQuestion(text: "a")) {}
        #expect(answer == "At 71 rupees each.")
        let asked = log.all.filter { $0.path.hasSuffix("messages") }
        #expect(asked.count == 3)
        let ids = try asked.map { try #require(try JSONSerialization.jsonObject(with: Data($0.body.utf8)) as? [String: Any])["client_id"] as? String }
        #expect(Set(ids).count == 1)
        // Waiting is right here. Cancelling would throw the answer away.
        #expect(!log.paths.contains { $0.hasSuffix("cancel") })
    }

    @Test func givesUpAfterAWhileAndCancelsBeforeTheNext() async throws {
        let log = Log()
        let chat = chat(log, Array(repeating: .stream([], breaks: .networkConnectionLost), count: 200))
        await #expect(throws: TesseraProblem.self) { try await chat.ask(ChatQuestion(text: "a")) {} }
        let tries = log.all.count
        _ = try? await chat.ask(ChatQuestion(text: "b")) {}
        #expect(log.paths[tries] == "POST conversations/c1/cancel")
    }

    @Test func saysAtOnceWhenThereIsNoInternet() async {
        let chat = TesseraChat(client: client { _ in StandInServer.Reply(parts: [], breaks: .notConnectedToInternet) }, pace: quick)
        await #expect(throws: TesseraProblem.offline) { try await chat.ask(ChatQuestion(text: "a")) {} }
    }

    /// The cancel must reach Tessera before the next question does.
    @Test func aDroppedQuestionIsCancelledFirst() async throws {
        let log = Log()
        let chat = chat(log, [.stream([#"{"type":"tool_start","name":"x"}"#, done], delay: .seconds(5))])
        let first = Task { try await chat.ask(ChatQuestion(text: "first")) {} }
        while !log.paths.contains("POST conversations/c1/messages") { try await Task.sleep(for: .milliseconds(5)) }
        first.cancel()
        #expect(try await chat.ask(ChatQuestion(text: "second")) {} == "At 71 rupees each.")
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(log.paths == ["POST conversations", "POST conversations/c1/messages", "POST conversations/c1/cancel", "POST conversations/c1/messages"])
    }

    @Test func aDropWithoutANextQuestionIsCancelledToo() async throws {
        let log = Log()
        let chat = chat(log, [.stream([done], delay: .seconds(5))])
        let first = Task { try await chat.ask(ChatQuestion(text: "first")) {} }
        while !log.paths.contains("POST conversations/c1/messages") { try await Task.sleep(for: .milliseconds(5)) }
        first.cancel()
        for _ in 0..<200 where !log.paths.contains("POST conversations/c1/cancel") { try await Task.sleep(for: .milliseconds(5)) }
        #expect(log.paths.last == "POST conversations/c1/cancel")
    }

    @Test func cancelsAgainWhenTheConversationIsStillBusy() async throws {
        let log = Log()
        #expect(try await chat(log, [error("answer_in_progress")]).ask(ChatQuestion(text: "a")) {} == "At 71 rupees each.")
        #expect(log.paths == ["POST conversations", "POST conversations/c1/messages", "POST conversations/c1/cancel", "POST conversations/c1/messages"])
    }

    @Test(arguments: ["no_claude_key", "key_rejected", "rate_limited", "refused", "busy", "unreachable", "failed", "client_id_used"])
    func passesOnWhatTesseraSays(code: String) async {
        await #expect(throws: TesseraProblem(code: TesseraProblem.Code(rawValue: code)!, message: "Sorry about \(code).")) {
            try await chat(Log(), [error(code)]).ask(ChatQuestion(text: "a")) {}
        }
    }

    private static let pass = #"{"session":{"id":"voice-1","expires_at":"2027-01-02T10:05:00+00:00"},"url":"wss://x.livekit.cloud","token":"jwt","conversation":{"id":"CONVERSATION"}}"#

    @Test func theVoiceServiceGoesOnInTheSameConversation() async throws {
        let log = Log()
        let chat = TesseraChat(client: client(log) { entry in
            if entry.path == "voice/sessions" { return .json(Self.pass.replacingOccurrences(of: "CONVERSATION", with: entry.body.contains("c1") ? "c1" : "c2"), status: 201) }
            return entry.path.hasSuffix("/messages") ? .stream([done]) : .json(#"{"conversation":{"id":"c1"}}"#, status: 201)
        }, pace: quick)
        _ = try await chat.ask(ChatQuestion(text: "One"), onChecking: {})
        let pass = try await chat.startVoice()
        #expect(pass.conversation.id == "c1" && pass.token == "jwt")
        #expect(pass.end == Date(timeIntervalSince1970: 1_798_884_300))
        #expect(log.all.last?.body == #"{"conversation_id":"c1"}"#)
        _ = try await chat.ask(ChatQuestion(text: "Two"), onChecking: {})
        #expect(log.paths.last == "POST conversations/c1/messages")
    }

    @Test func voiceBeginsANewConversationWhenTheLastOneIsGone() async throws {
        let log = Log()
        let chat = TesseraChat(client: client(log) { entry in
            if entry.path == "voice/sessions" {
                return entry.body.contains("c1") ? .json(#"{"message":"Not found."}"#, status: 404) : .json(Self.pass.replacingOccurrences(of: "CONVERSATION", with: "c2"), status: 201)
            }
            return entry.path.hasSuffix("/messages") ? .stream([done]) : .json(#"{"conversation":{"id":"c1"}}"#, status: 201)
        }, pace: quick)
        _ = try await chat.ask(ChatQuestion(text: "One"), onChecking: {})
        #expect(try await chat.startVoice().conversation.id == "c2")
        _ = try await chat.ask(ChatQuestion(text: "Two"), onChecking: {})
        #expect(log.paths.last == "POST conversations/c2/messages")
    }

    /// The sign-in stays, so the phone's own voice can take over.
    @Test(arguments: [("voice_off", TesseraProblem.Code.voiceOff), ("voice_not_set_up", .voiceNotSetUp)])
    func saysWhyVoiceCannotStart(code: String, problem: TesseraProblem.Code) async {
        let chat = TesseraChat(client: client { _ in .json("{\"error\":\"\(code)\",\"message\":\"No voice.\"}", status: 409) }, pace: quick)
        await #expect(throws: TesseraProblem(code: problem, message: "No voice.")) { try await chat.startVoice() }
    }

    @Test func suggestsTheCreditAfterTwoFailures() async {
        let chat = chat(Log(), [error("failed"), error("failed")])
        _ = try? await chat.ask(ChatQuestion(text: "a")) {}
        do {
            _ = try await chat.ask(ChatQuestion(text: "b")) {}
            Issue.record("Should not work")
        } catch { #expect(error.localizedDescription.contains("credit")) }
    }
}

@MainActor @Suite(.serialized) struct SessionTests {
    private func session(_ answer: @escaping @Sendable (Log.Entry) -> StandInServer.Reply) -> (Session, UserDefaults, Vault) {
        let name = "tests-\(UUID().uuidString)"
        let settings = UserDefaults(suiteName: name)!, vault = Vault(service: name)
        return (Session(client: client(token: nil, answer), settings: settings, vault: vault), settings, vault)
    }

    private func answer(_ entry: Log.Entry) -> StandInServer.Reply {
        entry.path == "auth/login" ? .json("{\"token\":\"abc\",\"user\":\(userJSON)}") : .json("{\"user\":\(userJSON)}")
    }

    @Test func staysSignedInAfterARestart() async throws {
        let (session, settings, vault) = session { $0.path == "auth/login" ? .json("{\"token\":\"abc\",\"user\":\(userJSON)}") : .json("{}") }
        defer { vault.remove() }
        #expect(session.state == .signedOut)
        try await session.signIn(erp: "erp", username: "priya", password: "right-horse", device: "x")
        let again = Session(client: client { _ in .json("{}") }, settings: settings, vault: vault)
        #expect(again.user?.erp.name == "Example ERP")
        #expect(again.rules == ScanRules(barcodes: true, invoices: nil))
        #expect(again.lastUsername == "priya")
        #expect(!"\(settings.dictionaryRepresentation())".contains("right-horse"))

        again.signOut()
        #expect(again.state == .signedOut)
        #expect(vault.saved == nil)
    }

    @Test func aRefusedTokenEndsTheSignIn() async throws {
        let (session, _, vault) = session { $0.path == "auth/login" ? .json("{\"token\":\"abc\",\"user\":\(userJSON)}") : .json(#"{"message":"Blocked."}"#, status: 403) }
        defer { vault.remove() }
        try await session.signIn(erp: "erp", username: "priya", password: "p", device: "x")
        var ended = 0
        session.onEnd = { ended += 1 }
        await session.refresh()
        for _ in 0..<100 where session.user != nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(session.state == .signedOut)
        #expect(session.farewell == "Blocked.")
        #expect(ended == 1)
        #expect(vault.saved == nil)
    }

    @Test func claudeNeedsAKeyAndPermission() async throws {
        let withKey = userJSON.replacingOccurrences(of: "\"has_claude_key\":false", with: "\"has_claude_key\":true")
        let (session, _, vault) = session { entry in
            switch entry.path {
            case "auth/login": .json("{\"token\":\"abc\",\"user\":\(withKey)}")
            default: .json("{\"user\":\(userJSON)}")
            }
        }
        defer { vault.remove() }
        try await session.signIn(erp: "erp", username: "priya", password: "p", device: "x")
        #expect(!session.isClaudeReady)
        session.agreeToClaude()
        #expect(session.isClaudeReady)
        try await session.removeClaudeKey()
        #expect(!session.isClaudeReady && !session.hasAgreedToClaude)
    }

    /// The voice leaves the phone, so the user is asked first, and again after someone else's sign-in.
    @Test func liveVoiceNeedsTheERPAndTheUsersChoice() async throws {
        let withVoice = userJSON.replacingOccurrences(of: "\"has_claude_key\":false", with: "\"has_claude_key\":true")
            .replacingOccurrences(of: "\"invoice_number_pattern\":null", with: "\"invoice_number_pattern\":null,\"voice\":true")
        let (session, settings, vault) = session { $0.path == "auth/login" ? .json("{\"token\":\"abc\",\"user\":\(withVoice)}") : .json("{}") }
        try await session.signIn(erp: "erp.example.com", username: "priya", password: "right", device: "iPhone")
        #expect(!session.offersLiveVoice)
        session.agreeToClaude()
        #expect(session.offersLiveVoice && session.usesLiveVoice == nil)
        session.useLiveVoice(true)
        #expect(Session(client: client { _ in .json("{}") }, settings: settings, vault: vault).usesLiveVoice == true)
        session.signOut()
        #expect(session.usesLiveVoice == nil && !session.offersLiveVoice)
    }

    @Test func deletesEveryConversation() async throws {
        let left = Mutex((1...25).map { "c\($0)" })
        let (session, _, vault) = session { entry in
            if entry.path == "auth/login" { return .json("{\"token\":\"abc\",\"user\":\(userJSON)}") }
            if entry.method == "DELETE" {
                left.withLock { $0.removeAll { entry.path.hasSuffix("/\($0)") } }
                return .json("{}")
            }
            return left.withLock { left in
                .json("{\"data\":[\(left.prefix(20).map { "{\"id\":\"\($0)\"}" }.joined(separator: ","))],\"meta\":{\"total\":\(left.count)}}")
            }
        }
        defer { vault.remove() }
        try await session.signIn(erp: "erp", username: "priya", password: "p", device: "x")
        var last = (0, 0)
        try await session.deleteQuestions { last = ($0, $1) }
        #expect(left.withLock { $0.isEmpty })
        #expect(last == (25, 25))
    }

    @Test func theAppHasAnAddress() {
        #expect(TesseraClient.address.absoluteString == "https://tessera.brainbean.ai/api/v1/")
    }
}

@Suite struct PictureTests {
    /// A place in a picture must not leave the phone.
    @Test func picturesCarryNoPlaceAndFit() throws {
        let place: [String: Any] = [kCGImagePropertyGPSDictionary as String: [kCGImagePropertyGPSLatitude as String: 23.02, kCGImagePropertyGPSLatitudeRef as String: "N"]]
        let noise = try #require(CIFilter(name: "CIRandomGenerator")?.outputImage).cropped(to: CGRect(x: 0, y: 0, width: 1440, height: 2560)).settingProperties(place)
        let jpeg = try #require(VideoOutput.jpeg(of: noise))
        #expect(jpeg.count < 1536 * 1024)
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let notes = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        #expect(notes[kCGImagePropertyGPSDictionary as String] == nil)
        #expect((notes[kCGImagePropertyPixelHeight as String] as? Int ?? 0) <= 1280)
    }
}
