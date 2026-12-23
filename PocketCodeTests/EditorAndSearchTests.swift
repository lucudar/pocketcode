import XCTest
@testable import PocketCode

final class EditorAndSearchTests: XCTestCase {
    private let cyrillic = Data([0xCF, 0xF0, 0xE8, 0xE2, 0xE5, 0xF2, 0x20, 0xEC, 0xE8, 0xF0])

    func testEditorReadsAndSavesCP1251WithoutConversion() throws {
        let file = try TextFile.decode(cyrillic)
        XCTAssertEqual(file.text, "Привет мир")
        XCTAssertEqual(file.encoding, .windowsCP1251)
        XCTAssertEqual(try TextFile.encode(file.text.replacingOccurrences(of: "мир", with: "дом"),
                                          encoding: file.encoding),
                       Data([0xCF, 0xF0, 0xE8, 0xE2, 0xE5, 0xF2, 0x20, 0xE4, 0xEE, 0xEC]))
    }

    func testFailedSaveLeavesOriginalBytesAndCanBeCorrected() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try cyrillic.write(to: url)
        let file = try TextFile.read(url)
        XCTAssertThrowsError(try TextFile.encode(file.text + " 🌍", encoding: file.encoding).write(to: url, options: .atomic))
        XCTAssertEqual(try Data(contentsOf: url), cyrillic)
        try TextFile.encode(file.text + "!", encoding: file.encoding).write(to: url, options: .atomic)
        XCTAssertEqual(try Data(contentsOf: url), cyrillic + Data([0x21]))
    }

    func testUTF8BOMAndCRLFRoundTrip() throws {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data("Привет\r\nend\r\n".utf8)
        let file = try TextFile.decode(data)
        XCTAssertEqual(file.text.first, "\u{FEFF}")
        XCTAssertEqual(try TextFile.encode(file.text, encoding: file.encoding), data)
    }

    func testLatin1RoundTrip() throws {
        let data = Data([0x63, 0x61, 0x66, 0xE9])
        let file = try TextFile.decode(data)
        XCTAssertEqual(file.text, "café")
        XCTAssertEqual(file.encoding, .isoLatin1)
        XCTAssertEqual(try TextFile.encode(file.text, encoding: file.encoding), data)
    }

    func testBinaryUndefinedByteAndOversizedFilesAreRejected() {
        XCTAssertThrowsError(try TextFile.decode(Data([0, 1, 2])))
        XCTAssertThrowsError(try TextFile.decode(cyrillic + Data([0x98])))
        XCTAssertThrowsError(try TextFile.decode(Data(repeating: 65, count: 8_000_001)))
    }

    func testFindUsesUTF16CoordinatesForEmojiAndCyrillic() {
        XCTAssertEqual(TextSearch.ranges(in: "🌍 Привет ПРИВЕТ", query: "привет"),
                       [NSRange(location: 3, length: 6), NSRange(location: 10, length: 6)])
    }

    func testFindLiteralWhitespaceAndNoMatches() {
        XCTAssertEqual(TextSearch.ranges(in: "a.*b.*", query: ".*"),
                       [NSRange(location: 1, length: 2), NSRange(location: 4, length: 2)])
        XCTAssertEqual(TextSearch.ranges(in: "a b", query: " "), [NSRange(location: 1, length: 1)])
        XCTAssertTrue(TextSearch.ranges(in: "abc", query: "").isEmpty)
        XCTAssertTrue(TextSearch.ranges(in: "abc", query: "z").isEmpty)
        XCTAssertEqual(TextSearch.ranges(in: "aaaa", query: "aa").count, 2)
    }

    func testFindCapsVeryFrequentMatches() {
        XCTAssertEqual(TextSearch.ranges(in: String(repeating: "a", count: 20_000), query: "a").count,
                       TextSearch.matchLimit)
    }

    func testFindNavigationWrapsBothWaysAndHandlesEmpty() {
        XCTAssertEqual(TextSearch.nextIndex(2, count: 3), 0)
        XCTAssertEqual(TextSearch.nextIndex(0, count: 3, backwards: true), 2)
        XCTAssertEqual(TextSearch.nextIndex(0, count: 0), 0)
        XCTAssertEqual(TextSearch.nextIndex(0, count: 1), 0)
    }

    func testSearchFindsUserAndAssistantMessageTextCaseInsensitively() {
        let messages = [
            ChatMessage(role: .user, parts: [ChatPart(kind: .text("Добавь Open-Meteo API"))]),
            ChatMessage(role: .assistant, parts: [ChatPart(kind: .text("Сделано: прогноз погоды"))])
        ]
        XCTAssertEqual(ChatMessageSearch.snippet(in: messages, query: " open-meteo \n"), "Добавь Open-Meteo API")
        XCTAssertEqual(ChatMessageSearch.snippet(in: messages, query: "ПРОГНОЗ"), "Сделано: прогноз погоды")
        XCTAssertNil(ChatMessageSearch.snippet(in: messages, query: " \n"))
        XCTAssertNil(ChatMessageSearch.snippet(in: messages, query: "другое"))
    }

    func testSearchIgnoresHiddenReasoningToolOutputAndInactiveBranches() {
        var message = ChatMessage(role: .assistant, parts: [
            ChatPart(kind: .reasoning("secret")),
            ChatPart(kind: .tool(ToolCallInfo(callID: "1", name: "read", input: "secret", output: "secret", status: .completed))),
            ChatPart(kind: .compaction("secret"))
        ])
        message.branches = [[ChatMessage(role: .user, parts: [ChatPart(kind: .text("secret"))])]]
        XCTAssertNil(ChatMessageSearch.snippet(in: [message], query: "secret"))
    }

    func testSnippetIsCenteredOnMatchAndCollapsesNewlines() throws {
        let text = String(repeating: "🌍", count: 100) + "\nneedle\n" + String(repeating: "я", count: 200)
        let snippet = try XCTUnwrap(ChatMessageSearch.snippet(in: [
            ChatMessage(role: .user, parts: [ChatPart(kind: .text(text))])
        ], query: "needle"))
        XCTAssertTrue(snippet.contains("needle"))
        XCTAssertTrue(snippet.hasPrefix("…"))
        XCTAssertTrue(snippet.hasSuffix("…"))
        XCTAssertFalse(snippet.contains("\n"))
        XCTAssertLessThan(snippet.count, 140)
    }
}

