import XCTest
@testable import PocketCode

final class AnthropicClientTests: XCTestCase {
    func testAdaptiveThinkingDetection() {
        XCTAssertFalse(AnthropicClient.usesAdaptiveThinking("claude-3-7-sonnet-20250219"))
        XCTAssertFalse(AnthropicClient.usesAdaptiveThinking("claude-sonnet-4-5"))
        XCTAssertFalse(AnthropicClient.usesAdaptiveThinking("claude-opus-4-20250514"))
        XCTAssertTrue(AnthropicClient.usesAdaptiveThinking("claude-opus-4-6"))
        XCTAssertTrue(AnthropicClient.usesAdaptiveThinking("claude-sonnet-5"))
        XCTAssertTrue(AnthropicClient.usesAdaptiveThinking("some-future-model"))
    }

    func testToolResultsAreGroupedIntoOneUserTurn() {
        let messages = AnthropicClient.buildMessages([
            LLMMessage(role: .user, text: "hi"),
            LLMMessage(role: .assistant, text: "", toolCalls: [
                LLMToolCall(id: "a", name: "read", arguments: #"{"filePath":"x"}"#),
                LLMToolCall(id: "b", name: "read", arguments: #"{"filePath":"y"}"#),
            ]),
            LLMMessage(role: .tool, text: "X", toolCallID: "a"),
            LLMMessage(role: .tool, text: "", toolCallID: "b", isError: true),
        ])
        XCTAssertEqual(messages.count, 3)
        XCTAssertEqual(messages[1]["role"] as? String, "assistant")
        let results = messages[2]["content"] as? [[String: Any]]
        XCTAssertEqual(results?.count, 2)
        XCTAssertEqual(results?[1]["is_error"] as? Bool, true)
        // Anthropic rejects empty tool results.
        XCTAssertEqual(results?[1]["content"] as? String, "(пусто)")
    }

    func testEmptyUserTextIsNeverSent() {
        let messages = AnthropicClient.buildMessages([LLMMessage(role: .user, text: "")])
        XCTAssertEqual(messages.first?["content"] as? String, "(пусто)")
    }

    func testCacheBreakpointOnLastMessage() {
        let plain = AnthropicClient.withCacheBreakpoint([["role": "user", "content": "hello"]])
        let blocks = plain.last?["content"] as? [[String: Any]]
        XCTAssertEqual(blocks?.first?["text"] as? String, "hello")
        XCTAssertNotNil(blocks?.first?["cache_control"])

        let toolTurn = AnthropicClient.withCacheBreakpoint(AnthropicClient.buildMessages([
            LLMMessage(role: .user, text: "go"),
            LLMMessage(role: .assistant, text: "", toolCalls: [LLMToolCall(id: "a", name: "list", arguments: "{}")]),
            LLMMessage(role: .tool, text: "files", toolCallID: "a"),
        ]))
        let last = toolTurn.last?["content"] as? [[String: Any]]
        XCTAssertEqual(last?.last?["type"] as? String, "tool_result")
        XCTAssertNotNil(last?.last?["cache_control"])
        // Earlier turns are left alone: at most one extra breakpoint.
        XCTAssertEqual(toolTurn.first?["content"] as? String, "go")
        XCTAssertTrue(JSONSerialization.isValidJSONObject(toolTurn))
    }
}

final class OpenAIClientTests: XCTestCase {
    func testBuildMessages() {
        let messages = OpenAIClient.buildMessages(system: "sys", messages: [
            LLMMessage(role: .user, text: "hi", images: [LLMImage(mime: "image/png", base64: "AAAA")]),
            LLMMessage(role: .assistant, text: "", toolCalls: [LLMToolCall(id: "a", name: "list", arguments: "{}")]),
            LLMMessage(role: .tool, text: "", toolCallID: "a"),
        ])
        XCTAssertEqual(messages.count, 4)
        XCTAssertEqual(messages[0]["role"] as? String, "system")
        let parts = messages[1]["content"] as? [[String: Any]]
        XCTAssertEqual(parts?.count, 2)
        XCTAssertTrue(messages[2]["content"] is NSNull)
        XCTAssertEqual(messages[3]["content"] as? String, "(пусто)")
        XCTAssertTrue(JSONSerialization.isValidJSONObject(messages))
    }

    func testPromptCachingOnlyForClaudeOnOpenRouter() {
        XCTAssertTrue(OpenAIClient.usesPromptCaching(baseURL: "https://openrouter.ai/api/v1", model: "anthropic/claude-sonnet-4.5"))
        XCTAssertFalse(OpenAIClient.usesPromptCaching(baseURL: "https://openrouter.ai/api/v1", model: "openai/gpt-5"))
        XCTAssertFalse(OpenAIClient.usesPromptCaching(baseURL: "https://api.openai.com/v1", model: "claude-like"))
    }

    func testCacheBreakpointsMarkSystemAndLastMessage() {
        let marked = OpenAIClient.withCacheBreakpoints(OpenAIClient.buildMessages(system: "sys", messages: [
            LLMMessage(role: .user, text: "a"),
            LLMMessage(role: .assistant, text: "b"),
            LLMMessage(role: .user, text: "c"),
        ]))
        let system = marked.first?["content"] as? [[String: Any]]
        XCTAssertNotNil(system?.first?["cache_control"])
        XCTAssertEqual(marked[1]["content"] as? String, "a")
        let last = marked.last?["content"] as? [[String: Any]]
        XCTAssertEqual(last?.first?["text"] as? String, "c")
        XCTAssertNotNil(last?.first?["cache_control"])
    }
}
