import XCTest
@testable import PocketCode

final class GitHubImportReportTests: XCTestCase {
    private var root: URL!
    private var session: URLSession!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString)")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ImportURLProtocol.self]
        session = URLSession(configuration: configuration)
    }

    override func tearDownWithError() throws {
        session.invalidateAndCancel()
        ImportURLProtocol.handler = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func fixture(count: Int = 2, truncated: Bool = false, failed: Set<String> = [], transportFailure: Bool = false) {
        let content = Data("hello\n".utf8)
        let sha = GitBlob.sha(content)
        var files: [[String: Any]] = (0..<count).map {
            ["path": "file\($0).txt", "type": "blob", "mode": "100644", "size": content.count, "sha": sha]
        }
        // Deliberate exclusions must not contribute to missing-file counts.
        for (path, mode, size) in [("logo.png", "100644", 5), ("large.txt", "100644", 1_500_000),
                                   ("link.txt", "120000", 5), (".pocketcode/settings.json", "100644", 5)] {
            files.append(["path": path, "type": "blob", "mode": mode, "size": size, "sha": sha])
        }
        ImportURLProtocol.handler = { request in
            let url = request.url!
            if url.host == "raw.githubusercontent.com" {
                if failed.contains(url.lastPathComponent) {
                    if transportFailure { throw URLError(.notConnectedToInternet) }
                    return (503, Data())
                }
                return (200, content)
            }
            let json: [String: Any]
            if url.path.contains("/branches/") {
                json = ["commit": ["sha": "commit", "commit": ["tree": ["sha": "tree"]]]]
            } else {
                json = ["tree": files, "truncated": truncated]
            }
            return (200, try JSONSerialization.data(withJSONObject: json))
        }
    }

    private func runImport() async throws -> GitHubImporter.Report {
        try await GitHubImporter(token: nil, session: session).importRepo(
            .init(owner: "owner", name: "repo", branch: "main"), into: root, progress: { _, _ in })
    }

    private func assertMissingFilesCannotBecomeDeletions(_ expected: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        let link = try XCTUnwrap(GitHubLink.load(root), file: file, line: line)
        XCTAssertEqual(link.files.count, expected, file: file, line: line)
        let local = GitHubSync.localFiles(root: root, tracked: Set(link.files.keys))
        XCTAssertTrue(SyncPlanner.localChanges(base: link.baseShas, local: local).isEmpty, file: file, line: line)
    }

    func testCompleteImportExcludesIntentionalSkips() async throws {
        fixture()
        let report = try await runImport()
        XCTAssertEqual(report.downloaded, 2)
        XCTAssertNil(report.notice)
        XCTAssertEqual(report.missing, 0)
        try assertMissingFilesCannotBecomeDeletions(2)
    }

    func testHTTPFailureCountsOnlyDownloadedFiles() async throws {
        fixture(failed: ["file1.txt"])
        let report = try await runImport()
        XCTAssertEqual(report.downloaded, 1, "A failed HTTP download is not an imported file")
        XCTAssertEqual(report.failedDownloads, 1)
        XCTAssertEqual(report.overLimit, 0)
        XCTAssertEqual(report.missing, 1)
        XCTAssertTrue(try XCTUnwrap(report.notice).contains("Не удалось скачать"))
        try assertMissingFilesCannotBecomeDeletions(1)
    }

    func testTransportFailureKeepsSuccessfulImport() async throws {
        fixture(failed: ["file1.txt"], transportFailure: true)
        let report = try await runImport()
        XCTAssertEqual(report.downloaded, 1)
        XCTAssertEqual(report.failedDownloads, 1)
        XCTAssertEqual(report.overLimit, 0)
        XCTAssertEqual(report.missing, 1)
        XCTAssertTrue(try XCTUnwrap(report.notice).contains("Не удалось скачать"))
        try assertMissingFilesCannotBecomeDeletions(1)
    }

    func testLimitStillImportsAtMost2000Files() async throws {
        fixture(count: 2002)
        let report = try await runImport()
        XCTAssertEqual(report.downloaded, 2000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("file2000.txt").path))
        XCTAssertEqual(report.overLimit, 2)
        XCTAssertEqual(report.failedDownloads, 0)
        XCTAssertEqual(report.missing, 2)
        XCTAssertTrue(try XCTUnwrap(report.notice).contains("Сверх лимита 2000 файлов: 2"))
        try assertMissingFilesCannotBecomeDeletions(2000)
    }

    func testTruncatedTreeStillImportsAvailableFiles() async throws {
        fixture(truncated: true)
        let report = try await runImport()
        XCTAssertEqual(report.downloaded, 2)
        XCTAssertTrue(report.truncated)
        XCTAssertEqual(report.missing, 0)
        XCTAssertTrue(try XCTUnwrap(report.notice).contains("Точное число остальных файлов неизвестно"))
        try assertMissingFilesCannotBecomeDeletions(2)
    }

    func testCombinedReasonsDoNotDoubleCount() async throws {
        fixture(count: 2002, truncated: true, failed: ["file1.txt"])
        let report = try await runImport()
        XCTAssertEqual(report.downloaded, 1999)
        XCTAssertEqual(report.overLimit, 2)
        XCTAssertEqual(report.failedDownloads, 1)
        XCTAssertEqual(report.missing, 3)
        let notice = try XCTUnwrap(report.notice)
        XCTAssertTrue(notice.contains("Не хватает файлов: не менее 3"))
        XCTAssertTrue(notice.contains("Сверх лимита 2000 файлов: 2"))
        XCTAssertTrue(notice.contains("Не удалось скачать"))
        XCTAssertTrue(notice.contains("GitHub вернул неполный список"))
        try assertMissingFilesCannotBecomeDeletions(1999)
    }

    func testTruncatedEmptyListingStillReportsUnknownMissingCount() async throws {
        fixture(count: 0, truncated: true)
        let report = try await runImport()
        XCTAssertEqual(report.downloaded, 0)
        XCTAssertEqual(report.missing, 0)
        XCTAssertNotNil(report.notice)
        try assertMissingFilesCannotBecomeDeletions(0)
    }

    func testDamagedBodyIsAFailedDownloadAndIsNotSaved() async throws {
        fixture()
        let original = ImportURLProtocol.handler!
        ImportURLProtocol.handler = { request in
            if request.url?.lastPathComponent == "file1.txt" { return (200, Data("damaged".utf8)) }
            return try original(request)
        }
        let report = try await runImport()
        XCTAssertEqual(report.downloaded, 1)
        XCTAssertEqual(report.failedDownloads, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("file1.txt").path))
        try assertMissingFilesCannotBecomeDeletions(1)
    }

    func testUnsavedSyncRecordIsReported() async throws {
        fixture()
        // A file where the record's folder belongs makes saving it fail.
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent(".pocketcode"))
        let report = try await runImport()
        XCTAssertEqual(report.downloaded, 2)
        XCTAssertEqual(report.missing, 0)
        XCTAssertTrue(try XCTUnwrap(report.notice).contains("связь с GitHub"))
    }

    func testCancellationIsNotReportedAsDownloadFailure() async throws {
        fixture()
        let original = ImportURLProtocol.handler!
        ImportURLProtocol.handler = { request in
            if request.url?.host == "raw.githubusercontent.com" { throw URLError(.cancelled) }
            return try original(request)
        }
        do {
            _ = try await runImport()
            XCTFail("Cancellation must not produce an import report")
        } catch let error as URLError where error.code == .cancelled {
            // The caller cleans up a cancelled import instead of opening a partial project.
        }
    }

}

private final class ImportURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, data) = try Self.handler!(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}
