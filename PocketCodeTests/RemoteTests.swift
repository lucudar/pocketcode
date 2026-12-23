import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import PocketCode

final class RemoteTests: XCTestCase {
    @MainActor
    func testNewAssistantDoesNotAcknowledgePendingUser() async throws {
        let model = try makeModel()
        model.messages = [user("old-user"), user("local-pending")]
        try await reload(model, entries: [
            entry("old-user", role: "user"), entry("new-assistant", role: "assistant")
        ])
        XCTAssertEqual(model.messages.map(\.id), ["old-user", "new-assistant", "local-pending"])
    }

    @MainActor
    func testNewServerUserAcknowledgesPendingEvenWhenTranscriptCountDoesNotGrow() async throws {
        let model = try makeModel()
        model.messages = [
            user("old-user"), ChatMessage(id: "removed-assistant", role: .assistant),
            user("local-accepted-user")
        ]
        try await reload(model, entries: [
            entry("old-user", role: "user"), entry("accepted-user", role: "user")
        ])
        XCTAssertEqual(model.messages.map(\.id), ["old-user", "accepted-user"])
    }

    @MainActor
    func testUnchangedHistoryPreservesPendingUser() async throws {
        let model = try makeModel()
        model.messages = [user("old-user"), user("local-pending")]
        try await reload(model, entries: [entry("old-user", role: "user")])
        XCTAssertEqual(model.messages.map(\.id), ["old-user", "local-pending"])
    }

    @MainActor
    func testGrowingHistoryWithNewUserAcknowledgesPending() async throws {
        let model = try makeModel()
        model.messages = [user("old-user"), user("local-accepted-user")]
        try await reload(model, entries: [
            entry("old-user", role: "user"), entry("accepted-user", role: "user"),
            entry("reply", role: "assistant")
        ])
        XCTAssertEqual(model.messages.map(\.id), ["old-user", "accepted-user", "reply"])
    }

    @MainActor
    func testUnrelatedNewUserDoesNotAcknowledgePendingRequest() async throws {
        let model = try makeModel()
        model.messages = [user("old-user"), user("local-pending")]
        try await reload(model, entries: [
            entry("old-user", role: "user"), entry("another-client", role: "user")
        ])
        XCTAssertEqual(model.messages.map(\.id), ["old-user", "another-client", "local-pending"])
    }

    @MainActor
    func testOlderHistoryMissingLocallyDoesNotAcknowledgePendingRequest() async throws {
        let model = try makeModel()
        model.messages = [user("local-pending")]
        try await reload(model, entries: [entry("older-history", role: "user")])
        XCTAssertEqual(model.messages.map(\.id), ["older-history", "local-pending"])
    }

    @MainActor
    func testLiveUserUpdateOnlyAcknowledgesItsMatchingPendingMessage() async throws {
        let model = try makeModel()
        model.messages = [user("local-pending")]
        model.handle(.object([
            "type": .string("message.updated"),
            "properties": .object(["info": .object([
                "id": .string("another-client"), "role": .string("user"),
                "sessionID": .string("test-session")
            ])])
        ]))
        XCTAssertTrue(model.messages.contains { $0.id == "local-pending" })
        model.handle(.object([
            "type": .string("message.updated"),
            "properties": .object(["info": .object([
                "id": .string("pending"), "role": .string("user"),
                "sessionID": .string("test-session")
            ])])
        ]))
        XCTAssertFalse(model.messages.contains { $0.id == "local-pending" })
    }

    @MainActor
    func testPromptSendsExactIdentityUsedByOptimisticMessage() async throws {
        let model = try makeModel()
        RemoteTestURLProtocol.messages = try JSONSerialization.data(withJSONObject: [entry("older-history", role: "user")])
        model.send("my request", attachments: [])
        let localID = try XCTUnwrap(model.messages.last?.id)
        try await waitForSend(model)
        XCTAssertEqual(RemoteTestURLProtocol.promptBody?["messageID"] as? String, String(localID.dropFirst("local-".count)))
        let sentID = try XCTUnwrap(RemoteTestURLProtocol.promptBody?["messageID"] as? String)
        XCTAssertNotNil(sentID.range(of: "^msg_[0-9a-f]{12}[0-9A-Za-z]{14}$", options: .regularExpression))
    }

