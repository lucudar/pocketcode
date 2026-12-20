import Foundation

/// Anthropic Messages API with streaming and tool use.
struct AnthropicClient: LLMClient {
    let baseURL: String
    let apiKey: String?
    let model: String

    private struct Block {
        var type: String
        var id: String
        var name: String
        var json: String
    }

    func stream(system: String, messages: [LLMMessage], tools: [LLMToolSpec], options: LLMOptions) -> AsyncThrowingStream<LLMEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var req = URLRequest(url: try HTTP.endpoint(baseURL, "messages"))
                    req.httpMethod = "POST"
                    req.timeoutInterval = 300
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                    if let apiKey, !apiKey.isEmpty {
                        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
                    }

                    var body: [String: Any] = [
                        "model": model,
                        "max_tokens": 16384,
                        "stream": true,
                        "system": [["type": "text", "text": system, "cache_control": ["type": "ephemeral"]]],
                        "messages": Self.withCacheBreakpoint(Self.buildMessages(messages)),
                    ]
                    if Self.usesAdaptiveThinking(model) {
                        // Current Claude models: adaptive thinking, depth set by effort. budget_tokens is rejected there.
                        body["max_tokens"] = 64000
                        if options.effort.isOn {
                            var effort = options.effort.rawValue
                            if effort == "xhigh" && model.lowercased().contains("-4-6") { effort = "high" }
                            body["thinking"] = ["type": "adaptive", "display": "summarized"]
                            body["output_config"] = ["effort": effort]
                        }
                    } else if let budget = options.effort.anthropicBudget {
                        body["thinking"] = ["type": "enabled", "budget_tokens": budget]
                        body["max_tokens"] = budget + 16384
                    }
                    if !tools.isEmpty {
                        body["tools"] = tools.map { t -> [String: Any] in
                            ["name": t.name, "description": t.description, "input_schema": t.parameters]
                        }
                    }
                    req.httpBody = try JSONSerialization.data(withJSONObject: body)

