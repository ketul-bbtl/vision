import Foundation
import Synchronization
import Testing
@testable import VisionApp

@Suite struct ClaudeTests {
    private let valve = ERPRecord.product(SampleERP.products[0])

    private func claude(_ status: Int, _ body: String, seen: @escaping @Sendable (URLRequest) -> Void = { _ in }) -> ClaudeDirect {
        ClaudeDirect(key: "not-a-real-key") { request in
            seen(request)
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    @Test func sendsTheRecordThePictureAndTheQuestion() async throws {
        let sent = Mutex<URLRequest?>(nil)
        let reply = #"{"content":[{"type":"thinking","thinking":""},{"type":"text","text":"It looks fine. "}],"stop_reason":"end_turn"}"#
        let answer = try await claude(200, reply) { request in sent.withLock { $0 = request } }
            .ask("is it damaged", about: valve, picture: Data([1, 2, 3]))
        #expect(answer == "It looks fine.")

        let request = try #require(sent.withLock { $0 })
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "not-a-real-key")
        let body = try #require(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
        #expect(body["model"] as? String == "claude-opus-5-5")
        let content = try #require((body["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])
        #expect(content.map { $0["type"] as? String } == ["image", "text"])
        let text = try #require(content.last?["text"] as? String)
        #expect(text.contains("In stock: 164 pcs"))
        #expect(text.contains("Selling price: 780 rupees"))
        #expect(text.hasSuffix("Question: is it damaged"))
    }

    @Test(arguments: [
        (401, #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#, "Claude did not accept the key."),
        (400, #"{"type":"error","error":{"type":"invalid_request_error","message":"Your credit balance is too low"}}"#, "The Claude account has no credit left."),
        (529, "", "Claude is busy. Ask again in a moment."),
        (200, #"{"content":[],"stop_reason":"refusal"}"#, "Claude can't help with that question."),
    ])
    func explainsWhatWentWrong(status: Int, body: String, message: String) async {
        await #expect(throws: ClaudeDirect.Problem(message: message)) {
            try await claude(status, body).ask("is it damaged", about: nil, picture: nil)
        }
    }
}
