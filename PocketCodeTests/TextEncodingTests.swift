import XCTest
@testable import PocketCode

final class TextEncodingTests: XCTestCase {
    private var root: URL!
    private var tools: WorkspaceTools!
    private var file: URL { root.appendingPathComponent("text.txt") }
    // "Привет мир" in Windows-1251, deliberately not created by the codec under test.
    private let cyrillic = Data([0xCF, 0xF0, 0xE8, 0xE2, 0xE5, 0xF2, 0x20, 0xEC, 0xE8, 0xF0])

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("encoding-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        tools = WorkspaceTools(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func run(_ name: String, _ args: [String: Any] = [:]) async throws -> ToolResult {
        var args = args
        args["filePath"] = "text.txt"
        let json = try JSONSerialization.data(withJSONObject: args)
        return await tools.run(name: name, arguments: String(decoding: json, as: UTF8.self))
    }

    func testReadsCP1251AsCyrillic() async throws {
        try cyrillic.write(to: file)
        let result = try await run("read")
        XCTAssertFalse(result.isError, result.output)
        XCTAssertTrue(result.output.contains("Привет мир"), result.output)
    }

    func testEditKeepsCP1251BytesAndPersistedUndoRedo() async throws {
        let original = Data("header\r\n".utf8) + cyrillic + Data("\r\nend\r\n".utf8)
        try original.write(to: file)
        let result = try await run("edit", ["oldString": "мир", "newString": "дом"])
        XCTAssertFalse(result.isError, result.output)
        let expected = Data("header\r\n".utf8) + cyrillic.prefix(7)
            + Data([0xE4, 0xEE, 0xEC]) + Data("\r\nend\r\n".utf8)
        XCTAssertEqual(try Data(contentsOf: file), expected)
        let change = try XCTUnwrap(result.changes.first)
        let persisted = try JSONDecoder().decode(FileChange.self, from: JSONEncoder().encode(change))
        try tools.revert(persisted)
        XCTAssertEqual(try Data(contentsOf: file), original)
        try tools.reapply(persisted)
        XCTAssertEqual(try Data(contentsOf: file), expected)
    }

    func testUnrepresentableEditFailsWithoutTouchingFile() async throws {
        try cyrillic.write(to: file)
        let result = try await run("edit", ["oldString": "мир", "newString": "🌍"])
        XCTAssertTrue(result.isError)
        XCTAssertTrue(result.output.contains("кодиров"), result.output)
        XCTAssertTrue(result.changes.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), cyrillic)
    }

    func testUndefinedCP1251ByteIsRejectedWithoutMutation() async throws {
        let invalid = cyrillic + Data([0x98])
        try invalid.write(to: file)
        let read = try await run("read")
        XCTAssertTrue(read.isError, read.output)
        XCTAssertTrue(read.output.contains("кодиров"), read.output)
        let edit = try await run("edit", ["oldString": " ", "newString": "_"])
        XCTAssertTrue(edit.isError, edit.output)
        XCTAssertEqual(try Data(contentsOf: file), invalid)
    }

    func testLatin1CafeStaysLatin1AcrossEditUndoRedo() async throws {
        let original = Data([0x63, 0x61, 0x66, 0xE9, 0x20, 0x31])
        try original.write(to: file)
        let read = try await run("read")
        XCTAssertTrue(read.output.contains("café 1"), read.output)
        let result = try await run("edit", ["oldString": "1", "newString": "2"])
        XCTAssertFalse(result.isError, result.output)
        let expected = Data(original.dropLast()) + Data([0x32])
        XCTAssertEqual(try Data(contentsOf: file), expected)
        let change = try XCTUnwrap(result.changes.first)
        try tools.revert(change)
        XCTAssertEqual(try Data(contentsOf: file), original)
        try tools.reapply(change)
        XCTAssertEqual(try Data(contentsOf: file), expected)
    }

    func testUTF8WithBOMAndDecomposedTextKeepsUneditedBytes() async throws {
        let original = Data([0xEF, 0xBB, 0xBF]) + Data("cafe\u{301}\r\nПривет 1\r\n".utf8)
        try original.write(to: file)
        let result = try await run("edit", ["oldString": "1", "newString": "🌍"])
        XCTAssertFalse(result.isError, result.output)
        let expected = Data([0xEF, 0xBB, 0xBF]) + Data("cafe\u{301}\r\nПривет 🌍\r\n".utf8)
        XCTAssertEqual(try Data(contentsOf: file), expected)
        let change = try XCTUnwrap(result.changes.first)
        try tools.revert(change)
        XCTAssertEqual(try Data(contentsOf: file), original)
        try tools.reapply(change)
        XCTAssertEqual(try Data(contentsOf: file), expected)
    }

    func testCP1251ReplaceAllAndCRLFFallback() async throws {
        let original = cyrillic + Data("\r\n".utf8) + cyrillic + Data("\r\n".utf8)
        try original.write(to: file)
        let result = try await run("edit", [
            "oldString": "Привет мир\n", "newString": "Привет дом\n", "replaceAll": true,
        ])
        XCTAssertFalse(result.isError, result.output)
        let line = cyrillic.prefix(7) + Data([0xE4, 0xEE, 0xEC]) + Data("\r\n".utf8)
        XCTAssertEqual(try Data(contentsOf: file), line + line)
    }

    func testNonUTF8SnapshotsRestoreOriginalBytes() async throws {
        try cyrillic.write(to: file)
        let overwrite = try await run("write", ["content": "UTF-8 теперь"])
        XCTAssertFalse(overwrite.isError, overwrite.output)
        let overwritten = try XCTUnwrap(overwrite.changes.first)
        try tools.revert(overwritten)
        XCTAssertEqual(try Data(contentsOf: file), cyrillic)
        try tools.reapply(overwritten)
        XCTAssertEqual(try Data(contentsOf: file), Data("UTF-8 теперь".utf8))
        try cyrillic.write(to: file)
        let deletion = await tools.run(name: "delete", arguments: #"{"path":"text.txt"}"#)
        XCTAssertFalse(deletion.isError, deletion.output)
        let deleted = try XCTUnwrap(deletion.changes.first)
        try tools.revert(deleted)
        XCTAssertEqual(try Data(contentsOf: file), cyrillic)
        try tools.reapply(deleted)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