    @MainActor
    func testFailedPromptWithUnrelatedHistoryRestoresDraftInsteadOfAssumingDelivery() async throws {
        let model = try makeModel()
        model.recoveryDelayNanoseconds = 0
        RemoteTestURLProtocol.failPrompt = true
        RemoteTestURLProtocol.messages = try JSONSerialization.data(withJSONObject: [
            entry("another-client", role: "user"), entry("unrelated-reply", role: "assistant")
        ])
        model.send("my undelivered request", attachments: [])
        try await waitForSend(model)
        XCTAssertEqual(model.restoredDraft, "my undelivered request")
        XCTAssertNotNil(model.errorBanner)
        XCTAssertFalse(model.messages.contains { $0.id.hasPrefix("local-") })
    }

    @MainActor
    func testFailedPromptRecoversWhenHistoryContainsExactSentMessageID() async throws {
        let model = try makeModel()
        model.recoveryDelayNanoseconds = 0
        RemoteTestURLProtocol.failPrompt = true
        RemoteTestURLProtocol.messages = try JSONSerialization.data(withJSONObject: [
            entry("__sent_message_id__", role: "user"), entry("reply", role: "assistant")
        ])
        model.send("delivered request", attachments: [])
        try await waitForSend(model)
        XCTAssertNil(model.restoredDraft)
        XCTAssertNil(model.errorBanner)
        XCTAssertFalse(model.messages.contains { $0.id.hasPrefix("local-") })
    }

    @MainActor
    private func waitForSend(_ model: RemoteChatModel) async throws {
        let deadline = Date().addingTimeInterval(5)
        while model.isRunning && Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(model.isRunning, "Mocked send must finish without live networking")
    }

    private func user(_ id: String) -> ChatMessage {
        ChatMessage(id: id, role: .user, parts: [ChatPart(kind: .text("hello"))])
    }

    private func entry(_ id: String, role: String) -> [String: Any] {
        ["info": ["id": id, "role": role, "time": ["completed": 1234]],
         "parts": [["id": id + "-text", "type": "text", "text": "hello"]]]
    }

    @MainActor
    private func makeModel() throws -> RemoteChatModel {
        RemoteTestURLProtocol.failPrompt = false
        RemoteTestURLProtocol.promptBody = nil
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RemoteTestURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let server = ServerConfig(id: "remote-tests", name: "Test", url: "http://remote-tests.invalid", username: "")
        return RemoteChatModel(
            api: try XCTUnwrap(OpenCodeAPI(server: server, password: nil, session: session)),
            server: server,
            session: OCSession(id: "test-session", title: "Test", updated: Date()),
            settings: SettingsStore()
        )
    }

    @MainActor
    private func reload(_ model: RemoteChatModel, entries: [[String: Any]]) async throws {
        RemoteTestURLProtocol.messages = try JSONSerialization.data(withJSONObject: entries)
        RemoteTestURLProtocol.requestCount = 0
        await model.reload()
        XCTAssertEqual(RemoteTestURLProtocol.requestCount, 2, "Both requests must use the isolated mock transport")
        XCTAssertNil(model.errorBanner)
    }
}

private final class RemoteTestURLProtocol: URLProtocol {
    static var messages = Data()
    static var requestCount = 0
    static var failPrompt = false
    static var promptBody: [String: Any]?

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "remote-tests.invalid"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requestCount += 1
        if request.httpMethod == "POST", request.url?.path.hasSuffix("/message") == true {
            if let body = Self.body(of: request) {
                Self.promptBody = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            }
            if Self.failPrompt {
                client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                return
            }
        }
        let history = String(decoding: Self.messages, as: UTF8.self)
            .replacingOccurrences(of: "__sent_message_id__", with: Self.promptBody?["messageID"] as? String ?? "missing")
        let data = request.url?.path.hasSuffix("/message") == true ? Data(history.utf8) : Data("{}".utf8)
        let response = HTTPURLResponse(url: request.url!, statusCode: 200,
                                       httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    // Foundation on Apple platforms may expose a POST body as a stream to URLProtocol.
    private static func body(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return count == 0 ? data : nil }
            data.append(contentsOf: buffer.prefix(count))
        }
    }

    override func stopLoading() {}
}
