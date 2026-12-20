import Foundation

/// Any OpenAI-compatible Chat Completions API (OpenAI, OpenRouter, DeepSeek, Groq, Gemini, Ollama…).
struct OpenAIClient: LLMClient {
    let baseURL: String
    let apiKey: String?
    let model: String

    private struct PartialCall {
        var id: String = ""
        var name: String = ""
        var arguments: String = ""
    }

    func stream(system: String, messages: [LLMMessage], tools: [LLMToolSpec], options: LLMOptions) -> AsyncThrowingStream<LLMEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var req = URLRequest(url: try HTTP.endpoint(baseURL, "chat/completions"))
                    req.httpMethod = "POST"
                    req.timeoutInterval = 300
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    if let apiKey, !apiKey.isEmpty {
                        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                    }
                    req.setValue("PocketCode", forHTTPHeaderField: "X-Title")

                    var body: [String: Any] = [
                        "model": model,
                        "stream": true,
                        "messages": Self.usesPromptCaching(baseURL: baseURL, model: model)
                            ? Self.withCacheBreakpoints(Self.buildMessages(system: system, messages: messages))
                            : Self.buildMessages(system: system, messages: messages),
                        "stream_options": ["include_usage": true],
                    ]
                    let isOpenRouter = baseURL.contains("openrouter.ai")
                    if let value = options.effort.openAIValue(extended: isOpenRouter || baseURL.contains("api.openai.com")) {
                        if isOpenRouter {
                            body["reasoning"] = ["effort": value]
                        } else {
                            body["reasoning_effort"] = value
                        }
                    }
                    if !tools.isEmpty {
                        body["tools"] = tools.map { t -> [String: Any] in
                            [
                                "type": "function",
                                "function": [
                                    "name": t.name,
                                    "description": t.description,
                                    "parameters": t.parameters,
                                ] as [String: Any],
                            ]
                        }
                    }
                    req.httpBody = try JSONSerialization.data(withJSONObject: body)

                    let (bytes, response) = try await URLSession.shared.bytes(for: req)
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        throw await HTTP.error(from: bytes, response: response)
                    }

                    var calls: [Int: PartialCall] = [:]
                    var finish: String?

                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        guard let payload = HTTP.ssePayload(line) else { continue }
                        if payload == "[DONE]" { break }
                        guard let json = JSONValue.parse(payload) else { continue }

                        if let err = json["error"], !err.isNull {
                            throw LLMError(message: err["message"]?.string ?? err.compactString)
                        }
                        if let usage = json["usage"], let input = usage["prompt_tokens"]?.int {
                            continuation.yield(.usage(input: input, output: usage["completion_tokens"]?.int ?? 0))
                        }
                        guard let choice = json["choices"]?.array?.first else { continue }
                        let delta = choice["delta"] ?? choice["message"]

                        if let text = delta?["content"]?.string, !text.isEmpty {
                            continuation.yield(.text(text))
                        }
                        if let r = delta?["reasoning_content"]?.string ?? delta?["reasoning"]?.string, !r.isEmpty {
                            continuation.yield(.reasoning(r))
                        }
                        if let toolCalls = delta?["tool_calls"]?.array {
                            for tc in toolCalls {
                                let idx = tc["index"]?.int ?? calls.count
                                var cur = calls[idx] ?? PartialCall()
                                if let id = tc["id"]?.string, !id.isEmpty { cur.id = id }
                                if let n = tc["function"]?["name"]?.string, !n.isEmpty {
                                    if cur.name.isEmpty || cur.name == n { cur.name = n } else { cur.name += n }
                                }
                                if let a = tc["function"]?["arguments"]?.string { cur.arguments += a }
                                calls[idx] = cur
                            }
                        }
                        if let f = choice["finish_reason"]?.string { finish = f }
                    }

                    for idx in calls.keys.sorted() {
                        guard let c = calls[idx], !c.name.isEmpty else { continue }
                        let id = c.id.isEmpty ? "call_\(idx)_\(UUID().uuidString.prefix(8))" : c.id
                        continuation.yield(.toolCall(LLMToolCall(id: id, name: c.name, arguments: c.arguments.isEmpty ? "{}" : c.arguments)))
                    }
                    continuation.yield(.finished(finish))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// OpenRouter passes `cache_control` through to Anthropic models (other providers there cache automatically).
    static func usesPromptCaching(baseURL: String, model: String) -> Bool {
        let id = model.lowercased()
        return baseURL.contains("openrouter.ai") && (id.hasPrefix("anthropic/") || id.contains("claude"))
    }

    /// Adds cache breakpoints on the system prompt and on the last message, as content parts.
    static func withCacheBreakpoints(_ messages: [[String: Any]]) -> [[String: Any]] {
        var out = messages
        let cache: [String: Any] = ["type": "ephemeral"]
        func mark(_ index: Int) {
            guard out.indices.contains(index) else { return }
            if let text = out[index]["content"] as? String, !text.isEmpty {
                let part: [String: Any] = ["type": "text", "text": text, "cache_control": cache]
                out[index]["content"] = [part]
            } else if var parts = out[index]["content"] as? [[String: Any]],
                      let i = parts.lastIndex(where: { $0["type"] as? String == "text" }) {
                parts[i]["cache_control"] = cache
                out[index]["content"] = parts
            }
        }
        mark(0)
        if out.count > 1 { mark(out.count - 1) }
        return out
    }

    static func buildMessages(system: String, messages: [LLMMessage]) -> [[String: Any]] {
        var out: [[String: Any]] = [["role": "system", "content": system]]
        for m in messages {
            switch m.role {
            case .user:
                if m.images.isEmpty {
                    out.append(["role": "user", "content": m.text])
                } else {
                    var content: [[String: Any]] = m.images.map { img in
                        ["type": "image_url", "image_url": ["url": "data:\(img.mime);base64,\(img.base64)"]]
                    }
                    if !m.text.isEmpty { content.append(["type": "text", "text": m.text]) }
                    out.append(["role": "user", "content": content])
                }
            case .assistant:
                var d: [String: Any] = ["role": "assistant"]
                if m.text.isEmpty && !m.toolCalls.isEmpty {
                    d["content"] = NSNull()
                } else {
                    d["content"] = m.text
                }
                if !m.toolCalls.isEmpty {
                    d["tool_calls"] = m.toolCalls.map { tc -> [String: Any] in
                        [
                            "id": tc.id,
                            "type": "function",
                            "function": ["name": tc.name, "arguments": tc.arguments] as [String: Any],
                        ]
                    }
                }
                out.append(d)
            case .tool:
                out.append([
                    "role": "tool",
                    "tool_call_id": m.toolCallID ?? "",
                    "content": m.text.isEmpty ? "(пусто)" : m.text,
                ])
            }
        }
        return out
    }
}
