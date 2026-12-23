import XCTest
@testable import PocketCode

final class ProjectInstructionsTests: XCTestCase {
    private var root: URL!
    private var url: URL { root.appendingPathComponent("AGENTS.md") }
    private let cp1251 = Data([0xCF, 0xF0, 0xE8, 0xE2, 0xE5, 0xF2, 0x20, 0xEC, 0xE8, 0xF0])

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testLoadsAndSavesCP1251WithoutErasingInstructions() throws {
        try cp1251.write(to: url)
        var document = try ProjectInstructions.load(url)
        XCTAssertEqual(document.text, "Привет мир")
        try document.save("Привет дом")
        XCTAssertEqual(try Data(contentsOf: url), cp1251.prefix(7) + Data([0xE4, 0xEE, 0xEC]))
    }

    func testUnrepresentableSaveKeepsOriginalBytesAndSavedState() throws {
        try cp1251.write(to: url)
        var document = try ProjectInstructions.load(url)
        XCTAssertThrowsError(try document.save("Привет 🌍"))
        XCTAssertEqual(document.text, "Привет мир")
        XCTAssertEqual(try Data(contentsOf: url), cp1251)
    }

    func testInvalidReadThrowsRatherThanBecomingEmptyEditableDocument() throws {
        let invalid = cp1251 + Data([0x98])
        try invalid.write(to: url)
        XCTAssertThrowsError(try ProjectInstructions.load(url))
        XCTAssertEqual(try Data(contentsOf: url), invalid)
    }

    func testOnlyMissingFileLoadsAsEmpty() throws {
        var document = try ProjectInstructions.load(url)
        XCTAssertEqual(document.text, "")
        try document.save("New instructions")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "New instructions")
        try document.save(" \n ")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try document.save("Restored")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "Restored")
    }

    func testFailedSaveDoesNotAdvanceSavedText() throws {
        try Data("original".utf8).write(to: url)
        var document = try ProjectInstructions.load(url)
        try FileManager.default.removeItem(at: root)
        XCTAssertThrowsError(try document.save("unsaved"))
        XCTAssertEqual(document.text, "original")
    }

    func testDirectoryReadIsAnErrorAndIsNeverDeleted() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let child = url.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: child)
        XCTAssertThrowsError(try ProjectInstructions.load(url))
        XCTAssertEqual(try Data(contentsOf: child), Data("keep".utf8))
    }

    func testUTF8BOMAndLineEndingsSurviveSave() throws {
        let original = Data([0xEF, 0xBB, 0xBF]) + Data("# Правила\r\nOne\r\n".utf8)
        try original.write(to: url)
        var document = try ProjectInstructions.load(url)
        try document.save(document.text.replacingOccurrences(of: "One", with: "Two"))
        XCTAssertEqual(try Data(contentsOf: url), Data([0xEF, 0xBB, 0xBF]) + Data("# Правила\r\nTwo\r\n".utf8))
    }

    func testExternalEditIsNotOverwritten() throws {
        try Data("original".utf8).write(to: url)
        var document = try ProjectInstructions.load(url)
        try Data("agent edit".utf8).write(to: url)
        XCTAssertThrowsError(try document.save("editor edit"))
        XCTAssertEqual(document.text, "original")
        XCTAssertEqual(try Data(contentsOf: url), Data("agent edit".utf8))
    }
}
