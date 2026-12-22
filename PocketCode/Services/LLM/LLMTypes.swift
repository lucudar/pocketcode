import Foundation

struct LLMToolCall {
    var id: String
    var name: String
    var arguments: String
}

struct LLMImage {
    var mime: String
    var base64: String
}

struct LLMMessage {
    enum Role { case user, assistant, tool }

    var role: Role
    var text: String
    var toolCalls: [LLMToolCall] = []
    var toolCallID: String? = nil
    var isError: Bool = false
    var images: [LLMImage] = []
    /// Thinking text and its signature, replayed to Anthropic when continuing a tool loop.
    var reasoning: String? = nil
    var reasoningSignature: String? = nil
}

struct LLMToolSpec {
    let name: String
    let description: String
    let parameters: [String: Any]
}

struct LLMOptions {
    var effort: ReasoningEffort = .off
}

enum LLMEvent {
    case text(String)
    case reasoning(String)
    case reasoningSignature(String)
    case toolCall(LLMToolCall)
    case usage(input: Int, output: Int)
    case finished(String?)
}

/// Provider-specific reasons for exhausting the output budget (not the context window).
enum LLMStopReason {
    static let outputLimitNote = "Ответ обрезан: достигнут лимит выходных токенов."

    static func isOutputLimit(_ reason: String?) -> Bool {
        reason == "max_tokens" || reason == "length"
    }
}

struct LLMError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

protocol LLMClient {
    func stream(system: String, messages: [LLMMessage], tools: [LLMToolSpec], options: LLMOptions) -> AsyncThrowingStream<LLMEvent, Error>
}

extension LLMClient {
    func stream(system: String, messages: [LLMMessage], tools: [LLMToolSpec]) -> AsyncThrowingStream<LLMEvent, Error> {
        stream(system: system, messages: messages, tools: tools, options: LLMOptions())
    }

    /// Runs a single request without tools and returns the full text (used for summaries).
    func complete(system: String, messages: [LLMMessage]) async throws -> String {
        var parser = ThinkTagParser()
        var text = ""
        for try await event in stream(system: system, messages: messages, tools: []) {
            if case .text(let t) = event {
                for piece in parser.feed(t) {
                    if case .text(let s) = piece { text += s }
                }
            }
        }
        for piece in parser.flush() {
            if case .text(let s) = piece { text += s }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Splits streamed text into answer and thinking for models that wrap their reasoning
/// in <think>…</think> or <thinking>…</thinking> instead of a separate field.
struct ThinkTagParser {
    enum Piece { case text(String), reasoning(String) }

    private var buffer = ""
    private var inside = false
    private var sawContent = false
    private static let openTags = ["<think>", "<thinking>"]
    private static let closeTags = ["</think>", "</thinking>"]

    mutating func feed(_ chunk: String) -> [Piece] {
        buffer += chunk
        var out: [Piece] = []
        while true {
            let tags = inside ? Self.closeTags : Self.openTags
            if let (range, _) = Self.firstMatch(in: buffer, tags: tags) {
                let before = String(buffer[buffer.startIndex..<range.lowerBound])
                emit(before, into: &out)
                buffer = String(buffer[range.upperBound...])
                inside.toggle()
                continue
            }
            // Keep a possible partial tag at the end for the next chunk.
            let keep = Self.partialSuffixLength(buffer, tags: tags)
            let cut = buffer.index(buffer.endIndex, offsetBy: -keep)
            emit(String(buffer[buffer.startIndex..<cut]), into: &out)
            buffer = String(buffer[cut...])
            return out
        }
    }

    mutating func flush() -> [Piece] {
        var out: [Piece] = []
        emit(buffer, into: &out)
        buffer = ""
        return out
    }

    private mutating func emit(_ s: String, into out: inout [Piece]) {
        guard !s.isEmpty else { return }
        if inside {
            out.append(.reasoning(s))
        } else {
            // Drop the blank lines models put right after </think>.
            var t = s
            if !sawContent {
                t = String(t.drop(while: { $0 == "\n" || $0 == " " }))
                if t.isEmpty { return }
            }
            sawContent = true
            out.append(.text(t))
        }
    }

    private static func firstMatch(in s: String, tags: [String]) -> (Range<String.Index>, String)? {
        var best: (Range<String.Index>, String)?
        for tag in tags {
            if let r = s.range(of: tag, options: .caseInsensitive) {
                if best == nil || r.lowerBound < best!.0.lowerBound { best = (r, tag) }
            }
        }
        return best
    }

    private static func partialSuffixLength(_ s: String, tags: [String]) -> Int {
        var longest = 0
        let lower = s.lowercased()
        for tag in tags {
            var n = min(tag.count - 1, lower.count)
            while n > longest {
                if lower.hasSuffix(String(tag.prefix(n))) { longest = n; break }
                n -= 1
            }
        }
        return longest
    }
}

enum LLMFactory {
    static func client(provider: ProviderConfig, model: String, apiKey: String?) -> LLMClient {
        switch provider.kind {
        case .openai:
            return OpenAIClient(baseURL: provider.baseURL, apiKey: apiKey, model: model)
        case .anthropic:
            return AnthropicClient(baseURL: provider.baseURL, apiKey: apiKey, model: model)
        }
    }
}

enum HTTP {
    static func endpoint(_ base: String, _ path: String) throws -> URL {
        var b = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while b.hasSuffix("/") { b.removeLast() }
        guard let url = URL(string: b + "/" + path), url.scheme != nil, url.host != nil else {
            throw LLMError(message: "Некорректный адрес API: \(base)")
        }
        return url
    }

    static func errorMessage(data: Data, status: Int) -> String {
        var message = String(data: data, encoding: .utf8) ?? ""
        if let json = JSONValue.parse(data) {
            if let m = json["error"]?["message"]?.string ?? json["error"]?.string ?? json["message"]?.string ?? json["detail"]?.string {
                message = m
            }
        }
        message = String(message.prefix(500))
        switch status {
        case 401: return "Неверный API-ключ (401). \(message)"
        case 402: return "Недостаточно средств на счёте (402). \(message)"
        case 403: return "Доступ запрещён (403). \(message)"
        case 404: return "Не найдено (404) — проверьте адрес и модель. \(message)"
        case 429: return "Слишком много запросов (429). \(message)"
        default: return "HTTP \(status): \(message)"
        }
    }

    static func error(from bytes: URLSession.AsyncBytes, response: URLResponse) async -> LLMError {
        var data = Data()
        do {
            for try await b in bytes {
                data.append(b)
                if data.count > 64_000 { break }
            }
        } catch {}
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return LLMError(message: errorMessage(data: data, status: status))
    }

    static func ssePayload(_ line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        return String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
    }
}

enum ModelFetcher {
    static func fetch(provider: ProviderConfig, apiKey: String?) async throws -> [String] {
        var req = URLRequest(url: try HTTP.endpoint(provider.baseURL, "models"))
        req.timeoutInterval = 30
        if let apiKey, !apiKey.isEmpty {
            switch provider.kind {
            case .openai:
                req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            case .anthropic:
                req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
                req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            }
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw LLMError(message: HTTP.errorMessage(data: data, status: status))
        }
        guard let json = JSONValue.parse(data) else { throw LLMError(message: "Непонятный ответ сервера") }
        let list = json["data"]?.array ?? json["models"]?.array ?? json.array ?? []
        let ids = list.compactMap { $0["id"]?.string ?? $0["name"]?.string }
        return Array(Set(ids)).sorted()
    }
}
