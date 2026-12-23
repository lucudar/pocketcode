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
            user("local-pending")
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
        model.messages = [user("old-user"), user("local-pending")]
        try await reload(model, entries: [
            entry("old-user", role: "user"), entry("accepted-user", role: "user"),
            entry("reply", role: "assistant")
        ])
        XCTAssertEqual(model.messages.map(\.id), ["old-user", "accepted-user", "reply"])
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

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "remote-tests.invalid"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requestCount += 1
        let data = request.url?.path.hasSuffix("/message") == true ? Self.messages : Data("{}".utf8)
        let response = HTTPURLResponse(url: request.url!, statusCode: 200,
                                       httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
