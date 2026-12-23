import XCTest
@testable import PocketCode

final class AgentPromptEncodingTests: XCTestCase {
    private var root: URL!
    private let cp1251 = Data([0xCF, 0xF0, 0xE8, 0xE2, 0xE5, 0xF2, 0x20, 0xEC, 0xE8, 0xF0])

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func prompt() -> String {
        AgentPrompt.system(project: Project(name: "Test", url: root, sessionCount: 0, modified: Date()),
                           mode: .build, custom: "", shell: nil, mcpServers: [], mcpProblems: [])
    }

    func testCP1251InstructionsAreIncludedForEverySupportedFileName() throws {
        for name in ["AGENTS.md", "CLAUDE.md", ".cursorrules"] {
            let url = root.appendingPathComponent(name)
            try cp1251.write(to: url)
            XCTAssertTrue(prompt().contains("Привет мир"), name)
            try FileManager.default.removeItem(at: url)
        }
    }

    func testUTF8InstructionsKeepFilePrecedence() throws {
        try Data("first instructions".utf8).write(to: root.appendingPathComponent("AGENTS.md"))
        try Data("second instructions".utf8).write(to: root.appendingPathComponent("CLAUDE.md"))
        XCTAssertTrue(prompt().contains("first instructions"))
        XCTAssertFalse(prompt().contains("second instructions"))
    }

    func testInvalidFileFallsBackToNextReadableInstructions() throws {
        try (cp1251 + Data([0x98])).write(to: root.appendingPathComponent("AGENTS.md"))
        try Data("fallback instructions".utf8).write(to: root.appendingPathComponent("CLAUDE.md"))
        XCTAssertTrue(prompt().contains("fallback instructions"))
    }
}
