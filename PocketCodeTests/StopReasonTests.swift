import XCTest
@testable import PocketCode

@MainActor
final class StopReasonTests: XCTestCase {
    private let note = "Ответ обрезан: достигнут лимит выходных токенов."
    private var root: URL!
    private var model: LocalChatModel!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let project = Project(name: "Stop reason test", url: root, sessionCount: 0, modified: Date())
        model = LocalChatModel(project: project, session: .new(model: nil), settings: SettingsStore())
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
        model = nil
    }

    private func context(_ streams: [[LLMEvent]]) -> LocalChatModel.Context {
        let provider = ProviderConfig.custom()
        return LocalChatModel.Context(
            client: ScriptedClient(streams: streams),
            resolved: ResolvedModel(provider: provider, modelID: "test-model"),
            tools: WorkspaceTools(root: root),
            specs: WorkspaceTools.specs(mode: .build),
            subSpecs: WorkspaceTools.specs(mode: .build),
            system: "test", subSystem: "test", options: LLMOptions()
        )
    }

    func testAnthropicMaxTokensShowsCutoff() async {
        _ = await model.runStep(context([[.text("Начало ответа"), .finished("max_tokens")]]))
        XCTAssertEqual(model.messages.last?.error, note)
        XCTAssertEqual(model.messages.last?.plainText, "Начало ответа")
        XCTAssertEqual(model.messages.last?.streaming, false)
    }

    func testOpenAILengthShowsCutoffEvenWithoutText() async {
        _ = await model.runStep(context([[.reasoning("Думаю"), .finished("length")]]))
        XCTAssertEqual(model.messages.last?.error, note)
        XCTAssertEqual(model.messages.last?.streaming, false)
    }

    func testNormalStopsStayUnchanged() async {
        for reason: String? in ["end_turn", "stop", "tool_use", "tool_calls", nil, "unknown"] {
            _ = await model.runStep(context([[.text("Готово"), .finished(reason)]]))
            XCTAssertNil(model.messages.last?.error, "reason: \(reason ?? "nil")")
            XCTAssertEqual(model.messages.last?.plainText, "Готово")
        }
    }

    func testCutoffDoesNotExecuteAnyToolsOrReplayIncompleteArguments() async throws {
        let target = root.appendingPathComponent("keep.txt")
        for reason in ["max_tokens", "length"] {
            try "original".write(to: target, atomically: true, encoding: .utf8)
            let calls: [LLMEvent] = [
                .toolCall(LLMToolCall(id: "complete", name: "write", arguments: #"{"filePath":"keep.txt","content":"changed"}"#)),
                .toolCall(LLMToolCall(id: "partial", name: "write", arguments: #"{"filePath":"keep.txt","content":"#)),
                .finished(reason),
            ]
            let outcome = await model.runStep(context([calls]))
            if case .failed = outcome {} else { XCTFail("Cutoff must stop the agent loop") }
            XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "original")
            XCTAssertEqual(model.messages.last?.error, note)
            XCTAssertTrue(model.messages.last!.toolCalls.allSatisfy { $0.status == .error && $0.output == note && $0.errorText == note })
            let history = model.llmHistory(model.messages, includeThinking: true)
            XCTAssertTrue(history.flatMap(\.toolCalls).isEmpty, "Never replay a truncated tool request")
        }
    }

    func testCutoffNoteAndReasonSurviveSavedChatButAreNotReplyText() async throws {
        _ = await model.runStep(context([[.text("Частичный ответ"), .finished("length")]]))
        model.saveNow()
        let data = try JSONEncoder().encode(model.messages.last!)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["stopReason"] as? String, "length")
        let session = try XCTUnwrap(SessionStore.list(root).first)
        let reloaded = try XCTUnwrap(SessionStore.load(root, id: session.id))
        let restored = try XCTUnwrap(reloaded.messages.last)
        XCTAssertEqual(restored.error, note)
        XCTAssertEqual(restored.stopReason, "length")
        XCTAssertEqual(restored.plainText, "Частичный ответ")
        let history = model.llmHistory([restored], includeThinking: true)
        XCTAssertEqual(history.map(\.text), ["Частичный ответ"])
    }

    func testOldSavedMessageStillDecodes() throws {
        let old = Data(#"{"id":"old","role":"assistant","parts":[]}"#.utf8)
        let message = try JSONDecoder().decode(ChatMessage.self, from: old)
        XCTAssertEqual(message.id, "old")
        XCTAssertNil(message.error)
    }

    func testCutSubagentReportIsAnErrorAndDoesNotExecuteItsTools() async throws {
        let target = root.appendingPathComponent("sub.txt")
        for reason in ["max_tokens", "length"] {
            try "original".write(to: target, atomically: true, encoding: .utf8)
            let ctx = context([
                [.toolCall(LLMToolCall(id: "task", name: "task", arguments: #"{"prompt":"Work","description":"Test"}"#)), .finished("tool_use")],
                [.text("Неполный отчёт"),
                 .toolCall(LLMToolCall(id: "write", name: "write", arguments: #"{"filePath":"sub.txt","content":"changed"}"#)),
                 .finished(reason)],
            ])
            _ = await model.runStep(ctx)
            let task = try XCTUnwrap(model.messages.last?.toolCalls.first)
            XCTAssertEqual(task.status, .error)
            XCTAssertTrue(task.output?.contains(note) == true)
            XCTAssertFalse(task.output?.contains("Неполный отчёт") == true, "Do not accept a cut report as a result")
            XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "original")
            XCTAssertTrue(task.subCalls?.isEmpty ?? true)
        }
    }

    func testCutSubagentTextOnlyReportIsNotAccepted() async throws {
        for reason in ["max_tokens", "length"] {
            _ = await model.runStep(context([
                [.toolCall(LLMToolCall(id: "task", name: "task", arguments: #"{"prompt":"Work"}"#)), .finished("tool_calls")],
                [.text("Неполный отчёт"), .finished(reason)],
            ]))
            let task = try XCTUnwrap(model.messages.last?.toolCalls.first)
            XCTAssertEqual(task.status, .error)
            XCTAssertTrue(task.output?.contains(note) == true)
            XCTAssertFalse(task.output?.contains("Неполный отчёт") == true)
        }
    }

    func testNormalSubagentReportIsAccepted() async throws {
        _ = await model.runStep(context([
            [.toolCall(LLMToolCall(id: "task", name: "task", arguments: #"{"prompt":"Work"}"#)), .finished("tool_calls")],
            [.text("Готово"), .finished("stop")],
        ]))
        XCTAssertEqual(model.messages.last?.toolCalls.first?.status, .completed)
        XCTAssertEqual(model.messages.last?.toolCalls.first?.output, "Готово")
    }
}

private final class ScriptedClient: LLMClient {
    private var streams: [[LLMEvent]]

    init(streams: [[LLMEvent]]) { self.streams = streams }

    func stream(system: String, messages: [LLMMessage], tools: [LLMToolSpec], options: LLMOptions) -> AsyncThrowingStream<LLMEvent, Error> {
        let events = streams.isEmpty ? [.text("Unexpected extra request"), .finished("stop")] : streams.removeFirst()
        return AsyncThrowingStream { continuation in
            events.forEach { continuation.yield($0) }
            continuation.finish()
        }
    }
}
