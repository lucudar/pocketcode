import XCTest
@testable import PocketCode

final class WriteToolTests: XCTestCase {
    private var root: URL!
    private var tools: WorkspaceTools!
    private let invalidContent = ["", #","content":null"#, #","content":42"#,
                                  #","content":true"#, #","content":[]"#, #","content":{}"#]

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("write-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        tools = WorkspaceTools(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func assertRejected(_ result: ToolResult, parameter: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(result.isError, result.output, file: file, line: line)
        XCTAssertEqual(result.output, "Error: Не указан параметр \(parameter)", file: file, line: line)
        XCTAssertTrue(result.changes.isEmpty, file: file, line: line)
    }

    func testMissingContentPreservesBytesWithoutSnapshot() async throws {
        let url = root.appendingPathComponent("binary.dat")
        // NUL forces snapshot() to create a backup if validation happens too late.
        let original = Data([0, 255, 128, 65])
        try original.write(to: url)

        let result = await tools.run(name: "write", arguments: #"{"filePath":"binary.dat"}"#)

        assertRejected(result, parameter: "content")
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".pocketcode").path))
    }

    func testNonStringContentPreservesBytesWithoutSnapshot() async throws {
        let url = root.appendingPathComponent("binary.dat")
        let original = Data([0, 255, 128, 65])
        for content in invalidContent.dropFirst() {
            try original.write(to: url)
            let result = await tools.run(name: "write", arguments: #"{"filePath":"binary.dat""# + content + "}")
            assertRejected(result, parameter: "content")
            XCTAssertEqual(try Data(contentsOf: url), original, content)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".pocketcode").path))
        }
    }

    func testInvalidContentCreatesNeitherFileNorParentFolder() async throws {
        for content in invalidContent {
            let result = await tools.run(name: "write", arguments: #"{"filePath":"new/nested/file.txt""# + content + "}")
            assertRejected(result, parameter: "content")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
        }
    }

    func testExplicitEmptyContentCreatesFile() async throws {
        let result = await tools.run(name: "write", arguments: #"{"filePath":"new/empty.txt","content":""}"#)
        XCTAssertFalse(result.isError, result.output)
        XCTAssertEqual(result.changes.count, 1)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("new/empty.txt")), Data())
    }

    func testExplicitEmptyContentCanClearExistingFile() async throws {
        let url = root.appendingPathComponent("file.txt")
        try Data("Сохранённый текст".utf8).write(to: url)
        let result = await tools.run(name: "write", arguments: #"{"filePath":"file.txt","content":""}"#)
        XCTAssertFalse(result.isError, result.output)
        XCTAssertEqual(result.changes.count, 1)
        XCTAssertEqual(try Data(contentsOf: url), Data())
    }

    func testStringContentStillWrites() async throws {
        let result = await tools.run(name: "write", arguments: #"{"filePath":"new/file.txt","content":"Привет\n"}"#)
        XCTAssertFalse(result.isError, result.output)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("new/file.txt")), Data("Привет\n".utf8))
    }

    func testInvalidNewStringDoesNotDeleteMatchingContent() async throws {
        let url = root.appendingPathComponent("file.txt")
        let original = Data("keep".utf8)
        for content in invalidContent {
            try original.write(to: url)
            let replacement = content.replacingOccurrences(of: "\"content\"", with: "\"newString\"")
            let result = await tools.run(name: "edit", arguments: #"{"filePath":"file.txt","oldString":"keep""# + replacement + "}")
            assertRejected(result, parameter: "newString")
            XCTAssertEqual(try Data(contentsOf: url), original)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".pocketcode").path))
        }
    }

    func testExplicitEmptyNewStringStillDeletesMatch() async throws {
        let url = root.appendingPathComponent("file.txt")
        try Data("keep".utf8).write(to: url)
        let result = await tools.run(name: "edit", arguments: #"{"filePath":"file.txt","oldString":"keep","newString":""}"#)
        XCTAssertFalse(result.isError, result.output)
        XCTAssertEqual(try Data(contentsOf: url), Data())
    }

    func testParallelEditsOfOneFileAreAllKept() async throws {
        let count = 60
        let url = root.appendingPathComponent("shared.txt")
        try (0..<count).map { "old\($0);" }.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        let root = self.root!
        await withTaskGroup(of: ToolResult.self) { group in
            for i in 0..<count {
                group.addTask {
                    // Two chats of one project have separate instances.
                    await WorkspaceTools(root: root).run(
                        name: "edit", arguments: "{\"filePath\":\"shared.txt\",\"oldString\":\"old\(i);\",\"newString\":\"new\(i);\"}")
                }
            }
            for await result in group { XCTAssertFalse(result.isError, result.output) }
        }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), (0..<count).map { "new\($0);" }.joined(separator: "\n"))
    }
}