final class GitHubDiffPreviewTests: XCTestCase {
    func testAddedDeletedAndModifiedDiffs() throws {
        let added = try GitHubDiffContent.lines(old: Data(), new: Data("new".utf8))
        XCTAssertTrue(added.contains { $0.kind == .added && $0.text == "new" })
        XCTAssertEqual(DiffLine.stats(added).removed, 0)
        let deleted = try GitHubDiffContent.lines(old: Data("old".utf8), new: Data())
        XCTAssertTrue(deleted.contains { $0.kind == .removed && $0.text == "old" })
        XCTAssertEqual(DiffLine.stats(deleted).added, 0)
        let modified = try GitHubDiffContent.lines(old: Data("a\nb".utf8), new: Data("a\nc".utf8))
        XCTAssertTrue(modified.contains { $0.kind == .context && $0.text == "a" })
        XCTAssertTrue(modified.contains { $0.kind == .removed && $0.text == "b" })
        XCTAssertTrue(modified.contains { $0.kind == .added && $0.text == "c" })
    }

    func testDistantChangesRemainVisibleAndContextIsCompacted() throws {
        let lines = (0..<1200).map { DiffLine(kind: .context, text: "line \($0)") }
            + [DiffLine(kind: .removed, text: "old"), DiffLine(kind: .added, text: "new")]
        let compact = GitHubDiffContent.compact(lines)
        XCTAssertLessThan(compact.count, 10)
        XCTAssertTrue(compact.contains { $0.kind == .removed && $0.text == "old" })
        XCTAssertTrue(compact.contains { $0.kind == .added && $0.text == "new" })
        XCTAssertTrue(compact.contains { $0.text.contains("строк без изменений") })
        XCTAssertEqual(GitHubDiffContent.compact([]).count, 0)
    }

    func testPreviewRejectsBinaryAndLargeFiles() {
        XCTAssertThrowsError(try GitHubDiffContent.lines(old: Data([0]), new: Data()))
        XCTAssertThrowsError(try GitHubDiffContent.lines(old: Data(), new: Data(repeating: 65, count: 200_001)))
    }

    func testPreviewDecodesLegacyCyrillic() throws {
        let lines = try GitHubDiffContent.lines(old: Data(), new: Data([0xCF, 0xF0, 0xE8, 0xE2, 0xE5, 0xF2]))
        XCTAssertTrue(lines.contains { $0.text == "Привет" })
    }

    func testPreviewRejectsTraversalAndSymlinksOutsideProject() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = parent.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let outside = parent.appendingPathComponent("secret.txt")
        try Data("outside".utf8).write(to: outside)
        XCTAssertThrowsError(try GitHubDiffContent.localData(root: root, path: "../secret.txt"))
        XCTAssertThrowsError(try GitHubDiffContent.localData(root: root, path: outside.path))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: outside)
        XCTAssertThrowsError(try GitHubDiffContent.localData(root: root, path: "link"))
        let inside = root.appendingPathComponent("safe.txt")
        try Data("safe".utf8).write(to: inside)
        XCTAssertEqual(try GitHubDiffContent.localData(root: root, path: "safe.txt"), Data("safe".utf8))
    }
}

#if canImport(UIKit)
import UIKit
import SwiftUI

final class EditorCaretTests: XCTestCase {
    func testEditsPreserveCaretUntilExplicitFindNavigation() async {
        await MainActor.run {
            let view = UITextView()
            view.text = "alpha beta alpha"
            let editor = SearchableCodeEditor(text: .constant(view.text), fontSize: 14, editable: true,
                                              match: NSRange(location: 11, length: 5), navigationToken: 1)
            let coordinator = editor.makeCoordinator()
            coordinator.revealMatch(NSRange(location: 11, length: 5), in: view, navigationToken: 1)
            XCTAssertEqual(view.selectedRange, NSRange(location: 11, length: 5))
            view.text = "alpha beta alpha!"
            view.selectedRange = NSRange(location: 17, length: 0)
            coordinator.revealMatch(NSRange(location: 0, length: 5), in: view, navigationToken: 1)
            XCTAssertEqual(view.selectedRange, NSRange(location: 17, length: 0))
            coordinator.revealMatch(NSRange(location: 0, length: 5), in: view, navigationToken: 2)
            XCTAssertEqual(view.selectedRange, NSRange(location: 0, length: 5))
        }
    }
}
#endif
