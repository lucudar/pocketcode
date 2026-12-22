import XCTest
@testable import PocketCode

final class ThinkTagParserTests: XCTestCase {
    private func run(_ chunks: [String]) -> (text: String, reasoning: String) {
        var parser = ThinkTagParser()
        var text = "", reasoning = ""
        for piece in chunks.flatMap({ parser.feed($0) }) + parser.flush() {
            switch piece {
            case .text(let s): text += s
            case .reasoning(let s): reasoning += s
            }
        }
        return (text, reasoning)
    }

    func testSplitsTagsAcrossChunks() {
        let out = run(["<thi", "nk>plan it", "</th", "ink>\n\nAnswer"])
        XCTAssertEqual(out.reasoning, "plan it")
        XCTAssertEqual(out.text, "Answer")
    }

    func testPlainTextPassesThrough() {
        let out = run(["a < b", " and c"])
        XCTAssertEqual(out.text, "a < b and c")
        XCTAssertEqual(out.reasoning, "")
    }

    func testThinkingTagVariant() {
        let out = run(["<thinking>x</thinking>y"])
        XCTAssertEqual(out.reasoning, "x")
        XCTAssertEqual(out.text, "y")
    }
}

final class AgentTodoTests: XCTestCase {
    func testParsesToolInput() {
        let input = JSONValue.parse(#"{"todos":[{"content":"Read code","status":"completed"},{"content":"Fix bug","status":"in_progress","priority":"high"},{"content":"Test","status":"pending"}]}"#)
        let todos = AgentTodo.list(from: input)
        XCTAssertEqual(todos.map(\.content), ["Read code", "Fix bug", "Test"])
        XCTAssertEqual(todos.map(\.status), [.completed, .inProgress, .pending])
        XCTAssertEqual(todos[1].priority, "high")
    }

    func testAcceptsStringifiedListAndLooseStatuses() throws {
        let input = JSONValue.object(["todos": .string(#"[{"content":"A","status":"done"},{"content":"B","status":"in-progress"}]"#)])
        let todos = try AgentTodo.validate(input)
        XCTAssertEqual(todos.map(\.status), [.completed, .inProgress])
    }

    func testRejectsBadItems() {
        XCTAssertThrowsError(try AgentTodo.validate(JSONValue.parse(#"{"todos":[{"content":"","status":"pending"}]}"#)))
        XCTAssertThrowsError(try AgentTodo.validate(JSONValue.parse(#"{"todos":[{"content":"A","status":"maybe"}]}"#)))
        XCTAssertThrowsError(try AgentTodo.validate(JSONValue.parse(#"{"items":[]}"#)))
    }

    func testSummary() {
        let todos = [
            AgentTodo(id: "1", content: "A", status: .completed),
            AgentTodo(id: "2", content: "B", status: .inProgress),
        ]
        XCTAssertEqual(AgentTodo.summary(todos), "Задачи: 1 из 2 выполнено.\n[x] A\n[~] B")
        XCTAssertEqual(AgentTodo.summary([]), "Список задач очищен.")
    }

    func testSpecIsAnObjectSchema() {
        XCTAssertEqual(AgentTodo.toolSpec.name, "todowrite")
        XCTAssertEqual(AgentTodo.toolSpec.parameters["type"] as? String, "object")
        XCTAssertTrue(JSONSerialization.isValidJSONObject(AgentTodo.toolSpec.parameters))
    }
}

final class WorkspaceToolsTests: XCTestCase {
    private var root: URL!
    private var tools: WorkspaceTools!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ws-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        tools = WorkspaceTools(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testRefusesPathsOutsideProject() {
        XCTAssertThrowsError(try tools.resolve("../escape.txt"))
        XCTAssertThrowsError(try tools.resolve("a/../../escape.txt"))
        XCTAssertNoThrow(try tools.resolve("a/b.txt"))
        XCTAssertEqual(try tools.resolve("/").path, tools.root.path)
    }

    func testAbsolutePathWithSharedPrefixIsNotTrimmed() throws {
        // "<root>-other/x" used to be cut to "-other/x" inside the project.
        let sibling = tools.root.path + "-other/x.txt"
        let resolved = try tools.resolve(sibling)
        XCTAssertTrue(resolved.path.hasPrefix(tools.root.path + "/"))
        XCTAssertFalse(resolved.path.contains("/-other/"))
        XCTAssertEqual(try tools.resolve(tools.root.path + "/a.txt").lastPathComponent, "a.txt")
    }

    func testWriteEditRead() async throws {
        let write = await tools.run(name: "write", arguments: #"{"filePath":"src/a.txt","content":"one\ntwo\n"}"#)
        XCTAssertFalse(write.isError, write.output)
        XCTAssertEqual(write.changes.count, 1)

        let edit = await tools.run(name: "edit", arguments: #"{"filePath":"src/a.txt","oldString":"two","newString":"three"}"#)
        XCTAssertFalse(edit.isError, edit.output)
        let text = try String(contentsOf: root.appendingPathComponent("src/a.txt"), encoding: .utf8)
        XCTAssertEqual(text, "one\nthree\n")

        let missing = await tools.run(name: "edit", arguments: #"{"filePath":"src/a.txt","oldString":"nope","newString":"x"}"#)
        XCTAssertTrue(missing.isError)
    }

    func testUndoRestoresFile() async throws {
        _ = await tools.run(name: "write", arguments: #"{"filePath":"a.txt","content":"v1"}"#)
        let second = await tools.run(name: "write", arguments: #"{"filePath":"a.txt","content":"v2"}"#)
        try tools.revert(try XCTUnwrap(second.changes.first))
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("a.txt"), encoding: .utf8), "v1")
    }

    func testUnknownToolIsAnError() async {
        let result = await tools.run(name: "nope", arguments: "{}")
        XCTAssertTrue(result.isError)
    }

    func testGlobRegex() throws {
        func matches(_ pattern: String, _ path: String) throws -> Bool {
            let regex = try XCTUnwrap(WorkspaceTools.globRegex(pattern))
            return regex.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) != nil
        }
        XCTAssertTrue(try matches("**/*.swift", "a/b/c.swift"))
        XCTAssertTrue(try matches("*.swift", "a/b/c.swift"))
        XCTAssertFalse(try matches("src/*.ts", "src/a/b.ts"))
        XCTAssertTrue(try matches("*.{ts,tsx}", "x.tsx"))
    }

    func testPrivateHosts() {
        for host in ["localhost", "127.0.0.1", "10.1.2.3", "192.168.0.1", "172.20.0.1", "169.254.1.1", "::1", "fd00::1", "printer.local", "intranet"] {
            XCTAssertTrue(WorkspaceTools.isPrivateHost(host), host)
        }
        for host in ["example.com", "8.8.8.8", "172.32.0.1", "github.com"] {
            XCTAssertFalse(WorkspaceTools.isPrivateHost(host), host)
        }
        XCTAssertThrowsError(try WorkspaceTools.webTarget("http://localhost:8080"))
        XCTAssertThrowsError(try WorkspaceTools.webTarget("file:///etc/passwd"))
        XCTAssertNoThrow(try WorkspaceTools.webTarget("https://example.com/a"))
    }

    func testShortAndNonDecimalAddressesArePrivate() {
        // The resolver reads all of these as IP addresses, most of them as 127.0.0.1.
        for host in ["127.1", "10.1", "0x7f.0.0.1", "0177.0.0.1", "127.0.0.01", "1.2.3.4.5", "300.1.1.1"] {
            XCTAssertTrue(WorkspaceTools.isPrivateHost(host), host)
        }
        for host in ["1.1.1.1", "1e100.net", "3.14.example.com", "0x.dev"] {
            XCTAssertFalse(WorkspaceTools.isPrivateHost(host), host)
        }
        XCTAssertThrowsError(try WorkspaceTools.webTarget("http://127.1:8080/admin"))
    }
}