                    let (bytes, response) = try await URLSession.shared.bytes(for: req)
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        throw await HTTP.error(from: bytes, response: response)
                    }

                    var blocks: [Int: Block] = [:]
                    var inputTokens = 0
                    var stopReason: String?

                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        guard let payload = HTTP.ssePayload(line),
                              let j = JSONValue.parse(payload),
                              let type = j["type"]?.string else { continue }

                        switch type {
                        case "message_start":
                            let usage = j["message"]?["usage"]
                            inputTokens = (usage?["input_tokens"]?.int ?? 0)
                                + (usage?["cache_read_input_tokens"]?.int ?? 0)
                                + (usage?["cache_creation_input_tokens"]?.int ?? 0)
                        case "content_block_start":
                            let idx = j["index"]?.int ?? 0
                            let cb = j["content_block"]
                            blocks[idx] = Block(
                                type: cb?["type"]?.string ?? "",
                                id: cb?["id"]?.string ?? "",
                                name: cb?["name"]?.string ?? "",
                                json: ""
                            )
                        case "content_block_delta":
                            let idx = j["index"]?.int ?? 0
                            let delta = j["delta"]
                            switch delta?["type"]?.string ?? "" {
                            case "text_delta":
                                if let t = delta?["text"]?.string { continuation.yield(.text(t)) }
                            case "thinking_delta":
                                if let t = delta?["thinking"]?.string { continuation.yield(.reasoning(t)) }
                            case "signature_delta":
                                if let sig = delta?["signature"]?.string { continuation.yield(.reasoningSignature(sig)) }
                            case "input_json_delta":
                                if var b = blocks[idx] {
                                    b.json += delta?["partial_json"]?.string ?? ""
                                    blocks[idx] = b
                                }
                            default:
                                break
                            }
                        case "content_block_stop":
                            let idx = j["index"]?.int ?? 0
                            if let b = blocks[idx], b.type == "tool_use" {
                                continuation.yield(.toolCall(LLMToolCall(id: b.id, name: b.name, arguments: b.json.isEmpty ? "{}" : b.json)))
                            }
                        case "message_delta":
                            if let out = j["usage"]?["output_tokens"]?.int {
                                continuation.yield(.usage(input: inputTokens, output: out))
                            }
                            if let s = j["delta"]?["stop_reason"]?.string { stopReason = s }
                        case "error":
                            throw LLMError(message: j["error"]?["message"]?.string ?? "Ошибка Anthropic API")
                        default:
                            break
                        }
                    }
                    continuation.yield(.finished(stopReason))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Claude 4.6 and newer (and Fable/Mythos) take adaptive thinking with `output_config.effort`;
    /// older models (Claude 3.x, 4.0–4.5) still need `budget_tokens`. Unknown names are treated as current.
    static func usesAdaptiveThinking(_ model: String) -> Bool {
        let id = model.lowercased()
        if id.contains("fable") || id.contains("mythos") { return true }
        if id.contains("claude-3") { return false }
        let pattern = #"(opus|sonnet|haiku)-(\d+)(?:-(\d{1,2}))?(?!\d)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: id, range: NSRange(id.startIndex..., in: id)),
              let majorRange = Range(match.range(at: 2), in: id),
              let major = Int(id[majorRange]) else { return true }
        if major >= 5 { return true }
        if major < 4 { return false }
        var minor = 0
        if let minorRange = Range(match.range(at: 3), in: id) { minor = Int(id[minorRange]) ?? 0 }
        return minor >= 6
    }

    /// Marks the end of the conversation for prompt caching. With the breakpoint on the system prompt this
    /// caches tools, system and the whole history, so each step of an agent loop only pays full price for
    /// what was added since the previous step.
    static func withCacheBreakpoint(_ messages: [[String: Any]]) -> [[String: Any]] {
        guard var last = messages.last else { return messages }
        let cache: [String: Any] = ["type": "ephemeral"]
        if let text = last["content"] as? String {
            guard !text.isEmpty else { return messages }
            let block: [String: Any] = ["type": "text", "text": text, "cache_control": cache]
            last["content"] = [block]
        } else if var blocks = last["content"] as? [[String: Any]] {
            // Thinking blocks can't carry cache_control; mark the last block that can.
            let cacheable: (([String: Any]) -> Bool) = { block in
                guard let type = block["type"] as? String else { return false }
                return type != "thinking" && type != "redacted_thinking"
            }
            guard let i = blocks.lastIndex(where: cacheable) else {
                return messages
            }
            if blocks[i]["type"] as? String == "text", (blocks[i]["text"] as? String)?.isEmpty ?? true { return messages }
            blocks[i]["cache_control"] = cache
            last["content"] = blocks
        } else {
            return messages
        }
        var out = messages
        out[out.count - 1] = last
        return out
    }

    static func buildMessages(_ messages: [LLMMessage]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        var pendingResults: [[String: Any]] = []

        func flushResults() {
            if !pendingResults.isEmpty {
                out.append(["role": "user", "content": pendingResults])
                pendingResults = []
            }
        }

        for m in messages {
            switch m.role {
            case .tool:
                pendingResults.append([
                    "type": "tool_result",
                    "tool_use_id": m.toolCallID ?? "",
                    "content": m.text.isEmpty ? "(пусто)" : m.text,
                    "is_error": m.isError,
                ])
            case .user:
                var blocks: [[String: Any]] = m.images.map { img in
                    ["type": "image", "source": ["type": "base64", "media_type": img.mime, "data": img.base64]]
                }
                if !m.text.isEmpty || blocks.isEmpty { blocks.append(["type": "text", "text": m.text.isEmpty ? "(вложение)" : m.text]) }
                if pendingResults.isEmpty {
                    if m.images.isEmpty {
                        // Anthropic rejects empty text content.
                        out.append(["role": "user", "content": m.text.isEmpty ? "(пусто)" : m.text])
                    } else {
                        out.append(["role": "user", "content": blocks])
                    }
                } else {
                    pendingResults.append(contentsOf: blocks)
                    flushResults()
                }
            case .assistant:
                flushResults()
                var blocks: [[String: Any]] = []
                if let sig = m.reasoningSignature, !sig.isEmpty {
                    blocks.append(["type": "thinking", "thinking": m.reasoning ?? "", "signature": sig])
                }
                let text = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    blocks.append(["type": "text", "text": text])
                }
                for tc in m.toolCalls {
                    let input = (try? JSONSerialization.jsonObject(with: Data(tc.arguments.utf8))) as? [String: Any] ?? [:]
                    blocks.append(["type": "tool_use", "id": tc.id, "name": tc.name, "input": input])
                }
                if blocks.isEmpty { continue }
                out.append(["role": "assistant", "content": blocks])
            }
        }
        flushResults()
        return out
    }
}
