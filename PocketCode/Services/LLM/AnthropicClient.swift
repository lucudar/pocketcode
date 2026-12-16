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
                        "messages": Self.buildMessages(messages),
                    ]
                    if let budget = options.effort.anthropicBudget {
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
                        out.append(["role": "user", "content": m.text])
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
                if let r = m.reasoning, let sig = m.reasoningSignature, !r.isEmpty, !sig.isEmpty {
                    blocks.append(["type": "thinking", "thinking": r, "signature": sig])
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
