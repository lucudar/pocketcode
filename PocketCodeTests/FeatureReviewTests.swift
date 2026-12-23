import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import PocketCode

final class FeatureReviewTests: XCTestCase {
    func testFinalNewlineHasMarkerNotAnExtraLine() throws {
        for (before, after) in [("hello", "hello\n"), ("hello\n", "hello"), ("hello", "hello\r\n")] {
            let lines = try GitHubDiffContent.lines(old: Data(before.utf8), new: Data(after.utf8))
            XCTAssertEqual(DiffLine.stats(lines).added, 0)
            XCTAssertEqual(DiffLine.stats(lines).removed, 0)
            XCTAssertTrue(lines.contains { $0.text.hasPrefix("↵ ") })
        }
        let long = (0..<100).map { "line \($0)" }.joined(separator: "\n")
        let lines = try GitHubDiffContent.lines(old: Data(long.utf8), new: Data((long + "\n").utf8))
        XCTAssertTrue(GitHubDiffContent.compact(lines).contains { $0.text.hasPrefix("↵ ") })
        let emptyLineFile = try GitHubDiffContent.lines(old: Data(), new: Data("\n".utf8))
        XCTAssertEqual(DiffLine.stats(emptyLineFile).added, 1)
        XCTAssertEqual(DiffLine.stats(emptyLineFile).removed, 0)
    }

    func testBinaryExtensionsAndLateControlBytesAreRejected() throws {
        XCTAssertThrowsError(try GitHubDiffContent.validatePath("image.PNG"))
        XCTAssertNoThrow(try GitHubDiffContent.validatePath("main.swift"))
        let lateNul = Data(repeating: 65, count: 9_000) + Data([0])
        XCTAssertThrowsError(try GitHubDiffContent.lines(old: Data(), new: lateNul))
        XCTAssertThrowsError(try GitHubDiffContent.lines(old: Data([65, 1, 66]), new: Data()))
    }

    func testMessageTextCacheReusesAndInvalidatesAndReportsCorruption() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let index = ChatSearchIndex()
        var session = ChatSession.new(id: "cache", model: nil)
        session.messages = [ChatMessage(role: .user, parts: [ChatPart(kind: .text("alpha beta"))])]
        SessionStore.save(session, project: root)
        let entries = [ChatSearchIndex.Entry(id: "row", project: root, sessionID: "cache")]
        let first = try await index.search(entries, query: "alpha")
        XCTAssertNotNil(first.matches["row"])
        let second = try await index.search(entries, query: "beta")
        XCTAssertNotNil(second.matches["row"])
        let decodedOnce = await index.decodedSessions
        XCTAssertEqual(decodedOnce, 1)
        session.messages = [ChatMessage(role: .assistant, parts: [ChatPart(kind: .text("gamma changed"))])]
        SessionStore.save(session, project: root)
        let third = try await index.search(entries, query: "gamma")
        XCTAssertNotNil(third.matches["row"])
        let decodedTwice = await index.decodedSessions
        XCTAssertEqual(decodedTwice, 2)
        try Data("broken".utf8).write(to: SessionStore.dir(root).appendingPathComponent("cache.json"))
        let broken = try await index.search(entries, query: "gamma")
        XCTAssertEqual(broken.unreadable, 1)
        XCTAssertTrue(broken.matches.isEmpty)
    }

    func testCacheDoesNotReturnMatchesForDeletedSession() async throws {
        let index = ChatSearchIndex()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let result = try await index.search([.init(id: "row", project: root, sessionID: "gone")], query: "x")
        XCTAssertEqual(result.unreadable, 1)
        XCTAssertTrue(result.matches.isEmpty)
    }

    private func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DiffPreviewProtocol.self]
        return URLSession(configuration: config)
    }
    private var link: GitHubLink {
        GitHubLink(owner: "fixture", repo: "fixture", branch: "main", commit: "commit", files: [:])
    }

    func testRawBlobRequestUsesImmutableSHAAndNeverWrites() async throws {
        let client = session()
        defer { client.invalidateAndCancel() }
        let data = try await GitHubDiffContent.remoteData(link: link, sha: "small", token: "fixture", session: client)
        XCTAssertEqual(String(data: data, encoding: .utf8), "fixture")
    }

    func testOversizedDeclaredAndStreamingBlobsAreRejected() async {
        for sha in ["large-header", "large-stream"] {
            let client = session()
            do {
                _ = try await GitHubDiffContent.remoteData(link: link, sha: sha, token: "", session: client)
                XCTFail("Oversized blob was accepted: \(sha)")
            } catch { XCTAssertTrue(error.localizedDescription.contains("200"), error.localizedDescription) }
            client.invalidateAndCancel()
        }
    }

    func testBlobPermissionErrorIsReported() async {
        let client = session()
        defer { client.invalidateAndCancel() }
        do {
            _ = try await GitHubDiffContent.remoteData(link: link, sha: "denied", token: "", session: client)
            XCTFail("Permission error was accepted")
        } catch { XCTAssertFalse(error.localizedDescription.isEmpty) }
    }
}

private final class DiffPreviewProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let scenario = url.lastPathComponent
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertTrue(url.path.hasPrefix("/repos/fixture/fixture/git/blobs/"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github.raw+json")
        let large = scenario.hasPrefix("large")
        let data = large ? Data(repeating: 65, count: 200_001) : Data("fixture".utf8)
        let headers = scenario == "large-header" ? ["Content-Length": "200001"] : [:]
        let response = HTTPURLResponse(url: url, statusCode: scenario == "denied" ? 403 : 200,
                                       httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
